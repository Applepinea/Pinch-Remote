namespace PinchRemote.Core;

/// Learns how one person's hand moves when it means "right" and "up". A dot swings from side
/// to side, then up and down; the hand follows, and the fit turns hand into screen.
public sealed class Calibrator(Func<long> nowMs)
{
    public enum Phase { Ready, Horizontal, Vertical, Done, Failed }

    public const int ReadyMs = 4000, SwingMs = 12_000, PeriodMs = 3000;
    const int BinMs = 50, SettleMs = 1500;
    const double GoodFit = 0.35;

    readonly Lock gate = new();
    readonly List<(long At, int X, int Y)> moves = [];
    long began = nowMs();
    Phase phase;
    double[]? result;

    /// Row by row; screen movement is this times hand movement. Set once `Done`.
    public double[]? Result { get { lock (gate) return result; } }

    public (Phase Phase, long Ms) State
    {
        get
        {
            lock (gate)
            {
                var ms = nowMs() - began;
                while (phase < Phase.Done && ms >= Length(phase))
                {
                    ms -= Length(phase);
                    began += Length(phase);
                    if (++phase == Phase.Done) { result = Fit(); if (result is null) phase = Phase.Failed; }
                }
                return (phase, ms);
            }
        }
    }

    static int Length(Phase p) => p == Phase.Ready ? ReadyMs : SwingMs;

    /// Movements 10 ms apart, the last one now.
    public void Add(IReadOnlyList<(int X, int Y)> batch)
    {
        lock (gate)
            for (var i = 0; i < batch.Count; i++) moves.Add((nowMs() - 10 * (batch.Count - 1 - i), batch[i].X, batch[i].Y));
    }

    double[]? Fit()
    {
        var end = began;  // of the vertical swing
        // Screen y points down, so "up" is the negative direction.
        if (Swing(end - 2 * SwingMs) is not { } x || Swing(end - SwingMs) is not { } u) return null;
        var y = (X: -u.X, Y: -u.Y);
        // More than 60 degrees off means the dot was not followed.
        if (x.X < .5 * Math.Sqrt(x.X * x.X + x.Y * x.Y) || y.Y < .5 * Math.Sqrt(y.X * y.X + y.Y * y.Y)) return null;
        var det = x.X * y.Y - y.X * x.Y;
        if (det <= .3 * Math.Sqrt((x.X * x.X + x.Y * x.Y) * (y.X * y.X + y.Y * y.Y))) return null;
        // Speed stays the business of the speed setting: moving right keeps its speed, and up
        // is brought in line with it, within reason.
        double right = Math.Sqrt(x.X * x.X + x.Y * x.Y), up = Math.Sqrt(y.X * y.X + y.Y * y.Y);
        var k = Math.Clamp(right / up, .6, 1.8) * up;
        return [right * y.Y / det, -right * y.X / det, -k * x.Y / det, k * x.X / det];
    }

    /// The hand's direction for one unit of the dot's, at the delay that fits best.
    (double X, double Y)? Swing(long from)
    {
        var n = (SwingMs - SettleMs) / BinMs;
        var v = new (double X, double Y)[n];
        foreach (var (at, mx, my) in moves)
        {
            var i = (at - from - SettleMs) / BinMs;
            if (at >= from + SettleMs && i < n) v[i] = (v[i].X + mx, v[i].Y + my);
        }
        var total = v.Sum(p => p.X * p.X + p.Y * p.Y);
        if (total < 1) return null;
        (double Fit, double X, double Y) best = default;
        for (var lag = -400; lag <= 800; lag += 20)
        {
            double xy = 0, yy = 0, tt = 0;
            for (var i = 0; i < n; i++)
            {
                var d = Math.Cos(2 * Math.PI * (SettleMs + (i + .5) * BinMs - lag) / PeriodMs);
                xy += v[i].X * d; yy += v[i].Y * d; tt += d * d;
            }
            var fit = (xy * xy + yy * yy) / tt / total;
            if (fit > best.Fit) best = (fit, xy / tt, yy / tt);
        }
        return best.Fit >= GoodFit ? (best.X, best.Y) : null;
    }
}
