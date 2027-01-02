// Runs the real program against a pretend watch and reads what the kernel received.
// Needs root, two Bluetooth adapters (`btvirt -l2` makes them) and BlueZ: check <path to PinchRemote>
using System.Buffers.Binary;
using System.Diagnostics;
using System.Security.Cryptography;
using PinchRemote.Core;
using Tmds.DBus.Protocol;

var failed = 0;
void Check(string what, bool ok, string seen = "")
{
    Console.WriteLine($"{(ok ? "ok  " : "FAIL")} {what}{(ok || seen == "" ? "" : "  ->  " + seen)}");
    if (!ok) failed++;
}
async Task<bool> Until(Func<Task<bool>> done, int ms = 20_000)
{
    var clock = Stopwatch.StartNew();
    while (clock.ElapsedMilliseconds < ms) { if (await done()) return true; await Task.Delay(50); }
    return false;
}

var home = Directory.CreateTempSubdirectory("pinch-check").FullName;
Process Run(params string[] a)
{
    var i = new ProcessStartInfo(args[0], a) { RedirectStandardOutput = true, RedirectStandardError = true };
    i.Environment["HOME"] = home;
    i.Environment["LC_ALL"] = "ja_JP.UTF-8";
    i.Environment["XDG_DATA_HOME"] = home + "/data";
    i.Environment["XDG_CONFIG_HOME"] = home + "/config";
    var p = Process.Start(i)!;
    p.OutputDataReceived += (_, e) => { if (e.Data is { } l) Console.WriteLine("     | " + l); };
    p.ErrorDataReceived += (_, e) => { if (e.Data is { } l) Console.WriteLine("     ! " + l); };
    p.BeginOutputReadLine();
    p.BeginErrorReadLine();
    return p;
}

var program = Run("quiet");
var http = new HttpClient { BaseAddress = new("http://localhost:47810"), Timeout = TimeSpan.FromSeconds(5) };
Check("status page answers", await Until(async () => { try { return (await http.GetAsync("/")).IsSuccessStatusCode; } catch { return false; } }));

// ---- the page's controls
async Task<string> Event(string query)
{
    using var s = new StreamReader(await http.GetStreamAsync("/events" + query));
    return (await s.ReadLineAsync())![6..];
}
Check("plain page cannot control", !(await Event("")).Contains("devices") && !(await Event("?key=00")).Contains("devices"));
Check("control without the key is refused", (int)(await http.PostAsync("/do", new StringContent("pause"))).StatusCode == 403);
Check("an unknown invitation gives nothing", !(await http.GetStringAsync("/open/ABC")).Contains("setItem('panel'"));
string url;
using (var door = new System.Net.Sockets.Socket(System.Net.Sockets.AddressFamily.Unix, System.Net.Sockets.SocketType.Stream, 0))
{
    door.Connect(new System.Net.Sockets.UnixDomainSocketEndPoint(home + "/data/PinchRemote/open.sock"));
    var b = new byte[256];
    url = System.Text.Encoding.UTF8.GetString(b, 0, door.Receive(b));
}
var html = await http.GetStringAsync(url);
var at = html.IndexOf("setItem('panel','") + 17;
var key = html[at..(at + 32)];
Check("an invitation works once", key.All(char.IsAsciiHexDigit) && !(await http.GetStringAsync(url)).Contains(key));
http.DefaultRequestHeaders.Add("X-Key", key);
Check("the key shows the controls", (await Event("?key=" + key)).Contains("devices"));
Task Do(string what) => http.PostAsync("/do", new StringContent(what));
Check("private files are private", (File.GetUnixFileMode(home + "/data/PinchRemote") & (UnixFileMode)0b111111) == 0);

