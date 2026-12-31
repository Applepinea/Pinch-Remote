using System.Buffers.Binary;
using System.Text;

namespace PinchProbe;

enum Kind : byte { Event = 1, Heartbeat = 2, Motion = 3, Ping = 4 }

readonly record struct Sample(uint Time, double Ax, double Ay, double Az, double Gx, double Gy, double Gz);

/// Probe wire format, little endian. Mirrored by apple/Watch/Wire.swift.
sealed record Packet(Kind Kind, ushort Seq, uint Time, byte[] Body)
{
    public static readonly Guid Service = new("7A1E0001-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Data = new("7A1E0002-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public static readonly Guid Ping = new("7A1E0003-5B1C-4E0B-9C43-2D7E5A90C1F0");
    public const int HeaderSize = 7, SampleSize = 14, MaxSize = 512;

    public string Text => Encoding.UTF8.GetString(Body);

    /// Null for anything malformed: the radio input is untrusted.
    public static Packet? Parse(ReadOnlySpan<byte> d)
    {
        if (d.Length is < HeaderSize or > MaxSize || d[0] is < 1 or > 4) return null;
        var kind = (Kind)d[0];
        var body = d[HeaderSize..];
        if (kind == Kind.Heartbeat && body.Length != 2) return null;
        if (kind == Kind.Motion && (body.Length == 0 || body.Length % SampleSize != 0)) return null;
        return new(kind, BinaryPrimitives.ReadUInt16LittleEndian(d[1..]),
            BinaryPrimitives.ReadUInt32LittleEndian(d[3..]), body.ToArray());
    }

    public byte[] Encode()
    {
        var d = new byte[HeaderSize + Body.Length];
        d[0] = (byte)Kind;
        BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(1), Seq);
        BinaryPrimitives.WriteUInt32LittleEndian(d.AsSpan(3), Time);
        Body.CopyTo(d, HeaderSize);
        return d;
    }

    public IEnumerable<Sample> Samples()
    {
        for (var i = 0; i + SampleSize <= Body.Length; i += SampleSize)
        {
            double V(int n, double scale) => BinaryPrimitives.ReadInt16LittleEndian(Body.AsSpan(i + 2 + n * 2)) / scale;
            yield return new(Time + BinaryPrimitives.ReadUInt16LittleEndian(Body.AsSpan(i)),
                V(0, 4096), V(1, 4096), V(2, 4096), V(3, 900), V(4, 900), V(5, 900));
        }
    }
}
