using PinchRemote.Core;
using Tmds.DBus.Protocol;

namespace PinchRemote;

/// Bluetooth LE peripheral through BlueZ, which asks this program over D-Bus for every read and write.
sealed class Bluez(LinkServer server) : IRadio, IPathMethodHandler
{
    const string Service = "org.bluez", Root = "/pinch", Advert = Root + "/advert", GattService = Root + "/service0";
    const string Properties = "org.freedesktop.DBus.Properties", ObjectManager = "org.freedesktop.DBus.ObjectManager";

    sealed record Characteristic(string Path, Guid Id, string[] Flags, Func<string, byte[]>? Read, Action<string, byte[]> Write);
    readonly Characteristic[] characteristics =
    [
        new(GattService + "/char0", Protocol.Link, ["read", "write"], server.ReadLink, server.WriteLink),
        new(GattService + "/char1", Protocol.Pair, ["read", "write"], server.ReadPair, server.WritePair),
        new(GattService + "/char2", Protocol.Command, ["write-without-response"], null, server.WriteCommand),
    ];

    readonly CancellationTokenSource stop = new();
    readonly Lock gate = new();
    readonly HashSet<string> centrals = [];
    DBusConnection? bus;
    (string Owner, string Adapter)? registered;

    public string Status { get; private set; } = Lang.T("正在启动蓝牙…");

    public void Start() => _ = Task.Run(async () =>
    {
        var last = "";
        while (!stop.IsCancellationRequested)
        {
            try { Status = await Look(); }
            catch (Exception e) when (e is DBusExceptionBase or IOException or InvalidOperationException)
            {
                Status = Lang.T("蓝牙出错：{0}", e.Message);
                Drop();
            }
            if (Status != last) Log.Add(last = Status);
            try { await Task.Delay(3000, stop.Token); } catch (OperationCanceledException) { }
        }
    });

    /// Makes sure the watch can find us, also after Bluetooth was restarted or another adapter plugged in.
    async Task<string> Look()
    {
        if (bus is null)
        {
            var b = new DBusConnection(DBusAddress.System!);
            await b.ConnectAsync();
            b.AddMethodHandler(this);
            await b.WatchSignalAsync(Service, null!, Properties, "PropertiesChanged",
                static (Message m, object? _) =>
                {
                    var r = m.GetBodyReader();
                    return (Path: m.PathAsString ?? "", Interface: r.ReadString(), Changed: r.ReadDictionaryOfStringToVariantValue());
                },
                (Action<Notification<(string Path, string Interface, Dictionary<string, VariantValue> Changed)>>)(n =>
                {
                    if (n.HasValue && n.Value is { Interface: "org.bluez.Device1" } c && c.Changed.TryGetValue("Connected", out var on) && !on.GetBool()) Gone(c.Path);
                }), ObserverFlags.None);
            bus = b;
        }
        var owner = await Owner();
        if (owner is null) { Forget(); return Lang.T("没有找到蓝牙服务，请安装并启动 BlueZ"); }
        var (adapter, why) = await Adapter();
        if (adapter is null) { Forget(); return why; }
        if (registered == (owner, adapter)) return Lang.T("等待手表连接");
        Forget();
        await Call(adapter, "org.bluez.GattManager1", "RegisterApplication", Root);
        try { await Call(adapter, "org.bluez.LEAdvertisingManager1", "RegisterAdvertisement", Advert); }
        catch (DBusExceptionBase)
        {
            await Call(adapter, "org.bluez.GattManager1", "UnregisterApplication", Root, false);
            throw;
        }
        registered = (owner, adapter);
        return Lang.T("等待手表连接");
    }

    Task<string?> Owner() => OwnerOf(bus!, Service);

