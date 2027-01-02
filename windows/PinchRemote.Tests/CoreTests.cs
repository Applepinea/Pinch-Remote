using System.Security.Cryptography;
using System.Text;
using PinchRemote.Core;
using Xunit;

namespace PinchRemote.Tests;

sealed class Keys : IInputSink
{
    public readonly HashSet<ushort> Down = [];
    public readonly List<string> Log = [];
    public void Set(ushort key, bool down)
    {
        Assert.True(down ? Down.Add(key) : Down.Remove(key), $"{key} {down} repeated");
        Log.Add($"{key:X}{(down ? "+" : "-")}");
    }
    public int X, Y, Wheel;
    public readonly (short, short)[] Sticks = new (short, short)[2];
    public void Move(int dx, int dy) { X += dx; Y += dy; }
    public void Scroll(int delta) { Wheel += delta; Log.Add($"wheel{delta}"); }
    public void ScrollSideways(int delta) => Log.Add($"side{delta}");
    public void Stick(int side, short x, short y) => Sticks[side] = (x, y);
}

sealed class Store : IDeviceStore
{
    readonly List<PairedDevice> all = [];
    public IReadOnlyList<PairedDevice> All => all;
    public void Save(PairedDevice d) { Remove(d.Id); all.Add(d); }
    public void Remove(string id) => all.RemoveAll(x => x.Id == id);
}

/// Speaks the watch's side of the protocol.
sealed class Watch(LinkServer server, string central = "w")
{
    readonly ECDiffieHellman ecdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
    public byte[] Id = RandomNumberGenerator.GetBytes(8), Key = [], Session = [];
    uint seq;

    public byte[] HelloFor(byte[] link)
    {
        var n = RandomNumberGenerator.GetBytes(16);
        Session = Protocol.SessionKey(Key, link[1..17], n);
        seq = 0;
        return [1, .. Id, .. n, .. Protocol.Proof(Key, "hello", link[1..17], n, Id)];
    }

    public bool Pair()
    {
        var q = ecdh.ExportParameters(false).Q;
        var n = RandomNumberGenerator.GetBytes(16);
        server.WritePair(central, [1, .. q.X!, .. q.Y!, .. n, .. Id, .. "Watch"u8]);
        var r = server.ReadPair(central);
        if (r[0] != 1) return false;
        using var other = ECDiffieHellman.Create(new ECParameters { Curve = ECCurve.NamedCurves.nistP256, Q = new() { X = r[1..33], Y = r[33..65] } });
        Key = Protocol.PairKey(ecdh.DeriveRawSecretAgreement(other.PublicKey), n, r[65..81]);
        Assert.Equal(Protocol.Proof(Key, "pc", Id), r[81..]);
        return true;
    }

    public byte[] Hello()
    {
        var pcNonce = server.ReadLink(central)[1..17];
        var n = RandomNumberGenerator.GetBytes(16);
        byte[] hello = [1, .. Id, .. n, .. Protocol.Proof(Key, "hello", pcNonce, n, Id)];
        server.WriteLink(central, hello);
        Session = Protocol.SessionKey(Key, pcNonce, n);
        seq = 0;
        return hello;
    }

    public LinkState State => (LinkState)server.ReadLink(central)[0];
    public byte[] Frame(FrameType t, params ushort[] keys) => Protocol.Seal(Session, t, ++seq, Protocol.Keys(keys));
    public void Raw(FrameType t, params byte[] d) => server.WriteCommand(central, Protocol.Seal(Session, t, ++seq, d));
    public void Send(FrameType t, params ushort[] keys) => server.WriteCommand(central, Frame(t, keys));
}

public class CoreTests
{
    long now = 1000;
    readonly Keys keys = new();
    readonly Store store = new();
    readonly InputEngine engine;
    readonly LinkServer server;

    public CoreTests()
    {
        engine = new(keys, () => now);
        server = new(engine, store, () => now);
    }

    void Wait(int ms) { for (var end = now + ms; now < end;) { now += 20; engine.Tick(); } }

    Watch Paired(string central = "w")
    {
        var w = new Watch(server, central);
        server.OpenPairing();
        Assert.True(w.Pair());
        w.Hello();
        Assert.Equal(LinkState.Ready, w.State);
        return w;
    }

