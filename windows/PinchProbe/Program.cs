using System.Diagnostics;
using System.Globalization;
using System.Text;
using System.Threading.Channels;
using PinchProbe;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;
using Windows.Security.Cryptography;

// Records what the watch sends. It never injects input, so it needs no pairing.
Console.OutputEncoding = Encoding.UTF8;
return args switch
{
    ["report", var file] => Run(() => Report.Print(file, Console.Out)),
    ["selftest"] => SelfTest(),
    ["radio"] => await Listen(TimeSpan.FromSeconds(5)),
    [] => await Listen(null),
    _ => Usage(),
};

static int Usage() { Console.WriteLine("PinchProbe [report <文件> | selftest | radio]"); return 2; }
static int Run(Action a) { a(); return 0; }

static async Task<int> Listen(TimeSpan? limit)
{
    var adapter = await BluetoothAdapter.GetDefaultAsync();
    if (adapter is null || !adapter.IsPeripheralRoleSupported)
    {
        Console.WriteLine("没有可用的蓝牙网卡，或网卡不支持外设模式。");
        return 1;
    }

    var created = await GattServiceProvider.CreateAsync(Packet.Service);
    if (created.Error != BluetoothError.Success) { Console.WriteLine($"创建服务失败：{created.Error}"); return 1; }
    var provider = created.ServiceProvider;

    var dir = Path.Combine(Environment.CurrentDirectory, "captures");
    Directory.CreateDirectory(dir);
    var path = Path.Combine(dir, $"probe-{DateTime.Now:yyyyMMdd-HHmmss}.txt");
    var clock = Stopwatch.StartNew();
    var lines = Channel.CreateBounded<(double, byte[])>(new BoundedChannelOptions(100_000) { FullMode = BoundedChannelFullMode.DropWrite });
    long packets = 0;

    async Task<GattLocalCharacteristic?> Add(Guid id, GattCharacteristicProperties props)
    {
        var r = await provider.Service.CreateCharacteristicAsync(id, new() { CharacteristicProperties = props });
        if (r.Error != BluetoothError.Success) { Console.WriteLine($"创建特征失败：{r.Error}"); return null; }
        r.Characteristic.WriteRequested += async (_, e) =>
        {
            var at = clock.Elapsed.TotalMilliseconds;
            using var deferral = e.GetDeferral();
            try
            {
                var req = await e.GetRequestAsync();
                if (req is null) return;
                if (req.Option == GattWriteOption.WriteWithResponse) req.Respond();
                CryptographicBuffer.CopyToByteArray(req.Value, out var bytes);
                if (bytes is not null && Packet.Parse(bytes) is not null)
                {
                    Interlocked.Increment(ref packets);
                    lines.Writer.TryWrite((at, bytes));
                }
            }
            catch (Exception ex) { Console.WriteLine($"收包出错：{ex.Message}"); }
        };
        return r.Characteristic;
    }
    // Held for the lifetime of the listener so the handlers stay registered.
    var data = await Add(Packet.Data, GattCharacteristicProperties.WriteWithoutResponse);
    var ping = await Add(Packet.Ping, GattCharacteristicProperties.Write);
    if (data is null || ping is null) return 1;

    using var stop = new CancellationTokenSource();
    Console.CancelKeyPress += (_, e) => { e.Cancel = true; stop.Cancel(); };
    if (limit is { } l) stop.CancelAfter(l);

    provider.AdvertisementStatusChanged += (s, e) => Console.WriteLine($"广播状态：{e.Status} {(e.Error == BluetoothError.Success ? "" : e.Error)}");
    provider.StartAdvertising(new() { IsConnectable = true, IsDiscoverable = true });
    Console.WriteLine($"等待手表连接。记录到 {path}\n测试结束后按 Ctrl+C。");

    var writer = Task.Run(async () =>
    {
        const long cap = 200_000_000;
        long written = 0;
        await using var file = new StreamWriter(path);
        file.AutoFlush = true;
        await foreach (var (at, bytes) in lines.Reader.ReadAllAsync())
        {
            if (Packet.Parse(bytes) is { Kind: Kind.Event } p && !p.Text.StartsWith("rtt "))
                Console.WriteLine($"  {new string(p.Text.Where(c => !char.IsControl(c)).ToArray())}");
            var line = at.ToString("F1", CultureInfo.InvariantCulture) + " " + Convert.ToHexString(bytes);
            if ((written += line.Length) < cap) await file.WriteLineAsync(line);
        }
    });

    try { await Task.Delay(Timeout.Infinite, stop.Token); } catch (OperationCanceledException) { }

    var started = provider.AdvertisementStatus == GattServiceProviderAdvertisementStatus.Started;
    provider.StopAdvertising();
    for (var i = 0; i < 30 && provider.AdvertisementStatus == GattServiceProviderAdvertisementStatus.Started; i++) await Task.Delay(100);
    Console.WriteLine($"已停止，广播状态 {provider.AdvertisementStatus}，共 {Interlocked.Read(ref packets)} 个包。\n");
    GC.KeepAlive(data);
    GC.KeepAlive(ping);
    lines.Writer.Complete();
    await writer;
    if (packets > 0) Report.Print(path, Console.Out); else File.Delete(path);
    return started ? 0 : 1;
}

static int SelfTest()
{
    var failures = 0;
    void Check(bool ok, string name) { Console.WriteLine($"{(ok ? "ok  " : "FAIL")} {name}"); if (!ok) failures++; }

    var body = new byte[28];
    BitConverter.TryWriteBytes(body.AsSpan(2), (short)4096);
    BitConverter.TryWriteBytes(body.AsSpan(14), (ushort)10);
    BitConverter.TryWriteBytes(body.AsSpan(14 + 2 + 10), (short)-900);
    var motion = Packet.Parse(new Packet(Kind.Motion, 7, 1000, body).Encode());
    var s = motion?.Samples().ToArray() ?? [];
    Check(motion is { Seq: 7, Time: 1000 } && s.Length == 2, "motion round trip");
    Check(s.Length == 2 && s[0].Ax == 1 && s[1].Time == 1010 && s[1].Gz == -1, "sample scaling");
    Check(Packet.Parse([]) is null && Packet.Parse([9, 0, 0, 0, 0, 0, 0]) is null, "rejects empty and unknown");
    Check(Packet.Parse([2, 0, 0, 0, 0, 0, 0, 1]) is null && Packet.Parse(new byte[600]) is null, "rejects wrong size");

    var tmp = Path.GetTempFileName();
    try
    {
        var rows = new List<string>();
        void Row(double pc, Kind k, uint t, byte[] b) => rows.Add(pc.ToString(CultureInfo.InvariantCulture) + " " + Convert.ToHexString(new Packet(k, 0, t, b).Encode()));
        Row(0, Kind.Event, 5000, Encoding.UTF8.GetBytes("begin dimPinch"));
        for (uint i = 0; i < 50; i++) Row(i * 100 + (i == 49 ? 80 : 0), Kind.Heartbeat, 5000 + i * 100, [3, 0]);
        rows.Add("garbage");
        File.WriteAllLines(tmp, rows);
        var o = new StringWriter();
        Report.Print(tmp, o);
        Check(o.ToString().Contains("[dimPinch 变暗] 心跳 50") && o.ToString().Contains("最大 80 ms"), "report statistics");
    }
    finally { File.Delete(tmp); }
    return failures == 0 ? 0 : 1;
}
