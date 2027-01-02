using System.Diagnostics;
using System.Text.Json;
using System.Text.Json.Nodes;
using PinchRemote.Core;

namespace PinchRemote;

/// What the page shows and can do with the controls switched on. The read-only page gets none of this.
sealed record Panel(LinkServer Server, InputEngine Engine, DeviceStore Store, Activity Activity, Pointing Pointing, Recorder Recorder,
    Action TogglePause, Action OpenPage, Func<bool> Wifi, Action<bool> SetWifi)
{
    bool auto = Autostart.On;

    public string State()
    {
        var s = Activity.State();
        s["devices"] = JsonSerializer.SerializeToNode(Store.All.Select(d => new { id = d.Id, name = d.Name }));
        s["wifi"] = Wifi();
        s["auto"] = auto;
        s["version"] = typeof(Panel).Assembly.GetName().Version?.ToString(3);
        s["log"] = new JsonArray([.. Log.Recent().Take(60).Select(l => (JsonNode)l)]);
        s["calib"] = JsonSerializer.SerializeToNode(Pointing.State());
        Recorder.Tick();
        s["rec"] = JsonSerializer.SerializeToNode(Recorder.State());
        return s.ToJsonString();
    }

    /// The page was closed.
    public void Leave() { Pointing.Stop(); Recorder.Close(); }

    public static void Browse(string url) => Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })?.Dispose();

    public void Do(string command)
    {
        var at = command.IndexOf(':');
        var (verb, value) = at < 0 ? (command, "") : (command[..at], command[(at + 1)..]);
        switch (verb)
        {
            case "pause": TogglePause(); break;
            case "pair": Server.OpenPairing(); break;
            case "unpair": Server.ClosePairing(); break;
            case "forget": Server.Forget(value); break;
            case "wifi": SetWifi(value == "1"); break;
            case "auto": Autostart.On = value == "1"; auto = Autostart.On; break;
            case "page": OpenPage(); break;
            case "home": Browse("https://github.com/Applepinea/Pinch-Remote"); break;
            case "site": Browse("https://csacsa.cn/"); break;
            case "rec-open": Pointing.Stop(); Recorder.Open(); break;
            case "rec-close": Recorder.Close(); break;
            case "rec-toggle": Recorder.Toggle(); break;
            case "rec-again": Recorder.Again(); break;
            case "calib-start": Recorder.Close(); Pointing.Start(); break;
            case "calib-stop": Pointing.Stop(); break;
            case "calib-keep": Pointing.Keep(); break;
            case "calib-clear": Pointing.Clear(); break;
        }
    }
}
