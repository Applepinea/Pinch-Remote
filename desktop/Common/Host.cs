using PinchRemote.Core;

namespace PinchRemote;

/// Keys and pointer of this computer.
interface IOutput : IInputSink, IDisposable
{
    /// Why keys cannot be pressed yet, or null once they can. What is wrong, "，", what to do.
    string? Trouble();
    void Plug();
}

/// Bluetooth LE peripheral. Moves bytes only.
interface IRadio : IDisposable
{
    string Status { get; }
    void Start();
}

/// Everything except the menu in the tray or menu bar.
sealed class Host : IDisposable
{
    static readonly string wifiFlag = Path.Combine(Log.Folder, "wifi-on");
    readonly IOutput output;
    readonly IRadio radio;
    readonly Web web;
    readonly Recorder recorder;
    readonly Ticker tick;
    readonly Timer watch;
    string? trouble;
    bool started;
    string shown = "";

    public InputEngine Engine { get; }
    public LinkServer Server { get; }
    public DeviceStore Store { get; } = new();
    /// One line for the menu. Raised on another thread.
    public event Action<string>? StateChanged;
    public string State => Engine.Paused ? Lang.T("已暂停") : Server.ConnectedName is { } n ? Lang.T("已连接 {0}", n) : Status;
    string Status => trouble ?? radio.Status;

    public Host(IOutput output, Func<LinkServer, IRadio> makeRadio, Action<string> open, Func<ushort[], ushort[]>? translate = null,
        (ushort[], ushort[])? zoomKeys = null)
    {
        this.output = output;
        Engine = new(output, Ticker.Now) { ZoomKeys = zoomKeys };
        Activity? activity = null;
        Panel? panel = null;
        LinkServer? made = null;
        web = new(() => made!, () => activity!.Json(), () => panel!);
        Server = made = new(Engine, Store, () => Environment.TickCount64) { WifiAddress = web.Address, Translate = translate ?? (k => k) };
        Server.Log += t => Log.Add(t);
        var pointing = new Pointing(Engine, Server);
        recorder = new(Server);
        Server.Tapped += k => Log.Add(Lang.T("按下 {0}", KeyCodes.Name(k)), keep: false);
        Server.PadWanted += output.Plug;
        radio = makeRadio(Server);
        activity = new(Server, Engine, () => Status, blocked: () => trouble is not null);
        Server.Tapped += activity.Tap;
        Server.Moved += activity.Move;
        Server.Turned += activity.Turn;
        Server.ResetWanted += pointing.Clear;
        panel = new(Server, Engine, Store, activity, pointing, recorder, TogglePause,
            () => Panel.Browse($"http://localhost:{Web.PagePort}/"), () => web.Wifi, SetWifi);
        tick = new(Engine);
        Autostart.Follow();
        web.StartPage();
        web.Wifi = File.Exists(wifiFlag);
        if (Store.All.Count == 0) Server.OpenPairing();
        Open = () => open(web.Invite());
        watch = new(_ => Look(), null, 0, 200);
    }

    /// Shows the page with its controls.
    public Action Open { get; }
    public string Invite() => web.Invite();

    public void TogglePause()
    {
        Engine.Paused = !Engine.Paused;
        Log.Add(Engine.Paused ? Lang.T("已暂停，所有按键已松开") : Lang.T("继续控制"));
        Look();
    }

    void SetWifi(bool on)
    {
        web.Wifi = on;
        try
        {
            Directory.CreateDirectory(Log.Folder);
            if (web.Wifi) File.WriteAllText(wifiFlag, ""); else File.Delete(wifiFlag);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Add(Lang.T("Wi‑Fi 设置没有存下来：{0}", e.Message)); }
    }

    readonly Lock looking = new();
    void Look()
    {
        if (!looking.TryEnter()) return;
        try
        {
            web.Tick();
            // No watch gets in before its keys would arrive.
            if (!started)
            {
                var t = output.Trouble();
                if (t is null) { started = true; radio.Start(); }
                else if (t != trouble) Log.Add(t);
                trouble = t;
            }
            var now = State;
            if (now == shown) return;
            shown = now;
            StateChanged?.Invoke(now);
        }
        finally { looking.Exit(); }
    }

    public void Dispose()
    {
        watch.Dispose();
        Engine.Paused = true;
        recorder.Close();
        radio.Dispose();
        web.Dispose();
        tick.Dispose();
        output.Dispose();
    }
}
