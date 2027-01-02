namespace PinchRemote.Core;

public interface IInputSink
{
    void Set(ushort key, bool down);
    void Move(int dx, int dy);
    void Scroll(int delta);
    void ScrollSideways(int delta);
    /// Side 0 is left, 1 right. Up is positive.
    void Stick(int side, short x, short y);
}

/// Owns every key this program has pressed. A held key stays down only while the watch keeps
/// saying so; silence, a pause or an exit releases it.
public sealed class InputEngine(IInputSink sink, Func<long> nowMs)
{
    public const int LeaseMs = 1500, TapMs = 40;
    /// One movement covers 10 ms. Starting a little late leaves room for a late lump.
    const int MoveMs = 10, LeadMs = 25, Backlog = 12;

    readonly Lock gate = new();
    readonly HashSet<ushort> held = [];
    readonly Dictionary<ushort, long> taps = [];
    readonly (short X, short Y)[] sticks = new (short, short)[2];
    /// Pointer movements still to be played; the radio delivers them in lumps.
    readonly Queue<(double X, double Y)> moves = [];
    readonly Dictionary<ushort, long> pressedAt = [];
    double restX, restY;
    long moveDue;
    double[] map = [1, 0, 0, 1];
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
            var now = lastState = nowMs();
            if (!held.SetEquals(want)) PlayAll();
            foreach (var k in KeysFirst(held.Except(want)))
            {
                held.Remove(k);
                // Down and up can arrive together; programs need to see the key down.
                if (now < pressedAt[k] + TapMs) taps[k] = pressedAt[k] + TapMs; else Up(k);
            }
            foreach (var k in want)
            {
                if (!held.Add(k)) continue;
                pressedAt[k] = now;
                if (!taps.Remove(k)) DownKey(k);
            }
        }
    }

    /// One key, after those held down with it.
    public void Tap(params ushort[] combo)
    {
        lock (gate)
        {
            if (paused || combo.Length == 0 || held.Contains(combo[^1]) || taps.ContainsKey(combo[^1])) return;
            PlayAll();
            var until = nowMs() + TapMs;
            foreach (var k in combo)
            {
                if (held.Contains(k)) continue;
                var up = !taps.ContainsKey(k);
                taps[k] = until;
                if (up) DownKey(k);
            }
        }
    }

    /// Ctrl, Shift, Alt and Win are let go last, or the key would count once more without them.
    static ushort[] KeysFirst(IEnumerable<ushort> keys) => [.. keys.OrderBy(KeyCodes.IsModifier)];

    /// Calibration: screen movement is this 2x2 matrix, row by row, times hand movement.
    public double[] Map { get { lock (gate) return map; } set { lock (gate) map = value; } }

    static (double X, double Y) Turn(double[] m, double x, double y) => (m[0] * x + m[1] * y, m[2] * x + m[3] * y);

    /// Movements 10 ms apart, y down. `Tick` plays them at that pace.
    public void Move(IReadOnlyList<(int X, int Y)> batch)
    {
        lock (gate)
        {
            if (paused) return;
            if (moves.Count == 0) moveDue = Math.Max(moveDue, nowMs() + LeadMs);
            foreach (var (x, y) in batch) moves.Enqueue(Turn(map, x, y));
        }
    }

    public bool Moving { get { lock (gate) return moves.Count > 0; } }

    void PlayAll() { while (moves.Count > 0) PlayOne(); Flush(); }
    void PlayOne() { var (x, y) = moves.Dequeue(); restX += x; restY += y; }

    void Flush()
    {
        int x = (int)restX, y = (int)restY;
        if (x == 0 && y == 0) return;
        restX -= x;
        restY -= y;
        sink.Move(x, y);
    }

    const ushort Ctrl = 0x11, ShiftKey = 0x10, TabKey = 0x09;

    /// Keys that zoom in and out, where Ctrl with the wheel does not.
    public (ushort[] In, ushort[] Out)? ZoomKeys { get; init; }

    /// The crown turned; 120 is a notch, up is positive.
    public void Crown(CrownUse use, int delta)
    {
        lock (gate)
        {
            if (paused) return;
            switch (use)
            {
                case CrownUse.Wheel: sink.Scroll(delta); return;
                case CrownUse.Sideways: sink.ScrollSideways(delta); return;
                case CrownUse.Zoom when ZoomKeys is null: With([Ctrl], () => sink.Scroll(delta)); return;
            }
            var up = delta > 0;
            for (var n = Math.Min(8, Math.Abs(delta) / 120); n > 0; n--)
                if (use == CrownUse.Zoom) Together(up ? ZoomKeys!.Value.In : ZoomKeys!.Value.Out);
                else if (use == CrownUse.Tabs) With(up ? [Ctrl, ShiftKey] : [Ctrl], () => With([TabKey], () => { }));
                else With([CrownKey(use, up)], () => { });
        }
    }

    void Together(ushort[] combo) => With(combo[..^1], () => With([combo[^1]], () => { }));

    public static ushort CrownKey(CrownUse use, bool up) => use switch
    {
        CrownUse.Volume => (ushort)(up ? 0xAF : 0xAE),
        CrownUse.UpDown => (ushort)(up ? 0x26 : 0x28),
        CrownUse.LeftRight => (ushort)(up ? 0x27 : 0x25),
        _ => 0,
    };

    /// Presses keys only around `act`. One that is down already stays as it is.
    void With(ushort[] keys, Action act)
    {
        var mine = keys.Except(Snapshot()).ToArray();
        try { foreach (var k in mine) sink.Set(k, true); act(); }
        finally { foreach (var k in mine.Reverse()) sink.Set(k, false); }
    }

    public void SetStick(int side, short x, short y)
    {
        lock (gate)
        {
            if (paused) return;
            lastStick = nowMs();
            // The stick's y points up, the pointer's down.
            var (tx, ty) = Turn(map, x, -y);
            var far = Math.Max(1, Math.Sqrt(tx * tx + ty * ty) / short.MaxValue);
            Place(side, (short)(tx / far), (short)(-ty / far));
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
            while (moves.Count > 0 && moveDue <= now)
            {
                PlayOne();
                moveDue += moves.Count > Backlog ? MoveMs / 2 : MoveMs;
            }
            Flush();
            foreach (var k in KeysFirst(taps.Where(t => now >= t.Value).Select(t => t.Key))) { taps.Remove(k); Up(k); }
            if (held.Count > 0 && now - lastState > LeaseMs)
                foreach (var k in KeysFirst(held)) { held.Remove(k); Up(k); }
            if (now - lastStick > LeaseMs) Center();
        }
    }

    public void ReleaseAll() { lock (gate) ReleaseLocked(); }

    void ReleaseLocked()
    {
        var all = KeysFirst(Snapshot());
        held.Clear();
        taps.Clear();
        moves.Clear();
        foreach (var k in all) sink.Set(k, false);
        Center();
        if (all.Length > 0) DownChanged?.Invoke([]);
    }

    ushort[] Snapshot() => [.. held, .. taps.Keys];
    void DownKey(ushort k) { DownChanged?.Invoke(Snapshot()); sink.Set(k, true); }
    void Up(ushort k) { sink.Set(k, false); DownChanged?.Invoke(Snapshot()); }
}