    [Fact] public void Pairing_is_refused_unless_open()
    {
        Assert.False(new Watch(server).Pair());
        server.OpenPairing();
        now += LinkServer.PairingWindowMs;
        Assert.False(new Watch(server).Pair());
        Assert.Empty(store.All);
    }

    [Fact] public void Only_the_first_watch_gets_in()
    {
        server.OpenPairing();
        Assert.True(new Watch(server).Pair());
        Assert.False(server.PairingOpen);
        Assert.False(new Watch(server, "other").Pair());
        Assert.Single(store.All);
    }

    [Fact] public void Bad_public_key_is_survived()
    {
        server.OpenPairing();
        server.WritePair("w", [1, .. new byte[100]]);
        Assert.Equal(0xFF, server.ReadPair("w")[0]);
        Assert.Empty(store.All);
        Assert.True(new Watch(server).Pair());
    }

    [Fact] public void Unpaired_device_controls_nothing()
    {
        var w = new Watch(server) { Key = RandomNumberGenerator.GetBytes(32) };
        w.Hello();
        Assert.Equal(LinkState.NoSession, w.State);
        w.Send(FrameType.Tap, 0x0D);
        Assert.Empty(keys.Log);
    }

    [Fact] public void Forged_replayed_and_foreign_frames_are_ignored()
    {
        var w = Paired();
        var f = w.Frame(FrameType.Tap, 0x0D);
        server.WriteCommand("other", f);
        var bad = (byte[])f.Clone();
        bad[6] ^= 1;
        server.WriteCommand("w", bad);
        Assert.Empty(keys.Log);
        server.WriteCommand("w", f);
        Wait(100);
        server.WriteCommand("w", f);
        Assert.Equal(["D+", "D-"], keys.Log);
    }

    [Fact] public void Old_hello_cannot_be_replayed()
    {
        var w = Paired();
        var hello = w.Hello();
        server.Closed("w");
        server.WriteLink("w", hello);
        Assert.Equal(LinkState.NoSession, w.State);
    }

    [Fact] public void Failed_hello_does_not_disturb_the_active_session()
    {
        var w = Paired();
        w.Send(FrameType.State, 0x11);
        new Watch(server, "x") { Id = w.Id, Key = new byte[32] }.Hello();
        Assert.Equal(LinkState.Ready, w.State);
        Assert.Contains((ushort)0x11, keys.Down);
    }

    [Fact] public void Tap_presses_and_releases()
    {
        var w = Paired();
        w.Send(FrameType.Tap, 0x101);
        Assert.Contains((ushort)0x101, keys.Down);
        Wait(60);
        Assert.Empty(keys.Down);
    }

    [Fact] public void Hold_lasts_while_heartbeats_arrive_and_ends_without_them()
    {
        var w = Paired();
        for (var i = 0; i < 20; i++) { w.Send(FrameType.State, 0x11); Wait(900); }
        Assert.Equal(["11+"], keys.Log);
        Wait(InputEngine.LeaseMs + 40);
        Assert.Equal(["11+", "11-"], keys.Log);
    }

    [Fact] public void Late_state_does_not_undo_a_newer_one()
    {
        var w = Paired();
        var on = w.Frame(FrameType.State, 0x11);
        w.Send(FrameType.State);
        server.WriteCommand("w", on);
        Assert.Empty(keys.Down);
    }

    [Fact] public void Combination_goes_down_in_order_and_lets_the_key_go_first()
    {
        var w = Paired();
        string? name = null;
        server.Tapped += k => name = KeyCodes.Name(k);
        w.Send(FrameType.Tap, 0x11, 0x10, 0x53);
        Assert.Equal(["11+", "10+", "53+"], keys.Log);
        Assert.Equal("Ctrl + Shift + S", name);
        Wait(60);
        Assert.Equal("53-", keys.Log[3]);
        Assert.Empty(keys.Down);

        keys.Log.Clear();
        w.Send(FrameType.State, 0x5B, 0x44);
        Wait(100);
        Assert.Equal([0x5B, 0x44], keys.Down.Order().Reverse());
        w.Send(FrameType.State);
        Assert.Equal(["5B+", "44+", "44-", "5B-"], keys.Log);
    }

    [Fact] public void Combination_leaves_a_held_modifier_down_and_a_pause_releases_all()
    {
        var w = Paired();
        w.Send(FrameType.State, 0x11);
        w.Send(FrameType.Tap, 0x11, 0x43);
        Wait(60);
        Assert.Equal([0x11], keys.Down);
        w.Send(FrameType.Tap, 0x11, 0x12, 0x56);
        engine.Paused = true;
        Assert.Empty(keys.Down);
    }

