using System.Globalization;

namespace PinchProbe;

/// Capture lines are "<pc ms> <hex packet>".
static class Report
{
    sealed class Bucket
    {
        public int Beats, Samples;
        public List<double> Delays = [], BeatGaps = [], SampleGaps = [];
    }

    public static void Print(string path, TextWriter o)
    {
        var rows = new List<(double Pc, Packet P)>();
        foreach (var line in File.ReadLines(path))
        {
            var at = line.IndexOf(' ');
            if (at < 0 || !double.TryParse(line.AsSpan(0, at), CultureInfo.InvariantCulture, out var pc)) continue;
            byte[] raw;
            try { raw = Convert.FromHexString(line.AsSpan(at + 1)); } catch (FormatException) { continue; }
            if (Packet.Parse(raw) is { } p) rows.Add((pc, p));
        }
        if (rows.Count == 0) { o.WriteLine("没有数据"); return; }

        // The clocks are unrelated; the fastest delivery defines zero delay.
        // Reported delays are therefore extra delay, not absolute latency.
        var beatsOnly = rows.Where(r => r.P.Kind == Kind.Heartbeat).ToList();
        var offset = beatsOnly.Count > 0 ? beatsOnly.Min(r => r.Pc - r.P.Time) : 0;

        string step = "-";
        var buckets = new SortedDictionary<string, Bucket>(StringComparer.Ordinal);
        var rtts = new SortedDictionary<string, List<double>>(StringComparer.Ordinal);
        bool dim = false;
        uint? lastBeat = null, lastSample = null;
        Bucket B() { var k = $"{step} {(dim ? "变暗" : "亮屏")}"; return buckets.TryGetValue(k, out var b) ? b : buckets[k] = new(); }

        // Packets are queued in order on the watch; sort by sequence epoch-free time.
        foreach (var (pc, p) in rows.OrderBy(r => r.P.Time))
        {
            switch (p.Kind)
            {
                case Kind.Event:
                    var t = p.Text;
                    if (t.StartsWith("begin ")) { step = t[6..]; lastBeat = lastSample = null; }
                    if (t.StartsWith("dim ")) dim = t == "dim 1";
                    if (t.StartsWith("rtt ") && double.TryParse(t.AsSpan(4), CultureInfo.InvariantCulture, out var ms))
                    {
                        var k = $"{step} {(dim ? "变暗" : "亮屏")}";
                        if (!rtts.TryGetValue(k, out var l)) rtts[k] = l = [];
                        l.Add(ms);
                    }
                    else if (!t.StartsWith("cue ")) o.WriteLine($"  {p.Time / 1000.0,10:F1}s  {t}");
                    if (t.StartsWith("end ")) { step = "-"; lastBeat = lastSample = null; }
                    break;
                case Kind.Heartbeat:
                    dim = (p.Body[0] & 1) != 0;
                    var b = B();
                    b.Beats++;
                    b.Delays.Add(pc - p.Time - offset);
                    if (lastBeat is { } lb) b.BeatGaps.Add(p.Time - lb);
                    lastBeat = p.Time;
                    break;
                case Kind.Motion:
                    var m = B();
                    foreach (var s in p.Samples())
                    {
                        m.Samples++;
                        if (lastSample is { } ls) m.SampleGaps.Add((double)s.Time - ls);
                        lastSample = s.Time;
                    }
                    break;
            }
        }

        o.WriteLine();
        foreach (var (k, b) in buckets)
        {
            o.WriteLine($"[{k}] 心跳 {b.Beats}，传感器 {b.Samples}");
            o.WriteLine($"  手表端心跳间隔 {Stats(b.BeatGaps)}");
            o.WriteLine($"  传感器间隔     {Stats(b.SampleGaps)}");
            o.WriteLine($"  额外到达延迟   {Stats(b.Delays)}");
        }
        foreach (var (k, l) in rtts) o.WriteLine($"[{k}] 往返延迟 {Stats(l)}  次数 {l.Count}");
    }

    static string Stats(List<double> v)
    {
        if (v.Count == 0) return "无";
        v.Sort();
        double Q(double q) => v[(int)((v.Count - 1) * q)];
        return string.Create(CultureInfo.InvariantCulture, $"中位 {Q(.5):F1}  95% {Q(.95):F1}  99% {Q(.99):F1}  最大 {v[^1]:F0} ms");
    }
}
