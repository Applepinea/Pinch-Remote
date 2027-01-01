using Nefarius.ViGEm.Client;
using Nefarius.ViGEm.Client.Targets;
using Nefarius.ViGEm.Client.Targets.Xbox360;
using PinchRemote.Core;

namespace PinchRemote;

/// Virtual Xbox 360 pad through ViGEmBus. The driver unplugs it by itself if we crash.
sealed class Gamepad : IDisposable
{
    static readonly Xbox360Button?[] Buttons =
    [
        Xbox360Button.A, Xbox360Button.B, Xbox360Button.X, Xbox360Button.Y,
        Xbox360Button.LeftShoulder, Xbox360Button.RightShoulder, null, null,
        Xbox360Button.Back, Xbox360Button.Start, Xbox360Button.LeftThumb, Xbox360Button.RightThumb,
        Xbox360Button.Up, Xbox360Button.Down, Xbox360Button.Left, Xbox360Button.Right,
    ];

    readonly Lock gate = new();
    ViGEmClient? client;
    IXbox360Controller? pad;
    bool complained;

    public bool Plugged { get { lock (gate) return pad is not null; } }

    public bool Plug()
    {
        lock (gate)
        {
            if (pad is not null) return true;
            try
            {
                client ??= new ViGEmClient();
                var p = client.CreateXbox360Controller();
                p.Connect();
                pad = p;
                Log.Add(Lang.T("虚拟手柄已接入"));
                return true;
            }
            catch (Exception e)
            {
                if (!complained) Log.Add(Lang.T("虚拟手柄不可用，需要安装 ViGEmBus（{0}）", e.GetType().Name));
                complained = true;
                return false;
            }
        }
    }

    public void Set(ushort key, bool down)
    {
        lock (gate)
        {
            if (pad is null && (!down || !Plug())) return;
            var i = key - 0x0201;
            if (Buttons[i] is { } b) pad!.SetButtonState(b, down);
            else pad!.SetSliderValue(i == 6 ? Xbox360Slider.LeftTrigger : Xbox360Slider.RightTrigger, down ? (byte)255 : (byte)0);
        }
    }

    public void Stick(int side, short x, short y)
    {
        lock (gate)
        {
            if (pad is null && ((x, y) == (0, 0) || !Plug())) return;
            pad!.SetAxisValue(side == 0 ? Xbox360Axis.LeftThumbX : Xbox360Axis.RightThumbX, x);
            pad!.SetAxisValue(side == 0 ? Xbox360Axis.LeftThumbY : Xbox360Axis.RightThumbY, y);
        }
    }

    public void Dispose()
    {
        lock (gate)
        {
            try { pad?.Disconnect(); } catch (Exception e) { Log.Add(Lang.T("拔出手柄失败：{0}", e.GetType().Name)); }
            pad = null;
            client?.Dispose();
            client = null;
        }
    }
}