    [Fact] public void Tap_that_becomes_a_hold_stays_down_and_a_held_key_ignores_taps()
    {
        var w = Paired();
        w.Send(FrameType.Tap, 0x11);
        w.Send(FrameType.State, 0x11);
        Wait(200);
        w.Send(FrameType.Tap, 0x11);
        Wait(200);
        Assert.Equal(["11+"], keys.Log);
    }

    [Theory, InlineData("pause"), InlineData("close"), InlineData("forget"), InlineData("exit"), InlineData("reconnect")]
    public void Everything_is_released(string how)
    {
        var w = Paired();
        w.Send(FrameType.State, 0x11, 0x101);
        w.Send(FrameType.Tap, 0x0D);
        Assert.Equal(3, keys.Down.Count);
        switch (how)
        {
            case "pause": engine.Paused = true; break;
            case "close": server.Closed("w"); break;
            case "forget": server.Forget(store.All[0].Id); break;
            case "exit": engine.ReleaseAll(); break;
            case "reconnect": w.Hello(); break;
        }
        Assert.Empty(keys.Down);
        if (how != "pause") return;
        w.Send(FrameType.State, 0x11);
        w.Send(FrameType.Tap, 0x0D);
        Assert.Empty(keys.Down);
        Assert.Equal(LinkState.Paused, w.State);
    }

    [Fact] public void Guard_always_knows_at_least_what_is_down()
    {
        ushort[] known = [];
        engine.DownChanged += k => known = k;
        var w = Paired();
        foreach (ushort[] s in new ushort[][] { [0x11], [0x11, 0x10], [0x10], [] })
        {
            w.Send(FrameType.State, s);
            Assert.Equal(keys.Down.Order(), known.Order());
        }
    }

    [Fact] public void Unknown_keys_and_malformed_frames_are_rejected()
    {
        var w = Paired();
        w.Send(FrameType.Tap, 0x5D);
        w.Send(FrameType.Tap, 0x0D, 0x0D);
        w.Send((FrameType)9, 0x0D);
        foreach (var n in new[] { 0, 1, 5, 20, 21, 200 }) { server.WriteCommand("w", new byte[n]); server.WriteLink("w", new byte[n]); server.WritePair("w", new byte[n]); }
        Assert.Empty(keys.Log);
    }

    [Fact] public void Pointer_and_wheel_move()
    {
        var w = Paired();
        w.Raw(FrameType.Move, 5, 0, 0xFE, 0xFF);
        w.Raw(FrameType.Scroll, 0x88, 0xFF);
        Wait(60);
        Assert.Equal((5, -2, -120), (keys.X, keys.Y, keys.Wheel));
        engine.Paused = true;
        w.Raw(FrameType.Move, 5, 0, 0, 0);
        w.Raw(FrameType.Scroll, 120, 0);
        Wait(60);
        Assert.Equal((5, -120), (keys.X, keys.Wheel));
    }

    [Fact] public void The_crown_can_do_other_things_and_leaves_no_key_down()
    {
        var w = Paired();
        var turned = new List<(CrownUse, int)>();
        server.Turned += (u, n) => turned.Add((u, n));
        w.Raw(FrameType.Scroll, 240, 0, 3);
        Assert.Equal(["AF+", "AF-", "AF+", "AF-"], keys.Log);
        keys.Log.Clear();
        w.Raw(FrameType.Scroll, 0x88, 0xFF, 2);
        Assert.Equal(["11+", "wheel-120", "11-"], keys.Log);
        keys.Log.Clear();
        w.Raw(FrameType.Scroll, 120, 0, 6);
        Assert.Equal(["11+", "10+", "9+", "9-", "10-", "11-"], keys.Log);
        keys.Log.Clear();
        w.Raw(FrameType.Scroll, 120, 0, 1);
        w.Raw(FrameType.Scroll, 0x88, 0xFF, 5);
        w.Raw(FrameType.Scroll, 120, 0, 99);
        Assert.Equal(["side120", "25+", "25-"], keys.Log);
        Assert.Empty(keys.Down);
        Assert.Equal([(CrownUse.Volume, 2), (CrownUse.Zoom, -1), (CrownUse.Tabs, 1), (CrownUse.Sideways, 1), (CrownUse.LeftRight, -1)], turned);
        engine.Paused = true;
        w.Raw(FrameType.Scroll, 120, 0, 3);
        Assert.Equal(3, keys.Log.Count);
    }

