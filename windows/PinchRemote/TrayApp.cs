using System.Drawing.Drawing2D;
using Microsoft.Win32;
using PinchRemote.Core;

namespace PinchRemote;

/// Wires everything together and lives in the tray.
sealed class TrayApp : ApplicationContext
{
    readonly Gamepad pad = new();
    readonly Guard guard = new();
    readonly DeviceStore store = new();
    readonly InputEngine engine;
    readonly LinkServer server;
    readonly Radio radio;
    readonly Web web;
    static readonly string wifiFlag = Path.Combine(Log.Folder, "wifi-on");
    readonly Ticker tick;
    readonly Activity activity;
    readonly Pointing pointing;
    readonly Recorder recorder;
    readonly NotifyIcon icon;
    readonly ToolStripMenuItem pause;
    readonly System.Windows.Forms.Timer refresh = new() { Interval = 200 };
    MainForm? form;
    string shown = "";

    sealed class Sink(Gamepad pad) : IInputSink
    {
        public void Set(ushort key, bool down)
        {
            try { if (KeyCodes.IsPad(key)) pad.Set(key, down); else WindowsInput.Set(key, down); }
            catch (Exception e) { Log.Add(Lang.T("{0} 没有送达：{1}", KeyCodes.Name(key), e.Message)); }
        }

        public void Move(int dx, int dy) => WindowsInput.Move(dx, dy);
        public void Scroll(int delta) => WindowsInput.Scroll(delta);
        public void ScrollSideways(int delta) => WindowsInput.ScrollSideways(delta);
        public void Stick(int side, short x, short y)
        {
            try { pad.Stick(side, x, y); } catch (Exception e) { Log.Add(Lang.T("摇杆没有送达：{0}", e.Message)); }
        }
    }

    public TrayApp()
    {
        engine = new(new Sink(pad), Ticker.Now);
        engine.DownChanged += guard.Report;
        LinkServer? made = null;
        web = new(() => made!, () => activity!.Json());
        server = made = new(engine, store, () => Environment.TickCount64) { WifiAddress = web.Address };
        server.Log += t => Log.Add(t);
        pointing = new(engine, server);
        recorder = new(server);
        server.Tapped += k => Log.Add(Lang.T("按下 {0}", KeyCodes.Name(k)), keep: false);
        server.PadWanted += () => pad.Plug();
        radio = new(server);
        activity = new(server, engine, () => radio.Status, () => (int)Math.Round(radio.Interval));
        server.Tapped += activity.Tap;
        server.Moved += activity.Move;
        server.Turned += activity.Turn;
        server.ResetWanted += pointing.Clear;
        tick = new(engine);
        Autostart.Follow();
        web.StartPage();
        web.Wifi = File.Exists(wifiFlag);

        pause = new(Lang.T("暂停控制"), null, (_, _) => TogglePause());
        var menu = new ContextMenuStrip();
        menu.Items.Add(Lang.T("打开"), null, (_, _) => ShowForm());
        menu.Items.Add(Lang.T("配对手表…"), null, (_, _) => { server.OpenPairing(); ShowForm(); });
        menu.Items.Add(Lang.T("在浏览器里看状态"), null, (_, _) => OpenPage());
        menu.Items.Add(pause);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add(Lang.T("退出"), null, (_, _) => ExitThread());
        icon = new() { Icon = Draw(Color.Gray), Text = "Pinch Remote", ContextMenuStrip = menu, Visible = true };
        icon.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) ShowForm(); };
        refresh.Tick += (_, _) => Refresh();
        refresh.Start();

        // Keys must not stay down across a lock, sleep or sign-out.
        SystemEvents.SessionSwitch += Interrupted;
        SystemEvents.PowerModeChanged += Interrupted;
        SystemEvents.SessionEnding += Interrupted;
        radio.Start();
        if (store.All.Count == 0) { server.OpenPairing(); ShowForm(); }
    }

    void Interrupted(object sender, EventArgs e) => engine.ReleaseAll();

    void TogglePause()
    {
        engine.Paused = !engine.Paused;
        Log.Add(engine.Paused ? Lang.T("已暂停，所有按键已松开") : Lang.T("继续控制"));
        Refresh();
    }

    void ShowForm()
    {
        if (form is null || form.IsDisposed) form = new(new Panel(server, engine, store, activity, pointing, recorder, TogglePause, OpenPage, () => web.Wifi, SetWifi));
        form.Show();
        form.Activate();
    }

    static void OpenPage() => System.Diagnostics.Process.Start(
        new System.Diagnostics.ProcessStartInfo($"http://localhost:{Web.PagePort}/") { UseShellExecute = true });

    void SetWifi(bool on)
    {
        web.Wifi = on;
        try
        {
            Directory.CreateDirectory(Log.Folder);
            if (web.Wifi) File.WriteAllText(wifiFlag, ""); else File.Delete(wifiFlag);
        }
        catch (IOException e) { Log.Add(Lang.T("Wi‑Fi 设置没有存下来：{0}", e.Message)); }
    }

    void Refresh()
    {
        web.Tick();
        var state = engine.Paused ? Lang.T("已暂停") : server.ConnectedName is { } n ? Lang.T("已连接 {0}", n) : radio.Status;
        if (state == shown) return;
        shown = state;
        pause.Checked = engine.Paused;
        var old = icon.Icon;
        icon.Icon = Draw(engine.Paused ? Color.Firebrick : server.ConnectedName is null ? Color.Gray : Color.FromArgb(159, 140, 232));
        old?.Dispose();
        var tip = Lang.T("Pinch Remote：{0}", state);
        icon.Text = tip[..Math.Min(60, tip.Length)];
    }

    static Icon Draw(Color light)
    {
        using var b = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(b))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using var body = new SolidBrush(Color.FromArgb(40, 40, 42));
            using var rim = new Pen(Color.FromArgb(150, 150, 150), 2);
            using var led = new SolidBrush(light);
            g.FillEllipse(body, 2, 2, 28, 28);
            g.DrawEllipse(rim, 2, 2, 28, 28);
            g.FillEllipse(led, 10, 10, 12, 12);
        }
        var handle = b.GetHicon();
        using var borrowed = Icon.FromHandle(handle);
        var own = (Icon)borrowed.Clone();
        DestroyIcon(handle);
        return own;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);

    protected override void ExitThreadCore()
    {
        refresh.Stop();
        SystemEvents.SessionSwitch -= Interrupted;
        SystemEvents.PowerModeChanged -= Interrupted;
        SystemEvents.SessionEnding -= Interrupted;
        engine.Paused = true;
        recorder.Close();
        radio.Dispose();
        web.Dispose();
        tick.Dispose();
        pad.Dispose();
        guard.Dispose();
        icon.Visible = false;
        icon.Dispose();
        base.ExitThreadCore();
    }
}
