using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Globalization;
using PinchRemote.Core;

namespace PinchRemote;

/// Guided recording: shows what to do and saves the watch's motion with the times of each
/// prompt. The file stays on this PC.
sealed class TestForm : Form
{
    static readonly Color Back = Color.FromArgb(28, 26, 39), Ink = Color.FromArgb(244, 241, 248),
        Dim = Color.FromArgb(170, 165, 189), Accent = Color.FromArgb(159, 140, 232), Slate = Color.FromArgb(50, 47, 66);

    /// One prompt. `Dot` gives the target's place, -1...1, for the time since the prompt began.
    sealed record Step(string Tag, string Title, string Hint, double Seconds, Func<double, (double X, double Y)>? Dot = null, bool Press = false);

    readonly LinkServer server;
    readonly Radio radio;
    readonly List<Step> steps = [];
    readonly Stopwatch clock = Stopwatch.StartNew();
    readonly System.Windows.Forms.Timer timer = new() { Interval = 15 };
    readonly Lock gate = new();
    readonly string path = Path.Combine(Log.Folder, "tests", $"test-{DateTime.Now:yyyyMMdd-HHmmss}.txt");
    StreamWriter? file;
    int at = -1, samples;
    double began, lastSample = -9, lastNote;
    bool done;

    public TestForm(LinkServer server, Radio radio)
    {
        (this.server, this.radio) = (server, radio);
        Text = "Pinch Remote 测试录制";
        BackColor = Back;
        DoubleBuffered = true;
        WindowState = FormWindowState.Maximized;
        KeyPreview = true;
        KeyDown += (_, e) => { if (e.KeyCode == Keys.Escape) Close(); };
        Script();
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        file = new(path);
        server.Sampled += OnSample;
        server.Recording = true;
        timer.Tick += (_, _) => Advance();
        timer.Start();
    }

    void Script()
    {
        static double Wave(double t, double period) => Math.Sin(2 * Math.PI * t / period);
        void Rest(double s, string next) => steps.Add(new("rest", "放松", next, s));
        var random = new Random(7);

        steps.Add(new("slow", "手放好，不要动", "正在测原来的蓝牙速度", 8));
        steps.Add(new("fast", "继续保持不动", "正在测提速后的蓝牙速度", 10));

        Rest(6, "接下来：用最舒服的姿势伸手，像拿着遥控器，跟着圆点移动。不用捏");
        steps.Add(new("aim-x", "跟着圆点左右移动", "手怎么顺怎么来", 12, t => (Wave(t, 3), 0)));
        Rest(3, "接下来：上下");
        steps.Add(new("aim-y", "跟着圆点上下移动", "手怎么顺怎么来", 12, t => (0, Wave(t, 3))));
        Rest(3, "接下来：任意方向");
        steps.Add(new("aim-free", "跟着圆点移动", "", 18, t => (.8 * Wave(t, 5.1), .8 * Wave(t, 3.7))));

        Rest(6, "接下来：看到“捏住”就捏住不放，看到“松开”再松开");
        for (var i = 0; i < 12; i++)
        {
            steps.Add(new("hold", "捏住", "", 1 + random.NextDouble() * 1.6, null, true));
            steps.Add(new("release", "松开", "", 1.4 + random.NextDouble() * .8));
        }
        Rest(5, "接下来：捏住的同时跟着圆点移动，像拖动东西");
        for (var i = 0; i < 6; i++)
        {
            steps.Add(new("drag", "捏住，跟着圆点", "", 3, t => (Wave(t, 3), .5 * Wave(t, 1.5)), true));
            steps.Add(new("release", "松开", "", 1.8));
        }
        foreach (var gap in new[] { .6, .4, .3 })
        {
            Rest(4, "接下来：方块每亮一次就捏一下");
            for (var i = 0; i < 10; i++)
            {
                steps.Add(new($"tick-{gap.ToString(CultureInfo.InvariantCulture)}", "捏", "", .12, null, true));
                steps.Add(new("gap", "", "", gap - .12));
            }
        }
        steps.Add(new("end", "", "", 1));
    }

