using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace PinchRemote.Core;

/// Wire format and cryptography. Mirrored by apple/Watch/Wire.swift; both sides are
/// checked against the same vectors. See docs/PROTOCOL.md.
public static class Protocol
{
    public static readonly Guid Service = new("7A1E1001-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Link = new("7A1E1002-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Pair = new("7A1E1003-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Command = new("7A1E1004-5B1C-4E0B-9C43-2D7E5A90C1F0");

    public const int NonceSize = 16, IdSize = 8, KeySize = 32, TagSize = 16, PublicKeySize = 64, HeaderSize = 5;
    /// Ctrl, Shift, Alt, Win and a key.
    public const int MaxHeld = 5;

    public static byte[] Join(params byte[][] parts) => parts.SelectMany(p => p).ToArray();
    static byte[] Label(string s) => Encoding.ASCII.GetBytes(s);

    public static byte[] PairKey(byte[] shared, byte[] watchNonce, byte[] pcNonce) =>
        HKDF.DeriveKey(HashAlgorithmName.SHA256, shared, KeySize, Join(watchNonce, pcNonce), Label("pinch-remote pair v1"));

    public static byte[] SessionKey(byte[] pairKey, byte[] pcNonce, byte[] watchNonce) =>
        HKDF.DeriveKey(HashAlgorithmName.SHA256, pairKey, KeySize, Join(pcNonce, watchNonce), Label("pinch-remote session v1"));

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

    public const int MaxMoves = 24;

    /// Pairs of dx, dy, one for every 10 ms.
    public static (int X, int Y)[]? ParseMoves(byte[] d)
    {
        if (d.Length == 0 || d.Length % 4 != 0 || d.Length > MaxMoves * 4) return null;
        var v = Shorts(d);
        return [.. Enumerable.Range(0, v.Length / 2).Select(i => ((int)v[2 * i], (int)v[2 * i + 1]))];
    }

    public static short[] Shorts(byte[] d, int from = 0)
    {
        var v = new short[(d.Length - from) / 2];
        for (var i = 0; i < v.Length; i++) v[i] = BinaryPrimitives.ReadInt16LittleEndian(d.AsSpan(from + i * 2));
        return v;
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
    /// Press and release one key, listed after the keys held down with it.
    Tap = 2,
    /// The current mapping uses gamepad buttons, so plug the virtual pad in before it is needed.
    Pad = 3,
    /// Relative pointer movement: dx, dy as signed 16-bit.
    Move = 4,
    /// Crown movement, signed 16-bit, 120 per notch, up is positive; then what it does (`CrownUse`).
    Scroll = 5,
    /// Stick position: side (0 left, 1 right), then x and y as signed 16-bit, up is positive.
    Stick = 6,
    /// Forget the pointer calibration.
    Reset = 7,
    /// What a recognised pinch looked like, for the log. Six signed 16-bit numbers.
    Note = 8,
    /// Raw wrist motion, only while the PC is recording: see docs/PROTOCOL.md.
    Motion = 9,
}

public enum CrownUse : byte { Wheel = 0, Sideways = 1, Zoom = 2, Volume = 3, UpDown = 4, LeftRight = 5, Tabs = 6 }

public enum LinkState : byte { NoSession = 0, Ready = 1, Paused = 2 }

/// Keyboard keys use Windows virtual-key codes; 0x0101-0x0105 are mouse buttons, 0x0106 and
/// 0x0107 one wheel notch up and down, 0x0201-0x0210 gamepad buttons. Mirrored by apple/Shared/Keys.swift.
public static class KeyCodes
{
    public const ushort MouseBase = 0x0100;

    public const ushort WheelUp = 0x0106, WheelDown = 0x0107;

    public static bool IsMouse(ushort k) => k is >= 0x0101 and <= WheelDown;
    public static bool IsModifier(ushort k) => k is 0x10 or 0x11 or 0x12 or 0x5B;
    public static bool IsPad(ushort k) => k is >= 0x0201 and <= 0x0210;

    static readonly string[] Mouse = ["左键", "右键", "中键", "侧键 1", "侧键 2", "滚轮上", "滚轮下"];
    static readonly string[] Pad = ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "Back", "Start", "LS", "RS", "十字键上", "十字键下", "十字键左", "十字键右"];
    /// Names can be replaced before anything starts, for a computer that calls keys differently.
    public static readonly Dictionary<ushort, string> Named = new()
    {
        [0x08] = "Backspace", [0x09] = "Tab", [0x0D] = "Enter", [0x10] = "Shift", [0x11] = "Ctrl", [0x12] = "Alt", [0x1B] = "Esc",
        [0x20] = "Space", [0x21] = "PageUp", [0x22] = "PageDown", [0x23] = "End", [0x24] = "Home", [0x25] = "←", [0x26] = "↑",
        [0x27] = "→", [0x28] = "↓", [0x2D] = "Insert", [0x2E] = "Delete", [0xAD] = "静音", [0xAE] = "音量减", [0xAF] = "音量加",
        [0x5B] = "Win", [0xB0] = "下一曲", [0xB1] = "上一曲", [0xB2] = "停止", [0xB3] = "播放",
    };

    public static string Name(ushort k) =>
        IsMouse(k) ? Lang.T("鼠标{0}", Brief(k))
        : IsPad(k) ? Lang.T("手柄 {0}", Brief(k))
        : Brief(k);

    /// Without saying that it is on the mouse or the gamepad.
    public static string Brief(ushort k) =>
        Named.TryGetValue(k, out var n) ? Lang.T(n)
        : IsMouse(k) ? Lang.T(Mouse[k - 0x0101])
        : IsPad(k) ? Lang.T(Pad[k - 0x0201])
        : k is >= 0x70 and <= 0x7B ? $"F{k - 0x6F}"
        : ((char)k).ToString();

    public static string Name(IEnumerable<ushort> keys) => string.Join(" + ", keys.Select(Name));
    public static string Brief(IEnumerable<ushort> keys) => string.Join(" + ", keys.Select(Brief));

    public static bool IsValid(ushort k) => IsMouse(k) || IsPad(k) || k is 0x08 or 0x09 or 0x0D or 0x10 or 0x11 or 0x12 or 0x1B
        or (>= 0x20 and <= 0x28) or 0x2D or 0x2E or (>= 0x30 and <= 0x39) or (>= 0x41 and <= 0x5B)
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
