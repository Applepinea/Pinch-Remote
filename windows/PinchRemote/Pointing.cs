using System.Text.Json;
using PinchRemote.Core;

namespace PinchRemote;

/// The optional pointer calibration: running it, trying it, keeping it.
sealed class Pointing
{
    static readonly string file = Path.Combine(Log.Folder, "pointing.json");
    static readonly double[] plain = [1, 0, 0, 1];
    readonly InputEngine engine;
    readonly LinkServer server;
    Calibrator? run;
    double x, y;

    public Pointing(InputEngine engine, LinkServer server)
    {
        (this.engine, this.server) = (engine, server);
        try
        {
            if (File.Exists(file) && JsonSerializer.Deserialize<double[]>(File.ReadAllText(file)) is { Length: 4 } m
                && m.All(v => Math.Abs(v) < 4)) engine.Map = m;
        }
        catch (Exception e) when (e is IOException or JsonException) { Log.Add(Lang.T("读不出校准：{0}", e.Message)); }
    }

    public void Start()
    {
        (x, y) = (0, 0);
        var c = run = new(Ticker.Now);
        server.Calibrating = batch =>
        {
            c.Add(batch);
            // Afterwards the hand moves a ball, so that the result can be felt before keeping it.
            if (c.Result is not { } m) return;
            foreach (var (dx, dy) in batch)
            {
                x = Math.Clamp(x + m[0] * dx + m[1] * dy, -900, 900);
                y = Math.Clamp(y + m[2] * dx + m[3] * dy, -450, 450);
            }
        };
    }

    public void Stop() { server.Calibrating = null; run = null; }

    public void Keep()
    {
        if (run?.Result is not { } m) return;
        engine.Map = m;
        try { Directory.CreateDirectory(Log.Folder); File.WriteAllText(file, JsonSerializer.Serialize(m)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Add(Lang.T("校准没有存下来：{0}", e.Message)); }
        Log.Add(Lang.T("已保存指针校准"));
        Stop();
    }

    public void Clear()
    {
        engine.Map = plain;
        try { File.Delete(file); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Add(Lang.T("校准没有删掉：{0}", e.Message)); }
        Log.Add(Lang.T("已重置指针校准"));
    }

    public object State()
    {
        var s = run?.State;
        return new { kept = !engine.Map.SequenceEqual(plain), phase = s?.Phase.ToString().ToLowerInvariant(), ms = s?.Ms ?? 0, x, y };
    }
}
