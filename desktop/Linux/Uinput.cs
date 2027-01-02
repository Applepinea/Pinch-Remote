using System.Buffers.Binary;
using System.Runtime.InteropServices;
using System.Text;

namespace PinchRemote;

/// One virtual input device. The kernel removes it, and lets go of its keys, when this program
/// ends for whatever reason.
sealed class Uinput : IDisposable
{
    public const ushort EvSyn = 0, EvKey = 1, EvRel = 2, EvAbs = 3;
    const nuint SetEvBit = 0x40045564, SetKeyBit = 0x40045565, SetRelBit = 0x40045566, SetAbsBit = 0x40045567,
        DevSetup = 0x405C5503, AbsSetup = 0x401C5504, DevCreate = 0x5501;
    const int WriteOnly = 1, NonBlock = 0x800, CloseOnExec = 0x80000;

    readonly int fd;

    [DllImport("libc", SetLastError = true)] static extern int open([MarshalAs(UnmanagedType.LPUTF8Str)] string path, int flags);
    [DllImport("libc", SetLastError = true)] static extern int ioctl(int fd, nuint request, nint value);
    [DllImport("libc", SetLastError = true)] static extern int ioctl(int fd, nuint request, byte[] value);
    [DllImport("libc", SetLastError = true)] static extern nint write(int fd, byte[] data, nint size);
    [DllImport("libc")] static extern int close(int fd);

    public static int Open()
    {
        var fd = open("/dev/uinput", WriteOnly | NonBlock | CloseOnExec);
        return fd < 0 ? throw new IOException(Marshal.GetPInvokeErrorMessage(Marshal.GetLastPInvokeError())) : fd;
    }

    public static void Close(int fd) => close(fd);

    public Uinput(string name, ushort vendor, ushort product, ushort version, IEnumerable<ushort> keys, ushort[] rels, (ushort Code, int Min, int Max)[] abs)
    {
        fd = Open();
        try
        {
            Ask(SetEvBit, EvKey);
            foreach (var k in keys.Distinct()) Ask(SetKeyBit, k);
            if (rels.Length > 0) Ask(SetEvBit, EvRel);
            foreach (var r in rels) Ask(SetRelBit, r);
            if (abs.Length > 0) Ask(SetEvBit, EvAbs);
            foreach (var (code, min, max) in abs)
            {
                Ask(SetAbsBit, code);
                var a = new byte[28];  // code, then value, min, max, fuzz, flat, resolution
                BinaryPrimitives.WriteUInt16LittleEndian(a, code);
                BinaryPrimitives.WriteInt32LittleEndian(a.AsSpan(8), min);
                BinaryPrimitives.WriteInt32LittleEndian(a.AsSpan(12), max);
                Check(ioctl(fd, AbsSetup, a));
            }
            var d = new byte[92];
            BinaryPrimitives.WriteUInt16LittleEndian(d, 3);  // USB
            BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(2), vendor);
            BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(4), product);
            BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(6), version);
            Encoding.UTF8.GetBytes(name).CopyTo(d, 8);
            Check(ioctl(fd, DevSetup, d));
            Check(ioctl(fd, DevCreate, 0));
        }
        catch { close(fd); throw; }
    }

    void Ask(nuint request, ushort value) => Check(ioctl(fd, request, value));
    static void Check(int result) { if (result < 0) throw new IOException(Marshal.GetPInvokeErrorMessage(Marshal.GetLastPInvokeError())); }

    /// These changes, as one moment.
    public void Send(params ReadOnlySpan<(ushort Type, ushort Code, int Value)> events)
    {
        // struct input_event: time (16 bytes, filled in by the kernel), type, code, value.
        var d = new byte[24 * (events.Length + 1)];
        for (var i = 0; i < events.Length; i++)
        {
            BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(24 * i + 16), events[i].Type);
            BinaryPrimitives.WriteUInt16LittleEndian(d.AsSpan(24 * i + 18), events[i].Code);
            BinaryPrimitives.WriteInt32LittleEndian(d.AsSpan(24 * i + 20), events[i].Value);
        }
        if (write(fd, d, d.Length) != d.Length) throw new IOException(Marshal.GetPInvokeErrorMessage(Marshal.GetLastPInvokeError()));
    }

    public void Dispose() => close(fd);
}