    /// Who answers to this name on the bus, or null.
    public static async Task<string?> OwnerOf(DBusConnection bus, string name)
    {
        MessageBuffer Ask()
        {
            using var w = bus.GetMessageWriter();
            w.WriteMethodCallHeader("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "GetNameOwner", "s");
            w.WriteString(name);
            return w.CreateMessage();
        }
        try { return await bus.CallMethodAsync(Ask(), static (Message m, object? _) => m.GetBodyReader().ReadString()); }
        catch (DBusErrorReplyException) { return null; }
    }

    Task<(string? Path, string Why)> Adapter()
    {
        using var w = bus!.GetMessageWriter();
        w.WriteMethodCallHeader(Service, "/", ObjectManager, "GetManagedObjects");
        return bus.CallMethodAsync(w.CreateMessage(), static (Message m, object? _) =>
        {
            var why = Lang.T("没有找到蓝牙，请检查蓝牙网卡");
            string? found = null;
            var r = m.GetBodyReader();
            var objects = r.ReadDictionaryStart();
            while (r.HasNext(objects))
            {
                var path = r.ReadObjectPathAsString();
                bool powered = false, gatt = false, advertising = false, adapter = false;
                var interfaces = r.ReadDictionaryStart();
                while (r.HasNext(interfaces))
                {
                    var name = r.ReadString();
                    var p = r.ReadDictionaryOfStringToVariantValue();
                    if (name == "org.bluez.Adapter1") { adapter = true; powered = p.TryGetValue("Powered", out var on) && on.GetBool(); }
                    gatt |= name == "org.bluez.GattManager1";
                    advertising |= name == "org.bluez.LEAdvertisingManager1";
                }
                if (!adapter || found is not null) continue;
                if (!powered) why = Lang.T("蓝牙已关闭，请在系统设置里打开");
                else if (gatt && advertising) found = path;
                else why = Lang.T("这块蓝牙网卡不支持被手表连接");
            }
            return (found, why);
        });
    }

    Task Call(string path, string iface, string method, string what, bool options = true)
    {
        using var w = bus!.GetMessageWriter();
        w.WriteMethodCallHeader(Service, path, iface, method, options ? "oa{sv}" : "o");
        w.WriteObjectPath(what);
        if (options) w.WriteDictionary(Array.Empty<KeyValuePair<string, VariantValue>>());
        return bus.CallMethodAsync(w.CreateMessage());
    }

    void Gone(string central)
    {
        lock (gate) if (!centrals.Remove(central)) return;
        server.Closed(central);
    }

    /// The registration is no longer valid, and nobody is connected through it.
    void Forget()
    {
        registered = null;
        string[] all;
        lock (gate) { all = [.. centrals]; centrals.Clear(); }
        foreach (var c in all) server.Closed(c);
    }

    void Drop() { Forget(); bus?.Dispose(); bus = null; }

    public void Dispose() { stop.Cancel(); Drop(); }

    // ---- what BlueZ asks us

    public string Path => Root;
    public bool HandlesChildPaths => true;

    public ValueTask HandleMethodAsync(MethodContext c)
    {
        var q = c.Request;
        var path = q.PathAsString!;
        switch (q.InterfaceAsString, q.MemberAsString)
        {
            case (ObjectManager, "GetManagedObjects") when path == Root:
            {
                using var w = c.CreateReplyWriter("a{oa{sa{sv}}}");
                var objects = w.WriteDictionaryStart();
                foreach (var o in characteristics.Select(x => x.Path).Prepend(GattService))
                {
                    w.WriteDictionaryEntryStart();
                    w.WriteObjectPath(o);
                    var interfaces = w.WriteDictionaryStart();
                    w.WriteDictionaryEntryStart();
                    var (name, all) = Describe(o)!.Value;
                    w.WriteString(name);
                    w.WriteDictionary(all);
                    w.WriteDictionaryEnd(interfaces);
                }
                w.WriteDictionaryEnd(objects);
                c.Reply(w.CreateMessage());
                break;
            }
            case (Properties, "GetAll") when Describe(path) is { } d:
            {
                using var w = c.CreateReplyWriter("a{sv}");
                w.WriteDictionary(d.All);
                c.Reply(w.CreateMessage());
                break;
            }
            case ("org.bluez.GattCharacteristic1", "ReadValue") when characteristics.FirstOrDefault(x => x.Path == path) is { Read: { } read }:
            {
                var r = q.GetBodyReader();
                var (central, offset) = Options(r.ReadDictionaryOfStringToVariantValue());
                var value = read(central);
                using var w = c.CreateReplyWriter("ay");
                w.WriteArray(value.AsSpan(Math.Min(offset, value.Length)));
                c.Reply(w.CreateMessage());
                break;
            }
            case ("org.bluez.GattCharacteristic1", "WriteValue") when characteristics.FirstOrDefault(x => x.Path == path) is { } to:
            {
                var r = q.GetBodyReader();
                var value = r.ReadArrayOfByte();
                var (central, offset) = Options(r.ReadDictionaryOfStringToVariantValue());
                if (offset == 0) to.Write(central, value);
                if (c.NoReplyExpected) break;
                using var w = c.CreateReplyWriter(null!);
                c.Reply(w.CreateMessage());
                break;
            }
            case ("org.bluez.LEAdvertisement1", "Release"):
                // Bluetooth went away; the next look starts again.
                registered = null;
                if (!c.NoReplyExpected) { using var w = c.CreateReplyWriter(null!); c.Reply(w.CreateMessage()); }
                break;
            default:
                c.ReplyUnknownMethodError();
                break;
        }
        return default;
    }

    (string Central, int Offset) Options(Dictionary<string, VariantValue> o)
    {
        var central = o.TryGetValue("device", out var d) ? d.GetObjectPathAsString() : "";
        lock (gate) centrals.Add(central);
        return (central, o.TryGetValue("offset", out var at) ? at.GetUInt16() : 0);
    }

    (string Interface, Dictionary<string, VariantValue> All)? Describe(string path)
    {
        if (path == Advert) return ("org.bluez.LEAdvertisement1", new()
        {
            ["Type"] = "peripheral",
            // Without it some devices pass over the advertisement.
            ["Discoverable"] = true,
            ["ServiceUUIDs"] = VariantValue.Array(new[] { Protocol.Service.ToString() }),
        });
        if (path == GattService) return ("org.bluez.GattService1", new() { ["UUID"] = Protocol.Service.ToString(), ["Primary"] = true });
        if (characteristics.FirstOrDefault(x => x.Path == path) is not { } ch) return null;
        return ("org.bluez.GattCharacteristic1", new()
        {
            ["UUID"] = ch.Id.ToString(), ["Service"] = new ObjectPath(GattService), ["Flags"] = VariantValue.Array(ch.Flags),
        });
    }
}
