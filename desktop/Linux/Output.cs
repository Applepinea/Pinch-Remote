using PinchRemote.Core;

namespace PinchRemote;

/// A virtual keyboard, a mouse and, when wanted, an Xbox 360 pad.
sealed class Output : IOutput
{
    const ushort RelX = 0, RelY = 1, RelHWheel = 6, RelWheel = 8, RelWheelFine = 11, RelHWheelFine = 12;
    const ushort AbsHatX = 16, AbsHatY = 17;

    static readonly Dictionary<ushort, ushort> Keyboard = Map();

    /// Windows key to the key in the same place on a US keyboard.
    static Dictionary<ushort, ushort> Map()
    {
        var m = new Dictionary<ushort, ushort>
        {
            [0x08] = 14, [0x09] = 15, [0x0D] = 28, [0x10] = 42, [0x11] = 29, [0x12] = 56, [0x1B] = 1, [0x20] = 57,
            [0x21] = 104, [0x22] = 109, [0x23] = 107, [0x24] = 102, [0x25] = 105, [0x26] = 103, [0x27] = 106, [0x28] = 108,
            [0x2D] = 110, [0x2E] = 111, [0x5B] = 125,
            [0xAD] = 113, [0xAE] = 114, [0xAF] = 115, [0xB0] = 163, [0xB1] = 165, [0xB2] = 166, [0xB3] = 164,
            [0x30] = 11, [0x7A] = 87, [0x7B] = 88,
        };
        for (ushort i = 0; i < 9; i++) m[(ushort)(0x31 + i)] = (ushort)(2 + i);
        for (ushort i = 0; i < 10; i++) m[(ushort)(0x70 + i)] = (ushort)(59 + i);
        foreach (var (row, first) in new[] { ("QWERTYUIOP", 16), ("ASDFGHJKL", 30), ("ZXCVBNM", 44) })
            for (var i = 0; i < row.Length; i++) m[row[i]] = (ushort)(first + i);
        return m;
    }

    /// A B X Y, LB RB, (triggers), Back Start, LS RS. The triggers and the cross are axes.
    static readonly ushort[] PadButtons = [0x130, 0x131, 0x133, 0x134, 0x136, 0x137, 0, 0, 0x13A, 0x13B, 0x13D, 0x13E];

    readonly Lock gate = new();
    Uinput? keyboard, mouse, pad;
    bool complained, closed;
    int wheel, sideways, hatX, hatY;

    public static bool Knows(ushort key) => Keyboard.ContainsKey(key);

    public string? Trouble()
    {
        lock (gate)
        {
            if (keyboard is not null) return null;
            try
            {
                keyboard = new("Pinch Remote Keyboard", 0x1209, 1, 1, Keyboard.Values, [], []);
                mouse = new("Pinch Remote Mouse", 0x1209, 2, 1, [0x110, 0x111, 0x112, 0x113, 0x114],
                    [RelX, RelY, RelHWheel, RelWheel, RelWheelFine, RelHWheelFine], []);
                return null;
            }
            catch (IOException)
            {
                keyboard?.Dispose();
                keyboard = null;
                return File.Exists(Setup.Rule) ? Lang.T("还不能按键，请注销再登录，或重启电脑") : Lang.T("还不能按键，请在终端运行 sudo ./PinchRemote setup");
            }
        }
    }

    public void Plug()
    {
        lock (gate)
        {
            if (pad is not null || closed) return;
            try
            {
                pad = new("Microsoft X-Box 360 pad", 0x045E, 0x028E, 0x0110, PadButtons.Where(b => b != 0).Append((ushort)0x13C), [],
                    [(0, -32768, 32767), (1, -32768, 32767), (2, 0, 255), (3, -32768, 32767), (4, -32768, 32767), (5, 0, 255), (AbsHatX, -1, 1), (AbsHatY, -1, 1)]);
                Log.Add(Lang.T("虚拟手柄已接入"));
            }
            catch (IOException e)
            {
                if (!complained) Log.Add(Lang.T("虚拟手柄不可用：{0}", e.Message));
                complained = true;
            }
        }
    }

    void Try(Uinput? to, params ReadOnlySpan<(ushort, ushort, int)> events)
    {
        try { to?.Send(events); }
        catch (IOException e) { Log.Add(Lang.T("按键没有送达：{0}", e.Message)); }
    }

    public void Set(ushort key, bool down)
    {
        lock (gate)
        {
            if (key is KeyCodes.WheelUp or KeyCodes.WheelDown) { if (down) Scroll(key == KeyCodes.WheelUp ? 120 : -120); }
            else if (KeyCodes.IsMouse(key)) Try(mouse, (Uinput.EvKey, (ushort)(0x110 + key - 0x0101), down ? 1 : 0));
            else if (KeyCodes.IsPad(key)) SetPad(key - 0x0201, down);
            else if (Keyboard.TryGetValue(key, out var code)) Try(keyboard, (Uinput.EvKey, code, down ? 1 : 0));
        }
    }

    void SetPad(int i, bool down)
    {
        if (pad is null && down) Plug();
        if (i is 6 or 7) Try(pad, (Uinput.EvAbs, (ushort)(i == 6 ? 2 : 5), down ? 255 : 0));
        else if (i < PadButtons.Length) Try(pad, (Uinput.EvKey, PadButtons[i], down ? 1 : 0));
        else if (i is 12 or 13) Try(pad, (Uinput.EvAbs, AbsHatY, hatY += (i == 12) == down ? -1 : 1));
        else Try(pad, (Uinput.EvAbs, AbsHatX, hatX += (i == 14) == down ? -1 : 1));
    }

    public void Move(int dx, int dy) { lock (gate) Try(mouse, (Uinput.EvRel, RelX, dx), (Uinput.EvRel, RelY, dy)); }

    public void Scroll(int delta) { lock (gate) Roll(ref wheel, delta, RelWheel, RelWheelFine); }
    public void ScrollSideways(int delta) { lock (gate) Roll(ref sideways, delta, RelHWheel, RelHWheelFine); }

    /// Newer programs read the fine steps, older ones whole notches.
    void Roll(ref int rest, int delta, ushort whole, ushort fine)
    {
        rest += delta;
        var notches = rest / 120;
        rest -= notches * 120;
        if (notches == 0) Try(mouse, (Uinput.EvRel, fine, delta));
        else Try(mouse, (Uinput.EvRel, fine, delta), (Uinput.EvRel, whole, notches));
    }

    public void Stick(int side, short x, short y)
    {
        lock (gate)
        {
            if (pad is null && (x, y) != (0, 0)) Plug();
            // Down is positive here.
            Try(pad, (Uinput.EvAbs, (ushort)(side == 0 ? 0 : 3), x), (Uinput.EvAbs, (ushort)(side == 0 ? 1 : 4), Math.Min(-y, 32767)));
        }
    }

    public void Dispose()
    {
        lock (gate)
        {
            closed = true;
            keyboard?.Dispose(); mouse?.Dispose(); pad?.Dispose();
            keyboard = mouse = pad = null;
        }
    }
}
