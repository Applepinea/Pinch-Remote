using System.Runtime.InteropServices;
using AppKit;
using CoreGraphics;
using Foundation;
using PinchRemote.Core;

namespace PinchRemote;

/// Keyboard and mouse through Core Graphics events. macOS has no virtual gamepad.
sealed class Output : IOutput
{
    static readonly Dictionary<ushort, ushort> Keyboard = Map();

    /// Windows key to the key in the same place on a US keyboard.
    static Dictionary<ushort, ushort> Map()
    {
        var m = new Dictionary<ushort, ushort>
        {
            [0x08] = 51, [0x09] = 48, [0x0D] = 36, [0x10] = 56, [0x11] = 59, [0x12] = 58, [0x5B] = 55, [0x1B] = 53, [0x20] = 49,
            [0x21] = 116, [0x22] = 121, [0x23] = 119, [0x24] = 115, [0x25] = 123, [0x26] = 126, [0x27] = 124, [0x28] = 125,
            [0x2D] = 114, [0x2E] = 117, [0xBB] = 24, [0xBD] = 27,
        };
        void Row(string keys, params ushort[] codes) { for (var i = 0; i < keys.Length; i++) m[keys[i]] = codes[i]; }
        Row("0123456789", 29, 18, 19, 20, 21, 23, 22, 26, 28, 25);
        Row("ABCDEFGHIJKLM", 0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46);
        Row("NOPQRSTUVWXYZ", 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6);
        ushort[] f = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111];
        for (var i = 0; i < 12; i++) m[(ushort)(0x70 + i)] = f[i];
        return m;
    }

    /// Mute, down, up, next, previous, play. Nothing stands for "stop" here.
    static readonly Dictionary<ushort, int> Media = new() { [0xAD] = 7, [0xAE] = 1, [0xAF] = 0, [0xB0] = 17, [0xB1] = 18, [0xB3] = 16 };

    static readonly Lock gate = new();
    static CGEventFlags flags;
    static readonly HashSet<int> buttons = [];
    static (int Button, long At, CGPoint Where, int Count) click;
    static double restX, restY;
    bool asked, padLogged;

    [DllImport("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")] static extern byte AXIsProcessTrustedWithOptions(IntPtr options);

    public static bool Trusted(bool ask)
    {
        using var yes = NSDictionary.FromObjectAndKey(NSNumber.FromBoolean(ask), new NSString("AXTrustedCheckOptionPrompt"));
        return AXIsProcessTrustedWithOptions(yes.Handle) != 0;
    }

    public string? Trouble()
    {
        var ok = Trusted(!asked);
        asked = true;
        return ok ? null : Lang.T("还不能按键，请在 系统设置 → 隐私与安全性 → 辅助功能 里允许");
    }

    public void Plug()
    {
        if (padLogged) return;
        padLogged = true;
        Log.Add(Lang.T("macOS 上不能当手柄用，手柄键不会有反应"));
    }

    static void Post(CGEvent e, CGEventFlags extra = 0)
    {
        e.Flags = flags | extra;
        CGEvent.Post(e, CGEventTapLocation.HID);
    }

    /// What macOS itself believes is down.
    public static bool IsDown(ushort key) => CGEventSourceKeyState(1, Keyboard[key]) != 0;
    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern byte CGEventSourceKeyState(int source, ushort key);

    public static CGPoint Pointer { get { using var e = new CGEvent((CGEventSource?)null); return e.Location; } }

    public void Set(ushort key, bool down) => Press(key, down);

    public static void Press(ushort key, bool down)
    {
        lock (gate)
        {
            if (key is KeyCodes.WheelUp or KeyCodes.WheelDown) { if (down) Wheel(key == KeyCodes.WheelUp ? 120 : -120, 0); }
            else if (KeyCodes.IsMouse(key)) Button(key - 0x0101, down);
            else if (Media.TryGetValue(key, out var media))
            {
                using var n = NSEvent.OtherEvent(NSEventType.SystemDefined, CGPoint.Empty, (NSEventModifierMask)(down ? 0xA00 : 0xB00), 0, 0, null,
                    8, media << 16 | (down ? 0xA : 0xB) << 8, -1);
                if (n is not null) CGEventPost(0, n.CGEvent);
            }
            else if (Keyboard.TryGetValue(key, out var code))
            {
                var mask = key switch
                {
                    0x10 => CGEventFlags.Shift, 0x11 => CGEventFlags.Control, 0x12 => CGEventFlags.Alternate, 0x5B => CGEventFlags.Command, _ => (CGEventFlags)0,
                };
                flags = down ? flags | mask : flags & ~mask;
                // Arrows and the keys around them, and F keys, always come with Fn.
                var fn = key is (>= 0x21 and <= 0x28) or 0x2D or 0x2E or (>= 0x70 and <= 0x7B) ? CGEventFlags.SecondaryFn : 0;
                using var e = new CGEvent(null, code, down);
                Post(e, fn);
            }
        }
    }

    static void Button(int button, bool down)
    {
        var at = Pointer;
        if (down)
        {
            // Programs learn of a double click only from this count.
            var now = Environment.TickCount64;
            var again = click.Button == button && now - click.At < NSEvent.DoubleClickInterval * 1000
                && Math.Abs(at.X - click.Where.X) < 5 && Math.Abs(at.Y - click.Where.Y) < 5;
            click = (button, now, at, again ? click.Count + 1 : 1);
            buttons.Add(button);
        }
        else buttons.Remove(button);
        var type = button switch
        {
            0 => down ? CGEventType.LeftMouseDown : CGEventType.LeftMouseUp,
            1 => down ? CGEventType.RightMouseDown : CGEventType.RightMouseUp,
            _ => down ? CGEventType.OtherMouseDown : CGEventType.OtherMouseUp,
        };
        using var e = new CGEvent(null, type, at, (CGMouseButton)button);
        e.SetValueField(CGEventField.MouseEventClickState, Math.Max(1, click.Count));
        Post(e);
    }

    public void Move(int dx, int dy)
    {
        lock (gate)
        {
            var at = Pointer;
            var to = Inside(new CGPoint(at.X + dx, at.Y + dy), at);
            var (type, button) = buttons.Contains(0) ? (CGEventType.LeftMouseDragged, 0) : buttons.Contains(1) ? (CGEventType.RightMouseDragged, 1)
                : buttons.Count > 0 ? (CGEventType.OtherMouseDragged, buttons.First()) : (CGEventType.MouseMoved, 0);
            using var e = new CGEvent(null, type, to, (CGMouseButton)button);
            // Games look at the distance, not the place.
            e.SetValueField(CGEventField.MouseEventDeltaX, dx);
            e.SetValueField(CGEventField.MouseEventDeltaY, dy);
            Post(e);
        }
    }

    /// The pointer must stay on a screen.
    static CGPoint Inside(CGPoint to, CGPoint from)
    {
        var ids = new uint[16];
        if (CGGetActiveDisplayList(16, ids, out var n) != 0 || n == 0) return to;
        var home = CGDisplayBounds(ids[0]);
        for (var i = 0; i < n; i++)
        {
            var b = CGDisplayBounds(ids[i]);
            if (b.Contains(to)) return to;
            if (b.Contains(from)) home = b;
        }
        return new(Math.Clamp(to.X, home.Left, home.Right - 1), Math.Clamp(to.Y, home.Top, home.Bottom - 1));
    }

    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern int CGGetActiveDisplayList(uint max, [Out] uint[] ids, out uint count);
    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern CGRect CGDisplayBounds(uint id);
    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern IntPtr CGEventCreateScrollWheelEvent2(IntPtr source, int unit, uint count, int first, int second, int third);
    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern void CGEventPost(int tap, IntPtr e);
    [DllImport("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")] static extern void CGEventSetFlags(IntPtr e, ulong flags);
    [DllImport("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")] static extern void CFRelease(IntPtr o);

    public void Scroll(int delta) { lock (gate) Wheel(delta, 0); }
    public void ScrollSideways(int delta) { lock (gate) Wheel(0, delta); }

    /// In points, so that slow turns scroll smoothly. To the left is positive here.
    static void Wheel(int up, int right)
    {
        const double PointsPerNotch = 50;
        restY += up * PointsPerNotch / 120;
        restX -= right * PointsPerNotch / 120;
        int y = (int)restY, x = (int)restX;
        if ((x, y) == (0, 0)) return;
        restY -= y;
        restX -= x;
        var e = CGEventCreateScrollWheelEvent2(0, 0, 2, y, x, 0);
        if (e == 0) return;
        CGEventSetFlags(e, (ulong)flags);
        CGEventPost(0, e);
        CFRelease(e);
    }

    public void Stick(int side, short x, short y) { if ((x, y) != (0, 0)) Plug(); }
    public void Dispose() { }
}
