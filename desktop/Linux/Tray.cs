using System.Buffers.Binary;
using PinchRemote.Core;
using Tmds.DBus.Protocol;

namespace PinchRemote;

/// Tray icon the way KDE, and GNOME with the AppIndicator extension, understand it.
/// Without such a tray the program works all the same; starting it once more opens the page.
sealed class Tray : IPathMethodHandler, IDisposable
{
    const string Watcher = "org.kde.StatusNotifierWatcher", Item = "org.kde.StatusNotifierItem", Menu = "com.canonical.dbusmenu",
        Properties = "org.freedesktop.DBus.Properties", Root = "/StatusNotifierItem", MenuPath = Root + "/Menu";

    readonly DBusConnection bus;
    readonly (string Label, Action Act)[] items;
    readonly Func<bool> paused;
    readonly CancellationTokenSource stop = new();
    string state = "";
    uint color = 0xFF808080, revision = 1;

    public Tray(Func<bool> paused, params (string, Action)[] items)
    {
        (this.paused, this.items) = (paused, items);
        bus = new(DBusAddress.Session ?? throw new InvalidOperationException(Lang.T("没有桌面会话")));
    }

    public async Task Start()
    {
        await bus.ConnectAsync();
        bus.AddMethodHandler(this);
        _ = Task.Run(async () =>
        {
            // The tray may start after us, or start again.
            string? known = null;
            while (!stop.IsCancellationRequested)
            {
                try
                {
                    var owner = await Bluez.OwnerOf(bus, Watcher);
                    if (owner is not null && owner != known) await Register();
                    known = owner;
                    await Task.Delay(3000, stop.Token);
                }
                catch (DBusErrorReplyException) { known = null; await Task.Delay(3000); }
                catch (Exception e) when (e is OperationCanceledException or DBusExceptionBase or ObjectDisposedException) { return; }
            }
        });
    }

    Task Register()
    {
        using var w = bus.GetMessageWriter();
        w.WriteMethodCallHeader(Watcher, "/StatusNotifierWatcher", Watcher, "RegisterStatusNotifierItem", "s");
        w.WriteString(bus.UniqueName!);
        return bus.CallMethodAsync(w.CreateMessage());
    }

    public void Show(string state, uint color)
    {
        (this.state, this.color) = (state, color);
        revision++;
        foreach (var signal in new[] { "NewIcon", "NewToolTip" })
        {
            using var w = bus.GetMessageWriter();
            w.WriteSignalHeader(null!, Root, Item, signal, null!);
            bus.TrySendMessage(w.CreateMessage());
        }
        using var l = bus.GetMessageWriter();
        l.WriteSignalHeader(null!, MenuPath, Menu, "LayoutUpdated", "ui");
        l.WriteUInt32(revision);
        l.WriteInt32(0);
        bus.TrySendMessage(l.CreateMessage());
    }

    /// The same lamp as on Windows: 32 x 32, alpha, red, green, blue.
    static byte[] Draw(uint lamp)
    {
        var d = new byte[32 * 32 * 4];
        for (var y = 0; y < 32; y++)
            for (var x = 0; x < 32; x++)
            {
                var r = Math.Sqrt((x - 15.5) * (x - 15.5) + (y - 15.5) * (y - 15.5));
                var c = r < 6.5 ? lamp : r < 13 ? 0xFF28282A : r < 15 ? 0xFF969696 : 0;
                BinaryPrimitives.WriteUInt32BigEndian(d.AsSpan((y * 32 + x) * 4), c);
            }
        return d;
    }

    Dictionary<string, VariantValue> Describe() => new()
    {
        ["Category"] = "ApplicationStatus", ["Id"] = "pinch-remote", ["Title"] = "Pinch Remote", ["Status"] = "Active",
        ["WindowId"] = 0, ["IconName"] = "", ["ItemIsMenu"] = false, ["Menu"] = new ObjectPath(MenuPath),
    };

    void WritePixmap(ref MessageWriter w)
    {
        var a = w.WriteArrayStart(DBusType.Struct);
        w.WriteStructureStart();
        w.WriteInt32(32);
        w.WriteInt32(32);
        w.WriteArray(Draw(color));
        w.WriteArrayEnd(a);
    }

    void WriteSpecial(ref MessageWriter w, string name)
    {
        if (name == "IconPixmap") { w.WriteSignature("a(iiay)"); WritePixmap(ref w); return; }
        w.WriteSignature("(sa(iiay)ss)");
        w.WriteStructureStart();
        w.WriteString("");
        w.WriteArrayEnd(w.WriteArrayStart(DBusType.Struct));
        w.WriteString("Pinch Remote");
        w.WriteString(state);
    }

    // ---- menu: 0 is the root, 1 the state, then the items

