using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Text;
using PinchRemote;
using PinchRemote.Core;
using Tmds.DBus.Protocol;

Lang.Current = Lang.Choose(Lang.OfLinux(Environment.GetEnvironmentVariable));

switch (args)
{
    case ["setup"]: return Setup.Run(true);
    case ["unsetup"]: return Setup.Run(false);
    case [] or ["quiet"]: break;
    default:
        Console.WriteLine(Lang.T("PinchRemote          启动；已经在运行时打开窗口\nPinchRemote quiet    启动，不打开窗口\nsudo PinchRemote setup    允许它模拟键盘鼠标，只要做一次\nsudo PinchRemote unsetup  撤销上一项"));
        return args is ["help" or "--help" or "-h"] ? 0 : 2;
}

static void Show(string url)
{
    try { Panel.Browse(url); }
    catch (Exception e) { Log.Add(Lang.T("没能打开浏览器：{0}", e.Message)); Console.WriteLine(Lang.T("在浏览器里打开：{0}", url)); }
}

// One copy per user. A second one asks the first for the page and leaves.
Directory.CreateDirectory(Log.Folder, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
FileStream only;
var door = new UnixDomainSocketEndPoint(Path.Combine(Log.Folder, "open.sock"));
try { only = new(Path.Combine(Log.Folder, "running"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
catch (IOException)
{
    try
    {
        using var ask = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
        ask.Connect(door);
        var answer = new byte[256];
        Show(Encoding.UTF8.GetString(answer, 0, ask.Receive(answer)));
        return 0;
    }
    catch (SocketException e) { Console.Error.WriteLine(Lang.T("Pinch Remote 已经在运行，但没有回应：{0}", e.Message)); return 1; }
}

File.Delete(door.ToString()!);
using var listener = new Socket(AddressFamily.Unix, SocketType.Stream, ProtocolType.Unspecified);
listener.Bind(door);
listener.Listen();

using var end = new ManualResetEventSlim();
using var host = new Host(new Output(), s => new Bluez(s), Show);
host.StateChanged += t => Console.WriteLine(t);

using var tray = Make();
Tray? Make()
{
    try
    {
        var t = new Tray(() => host.Engine.Paused, (Lang.T("打开"), host.Open), (Lang.T("配对手表…"), () => { host.Server.OpenPairing(); host.Open(); }),
            (Lang.T("暂停控制"), host.TogglePause), (Lang.T("退出"), end.Set));
        t.Start().GetAwaiter().GetResult();
        host.StateChanged += s => t.Show(s, host.Engine.Paused ? 0xFFB22222 : host.Server.ConnectedName is null ? 0xFF808080 : 0xFF9F8CE8);
        t.Show(host.State, 0xFF808080);
        return t;
    }
    catch (Exception e) when (e is DBusExceptionBase or InvalidOperationException or SocketException) { Log.Add(Lang.T("没有托盘图标：{0}", e.Message)); return null; }
}

_ = Task.Run(async () =>
{
    while (true)
        try { using var who = await listener.AcceptAsync(); await who.SendAsync(Encoding.UTF8.GetBytes(host.Invite())); }
        catch (ObjectDisposedException) { return; }
        catch (SocketException) { await Task.Delay(200); }
});

// Keys must not stay down across a lock or sleep.
void LetGo(Notification n) { if (!n.IsCompletion) host.Engine.ReleaseAll(); }
using var system = new DBusConnection(DBusAddress.System!);
try
{
    await system.ConnectAsync();
    await system.WatchSignalAsync("org.freedesktop.login1", null!, "org.freedesktop.login1.Session", "Lock", LetGo, ObserverFlags.None);
    await system.WatchSignalAsync("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "PrepareForSleep", LetGo, ObserverFlags.None);
}
catch (DBusExceptionBase e) { Log.Add(Lang.T("不会得知锁屏和睡眠：{0}", e.Message)); }

using var s1 = PosixSignalRegistration.Create(PosixSignal.SIGTERM, Leave);
using var s2 = PosixSignalRegistration.Create(PosixSignal.SIGINT, Leave);
using var s3 = PosixSignalRegistration.Create(PosixSignal.SIGHUP, Leave);
void Leave(PosixSignalContext c) { c.Cancel = true; end.Set(); }

if (args is []) host.Open();
end.Wait();
GC.KeepAlive(only);
return 0;
