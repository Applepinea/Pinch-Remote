using System.Runtime.InteropServices;
using PinchRemote.Core;

namespace PinchRemote;

/// Status, pairing and a live log. Closing it leaves the tray program running.
sealed class MainForm : Form
{
    static readonly Color Back = Color.FromArgb(28, 26, 39), Panel = Color.FromArgb(50, 47, 66),
        Ink = Color.FromArgb(244, 241, 248), Dim = Color.FromArgb(170, 165, 189), Accent = Color.FromArgb(159, 140, 232);

    readonly LinkServer server;
    readonly InputEngine engine;
    readonly DeviceStore store;
    readonly Radio radio;
    readonly Label status = Caption(15, Ink), keys = Caption(11, Accent), hint = Caption(10, Dim);
    readonly Button pair, cancel, pause, forget;
    readonly ListBox devices = new(), log = new();
    readonly System.Windows.Forms.Timer timer = new() { Interval = 100 };
    int logVersion = -1;
    string deviceList = "";

    public MainForm(LinkServer server, InputEngine engine, DeviceStore store, Radio radio, Action togglePause,
        Action openPage, bool wifi, Func<bool, bool> setWifi)
    {
        (this.server, this.engine, this.store, this.radio) = (server, engine, store, radio);
        SuspendLayout();
        AutoScaleDimensions = new(96, 96);
        AutoScaleMode = AutoScaleMode.Dpi;
        base.Text = "Pinch Remote";
        Font = new("Microsoft YaHei UI", 10);
        Icon = System.Drawing.Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
        BackColor = Back;
        ForeColor = Ink;
        ClientSize = new(440, 560);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;

        pair = Button("配对手表", (_, _) => server.OpenPairing());
        cancel = Button("取消配对", (_, _) => server.ClosePairing());
        pause = Button("暂停控制", (_, _) => togglePause());
        forget = Button("移除选中的手表", (_, _) =>
        {
            if (devices.SelectedItem is Item i) server.Forget(i.Device.Id);
        });
        Place(status, 20, 16, 400, 32);
        Place(keys, 20, 50, 400, 24);
        Place(hint, 20, 80, 400, 28);
        Place(pair, 20, 120, 130, 36);
        Place(cancel, 20, 120, 130, 36);
        Place(pause, 160, 120, 130, 36);
        Place(Button("测试网页", (_, _) => openPage()), 300, 120, 120, 36);
        Place(devices, 20, 172, 260, 64);
        Place(forget, 290, 172, 130, 36);
        Place(Button("测试录制", (_, _) => new TestForm(server, radio).Show()), 290, 210, 130, 30);
        var box = new CheckBox { Text = "Wi‑Fi 备用（蓝牙连不上时用，会允许局域网连接）", Checked = wifi, ForeColor = Ink, FlatStyle = FlatStyle.Flat };
        box.Click += (_, _) => box.Checked = setWifi(box.Checked);
        Place(box, 20, 244, 400, 28);
        Place(log, 20, 284, 400, 256);
        foreach (var l in new[] { devices, log })
        {
            l.BackColor = Panel;
            l.ForeColor = Ink;
            l.BorderStyle = BorderStyle.None;
            l.IntegralHeight = false;
        }
        log.SelectionMode = SelectionMode.None;
        ResumeLayout();
        timer.Tick += (_, _) => Refill();
        timer.Start();
        FormClosed += (_, _) => timer.Dispose();
        Refill();
    }

    sealed record Item(PairedDevice Device) { public override string ToString() => Device.Name; }

    void Refill()
    {
        var name = server.ConnectedName;
        Set(status, engine.Paused ? "已暂停" : name is null ? radio.Status : $"已连接 {name}");
        var down = engine.Down;
        Set(keys, down.Length > 0 ? "按住：" + string.Join("、", down.Select(KeyCodes.Name)) : "没有按住的键");
        var open = server.PairingOpen;
        Set(hint, open ? "在手表上打开 Pinch Remote，会自动配对。" : store.All.Count == 0 ? "还没有配对的手表。" : "");
        pair.Visible = !open;
        cancel.Visible = open;
        Set(pause, engine.Paused ? "继续控制" : "暂停控制");

        var all = store.All;
        var list = string.Join('|', all.Select(d => d.Id));
        if (list != deviceList)
        {
            deviceList = list;
            devices.Items.Clear();
            devices.Items.AddRange([.. all.Select(d => new Item(d))]);
        }
        if (logVersion == Log.Version) return;
        logVersion = Log.Version;
        log.BeginUpdate();
        log.Items.Clear();
        log.Items.AddRange([.. Log.Recent()]);
        log.EndUpdate();
    }

    static void Set(Control c, string text) { if (c.Text != text) c.Text = text; }
    static Label Caption(float size, Color color) => new() { Font = new("Microsoft YaHei UI", size), ForeColor = color, TextAlign = ContentAlignment.MiddleLeft };

    static Button Button(string text, EventHandler click)
    {
        var b = new Button { Text = text, FlatStyle = FlatStyle.Flat, BackColor = Panel, ForeColor = Ink };
        b.FlatAppearance.BorderColor = Color.FromArgb(74, 70, 94);
        b.Click += click;
        return b;
    }

    void Place(Control c, int x, int y, int w, int h) { c.SetBounds(x, y, w, h); Controls.Add(c); }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        var dark = 1;
        _ = DwmSetWindowAttribute(Handle, 20, ref dark, 4);
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
}