// ---- what the kernel gets
var seen = new List<string>();
void Listen(string name)
{
    foreach (var d in Directory.GetDirectories("/sys/class/input", "event*"))
    {
        if (File.ReadAllText(d + "/device/name").Trim() != name) continue;
        var node = "/dev/input/" + Path.GetFileName(d);
        new Thread(() =>
        {
            try
            {
                using var f = new FileStream(node, FileMode.Open, FileAccess.Read, FileShare.ReadWrite, 0);
                var b = new byte[24 * 64];
                while (f.Read(b) is > 0 and var n)
                    for (var i = 0; i < n; i += 24)
                    {
                        var (t, c, v) = (BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(i + 16)), BinaryPrimitives.ReadUInt16LittleEndian(b.AsSpan(i + 18)), BinaryPrimitives.ReadInt32LittleEndian(b.AsSpan(i + 20)));
                        if (t != 0) lock (seen) seen.Add($"{t}:{c}:{v}");
                    }
            }
            catch (IOException) { lock (seen) seen.Add("gone"); }
        }) { IsBackground = true }.Start();
        return;
    }
    throw new Exception("no device " + name);
}
string Seen() { lock (seen) return string.Join(' ', seen); }
void Clear() { lock (seen) seen.Clear(); }
Listen("Pinch Remote Keyboard");
Listen("Pinch Remote Mouse");
await Task.Delay(200);