    Dictionary<string, VariantValue> Entry(int id)
    {
        if (id == 0) return new() { ["children-display"] = "submenu" };
        if (id == 1) return new() { ["label"] = state.Replace("_", "__"), ["enabled"] = false };
        var d = new Dictionary<string, VariantValue> { ["label"] = items[id - 2].Label };
        if (items[id - 2].Label == Lang.T("暂停控制")) { d["toggle-type"] = "checkmark"; d["toggle-state"] = paused() ? 1 : 0; }
        return d;
    }

    void WriteLayout(ref MessageWriter w, int id, bool children)
    {
        w.WriteStructureStart();
        w.WriteInt32(id);
        w.WriteDictionary(Entry(id));
        var a = w.WriteArrayStart(DBusType.Variant);
        if (id == 0 && children)
            for (var i = 1; i < items.Length + 2; i++) { w.WriteSignature("(ia{sv}av)"); WriteLayout(ref w, i, false); }
        w.WriteArrayEnd(a);
    }

    public string Path => Root;
    public bool HandlesChildPaths => true;

    public ValueTask HandleMethodAsync(MethodContext c)
    {
        var q = c.Request;
        var r = q.GetBodyReader();
        switch (q.InterfaceAsString, q.MemberAsString)
        {
            case (Properties, "GetAll") when r.ReadString() == Item:
            {
                var w = c.CreateReplyWriter("a{sv}");
                var all = w.WriteDictionaryStart();
                foreach (var (k, v) in Describe()) { w.WriteDictionaryEntryStart(); w.WriteString(k); w.WriteVariant(v); }
                foreach (var k in new[] { "IconPixmap", "ToolTip" }) { w.WriteDictionaryEntryStart(); w.WriteString(k); WriteSpecial(ref w, k); }
                w.WriteDictionaryEnd(all);
                c.Reply(w.CreateMessage());
                w.Dispose();
                break;
            }
            case (Properties, "GetAll"):
            {
                using var w = c.CreateReplyWriter("a{sv}");
                w.WriteDictionary(new Dictionary<string, VariantValue> { ["Version"] = 3u, ["Status"] = "normal", ["TextDirection"] = "ltr" });
                c.Reply(w.CreateMessage());
                break;
            }
            case (Properties, "Get"):
            {
                r.ReadString();
                var name = r.ReadString();
                var w = c.CreateReplyWriter("v");
                if (name is "IconPixmap" or "ToolTip") WriteSpecial(ref w, name);
                else if (Describe().TryGetValue(name, out var v)) w.WriteVariant(v);
                else if (name == "Version") w.WriteVariantUInt32(3);
                else { w.Dispose(); c.ReplyError("org.freedesktop.DBus.Error.UnknownProperty", name); break; }
                c.Reply(w.CreateMessage());
                w.Dispose();
                break;
            }
            case (Item, "Activate"):
                Done(c);
                items[0].Act();
                break;
            case (Item, _):
                Done(c);
                break;
            case (Menu, "GetLayout"):
            {
                var parent = r.ReadInt32();
                var depth = r.ReadInt32();
                if (parent < 0 || parent >= items.Length + 2) { c.ReplyError("org.freedesktop.DBus.Error.InvalidArgs", "id"); break; }
                var w = c.CreateReplyWriter("u(ia{sv}av)");
                w.WriteUInt32(revision);
                WriteLayout(ref w, parent, depth != 0);
                c.Reply(w.CreateMessage());
                w.Dispose();
                break;
            }
            case (Menu, "GetGroupProperties"):
            {
                var ids = r.ReadArrayOfInt32();
                if (ids.Length == 0) ids = [.. Enumerable.Range(0, items.Length + 2)];
                using var w = c.CreateReplyWriter("a(ia{sv})");
                var a = w.WriteArrayStart(DBusType.Struct);
                foreach (var id in ids.Where(i => i >= 0 && i < items.Length + 2)) { w.WriteStructureStart(); w.WriteInt32(id); w.WriteDictionary(Entry(id)); }
                w.WriteArrayEnd(a);
                c.Reply(w.CreateMessage());
                break;
            }
            case (Menu, "Event"):
            {
                var id = r.ReadInt32();
                var what = r.ReadString();
                Done(c);
                if (what == "clicked" && id >= 2 && id < items.Length + 2) items[id - 2].Act();
                break;
            }
            case (Menu, "AboutToShow"):
            {
                using var w = c.CreateReplyWriter("b");
                w.WriteBool(false);
                c.Reply(w.CreateMessage());
                break;
            }
            default:
                c.ReplyUnknownMethodError();
                break;
        }
        return default;
    }

    static void Done(MethodContext c)
    {
        if (c.NoReplyExpected) return;
        using var w = c.CreateReplyWriter(null!);
        c.Reply(w.CreateMessage());
    }

    public void Dispose() { stop.Cancel(); bus.Dispose(); }
}
