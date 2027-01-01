using System.Globalization;
using PinchRemote.Core;

namespace PinchRemote;

/// Records the wrist's motion to teach the pinch recognition: short sections, each with cues
/// for what to do, one file each, so that it can be stopped and continued any time. Two rounds:
/// the second is kept apart to check what was learnt from the first. Files stay on this PC.
/// Meanwhile nothing from the watch reaches Windows.
public sealed class Recorder
{
    /// `Cues` is 0 for a section of ordinary movement, which lasts `Seconds`.
    sealed record Section(string Id, string Pose, string Do, string Hint, int Cues, int Seconds, bool First);
    enum Phase { Closed, Idle, Count, Run, Done }

    const int Rounds = 2;
    static readonly Section[] plan = Plan();

    static Section[] Plan()
    {
        var all = new List<Section>();
        foreach (var (id, pose, daily) in new[]
        {
            ("desk", "坐着，手放在桌上或腿上", "打字、用鼠标、拿杯子喝水"),
            ("lie", "躺着，用平时控制电脑的姿势", "玩手机、翻身、挠痒、盖被子"),
            ("down", "手自然垂下，站着或坐着", "走动、拿东西、开门、比手势，别离电脑太远"),
        })
        {
            (string Id, string Do, string Hint, int Cues)[] kinds =
            [
                ("single-light", "轻轻捏一下", "刚好碰到就行", 8),
                ("single-normal", "正常捏一下", "平时怎么捏就怎么捏", 8),
                ("single-firm", "用力捏一下", "比平时重一些", 8),
                ("double-fast", "快速捏两下", "两下连着捏", 12),
                ("double-slow", "慢一点捏两下", "两下之间稍微停一停", 12),
            ];
            foreach (var k in kinds) all.Add(new($"{id}-{k.Id}", pose, k.Do, k.Hint, k.Cues, 0, k == kinds[0]));
            all.Add(new($"{id}-daily", pose, "随便活动，但不要捏", daily, 0, 300, true));
        }
        return [.. all];
    }

    readonly Lock gate = new();
    readonly LinkServer server;
    readonly string folder;
    readonly Func<long> clock;
    readonly Random random;
    StreamWriter? file;
    Phase phase;
    int at, cues, samples;
    long heard, started, next;
    string said = "";

    public Recorder(LinkServer server, string? folder = null, Func<long>? clock = null, Random? random = null)
    {
        this.server = server;
        this.folder = folder ?? Path.Combine(Log.Folder, "recordings");
        this.clock = clock ?? (() => Environment.TickCount64);
        this.random = random ?? Random.Shared;
        server.Pinched += t => { lock (gate) file?.WriteLine($"# {t}"); };
    }

    static int Total => plan.Length * Rounds;
    Section Now => plan[at % plan.Length];
    string Name(int i) => Path.Combine(folder, $"{i / plan.Length + 1}-{i % plan.Length + 1:00}-{plan[i % plan.Length].Id}.csv");
    string Part => Path.Combine(folder, "unfinished.csv");

    public void Open()
    {
        lock (gate)
        {
            if (phase != Phase.Closed) return;
            heard = clock() + 3000;     // the watch needs a moment to start
            said = "";
            Find();
        }
        server.Recording = Add;
    }

    public void Close()
    {
        server.Recording = null;
        lock (gate) { Drop(); phase = Phase.Closed; }
    }

    /// The first section not recorded yet.
    void Find()
    {
        for (at = 0; at < Total && File.Exists(Name(at)); at++) { }
        phase = at == Total ? Phase.Done : Phase.Idle;
    }

