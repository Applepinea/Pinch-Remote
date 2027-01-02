using CoreBluetooth;
using CoreFoundation;
using Foundation;
using PinchRemote.Core;

namespace PinchRemote;

/// Bluetooth LE peripheral through Core Bluetooth.
sealed class Radio(LinkServer server) : CBPeripheralManagerDelegate, IRadio
{
    /// Nobody tells a peripheral that a central has gone. The watch asks every 2 seconds.
    const int SilentMs = 6000;

    readonly DispatchQueue queue = new("pinch-remote.bluetooth");
    readonly Dictionary<string, long> heard = [];
    readonly Lock gate = new();
    CBPeripheralManager? manager;
    Timer? watch;

    public string Status { get; private set; } = Lang.T("正在启动蓝牙…");

    public void Start()
    {
        manager = new(this, queue);
        watch = new(_ => Silence(SilentMs), null, 1000, 1000);
    }

    void Say(string now) { if (now != Status) Log.Add(Status = now); }

    public override void StateUpdated(CBPeripheralManager m)
    {
        if (m.State != CBManagerState.PoweredOn) Silence(-1);
        switch (m.State)
        {
            case CBManagerState.PoweredOn:
                m.RemoveAllServices();
                var service = new CBMutableService(Id(Protocol.Service), true);
                service.Characteristics =
                [
                    new CBMutableCharacteristic(Id(Protocol.Link), CBCharacteristicProperties.Read | CBCharacteristicProperties.Write, null, CBAttributePermissions.Readable | CBAttributePermissions.Writeable),
                    new CBMutableCharacteristic(Id(Protocol.Pair), CBCharacteristicProperties.Read | CBCharacteristicProperties.Write, null, CBAttributePermissions.Readable | CBAttributePermissions.Writeable),
                    new CBMutableCharacteristic(Id(Protocol.Command), CBCharacteristicProperties.WriteWithoutResponse, null, CBAttributePermissions.Writeable),
                ];
                m.AddService(service);
                break;
            case CBManagerState.PoweredOff: Say(Lang.T("蓝牙已关闭，请在系统设置里打开")); break;
            case CBManagerState.Unauthorized: Say(Lang.T("没有蓝牙权限，请在 系统设置 → 隐私与安全性 → 蓝牙 里允许")); break;
            case CBManagerState.Unsupported: Say(Lang.T("没有找到能用的蓝牙")); break;
        }
    }

    static CBUUID Id(Guid g) => CBUUID.FromString(g.ToString());

    public override void ServiceAdded(CBPeripheralManager m, CBService service, NSError? error)
    {
        if (error is not null) { Say(Lang.T("蓝牙出错：{0}", error.LocalizedDescription)); return; }
        m.StartAdvertising(new StartAdvertisingOptions { ServicesUUID = [Id(Protocol.Service)] });
    }

    public override void AdvertisingStarted(CBPeripheralManager m, NSError? error) =>
        Say(error is null ? Lang.T("等待手表连接") : Lang.T("蓝牙广播没有启动：{0}", error.LocalizedDescription));

    string Track(CBATTRequest r)
    {
        var id = r.Central.Identifier.AsString();
        lock (gate) heard[id] = Environment.TickCount64;
        return id;
    }

    void Silence(int ms)
    {
        string[] gone;
        lock (gate)
        {
            gone = [.. heard.Where(h => Environment.TickCount64 - h.Value > ms).Select(h => h.Key)];
            foreach (var id in gone) heard.Remove(id);
        }
        foreach (var id in gone) server.Closed(id);
    }

    static bool Is(CBATTRequest r, Guid g) => r.Characteristic.UUID.Equals(Id(g));

    public override void ReadRequestReceived(CBPeripheralManager m, CBATTRequest r)
    {
        var central = Track(r);
        var value = Is(r, Protocol.Link) ? server.ReadLink(central) : server.ReadPair(central);
        if (r.Offset > value.Length) { m.RespondToRequest(r, CBATTError.InvalidOffset); return; }
        r.Value = NSData.FromArray(value[(int)r.Offset..]);
        m.RespondToRequest(r, CBATTError.Success);
    }

    public override void WriteRequestsReceived(CBPeripheralManager m, CBATTRequest[] all)
    {
        // Pieces of one long value come together, each with its place.
        for (var i = 0; i < all.Length;)
        {
            var r = all[i++];
            var value = r.Value?.ToArray() ?? [];
            while (i < all.Length && all[i].Offset > 0 && all[i].Offset == value.Length) value = [.. value, .. all[i++].Value?.ToArray() ?? []];
            var central = Track(r);
            if (Is(r, Protocol.Command)) server.WriteCommand(central, value);
            else if (Is(r, Protocol.Link)) server.WriteLink(central, value);
            else server.WritePair(central, value);
        }
        if (all.Length > 0) m.RespondToRequest(all[0], CBATTError.Success);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            watch?.Dispose();
            manager?.StopAdvertising();
            Silence(-1);
        }
        base.Dispose(disposing);
    }
}
