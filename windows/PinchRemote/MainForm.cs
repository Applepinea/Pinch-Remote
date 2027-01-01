using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using PinchRemote.Core;

namespace PinchRemote;

/// What the window can do besides showing the page. The page in a browser gets none of this.
sealed record Controls(LinkServer Server, InputEngine Engine, DeviceStore Store, Activity Activity, Pointing Pointing, Recorder Recorder,
    Action TogglePause, Action OpenPage, Func<bool> Wifi, Action<bool> SetWifi);

/// The page, in a window, with the controls switched on. Closing it leaves the tray program running.
sealed class MainForm : Form
{
    readonly Controls app;
    readonly WebView2 view = new() { Dock = DockStyle.Fill };
    readonly System.Windows.Forms.Timer timer = new() { Interval = 30 };
    string sent = "";
    bool sized, auto = Autostart.On;
    readonly TaskCompletionSource<bool> opened = new();

    /// Whether the page came up.
    public Task<bool> Opened => opened.Task;

    public async Task Picture(string png)
    {
        using var to = File.Create(png);
        await view.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, to);
    }

    public MainForm(Controls app)
    {
        this.app = app;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        Text = "Pinch Remote";
        Icon = Icon.ExtractAssociatedIcon(Environment.ProcessPath!);
        BackColor = view.DefaultBackgroundColor = Color.FromArgb(227, 225, 236);
        Controls.Add(view);
        Load += async (_, _) => await Open();
        timer.Tick += (_, _) => Push();
        FormClosed += (_, _) => { timer.Dispose(); app.Pointing.Stop(); app.Recorder.Close(); };
    }

    async Task Open()
    {
        try
        {
            await view.EnsureCoreWebView2Async(await CoreWebView2Environment.CreateAsync(null, Path.Combine(Log.Folder, "window")));
            var web = view.CoreWebView2;
            web.Settings.AreDefaultContextMenusEnabled = web.Settings.AreDevToolsEnabled = web.Settings.IsStatusBarEnabled = false;
            web.Settings.IsZoomControlEnabled = web.Settings.AreBrowserAcceleratorKeysEnabled = false;
            web.NewWindowRequested += (_, e) => e.Handled = true;
            web.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith("data:text/html", StringComparison.Ordinal);
            web.WebMessageReceived += (_, e) => Do(e.TryGetWebMessageAsString());
            // A new page knows nothing yet.
            web.NavigationCompleted += (_, e) => { sent = ""; timer.Start(); opened.TrySetResult(e.IsSuccess); };
            using var html = new StreamReader(typeof(MainForm).Assembly.GetManifestResourceStream("index.html")!);
            view.NavigateToString(html.ReadToEnd());
        }
        catch (Exception e)
        {
            opened.TrySetResult(false);
            if (IsDisposed) return;
            Log.Add($"窗口没有打开：{e.Message}");
            Controls.Clear();
            Controls.Add(new Label
            {
                Dock = DockStyle.Fill, TextAlign = ContentAlignment.MiddleCenter, Font = new("Microsoft YaHei UI", 12),
                Text = "这台电脑缺少 WebView2，窗口显示不了。\n遥控功能不受影响，暂停和配对请用右下角的托盘菜单。",
            });
        }
    }

    static void Browse(string url) =>
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(url) { UseShellExecute = true })?.Dispose();

    void Push()
    {
        var s = app.Activity.State();
        s["devices"] = JsonSerializer.SerializeToNode(app.Store.All.Select(d => new { id = d.Id, name = d.Name }));
        s["wifi"] = app.Wifi();
        s["auto"] = auto;
        s["version"] = typeof(MainForm).Assembly.GetName().Version?.ToString(3);
        s["log"] = new JsonArray([.. Log.Recent().Take(60).Select(l => (JsonNode)l)]);
        s["calib"] = JsonSerializer.SerializeToNode(app.Pointing.State());
        app.Recorder.Tick();
        s["rec"] = JsonSerializer.SerializeToNode(app.Recorder.State());
        var now = s.ToJsonString();
        if (now == sent) return;
        view.CoreWebView2.PostWebMessageAsJson(sent = now);
    }

    void Do(string command)
    {
        var at = command.IndexOf(':');
        var (verb, value) = at < 0 ? (command, "") : (command[..at], command[(at + 1)..]);
        switch (verb)
        {
            case "pause": app.TogglePause(); break;
            case "pair": app.Server.OpenPairing(); break;
            case "unpair": app.Server.ClosePairing(); break;
            case "forget": app.Server.Forget(value); break;
            case "wifi": app.SetWifi(value == "1"); break;
            case "auto": Autostart.On = value == "1"; auto = Autostart.On; break;
            case "page": app.OpenPage(); break;
            case "home": Browse("https://github.com/Applepinea/Pinch-Remote"); break;
            case "site": Browse("https://csacsa.cn/"); break;
            case "rec-open": app.Pointing.Stop(); app.Recorder.Open(); break;
            case "rec-close": app.Recorder.Close(); break;
            case "rec-toggle": app.Recorder.Toggle(); break;
            case "rec-again": app.Recorder.Again(); break;
            case "calib-start": app.Recorder.Close(); app.Pointing.Start(); break;
            case "calib-stop": app.Pointing.Stop(); break;
            case "calib-keep": app.Pointing.Keep(); break;
            case "calib-clear": app.Pointing.Clear(); break;
        }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (!sized)
        {
            sized = true;
            var room = Screen.FromHandle(Handle).WorkingArea;
            var want = LogicalToDeviceUnits(new Size(1440, 842));
            MinimumSize = LogicalToDeviceUnits(new Size(900, 540));
            Size = new(Math.Min(want.Width, room.Width * 9 / 10), Math.Min(want.Height, room.Height * 9 / 10));
            Location = new(room.X + (room.Width - Width) / 2, room.Y + (room.Height - Height) / 2);
        }
        // The page is a light drawing; so is the frame around it.
        var dark = 0;
        _ = DwmSetWindowAttribute(Handle, 20, ref dark, 4);
    }

    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
}
