using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace PinchRemote.Core;

/// Wire format and cryptography. Mirrored by apple/Watch/Protocol.swift; both sides are
/// checked against the same vectors. See docs/PROTOCOL.md.
public static class Protocol
{
    public static readonly Guid Service = new("7A1E1001-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Link = new("7A1E1002-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Pair = new("7A1E1003-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Command = new("7A1E1004-5B1C-4E0B-9C43-2D7E5A90C1F0");

    public const int NonceSize = 16, IdSize = 8, KeySize = 32, TagSize = 16, PublicKeySize = 64, HeaderSize = 5;
    public const int MaxHeld = 4;

    public static byte[] Join(params byte[][] parts) => parts.SelectMany(p => p).ToArray();
    static byte[] Label(string s) => Encoding.ASCII.GetBytes(s);

    public static byte[] PairKey(byte[] shared, byte[] watchNonce, byte[] pcNonce) =>
        HKDF.DeriveKey(HashAlgorithmName.SHA256, shared, KeySize, Join(watchNonce, pcNonce), Label("pinch-remote pair v1"));

    public static byte[] SessionKey(byte[] pairKey, byte[] pcNonce, byte[] watchNonce) =>
        HKDF.DeriveKey(HashAlgorithmName.SHA256, pairKey, KeySize, Join(pcNonce, watchNonce), Label("pinch-remote session v1"));

    /// The PC commits to its nonce before it sees the watch's, so neither side, nor anyone
    /// in between, can steer the six digits the user compares.
    public static byte[] Commitment(byte[] pcKey, byte[] watchKey, byte[] pcNonce) =>
        SHA256.HashData(Join(pcKey, watchKey, pcNonce));

    public static string Code(byte[] watchKey, byte[] pcKey, byte[] watchNonce, byte[] pcNonce)
    {
        var h = SHA256.HashData(Join(Label("code"), watchKey, pcKey, watchNonce, pcNonce));
        return (BinaryPrimitives.ReadUInt32BigEndian(h) % 1_000_000).ToString("D6");
    }

    public static byte[] Proof(byte[] key, string role, params byte[][] parts) =>
        HMACSHA256.HashData(key, Join([Label(role), .. parts]))[..TagSize];

    public static byte[] Seal(byte[] key, FrameType type, uint seq, byte[] payload)
    {
        var frame = new byte[HeaderSize + payload.Length + TagSize];
        frame[0] = (byte)type;
        BinaryPrimitives.WriteUInt32LittleEndian(frame.AsSpan(1), seq);
        using var gcm = new AesGcm(key, TagSize);
        gcm.Encrypt(GcmNonce(seq), payload, frame.AsSpan(HeaderSize, payload.Length),
            frame.AsSpan(HeaderSize + payload.Length), frame.AsSpan(0, HeaderSize));
        return frame;
    }

    public static (FrameType Type, uint Seq, byte[] Payload)? Open(byte[] key, byte[] frame)
    {
        if (frame.Length is < HeaderSize + TagSize or > 128) return null;
        var seq = BinaryPrimitives.ReadUInt32LittleEndian(frame.AsSpan(1));
        var payload = new byte[frame.Length - HeaderSize - TagSize];
        using var gcm = new AesGcm(key, TagSize);
        try
        {
            gcm.Decrypt(GcmNonce(seq), frame.AsSpan(HeaderSize, payload.Length), frame.AsSpan(HeaderSize + payload.Length),
                payload, frame.AsSpan(0, HeaderSize));
        }
        catch (AuthenticationTagMismatchException) { return null; }
        return ((FrameType)frame[0], seq, payload);
    }

    static byte[] GcmNonce(uint seq)
    {
        var n = new byte[12];
        BinaryPrimitives.WriteUInt32LittleEndian(n.AsSpan(8), seq);
        return n;
    }

    public static byte[] Keys(params ushort[] keys)
    {
        var d = new byte[keys.Length * 2];
        for (var i = 0; i < keys.Length; i++) BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(i * 2), keys[i]);
        return d;
    }

    public static ushort[]? ParseKeys(byte[] d)
    {
        if (d.Length % 2 != 0 || d.Length > MaxHeld * 2) return null;
        var keys = new ushort[d.Length / 2];
        for (var i = 0; i < keys.Length; i++)
        {
            keys[i] = BinaryPrimitives.ReadUInt16LittleEndian(d.AsSpan(i * 2));
            if (!KeyCodes.IsValid(keys[i])) return null;
        }
        return keys;
    }
}

public enum FrameType : byte
{
    /// Every key the watch wants held right now. Repeated as a heartbeat.
    State = 1,
    /// Press and release one key.
    Tap = 2,
}

public enum LinkState : byte { NoSession = 0, Ready = 1, Paused = 2 }

/// Keyboard keys use Windows virtual-key codes; 0x0101-0x0105 are mouse buttons.
public static class KeyCodes
{
    public const ushort MouseBase = 0x0100;

    public static bool IsMouse(ushort k) => k is >= 0x0101 and <= 0x0105;

    public static bool IsValid(ushort k) => IsMouse(k) || k is 0x08 or 0x09 or 0x0D or 0x10 or 0x11 or 0x12 or 0x1B
        or (>= 0x20 and <= 0x28) or 0x2D or 0x2E or (>= 0x30 and <= 0x39) or (>= 0x41 and <= 0x5A)
        or (>= 0x70 and <= 0x7B) or (>= 0xAD and <= 0xB3);
}

/// Accepts each sequence number once. Windows may deliver writes slightly out of order.
public sealed class ReplayWindow
{
    uint highest;
    ulong seen;

    public bool Accept(uint seq)
    {
        if (seq == 0) return false;
        if (seq > highest)
        {
            var shift = seq - highest;
            seen = shift >= 64 ? 1 : (seen << (int)shift) | 1;
            highest = seq;
            return true;
        }
        var back = highest - seq;
        if (back >= 64 || (seen & (1UL << (int)back)) != 0) return false;
        seen |= 1UL << (int)back;
        return true;
    }
}
