using System.Runtime.InteropServices;
using PinchRemote.Core;

namespace PinchRemote;

/// Keyboard and mouse through SendInput. Both the virtual key and the scan code are filled
/// in: ordinary programs read the first, many games the second.
static class WindowsInput
{
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct Input
    {
        [FieldOffset(0)] public uint Type;
        [FieldOffset(8)] public ushort Vk;
        [FieldOffset(10)] public ushort Scan;
        [FieldOffset(12)] public uint KeyFlags;
        [FieldOffset(8)] public int Dx;
        [FieldOffset(12)] public int Dy;
        [FieldOffset(16)] public int MouseData;
        [FieldOffset(20)] public uint MouseFlags;
    }

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, [In] Input[] inputs, int size);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint code, uint type);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);

    public static bool IsDown(ushort vk) => GetAsyncKeyState(vk) < 0;

    public static void Set(ushort key, bool down)
    {
        if (key is KeyCodes.WheelUp or KeyCodes.WheelDown)
        {
            if (down) Scroll(key == KeyCodes.WheelUp ? 120 : -120);
            return;
        }
        if (KeyCodes.IsMouse(key))
        {
            var (flag, data) = key switch
            {
                0x0101 => (0x0002u, 0),
                0x0102 => (0x0008u, 0),
                0x0103 => (0x0020u, 0),
                0x0104 => (0x0080u, 1),
                _ => (0x0080u, 2),
            };
            Send(new() { Type = 0, MouseFlags = down ? flag : flag << 1, MouseData = data });
            return;
        }
        var extended = key is (>= 0x21 and <= 0x28) or 0x2D or 0x2E or 0x5B or >= 0xAD;
        Send(new()
        {
            Type = 1,
            Vk = key,
            Scan = (ushort)MapVirtualKeyW(key, 0),
            KeyFlags = (extended ? 1u : 0) | (down ? 0u : 2),
        });
    }

    public static void Move(int dx, int dy) => Send(new() { Type = 0, MouseFlags = 0x0001, Dx = dx, Dy = dy });
    public static void Scroll(int delta) => Send(new() { Type = 0, MouseFlags = 0x0800, MouseData = delta });
    public static void ScrollSideways(int delta) => Send(new() { Type = 0, MouseFlags = 0x1000, MouseData = delta });

    static void Send(Input input)
    {
        if (SendInput(1, [input], Marshal.SizeOf<Input>()) != 1) Log.Add(Lang.T("Windows 没有接受这次按键（{0}）", Marshal.GetLastWin32Error()));
    }
}
