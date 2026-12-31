namespace PinchRemote.Core;

public interface IInputSink
{
    void Set(ushort key, bool down);
    void Move(int dx, int dy);
    void Scroll(int delta);
    /// Side 0 is left, 1 right. Up is positive.
    void Stick(int side, short x, short y);
}

/// Owns every key this program has pressed. A held key stays down only while the watch keeps
/// saying so; silence, a pause or an exit releases it.
public sealed class InputEngine(IInputSink sink, Func<long> nowMs)
{
    public const int LeaseMs = 1500, TapMs = 40;

    readonly Lock gate = new();
    readonly HashSet<ushort> held = [];
    readonly Dictionary<ushort, long> taps = [];
    readonly (short X, short Y)[] sticks = new (short, short)[2];
    long lastState, lastStick;
    bool paused;

    /// Raised with everything currently down, before the change reaches Windows when keys are
    /// added, so that the crash guard never knows less than Windows does.
    public event Action<ushort[]>? DownChanged;

    public bool Paused
    {
        get { lock (gate) return paused; }
        set { lock (gate) { paused = value; if (value) ReleaseLocked(); } }
    }

    public ushort[] Down { get { lock (gate) return Snapshot(); } }

    public void SetHeld(IReadOnlyCollection<ushort> want)
    {
        lock (gate)
        {
            if (paused) return;
            lastState = nowMs();
            foreach (var k in held.Except(want).ToArray()) { held.Remove(k); Up(k); }
            foreach (var k in want)
            {
                if (!held.Add(k)) continue;
                if (!taps.Remove(k)) DownKey(k);
            }
        }
    }

    public void Tap(ushort key)
    {
        lock (gate)
        {
            if (paused || held.Contains(key) || taps.ContainsKey(key)) return;
            taps[key] = nowMs() + TapMs;
            DownKey(key);
        }
    }

    public void Move(int dx, int dy) { lock (gate) if (!paused) sink.Move(dx, dy); }
    public void Scroll(int delta) { lock (gate) if (!paused) sink.Scroll(delta); }

    public void SetStick(int side, short x, short y)
    {
        lock (gate)
        {
            if (paused) return;
            lastStick = nowMs();
            Place(side, x, y);
        }
    }

    public (short X, short Y) Stick(int side) { lock (gate) return sticks[side]; }

    void Place(int side, short x, short y)
    {
        if (sticks[side] == (x, y)) return;
        sticks[side] = (x, y);
        sink.Stick(side, x, y);
    }

    void Center() { Place(0, 0, 0); Place(1, 0, 0); }

    public void Tick()
    {
        lock (gate)
        {
            var now = nowMs();
            foreach (var (k, until) in taps.ToArray())
                if (now >= until) { taps.Remove(k); Up(k); }
            if (held.Count > 0 && now - lastState > LeaseMs)
                foreach (var k in held.ToArray()) { held.Remove(k); Up(k); }
            if (now - lastStick > LeaseMs) Center();
        }
    }

    public void ReleaseAll() { lock (gate) ReleaseLocked(); }

    void ReleaseLocked()
    {
        var all = Snapshot();
        held.Clear();
        taps.Clear();
        foreach (var k in all) sink.Set(k, false);
        Center();
        if (all.Length > 0) DownChanged?.Invoke([]);
    }

    ushort[] Snapshot() => [.. held, .. taps.Keys];
    void DownKey(ushort k) { DownChanged?.Invoke(Snapshot()); sink.Set(k, true); }
    void Up(ushort k) { sink.Set(k, false); DownChanged?.Invoke(Snapshot()); }
}
