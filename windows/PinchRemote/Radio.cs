using System.Runtime.InteropServices.WindowsRuntime;
using PinchRemote.Core;
using Windows.Devices.Bluetooth;
using Windows.Devices.Bluetooth.GenericAttributeProfile;

namespace PinchRemote;

/// Bluetooth LE peripheral. Moves bytes only; LinkServer decides what they mean.
sealed class Radio(LinkServer server) : IDisposable
{
    readonly CancellationTokenSource stop = new();
    readonly Dictionary<string, GattSession> sessions = [];
    readonly Lock gate = new();
    GattServiceProvider? provider;
    // Held so that their handlers stay registered.
    readonly List<GattLocalCharacteristic> characteristics = [];

    readonly Dictionary<string, FastLink> fast = [];
    bool wantFast = true;

    /// Windows lets the connection idle at 60 ms, which makes a pointer stutter.
    public bool Fast
    {
        get => wantFast;
        set { lock (gate) { wantFast = value; foreach (var f in fast.Values) f.Set(value); } }
    }
    /// Milliseconds between radio exchanges with the watch, or 0 if unknown.
    public double Interval { get { lock (gate) return fast.Values.Select(f => f.Interval).FirstOrDefault(); } }

    public string Status { get; private set; } = Lang.T("正在启动蓝牙…");

    public void Start() => _ = Task.Run(async () =>
    {
        var last = "";
        while (!stop.IsCancellationRequested)
        {
            try { Status = await Advertise(); }
            catch (Exception e) when (e is not OperationCanceledException) { Status = Lang.T("蓝牙出错：{0}", e.Message); }
            if (Status != last) Log.Add(last = Status);
            try
            {
                do await Task.Delay(3000, stop.Token);
                while (provider?.AdvertisementStatus == GattServiceProviderAdvertisementStatus.Started);
            }
            catch (OperationCanceledException) { }
        }
    });

    public async Task<string> Advertise()
    {
        StopProvider();
        var adapter = await BluetoothAdapter.GetDefaultAsync();
        if (adapter is null) return Lang.T("没有找到蓝牙，请检查蓝牙是否打开");
        if (!adapter.IsPeripheralRoleSupported) return Lang.T("这块蓝牙网卡不支持被手表连接");
        var created = await GattServiceProvider.CreateAsync(Protocol.Service);
        if (created.Error != BluetoothError.Success) return Lang.T("蓝牙未就绪：{0}", created.Error);
        var p = created.ServiceProvider;
        await Add(p, Protocol.Link, server.ReadLink, server.WriteLink, GattCharacteristicProperties.Write);
        await Add(p, Protocol.Pair, server.ReadPair, server.WritePair, GattCharacteristicProperties.Write);
        await Add(p, Protocol.Command, null, server.WriteCommand, GattCharacteristicProperties.WriteWithoutResponse);
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        // Windows often reports Aborted for a moment before Started.
        p.AdvertisementStatusChanged += (_, e) => { if (e.Status == GattServiceProviderAdvertisementStatus.Started) started.TrySetResult(); };
        provider = p;
        p.StartAdvertising(new() { IsConnectable = true, IsDiscoverable = true });
        await Task.WhenAny(started.Task, Task.Delay(5000));
        return p.AdvertisementStatus == GattServiceProviderAdvertisementStatus.Started ? Lang.T("等待手表连接") : Lang.T("蓝牙广播没有启动：{0}", p.AdvertisementStatus);
    }

    async Task Add(GattServiceProvider p, Guid id, Func<string, byte[]>? read, Action<string, byte[]> write, GattCharacteristicProperties writeKind)
    {
        var made = await p.Service.CreateCharacteristicAsync(id, new()
        {
            CharacteristicProperties = writeKind | (read is null ? 0 : GattCharacteristicProperties.Read),
        });
        if (made.Error != BluetoothError.Success) throw new InvalidOperationException(made.Error.ToString());
        var c = made.Characteristic;
        characteristics.Add(c);
        c.WriteRequested += async (_, e) =>
        {
            using var deferral = e.GetDeferral();
            try
            {
                var central = Track(e.Session);
                var r = await e.GetRequestAsync();
                if (r is null) return;
                if (r.Offset == 0) write(central, r.Value.ToArray());
                if (r.Option == GattWriteOption.WriteWithResponse) r.Respond();
            }
            catch (Exception x) { Log.Add(Lang.T("收包出错：{0}", x.Message)); }
        };
        if (read is null) return;
        c.ReadRequested += async (_, e) =>
        {
            using var deferral = e.GetDeferral();
            try
            {
                var central = Track(e.Session);
                var r = await e.GetRequestAsync();
                if (r is null) return;
                var value = read(central);
                r.RespondWithValue(value[(int)Math.Min(r.Offset, (uint)value.Length)..].AsBuffer());
            }
            catch (Exception x) { Log.Add(Lang.T("应答出错：{0}", x.Message)); }
        };
    }

    string Track(GattSession session)
    {
        var id = session.DeviceId.Id;
        lock (gate)
        {
            if (!sessions.TryAdd(id, session)) return id;
            _ = SpeedUp(id);
            Log.Add(Lang.T("蓝牙每包最多 {0} 字节", session.MaxPduSize));
            session.MaxPduSizeChanged += (s, _) => Log.Add(Lang.T("蓝牙每包最多 {0} 字节", s.MaxPduSize));
            session.SessionStatusChanged += (s, e) =>
            {
                if (e.Status != GattSessionStatus.Closed) return;
                lock (gate) { sessions.Remove(id); if (fast.Remove(id, out var f)) f.Dispose(); }
                server.Closed(id);
            };
        }
        return id;
    }

    async Task SpeedUp(string id)
    {
        try
        {
            var device = await BluetoothLEDevice.FromIdAsync(id);
            if (device is null) return;
            var f = new FastLink(device);
            lock (gate)
            {
                if (!sessions.ContainsKey(id) || !fast.TryAdd(id, f)) { f.Dispose(); return; }
                f.Set(wantFast);
            }
        }
        catch (Exception e) { Log.Add(Lang.T("蓝牙提速没有成功：{0}", e.Message)); }
    }

    void StopProvider()
    {
        string[] gone;
        lock (gate) { gone = [.. sessions.Keys]; sessions.Clear(); foreach (var f in fast.Values) f.Dispose(); fast.Clear(); }
        foreach (var id in gone) server.Closed(id);
        characteristics.Clear();
        try { provider?.StopAdvertising(); } catch (Exception e) { Log.Add(Lang.T("停止蓝牙出错：{0}", e.Message)); }
        provider = null;
    }

    public void Dispose() { stop.Cancel(); StopProvider(); }
}
