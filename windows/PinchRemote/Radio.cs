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

    public string Status { get; private set; } = "正在启动蓝牙…";

    public void Start() => _ = Task.Run(async () =>
    {
        var last = "";
        while (!stop.IsCancellationRequested)
        {
            try { Status = await Advertise(); }
            catch (Exception e) when (e is not OperationCanceledException) { Status = $"蓝牙出错：{e.Message}"; }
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
        if (adapter is null) return "没有找到蓝牙，请检查蓝牙是否打开";
        if (!adapter.IsPeripheralRoleSupported) return "这块蓝牙网卡不支持被手表连接";
        var created = await GattServiceProvider.CreateAsync(Protocol.Service);
        if (created.Error != BluetoothError.Success) return $"蓝牙未就绪：{created.Error}";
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
        return p.AdvertisementStatus == GattServiceProviderAdvertisementStatus.Started ? "等待手表连接" : $"蓝牙广播没有启动：{p.AdvertisementStatus}";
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
            catch (Exception x) { Log.Add($"收包出错：{x.Message}"); }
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
            catch (Exception x) { Log.Add($"应答出错：{x.Message}"); }
        };
    }

    string Track(GattSession session)
    {
        var id = session.DeviceId.Id;
        lock (gate)
        {
            if (!sessions.TryAdd(id, session)) return id;
            session.SessionStatusChanged += (s, e) =>
            {
                if (e.Status != GattSessionStatus.Closed) return;
                lock (gate) sessions.Remove(id);
                server.Closed(id);
            };
        }
        return id;
    }

    void StopProvider()
    {
        string[] gone;
        lock (gate) { gone = [.. sessions.Keys]; sessions.Clear(); }
        foreach (var id in gone) server.Closed(id);
        characteristics.Clear();
        try { provider?.StopAdvertising(); } catch (Exception e) { Log.Add($"停止蓝牙出错：{e.Message}"); }
        provider = null;
    }

    public void Dispose() { stop.Cancel(); StopProvider(); }
}