    void OnSample(byte[] d)
    {
        var now = clock.Elapsed.TotalSeconds;
        lock (gate)
        {
            samples++;
            lastSample = now;
            file?.WriteLine(FormattableString.Invariant($"s {now:F5} {BitConverter.ToUInt32(d)} {string.Join(' ', Protocol.Shorts(d, 4))}"));
        }
    }

    void Note(string text)
    {
        lock (gate) file?.WriteLine(FormattableString.Invariant($"e {clock.Elapsed.TotalSeconds:F5} {text}"));
    }

    void Advance()
    {
        var now = clock.Elapsed.TotalSeconds;
        if (!done)
        {
            if (now - lastNote > 1) { lastNote = now; Note($"interval {radio.Interval}"); }
            double heard;
            lock (gate) heard = lastSample;
            if (at < 0) { if (samples > 50) Go(0, now); }
            else if (now - heard > 2) { Note("lost"); at = -1; lock (gate) samples = 0; }
            // Steps follow the planned times, so that a late timer tick does not add up.
            else while (!done && now - began >= steps[at].Seconds) Go(at + 1, began + steps[at].Seconds);
        }
        Invalidate();
    }

    void Go(int next, double time)
    {
        if (next >= steps.Count) { Finish(); return; }
        (at, began) = (next, time);
        var s = steps[at];
        if (s.Tag == "slow") radio.Fast = false;
        if (s.Tag == "fast") radio.Fast = true;
        Note(FormattableString.Invariant($"step {s.Tag} {s.Seconds:F3} planned {time:F5}"));
    }

    void Finish()
    {
        done = true;
        server.Sampled -= OnSample;
        server.Recording = false;
        radio.Fast = true;
        lock (gate) { file?.Dispose(); file = null; }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        timer.Dispose();
        if (!done) Finish();
        base.OnFormClosed(e);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        int w = ClientSize.Width, h = ClientSize.Height;
        using var big = new Font("Microsoft YaHei UI", 44, FontStyle.Bold);
        using var small = new Font("Microsoft YaHei UI", 18);
        void Write(string text, Font font, Color color, double y) =>
            TextRenderer.DrawText(g, text, font, new Rectangle(0, (int)(h * y), w, h / 6), color, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak);

        if (done) { Write("测完了", big, Ink, .36); Write("可以关掉这个窗口", small, Dim, .52); return; }
        if (at < 0) { Write("正在等手表", big, Ink, .36); Write("打开手表上的 Pinch Remote，停在主界面", small, Dim, .52); return; }

        var s = steps[at];
        var t = clock.Elapsed.TotalSeconds - began;
        if (s.Press)
        {
            using var fill = new SolidBrush(Accent);
            g.FillRectangle(fill, 0, 0, w, h);
        }
        var ink = s.Press ? Back : Ink;
        if (s.Dot is { } dot)
        {
            var (x, y) = dot(t);
            using var b = new SolidBrush(ink);
            g.FillEllipse(b, (float)(w / 2 + x * w * .36 - 26), (float)(h * .54 - y * h * .3 - 26), 52, 52);
            Write(s.Title, small, ink, .02);
        }
        else Write(s.Title, big, ink, .36);
        Write(s.Hint, s.Tag == "rest" ? small : small, s.Press ? Back : Dim, s.Dot is null ? .54 : .1);
        var total = steps.Sum(x => x.Seconds);
        var passed = steps.Take(at).Sum(x => x.Seconds) + t;
        using var rail = new SolidBrush(Slate);
        using var bar = new SolidBrush(ink);
        g.FillRectangle(rail, 0, h - 8, w, 8);
        g.FillRectangle(bar, 0, h - 8, (float)(w * passed / total), 8);
    }
}