    [Fact] public void Zooming_while_ctrl_is_held_does_not_let_go_of_it()
    {
        engine.SetHeld([0x11]);
        engine.Crown(CrownUse.Zoom, 120);
        Assert.Equal(["11+", "wheel120"], keys.Log);
        Assert.Contains((ushort)0x11, keys.Down);
    }

    [Fact] public void The_watch_can_reset_the_calibration_and_describe_a_pinch()
    {
        var w = Paired();
        var resets = 0; var said = "";
        server.ResetWanted += () => resets++;
        server.Log += t => said = t;
        w.Raw(FrameType.Reset);
        w.Raw(FrameType.Note, 2, 0, 0x2C, 1, 160, 0, 50, 0, 0xCE, 0xFF, 210, 0);
        Assert.Equal(1, resets);
        Assert.Equal("捏合 双击 力度 0.30，第二下 160 毫秒 强度 0.50 相似 -0.50 分 2.1", said);
    }

    [Fact] public void A_guided_recording_saves_whole_sections_and_continues_where_it_stopped()
    {
        var dir = Path.Combine(Path.GetTempPath(), $"pinch-{Guid.NewGuid():N}");
        var w = Paired();
        var r = new PinchRemote.Recorder(server, dir, () => now, new Random(1));
        System.Text.Json.Nodes.JsonNode S() => System.Text.Json.JsonSerializer.SerializeToNode(r.State())!;
        string Phase() => (string)S()["phase"]!;
        uint t = 0;
        // 100 samples a second in packets of five.
        void Run(int ms, bool sending = true)
        {
            for (var end = now + ms; now < end;)
            {
                now += 50;
                var d = new byte[4 + 5 * 14];
                BitConverter.TryWriteBytes(d, t);
                for (var i = 0; i < 5; i++) d[4 + i * 14] = 10;
                t += 50;
                if (sending) w.Raw(FrameType.Motion, d);
                r.Tick();
            }
        }
        void Until(string title) { for (var i = 0; i < 400 && (string)S()["title"]! != title; i++) Run(500); Assert.Equal(title, (string)S()["title"]!); }
        string[] Files() => Directory.Exists(dir) ? [.. Directory.GetFiles(dir).Select(f => Path.GetFileName(f)!).Order()] : [];
        try
        {
            Assert.Equal("closed", Phase());
            r.Open();
            Assert.Equal("idle", Phase());
            r.Toggle();
            Assert.Equal("count", Phase());
            Run(8200);
            Assert.Equal("run", Phase());
            Assert.Equal(["unfinished.csv"], Files());
            // The next section follows by itself.
            Until("正常捏一下");
            Assert.Equal("count", Phase());
            Assert.Equal(["1-01-desk-single-light.csv"], Files());
            var lines = File.ReadAllLines(Path.Combine(dir, "1-01-desk-single-light.csv"));
            Assert.Equal(8, lines.Count(l => l.StartsWith("# cue ")));
            Assert.Empty(keys.Log);
            // Losing the watch drops only the unfinished section.
            Run(6000);
            Assert.Equal("run", Phase());
            Run(2500, sending: false);
            Assert.Equal("idle", Phase());
            Assert.Contains("断了", (string)S()["said"]!);
            Assert.Equal(["1-01-desk-single-light.csv"], Files());
            // Another day.
            r.Close();
            Assert.Null(server.Recording);
            r.Open();
            Assert.Equal("正常捏一下", (string)S()["title"]!);
            r.Again();
            Assert.Equal("轻轻捏一下", (string)S()["title"]!);
            Assert.Empty(Files());
            Run(200);
            r.Toggle();
            Until("随便活动，但不要捏");
            Assert.Equal("idle", Phase());      // waits for the person
            Assert.Equal(5, Files().Length);
            r.Toggle();
            Run(307_000);
            Assert.Equal("run", Phase());
            Run(2000);
            Assert.Equal("idle", Phase());
            Assert.Equal(6, (int)S()["done"]!);
        }
        finally { r.Close(); if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }

    [Fact] public void While_recording_motion_is_kept_and_nothing_reaches_windows()
    {
        var w = Paired();
        var got = new List<byte[]>(); var said = "";
        server.Log += t => said = t;
        server.Recording = got.Add;
        Assert.Equal(2, server.ReadLink("w")[23]);
        w.Raw(FrameType.Motion, new byte[4 + 14 * 2]);
        w.Raw(FrameType.Motion, new byte[4 + 13]);
        w.Raw(FrameType.Motion, new byte[4]);
        w.Send(FrameType.Tap, 0x0101);
        w.Raw(FrameType.Move, 5, 0, 0, 0);
        w.Raw(FrameType.Note, new byte[12]);
        Wait(60);
        Assert.Equal(32, Assert.Single(got).Length);
        Assert.StartsWith("捏合", said);
        Assert.Empty(keys.Log);
        Assert.Equal(0, keys.X);
        server.Recording = null;
        Assert.Equal(0, server.ReadLink("w")[23]);
        w.Raw(FrameType.Motion, new byte[18]);
        Assert.Single(got);
    }

    [Fact] public void A_lump_of_movement_is_played_evenly()
    {
        engine.Move([(4, 0), (4, 0), (4, 0), (4, 0)]);
        Assert.Equal(0, keys.X);
        var seen = new List<int>();
        for (var i = 0; i < 14; i++) { now += 5; engine.Tick(); seen.Add(keys.X); }
        Assert.Equal([0, 0, 0, 0, 4, 4, 8, 8, 12, 12, 16, 16, 16, 16], seen);
        Assert.False(engine.Moving);
    }

    [Fact] public void A_click_lands_where_the_pointer_was_going_and_a_pause_drops_the_rest()
    {
        engine.Move([(4, 0), (4, 0)]);
        engine.Tap(0x0101);
        Assert.Equal(8, keys.X);
        engine.Move([(4, 0), (4, 0)]);
        engine.Paused = true;
        engine.Paused = false;
        Wait(200);
        Assert.Equal(8, keys.X);
    }

    [Fact] public void A_touch_shorter_than_a_tap_still_shows_the_key_down()
    {
        var w = Paired();
        w.Send(FrameType.State, 0x0D);
        w.Send(FrameType.State);
        Assert.Contains((ushort)0x0D, keys.Down);
        Wait(60);
        Assert.Empty(keys.Down);
    }

    [Theory, InlineData(0, 1), InlineData(20, .7), InlineData(-35, 1.4)]
    public void Calibration_undoes_how_the_hand_is_turned(double degrees, double vertical)
    {
        var c = new Calibrator(() => now);
        var random = new Random(3);
        var (sin, cos) = Math.SinCos(degrees * Math.PI / 180);
        while (c.State is var (phase, ms) && phase < Calibrator.Phase.Done)
        {
            var batch = new (int, int)[4];
            for (var i = 0; i < 4; i++)
            {
                // The hand trails the dot by 200 ms.
                var speed = 9 * Math.Cos(2 * Math.PI * (ms - 200 - 10 * (3 - i)) / Calibrator.PeriodMs);
                var (x, y) = phase == Calibrator.Phase.Horizontal ? (speed, 0.0) : phase == Calibrator.Phase.Vertical ? (0.0, -speed * vertical) : (0.0, 0.0);
                batch[i] = ((int)Math.Round(cos * x - sin * y + random.Next(-3, 4)), (int)Math.Round(sin * x + cos * y + random.Next(-3, 4)));
            }
            c.Add(batch);
            now += 40;
        }
        Assert.Equal(Calibrator.Phase.Done, c.State.Phase);
        engine.Map = c.Result!;
        engine.Move([((int)(1000 * cos), (int)(1000 * sin))]);
        Wait(100);
        Assert.InRange(keys.X, 930, 1070);
        Assert.InRange(keys.Y, -60, 60);
        var before = (keys.X, keys.Y);
        engine.Move([((int)(1000 * vertical * sin), (int)(-1000 * vertical * cos))]);
        Wait(100);
        Assert.InRange(keys.X - before.X, -70, 70);
        Assert.InRange(keys.Y - before.Y, -1080, -920);
    }

    [Theory, InlineData(0), InlineData(12)]
    public void Calibration_fails_when_the_dot_is_not_followed(int noise)
    {
        var c = new Calibrator(() => now);
        var random = new Random(5);
        while (c.State.Phase < Calibrator.Phase.Done) { c.Add([(random.Next(-noise, noise + 1), random.Next(-noise, noise + 1))]); now += 10; }
        Assert.Equal(Calibrator.Phase.Failed, c.State.Phase);
        Assert.Null(c.Result);
    }

    [Theory, InlineData("silence"), InlineData("pause"), InlineData("close")]
    public void Stick_returns_to_the_centre(string how)
    {
        var w = Paired();
        w.Raw(FrameType.Stick, 1, 0, 0x40, 0, 0xC0);
        w.Raw(FrameType.Stick, 2, 0, 0x40, 0, 0xC0);
        Assert.Equal(((short)0x4000, (short)-0x4000), keys.Sticks[1]);
        if (how == "silence") Wait(InputEngine.LeaseMs + 40);
        else if (how == "pause") engine.Paused = true;
        else server.Closed("w");
        Assert.Equal(((short)0, (short)0), keys.Sticks[1]);
    }

    [Fact] public void Gamepad_is_announced_and_its_buttons_are_released_too()
    {
        var plugged = 0;
        server.PadWanted += () => plugged++;
        var w = Paired();
        w.Send(FrameType.Pad);
        w.Send(FrameType.State, 0x201);
        Assert.Equal(1, plugged);
        server.Closed("w");
        Assert.Empty(keys.Down);
    }

    [Fact] public void Every_valid_key_has_a_name()
    {
        for (var k = 0; k <= ushort.MaxValue; k++)
            if (KeyCodes.IsValid((ushort)k)) Assert.False(string.IsNullOrWhiteSpace(KeyCodes.Name((ushort)k)));
    }

    [Fact] public void Replay_window_accepts_reordering_once()
    {
        var r = new ReplayWindow();
        Assert.True(r.Accept(1)); Assert.True(r.Accept(3)); Assert.True(r.Accept(2));
        Assert.False(r.Accept(2)); Assert.False(r.Accept(0));
        Assert.True(r.Accept(500)); Assert.False(r.Accept(3)); Assert.False(r.Accept(436)); Assert.True(r.Accept(437));
    }

    [Fact] public void Vectors_shared_with_the_watch()
    {
        byte[] B(byte start, int n) => Enumerable.Range(start, n).Select(i => (byte)i).ToArray();
        var pair = Protocol.PairKey(B(1, 32), B(50, 16), B(70, 16));
        var session = Protocol.SessionKey(pair, B(90, 16), B(110, 16));
        var lines = new[]
        {
            Convert.ToHexString(pair), Convert.ToHexString(session),
            Convert.ToHexString(Protocol.Proof(pair, "hello", B(90, 16), B(110, 16), B(5, 8))),
            Convert.ToHexString(Protocol.Seal(session, FrameType.State, 258, Protocol.Keys(0x11, 0x101))),
        };
        Assert.Equal(File.ReadAllLines(Path.Combine(AppContext.BaseDirectory, "vectors.txt")), lines);
    }

    [Fact] public void Another_computer_gets_its_own_shortcuts()
    {
        var keys = new Keys();
        var engine = new InputEngine(keys, () => now) { ZoomKeys = ([0x5B, 0xBB], [0x5B, 0xBD]) };
        var server = new LinkServer(engine, new Store(), () => now)
        {
            Translate = k => [.. k.Select(x => x == 0x11 ? (ushort)0x5B : x)],
        };
        var w = new Watch(server);
        server.OpenPairing();
        Assert.True(w.Pair());
        w.Hello();
        ushort[] shown = [];
        var times = 0;
        server.Tapped += k => { shown = k; times++; };
        w.Send(FrameType.Tap, 0x11, 0x43);
        Assert.Equal([0x5B, 0x43], shown);
        Assert.Equal(["5B+", "43+"], keys.Log);
        now += 100; engine.Tick();
        keys.Log.Clear();
        // Repeating what is held is not a new press.
        w.Send(FrameType.State, 0x11); w.Send(FrameType.State, 0x11);
        Assert.Equal(["5B+"], keys.Log);
        Assert.Equal(2, times);
        w.Send(FrameType.State);
        now += 100; engine.Tick();
        keys.Log.Clear();
        engine.Crown(CrownUse.Zoom, -240);
        Assert.Equal(["5B+", "BD+", "BD-", "5B-", "5B+", "BD+", "BD-", "5B-"], keys.Log);
    }
}
