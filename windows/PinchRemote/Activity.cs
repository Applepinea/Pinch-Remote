using System.Text.Json;
using System.Text.Json.Nodes;
using PinchRemote.Core;

namespace PinchRemote;

/// What the page shows: totals only ever grow, so a missed update loses nothing.
sealed class Activity(LinkServer server, InputEngine engine, Func<string> radio, Func<int>? interval = null)
{
    int taps, last, x, y, wheel;

    public void Tap(ushort key) { last = key; Interlocked.Increment(ref taps); }
    public void Move(int dx, int dy, bool isWheel)
    {
        if (isWheel) { Interlocked.Add(ref wheel, dy); return; }
        Interlocked.Add(ref x, dx);
        Interlocked.Add(ref y, dy);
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
            interval = interval?.Invoke() ?? 0,
            down = engine.Down.Select(k => (int)k),
            taps, last, name = last == 0 ? "" : KeyCodes.Name((ushort)last),
            x, y, wheel,
            left = new[] { l.X, l.Y }, right = new[] { r.X, r.Y },
        })!.AsObject();
    }

    public string Json() => State().ToJsonString();
}
