using System.Collections.Concurrent;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Logging;
using PinchRemote.Core;

namespace PinchRemote;

/// Two small HTTP servers. The status page is read-only and answers only this PC. The Wi-Fi
/// fallback carries the same sealed bytes as Bluetooth and runs only when switched on.
sealed class Web(Func<LinkServer> server, Func<string> state) : IDisposable
{
    public const int PagePort = 47810, WifiPort = 47811;
    const int SilentMs = 5000;

    readonly ConcurrentDictionary<string, long> clients = [];
    readonly CancellationTokenSource stop = new();
    WebApplication? page, wifi;
    byte[] address = new byte[6];
    long addressAt = -100_000;

    static WebApplication Make(IPAddress at, int port)
    {
        var b = WebApplication.CreateSlimBuilder();
        b.Logging.ClearProviders();
        b.WebHost.ConfigureKestrel(k =>
        {
            k.Listen(at, port);
            k.Limits.MaxRequestBodySize = 256;
            k.Limits.MaxConcurrentConnections = 32;
            k.AddServerHeader = false;
        });
        return b.Build();
    }

    /// The page, in the current language.
    public static string Html()
    {
        using var page = new StreamReader(typeof(Web).Assembly.GetManifestResourceStream("index.html")!);
        return page.ReadToEnd().Replace("lang=\"zh-Hans\"", $"lang=\"{Lang.Current}\"").Replace("const TR={}", "const TR=" + Lang.Json());
    }

    public void StartPage()
    {
        try
        {
            var html = Html();
            var app = Make(IPAddress.Loopback, PagePort);
            // Another website must not be able to read this one through a renamed host.
            app.Use((c, next) => c.Request.Host.Host is "localhost" or "127.0.0.1" ? next(c) : Refuse(c));
            app.MapGet("/", () => Results.Content(html, "text/html; charset=utf-8"));
            app.MapGet("/events", async (HttpContext c) =>
            {
                c.Response.ContentType = "text/event-stream";
                using var end = CancellationTokenSource.CreateLinkedTokenSource(c.RequestAborted, stop.Token);
                var sent = "";
                try
                {
                    while (true)
                    {
                        var now = state();
                        if (now != sent) { await c.Response.WriteAsync($"data: {sent = now}\n\n", end.Token); await c.Response.Body.FlushAsync(end.Token); }
                        await Task.Delay(30, end.Token);
                    }
                }
                catch (OperationCanceledException) { }
            });
            Task.Run(() => app.StartAsync()).GetAwaiter().GetResult();
            page = app;
        }
        catch (Exception e) { Log.Add(Lang.T("状态网页没有启动：{0}", e.Message)); }
    }

    static Task Refuse(HttpContext c) { c.Response.StatusCode = 403; return Task.CompletedTask; }

    public bool Wifi
    {
        get => wifi is not null;
        set
        {
            if (value == Wifi) return;
            if (!value)
            {
                _ = wifi!.StopAsync();
                wifi = null;
                foreach (var id in clients.Keys) Drop(id);
                return;
            }
            try
            {
                var app = Make(IPAddress.Any, WifiPort);
                app.MapGet("/v1/link", (string c) => Known(c) is { } id ? Results.Bytes(server().ReadLink(id)) : Results.BadRequest());
                app.MapPost("/v1/link", (string c, HttpContext h) => Take(c, h, server().WriteLink));
                app.MapPost("/v1/command", (string c, HttpContext h) => Take(c, h, server().WriteCommand));
                Task.Run(() => app.StartAsync()).GetAwaiter().GetResult();
                wifi = app;
            }
            catch (Exception e) { Log.Add(Lang.T("Wi‑Fi 备用没有启动：{0}", e.Message)); }
        }
    }

    string? Known(string c)
    {
        if (c.Length != 16 || !c.All(char.IsAsciiHexDigit)) return null;
        var id = "wifi:" + c;
        if (!clients.ContainsKey(id) && clients.Count >= 16) return null;
        clients[id] = Environment.TickCount64;
        return id;
    }

    async Task<IResult> Take(string c, HttpContext h, Action<string, byte[]> write)
    {
        if (Known(c) is not { } id) return Results.BadRequest();
        using var body = new MemoryStream();
        await h.Request.Body.CopyToAsync(body);
        write(id, body.ToArray());
        return Results.NoContent();
    }

    /// Called regularly: a watch that has gone silent is gone.
    public void Tick()
    {
        foreach (var (id, seen) in clients)
            if (Environment.TickCount64 - seen > SilentMs) Drop(id);
    }

    void Drop(string id) { if (clients.TryRemove(id, out _)) server().Closed(id); }

    /// This PC's address on the home network, for the watch to remember.
    public byte[] Address()
    {
        if (!Wifi) return new byte[6];
        if (Environment.TickCount64 - addressAt < 10_000) return address;
        addressAt = Environment.TickCount64;
        var ip = NetworkInterface.GetAllNetworkInterfaces()
            .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
            .Select(n => n.GetIPProperties())
            .Where(p => p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any)))
            .SelectMany(p => p.UnicastAddresses).Select(a => a.Address)
            .FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork && IsPrivate(a.GetAddressBytes()));
        return address = ip is null ? new byte[6] : [.. ip.GetAddressBytes(), WifiPort & 0xFF, WifiPort >> 8];
    }

    static bool IsPrivate(byte[] a) => a[0] == 10 || (a[0] == 172 && a[1] is >= 16 and <= 31) || (a[0] == 192 && a[1] == 168);

    public void Dispose()
    {
        stop.Cancel();
        Wifi = false;
        if (page is { } p) Task.Run(() => p.StopAsync()).Wait(1500);
    }
}