// ---- the watch's side of Bluetooth
var bus = new DBusConnection(DBusAddress.System!);
await bus.ConnectAsync();
Task<Dictionary<string, Dictionary<string, Dictionary<string, VariantValue>>>> Objects()
{
    using var w = bus.GetMessageWriter();
    w.WriteMethodCallHeader("org.bluez", "/", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects");
    return bus.CallMethodAsync(w.CreateMessage(), static (Message m, object? _) =>
    {
        var all = new Dictionary<string, Dictionary<string, Dictionary<string, VariantValue>>>();
        var r = m.GetBodyReader();
        var o = r.ReadDictionaryStart();
        while (r.HasNext(o))
        {
            var path = r.ReadObjectPathAsString();
            var one = all[path] = [];
            var i = r.ReadDictionaryStart();
            while (r.HasNext(i)) { var n = r.ReadString(); one[n] = r.ReadDictionaryOfStringToVariantValue(); }
        }
        return all;
    });
}
Task Call(string path, string iface, string method)
{
    using var w = bus.GetMessageWriter();
    w.WriteMethodCallHeader("org.bluez", path, iface, method);
    return bus.CallMethodAsync(w.CreateMessage());
}
Task<byte[]> Read(string path)
{
    using var w = bus.GetMessageWriter();
    w.WriteMethodCallHeader("org.bluez", path, "org.bluez.GattCharacteristic1", "ReadValue", "a{sv}");
    w.WriteDictionary(Array.Empty<KeyValuePair<string, VariantValue>>());
    return bus.CallMethodAsync(w.CreateMessage(), static (Message m, object? _) => m.GetBodyReader().ReadArrayOfByte());
}
Task Write(string path, byte[] d, bool answer = true)
{
    using var w = bus.GetMessageWriter();
    w.WriteMethodCallHeader("org.bluez", path, "org.bluez.GattCharacteristic1", "WriteValue", "aya{sv}");
    w.WriteArray(d);
    w.WriteDictionary(new Dictionary<string, VariantValue> { ["type"] = answer ? "request" : "command" });
    return bus.CallMethodAsync(w.CreateMessage());
}

// Some systems switch Bluetooth on by themselves.
if (!(await Objects()).Any(o => o.Value.TryGetValue("org.bluez.Adapter1", out var a) && a["Powered"].GetBool()))
    Check("says that Bluetooth is off", await Until(async () =>
    {
        await Task.Delay(300);
        return System.Text.Json.JsonDocument.Parse(await Event("")).RootElement.GetProperty("radio").GetString() == Lang.In("ja", "蓝牙已关闭，请在系统设置里打开");
    }));
foreach (var a in (await Objects()).Where(o => o.Value.ContainsKey("org.bluez.Adapter1")).Select(o => o.Key))
{
    MessageBuffer On()
    {
        using var w = bus.GetMessageWriter();
        w.WriteMethodCallHeader("org.bluez", a, "org.freedesktop.DBus.Properties", "Set", "ssv");
        w.WriteString("org.bluez.Adapter1");
        w.WriteString("Powered");
        w.WriteVariantBool(true);
        return w.CreateMessage();
    }
    await bus.CallMethodAsync(On());
}

string mine = "", device = "", link = "", pair = "", command = "";
Check("the PC advertises", await Until(async () =>
{
    var all = await Objects();
    var pc = all.FirstOrDefault(o => o.Value.TryGetValue("org.bluez.LEAdvertisingManager1", out var m) && m["ActiveInstances"].GetByte() > 0).Key;
    mine = all.Keys.FirstOrDefault(k => all[k].ContainsKey("org.bluez.Adapter1") && k != pc) ?? "";
    return pc is not null;
}));

async Task Connect()
{
    await Call(mine, "org.bluez.Adapter1", "StartDiscovery");
    Check("the watch finds the PC", await Until(async () =>
    {
        device = (await Objects()).FirstOrDefault(o => o.Key.StartsWith(mine + "/") && o.Value.TryGetValue("org.bluez.Device1", out var d)
            && d.TryGetValue("UUIDs", out var u) && u.GetArray<string>().Contains(Protocol.Service.ToString())).Key ?? "";
        return device != "";
    }));
    if (device == "")
    {
        foreach (var (k, v) in await Objects()) Console.WriteLine($"     {k}: {string.Join(", ", v.Keys)}");
        Environment.Exit(1);
    }
    await Call(mine, "org.bluez.Adapter1", "StopDiscovery");
    await Call(device, "org.bluez.Device1", "Connect");
    Check("the watch finds the characteristics", await Until(async () =>
    {
        var all = await Objects();
        string Find(Guid id) => all.FirstOrDefault(o => o.Key.StartsWith(device + "/") && o.Value.TryGetValue("org.bluez.GattCharacteristic1", out var c) && c["UUID"].GetString() == id.ToString()).Key ?? "";
        (link, pair, command) = (Find(Protocol.Link), Find(Protocol.Pair), Find(Protocol.Command));
        return link != "" && pair != "" && command != "";
    }));
}

byte[] id = RandomNumberGenerator.GetBytes(8), pairKey = [], session = [];
uint seq = 0;
async Task Pair()
{
    using var ecdh = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
    var q = ecdh.ExportParameters(false).Q;
    var n = RandomNumberGenerator.GetBytes(16);
    await Write(pair, [1, .. q.X!, .. q.Y!, .. n, .. id, .. "Check Watch"u8]);
    var r = await Read(pair);
    Check("pairing is accepted", r[0] == 1);
    using var other = ECDiffieHellman.Create(new ECParameters { Curve = ECCurve.NamedCurves.nistP256, Q = new() { X = r[1..33], Y = r[33..65] } });
    pairKey = Protocol.PairKey(ecdh.DeriveRawSecretAgreement(other.PublicKey), n, r[65..81]);
    Check("the PC proves itself", Protocol.Proof(pairKey, "pc", id).SequenceEqual(r[81..]));
}
async Task Hello()
{
    var l = await Read(link);
    Check("no session before the greeting", l[0] == (byte)LinkState.NoSession);
    var n = RandomNumberGenerator.GetBytes(16);
    await Write(link, [1, .. id, .. n, .. Protocol.Proof(pairKey, "hello", l[1..17], n, id)]);
    session = Protocol.SessionKey(pairKey, l[1..17], n);
    seq = 0;
    Check("session is ready", (await Read(link))[0] == (byte)LinkState.Ready);
}
Task Raw(FrameType t, params byte[] d) => Write(command, Protocol.Seal(session, t, ++seq, d), false);
Task Send(FrameType t, params ushort[] keys) => Raw(t, Protocol.Keys(keys));
static byte[] Shorts(params short[] v) => v.SelectMany(BitConverter.GetBytes).ToArray();

await Connect();
await Pair();
await Hello();

Clear();
await Send(FrameType.Tap, 0x11, 0x5A);
await Task.Delay(200);
Check("Ctrl+Z arrives in order", Seen() == "1:29:1 1:44:1 1:44:0 1:29:0", Seen());
Clear();
await Send(FrameType.Tap, 0x0101);
await Task.Delay(200);
Check("left click", Seen() == "1:272:1 1:272:0", Seen());
Clear();
await Raw(FrameType.Move, Shorts(5, -3, 5, -3));
await Task.Delay(200);
Check("pointer", Seen() is "2:0:5 2:1:-3 2:0:5 2:1:-3" or "2:0:10 2:1:-6", Seen());
Clear();
await Raw(FrameType.Scroll, [.. Shorts(-120), 0]);
await Raw(FrameType.Scroll, [.. Shorts(60), 1]);
await Raw(FrameType.Scroll, [.. Shorts(120), 3]);
await Task.Delay(200);
Check("wheel, sideways, volume", Seen() == "2:11:-120 2:8:-1 2:12:60 1:115:1 1:115:0", Seen());

await Raw(FrameType.Pad);
await Task.Delay(300);
Listen("Microsoft X-Box 360 pad");
await Task.Delay(200);
Clear();
await Send(FrameType.Tap, 0x0201);
await Task.Delay(150);
await Send(FrameType.Tap, 0x020D);
await Task.Delay(150);
await Send(FrameType.Tap, 0x0207);
await Task.Delay(150);
await Raw(FrameType.Stick, [0, .. Shorts(32767, 32767)]);
await Task.Delay(100);
var tilted = Seen();
await Task.Delay(2200);
Check("pad: A, cross up, left trigger, stick", tilted == "1:304:1 1:304:0 3:17:-1 3:17:0 3:2:255 3:2:0 3:0:23169 3:1:-23169", tilted);
Check("a stick the watch forgot returns to the middle", Seen()[tilted.Length..] == " 3:0:0 3:1:0", Seen()[tilted.Length..]);

// ---- nothing stays down
Clear();
await Send(FrameType.State, 0x41);
await Task.Delay(100);
Check("hold", Seen() == "1:30:1", Seen());
await Do("pause");
await Task.Delay(100);
Check("pause lets go", Seen() == "1:30:1 1:30:0", Seen());
await Send(FrameType.Tap, 0x42);
await Task.Delay(100);
Check("nothing while paused", Seen() == "1:30:1 1:30:0" && (await Read(link))[0] == (byte)LinkState.Paused, Seen());
await Do("pause");
Clear();
await Send(FrameType.State, 0x0101);
await Task.Delay(2200);
Check("silence lets go", Seen() == "1:272:1 1:272:0", Seen());

// Ten presses, each timed until the kernel has it.
var times = new List<double>();
for (var i = 0; i < 20; i++)
{
    Clear();
    var clock = Stopwatch.StartNew();
    await Send(FrameType.Tap, 0x41);
    while (Seen() == "" && clock.ElapsedMilliseconds < 1000) await Task.Yield();
    times.Add(clock.Elapsed.TotalMilliseconds);
    await Task.Delay(80);
}
times.Sort();
Console.WriteLine($"     command to key: middle {times[10]:0.0} ms, worst {times[^1]:0.0} ms (simulated radio)");

Clear();
await Send(FrameType.State, 0x41);
await Task.Delay(100);
var cut = Stopwatch.StartNew();
await Call(device, "org.bluez.Device1", "Disconnect");
var freed = await Until(() => Task.FromResult(Seen() == "1:30:1 1:30:0"), 5000);
Check($"a lost connection lets go ({cut.ElapsedMilliseconds} ms)", freed, Seen());
Check("and is noticed", await Until(async () => (await Event("")).Contains("\"watch\":null"), 5000));

await Task.Delay(1000);
await Connect();
using (var stranger = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256))
{
    var q = stranger.ExportParameters(false).Q;
    var was = await Read(pair);
    await Write(pair, [1, .. q.X!, .. q.Y!, .. RandomNumberGenerator.GetBytes(24), .. "Stranger"u8]);
    Check("a stranger cannot pair any more", (await Read(pair)).SequenceEqual(was) && !File.ReadAllText(home + "/data/PinchRemote/devices.json").Contains("Stranger"));
}
await Hello();
Clear();
await Send(FrameType.State, 0x10, 0x41);
await Task.Delay(100);
program.Kill();
await program.WaitForExitAsync();
await Task.Delay(300);
var end = Seen();
Check("a killed program leaves nothing down", end.StartsWith("1:42:1 1:30:1") && end.Contains("gone"), end);

// ---- starting again
program = Run("quiet");
Check("starts again after being killed", await Until(async () => { try { return (await Event("?key=" + key)).Contains("\"watch\":null"); } catch { return false; } }));
Check("the old page lost its key", !(await Event("?key=" + key)).Contains("devices"));
Check("the watch is remembered", File.ReadAllText(home + "/data/PinchRemote/devices.json").Contains("Check Watch"));
Process.Start("kill", ["-TERM", program.Id.ToString()])!.WaitForExit();
Check("leaves when asked", program.WaitForExit(5000) && program.ExitCode == 0);

Console.WriteLine(failed == 0 ? "ALL OK" : $"{failed} FAILED");
return failed;
