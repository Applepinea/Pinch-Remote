using System.Runtime.InteropServices;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace PinchRemote;

/// The page, in a window, with the controls switched on. Closing it leaves the tray program running.
sealed class MainForm : Form
{
    readonly Panel app;
    readonly WebView2 view = new() { Dock = DockStyle.Fill };
    readonly System.Windows.Forms.Timer timer = new() { Interval = 30 };
    string sent = "";
    bool sized;
    readonly TaskCompletionSource<bool> opened = new();

    /// Whether the page came up.
    public Task<bool> Opened => opened.Task;

    public async Task Picture(string png)
    {
        using var to = File.Create(png);
        await view.CoreWebView2.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, to);
    }

    public MainForm(Panel app)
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
        FormClosed += (_, _) => { timer.Dispose(); app.Leave(); };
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
            web.WebMessageReceived += (_, e) => app.Do(e.TryGetWebMessageAsString());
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

    void Push()
    {
        var now = app.State();
        if (now == sent) return;
        view.CoreWebView2.PostWebMessageAsJson(sent = now);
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
