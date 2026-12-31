using System.Net;
using PinchRemote.Core;
using Xunit;

namespace PinchRemote.Tests;

public sealed class WebTests : IDisposable
{
    readonly Keys keys = new();
    readonly InputEngine engine;
    readonly LinkServer server;
    readonly Web web;
    readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(5) };
    static string At(string path, string c = "0123456789abcdef") => $"http://127.0.0.1:{Web.WifiPort}/v1/{path}?c={c}";

    public WebTests()
    {
        engine = new(keys, () => Environment.TickCount64);
        Activity? activity = null;
        LinkServer? made = null;
        web = new(() => made!, () => activity!.Json());
        server = made = new(engine, new Store(), () => Environment.TickCount64) { WifiAddress = web.Address };
        activity = new(server, engine, () => "radio");
        server.Tapped += activity.Tap;
    }

    public void Dispose() { web.Dispose(); http.Dispose(); }

    async Task<Watch> Connected()
    {
        var w = new Watch(server);
        server.OpenPairing();
        Assert.True(w.Pair());
        web.Wifi = true;
        var hello = w.HelloFor(await http.GetByteArrayAsync(At("link")));
        (await http.PostAsync(At("link"), new ByteArrayContent(hello))).EnsureSuccessStatusCode();
        Assert.Equal((byte)LinkState.Ready, (await http.GetByteArrayAsync(At("link")))[0]);
        return w;
    }

    [Fact] public async Task A_paired_watch_works_over_wifi()
    {
        var w = await Connected();
        await http.PostAsync(At("command"), new ByteArrayContent(w.Frame(FrameType.Tap, 0x0D)));
        Assert.Contains((ushort)0x0D, keys.Down);
    }

    [Fact] public async Task Switching_wifi_off_releases_everything()
    {
        var w = await Connected();
        await http.PostAsync(At("command"), new ByteArrayContent(w.Frame(FrameType.State, 0x11)));
        Assert.Contains((ushort)0x11, keys.Down);
        web.Wifi = false;
        Assert.Empty(keys.Down);
        Assert.Null(server.ConnectedName);
        Assert.Equal(new byte[6], web.Address());
    }

    [Fact] public async Task Calibrating_keeps_input_from_windows()
    {
        var w = await Connected();
        IReadOnlyList<(int X, int Y)>? got = null;
        server.Calibrating = m => got = m;
        Assert.Equal(1, (await http.GetByteArrayAsync(At("link")))[23]);
        await http.PostAsync(At("command"), new ByteArrayContent(w.Frame(FrameType.Tap, 0x0D)));
        await http.PostAsync(At("command"), new ByteArrayContent(w.Frame(FrameType.Move, 5, 6, 7, 8)));
        Assert.Empty(keys.Log);
        Assert.False(engine.Moving);
        Assert.Equal([(5, 6), (7, 8)], got!);
        server.Calibrating = null;
        await http.PostAsync(At("command"), new ByteArrayContent(w.Frame(FrameType.Tap, 0x0D)));
        Assert.Contains((ushort)0x0D, keys.Down);
    }

    [Fact] public async Task Strangers_get_nothing_over_wifi()
    {
        var w = await Connected();
        await http.PostAsync(At("command", "fedcba9876543210"), new ByteArrayContent(w.Frame(FrameType.Tap, 0x0D)));
        Assert.Empty(keys.Log);
        Assert.Equal(HttpStatusCode.BadRequest, (await http.GetAsync(At("link", "../x"))).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await http.GetAsync($"http://127.0.0.1:{Web.WifiPort}/events")).StatusCode);
        Assert.Equal(HttpStatusCode.NotFound, (await http.PostAsync($"http://127.0.0.1:{Web.WifiPort}/v1/pair", null)).StatusCode);
        var big = await http.PostAsync(At("command"), new ByteArrayContent(new byte[5000]));
        Assert.False(big.IsSuccessStatusCode);
    }

    [Fact] public async Task Page_shows_state_to_this_pc_only()
    {
        web.StartPage();
        var root = $"http://localhost:{Web.PagePort}/";
        Assert.Contains("Pinch Remote", await http.GetStringAsync(root));
        using var stream = new StreamReader(await http.GetStreamAsync(root + "events"));
        Assert.Contains("\"radio\":\"radio\"", await stream.ReadLineAsync());
        var foreign = new HttpRequestMessage(HttpMethod.Get, root + "events") { Headers = { Host = "evil.example" } };
        Assert.Equal(HttpStatusCode.Forbidden, (await http.SendAsync(foreign)).StatusCode);
    }
}
