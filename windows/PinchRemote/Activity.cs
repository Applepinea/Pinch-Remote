using System.Text.Json;
using System.Text.Json.Nodes;
using PinchRemote.Core;

namespace PinchRemote;

/// What the page shows: totals only ever grow, so a missed update loses nothing.
sealed class Activity(LinkServer server, InputEngine engine, Func<string> radio, Func<int>? interval = null, Func<bool>? blocked = null)
{
    int taps, last, x, y, wheel, turns;
    string turn = "", name = "", brief = "";
    ushort[] combo = [];

    public void Tap(ushort[] keys) { last = keys[^1]; combo = keys; name = KeyCodes.Name(keys); brief = KeyCodes.Brief(keys); Interlocked.Increment(ref taps); }
    public void Move(int dx, int dy, bool isWheel)
    {
        if (isWheel) { Interlocked.Add(ref wheel, dy); return; }
        Interlocked.Add(ref x, dx);
        Interlocked.Add(ref y, dy);
    }

    /// The crown did something other than scroll.
    public void Turn(CrownUse use, int notches)
    {
        var up = notches > 0;
        if (InputEngine.CrownKey(use, up) is var key and not 0) { last = key; name = KeyCodes.Name(key); brief = KeyCodes.Brief(key); }
        turn = use switch
        {
            CrownUse.Sideways => up ? Lang.T("向右滚动") : Lang.T("向左滚动"),
            CrownUse.Zoom => up ? Lang.T("放大") : Lang.T("缩小"),
            CrownUse.Tabs => up ? Lang.T("上一个标签页") : Lang.T("下一个标签页"),
            _ => name,
        };
        Interlocked.Add(ref turns, Math.Abs(notches));
    }

    public JsonObject State()
    {
        var (l, r) = (engine.Stick(0), engine.Stick(1));
        return JsonSerializer.SerializeToNode(new
        {
            watch = server.ConnectedName,
            paused = engine.Paused,
            pairing = server.PairingOpen,
            radio = radio(),
            blocked = blocked?.Invoke() ?? false,
            interval = interval?.Invoke() ?? 0,
            down = engine.Down.Select(k => (int)k),
            taps, last, name, brief, combo = combo.Select(k => (int)k),
            x, y, wheel, turn, turns,
            left = new[] { l.X, l.Y }, right = new[] { r.X, r.Y },
        })!.AsObject();
    }

    public string Json() => State().ToJsonString();
}
