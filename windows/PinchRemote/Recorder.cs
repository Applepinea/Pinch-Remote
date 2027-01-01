using System.Globalization;
using PinchRemote.Core;

namespace PinchRemote;

/// Records the wrist's motion in three guided groups, to tune the pinch recognition. Stays on
/// this PC. Meanwhile nothing from the watch reaches Windows.
sealed class Recorder
{
    static readonly string[] groups =
    [
        "第 1 组：正常速度捏一下，20 次，每次隔 2 秒",
        "第 2 组：连着快捏一下，20 次",
        "第 3 组：捏两下，20 次，每次隔 2 秒",
    ];

    readonly Lock gate = new();
    readonly LinkServer server;
    StreamWriter? file;
    string path = "", said = "";
    int group, samples;
    long heard;

    public Recorder(LinkServer server)
    {
        this.server = server;
        server.Log += t => { if (t.StartsWith("捏合", StringComparison.Ordinal)) Write($"# {t}"); };
    }

    void Write(string line) { lock (gate) file?.WriteLine(line); }

    /// Starts, goes on to the next group, or finishes after the last one.
    public void Next()
    {
        if (file is null)
        {
            try
            {
                Directory.CreateDirectory(Log.Folder);
                path = Path.Combine(Log.Folder, $"motion-{DateTime.Now:yyyyMMdd-HHmmss}.csv");
                lock (gate) file = new(path) { AutoFlush = false };
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { said = $"录不了：{e.Message}"; return; }
            (group, samples, said) = (0, 0, "");
            heard = Environment.TickCount64;
            Write("time_ms,ax,ay,az,gx,gy,gz,flags");
            server.Recording = Add;
        }
        else if (++group == groups.Length) { Stop(); return; }
        Write($"# group {group + 1}");
    }

    public void Stop()
    {
        server.Recording = null;
        lock (gate)
        {
            if (file is null) return;
            file.Dispose();
            file = null;
        }
        said = $"录好了，共 {samples / 100} 秒";
        Log.Add($"动作录好了：{Path.GetFileName(path)}，{samples} 个数据");
    }

    /// First time in ms, then for each sample: ms since the one before, flags, acceleration in
    /// 1/4096 g, rotation in 1/1000 rad/s.
    void Add(byte[] d)
    {
        long t = BitConverter.ToUInt32(d);
        lock (gate)
        {
            for (var at = 4; at < d.Length; at += 14)
            {
                t += d[at];
                var v = Protocol.Shorts(d, at + 2);
                file?.WriteLine(string.Create(CultureInfo.InvariantCulture,
                    $"{t},{v[0] / 4096.0:0.0000},{v[1] / 4096.0:0.0000},{v[2] / 4096.0:0.0000},{v[3] / 1000.0:0.000},{v[4] / 1000.0:0.000},{v[5] / 1000.0:0.000},{d[at + 1]}"));
                samples++;
            }
            heard = Environment.TickCount64;
        }
    }

    public object State()
    {
        var on = file is not null;
        return new
        {
            on,
            say = !on ? said : Environment.TickCount64 - heard > 4000 ? "没有收到数据：手表要连上，并停在主界面" : samples == 0 ? "正在等手表…" : groups[group],
            next = !on ? "开始录" : group == groups.Length - 1 ? "完成" : "下一组",
            seconds = on ? samples / 100 : 0,
        };
    }
}