    void Drop()
    {
        if (file is null) return;
        try { file.Dispose(); } catch (IOException) { }
        file = null;
        try { File.Delete(Part); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// Starts the section, or stops it and forgets what it had.
    public void Toggle()
    {
        lock (gate)
        {
            said = "";
            if (phase is Phase.Count or Phase.Run) { Drop(); phase = Phase.Idle; said = Lang.T("停下了，这一段会重新开始"); }
            else if (phase == Phase.Idle) Count(Now.First ? 8 : 5);
        }
    }

    /// The last finished section went wrong: again.
    public void Again()
    {
        lock (gate)
        {
            if (phase == Phase.Closed || at == 0) return;
            Drop();
            try { File.Delete(Name(at - 1)); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { said = Lang.T("删不掉上一段：{0}", e.Message); return; }
            at--;
            phase = Phase.Idle;
            said = Lang.T("上一段已经去掉，重新录这一段");
        }
    }

    void Count(int seconds)
    {
        if (clock() - heard > 1500) { said = Lang.T("没有收到手表的数据：手表要连上，并停在主界面"); phase = Phase.Idle; return; }
        phase = Phase.Count;
        next = clock() + seconds * 1000;
    }

    void Fail(string why) { Drop(); phase = Phase.Idle; said = why; }

    /// Called often while the window is open.
    public void Tick()
    {
        lock (gate)
        {
            var now = clock();
            if (phase is not (Phase.Count or Phase.Run)) return;
            if (now - heard > 2000) { Fail(Lang.T("手表的数据断了，这一段要重录")); return; }
            if (now < next) return;
            try
            {
                if (phase == Phase.Count) Begin(now);
                else if (cues < Now.Cues) Cue(now);
                else End(now);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Fail(Lang.T("存不下来：{0}", e.Message)); }
        }
    }

    void Begin(long now)
    {
        Directory.CreateDirectory(folder);
        file = new(Part);
        file.WriteLine("time_ms,ax,ay,az,gx,gy,gz,flags");
        file.WriteLine($"# section {at / plan.Length + 1} {Now.Id}");
        (phase, cues, samples, started) = (Phase.Run, 0, 0, now);
        next = now + (Now.Cues > 0 ? 1000 : Now.Seconds * 1000);
    }

    /// Not an even beat, so that nobody pinches ahead of it.
    void Cue(long now)
    {
        cues++;
        file!.WriteLine($"# cue {cues}");
        next = now + random.Next(2000, 2900);
    }

    void End(long now)
    {
        if (samples < (now - started) / 10 * 0.9) { Fail(Lang.T("手表的数据缺了一些，这一段要重录")); return; }
        file!.Dispose();
        file = null;
        File.Move(Part, Name(at), true);
        Log.Add(Lang.T("录好一段动作：{0}", Path.GetFileName(Name(at))));
        var round = at / plan.Length;
        Find();
        if (phase == Phase.Done) return;
        if (at / plan.Length != round) said = Lang.T("第一次录完了。第二次最好换一天再录，用来检查学得准不准");
        else if (!Now.First) Count(5);
    }

    /// First time in ms, then for each sample: ms since the one before, flags, acceleration in
    /// 1/4096 g, rotation in 1/1000 rad/s.
    void Add(byte[] d)
    {
        long t = BitConverter.ToUInt32(d);
        lock (gate)
        {
            heard = clock();
            if (file is null) return;
            for (var i = 4; i < d.Length; i += 14)
            {
                t += d[i];
                var v = Protocol.Shorts(d, i + 2);
                try
                {
                    file.WriteLine(string.Create(CultureInfo.InvariantCulture,
                        $"{t},{v[0] / 4096.0:0.0000},{v[1] / 4096.0:0.0000},{v[2] / 4096.0:0.0000},{v[3] / 1000.0:0.000},{v[4] / 1000.0:0.000},{v[5] / 1000.0:0.000},{d[i + 1]}"));
                }
                catch (IOException e) { Fail(Lang.T("存不下来：{0}", e.Message)); return; }
                samples++;
            }
        }
    }

    public object State()
    {
        lock (gate)
        {
            if (phase == Phase.Closed) return new { phase = "closed" };
            var s = phase == Phase.Done ? null : Now;
            var left = (int)Math.Ceiling(Math.Max(0, next - clock()) / 1000.0);
            return new
            {
                phase = phase.ToString().ToLowerInvariant(),
                title = Lang.T(s?.Do ?? "全部录完了"),
                pose = Lang.T(s?.Pose ?? "可以关掉这一页了"),
                hint = s is null ? "" : Lang.T(s.Hint),
                twice = s?.Id.Contains("double") ?? false,
                daily = s?.Cues == 0,
                cue = phase == Phase.Run ? cues : 0,
                cues = s?.Cues ?? 0,
                left = phase == Phase.Count || phase == Phase.Run && s!.Cues == 0 ? left : 0,
                minutes = (s?.Seconds ?? 0) / 60,
                round = Math.Min(at / plan.Length + 1, Rounds),
                done = phase == Phase.Done ? plan.Length : at % plan.Length,
                of = plan.Length,
                again = at > 0,
                said,
            };
        }
    }
}
