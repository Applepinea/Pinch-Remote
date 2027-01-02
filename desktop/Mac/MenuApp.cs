using AppKit;
using CoreGraphics;
using Foundation;
using PinchRemote.Core;
using WebKit;

namespace PinchRemote;

/// Lives in the menu bar; the page opens in a window of its own.
sealed class MenuApp(bool quiet) : NSApplicationDelegate
{
    readonly Guard guard = new();
    Host? host;
    PageWindow? window;
    NSStatusItem? item;
    NSMenuItem? state, pause;
    NSObject? awake;

    public override void DidFinishLaunching(NSNotification _)
    {
        // Otherwise macOS slows a program without a window down.
        awake = NSProcessInfo.ProcessInfo.BeginActivity((NSActivityOptions.UserInitiated & ~NSActivityOptions.IdleSystemSleepDisabled) | NSActivityOptions.LatencyCritical, "Pinch Remote");
        Shortcuts.Name();
        host = new(new Output(), s => new Radio(s), url => InvokeOnMainThread(() => Show(url)), Shortcuts.Translate, ([0x5B, 0xBB], [0x5B, 0xBD]));
        host.Engine.DownChanged += guard.Report;
        host.StateChanged += t => BeginInvokeOnMainThread(() => Refresh(t));

        item = NSStatusBar.SystemStatusBar.CreateStatusItem(NSStatusItemLength.Square);
        state = new("") { Enabled = false };
        pause = new(Lang.T("暂停控制"), (_, _) => host.TogglePause());
        item.Menu = new() { AutoEnablesItems = false };
        foreach (var i in new[]
        {
            state, NSMenuItem.SeparatorItem, new NSMenuItem(Lang.T("打开"), (_, _) => host.Open()),
            new NSMenuItem(Lang.T("配对手表…"), (_, _) => { host.Server.OpenPairing(); host.Open(); }), pause, NSMenuItem.SeparatorItem,
            new NSMenuItem(Lang.T("退出"), (_, _) => NSApplication.SharedApplication.Terminate(this)),
        }) item.Menu.AddItem(i);
        Refresh(host.State);

        // Keys must not stay down across a lock, sleep or another user's turn.
        var centre = NSWorkspace.SharedWorkspace.NotificationCenter;
        centre.AddObserver(NSWorkspace.WillSleepNotification, _ => host.Engine.ReleaseAll());
        centre.AddObserver(NSWorkspace.SessionDidResignActiveNotification, _ => host.Engine.ReleaseAll());
        NSDistributedNotificationCenter.DefaultCenter.AddObserver(new NSString("com.apple.screenIsLocked"), _ => host.Engine.ReleaseAll());
        if (!quiet) host.Open();
    }

    /// Opened again while it runs.
    public override bool ApplicationShouldHandleReopen(NSApplication sender, bool visible) { host?.Open(); return true; }
    public override bool ApplicationShouldTerminateAfterLastWindowClosed(NSApplication sender) => false;

    public override void WillTerminate(NSNotification _)
    {
        host?.Dispose();
        guard.Dispose();
        if (awake is not null) NSProcessInfo.ProcessInfo.EndActivity(awake);
    }

    void Refresh(string text)
    {
        state!.Title = text;
        pause!.State = host!.Engine.Paused ? NSCellStateValue.On : NSCellStateValue.Off;
        item!.Button!.Image = Draw(host.Engine.Paused ? NSColor.SystemRed : host.Server.ConnectedName is null ? NSColor.SystemGray : NSColor.FromRgb(159, 140, 232));
        item.Button.ToolTip = Lang.T("Pinch Remote：{0}", text);
    }

    /// A ring with a lamp in it.
    static NSImage Draw(NSColor lamp) => NSImage.ImageWithSize(new(18, 18), false, _ =>
    {
        NSColor.Label.SetStroke();
        var ring = NSBezierPath.FromOvalInRect(new(2, 2, 14, 14));
        ring.LineWidth = 1.5f;
        ring.Stroke();
        lamp.SetFill();
        NSBezierPath.FromOvalInRect(new(5.5, 5.5, 7, 7)).Fill();
        return true;
    });

    void Show(string url)
    {
        window ??= new();
        window.Show(url);
    }
}

sealed class PageWindow : NSObject, INSWindowDelegate
{
    readonly NSWindow window;
    readonly WKWebView view;
    public WKWebView View => view;

    public PageWindow()
    {
        var room = NSScreen.MainScreen?.VisibleFrame ?? new CGRect(0, 0, 1440, 900);
        window = new(new CGRect(0, 0, Math.Min(1440, room.Width * .9), Math.Min(842, room.Height * .9)),
            NSWindowStyle.Titled | NSWindowStyle.Closable | NSWindowStyle.Miniaturizable | NSWindowStyle.Resizable, NSBackingStore.Buffered, false)
        {
            Title = "Pinch Remote", MinSize = new(900, 540), BackgroundColor = NSColor.FromRgb(227, 225, 236),
            // The page is a light drawing; so is the frame around it.
            Appearance = NSAppearance.GetAppearance(NSAppearance.NameAqua), Delegate = this,
        };
        window.ReleaseWhenClosed(false);
        view = new(window.ContentView!.Bounds, new WKWebViewConfiguration()) { AutoresizingMask = NSViewResizingMask.WidthSizable | NSViewResizingMask.HeightSizable };
        window.ContentView.AddSubview(view);
        window.Center();
    }

    public void Show(string url)
    {
        if (!window.IsVisible) view.LoadRequest(new NSUrlRequest(new NSUrl(url)));
        window.MakeKeyAndOrderFront(null);
        NSApplication.SharedApplication.Activate();
    }

    /// Leaving the page also ends a calibration or recording.
    [Export("windowWillClose:")]
    public void WillClose(NSNotification _) => view.LoadRequest(new NSUrlRequest(new NSUrl("about:blank")));
}
