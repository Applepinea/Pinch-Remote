using System.Text.Json;
using PinchRemote.Core;

namespace PinchRemote;

/// Paired watches, in a file that only this user can read.
sealed class DeviceStore : IDeviceStore
{
    static readonly string file = Path.Combine(Log.Folder, "devices.json");
    readonly Lock gate = new();
    List<PairedDevice> all = [];

    public DeviceStore()
    {
        if (!File.Exists(file)) return;
        try { all = JsonSerializer.Deserialize<List<PairedDevice>>(File.ReadAllBytes(file)) ?? []; }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { Log.Add(Lang.T("读不出已配对的手表，请重新配对")); }
    }

    public IReadOnlyList<PairedDevice> All { get { lock (gate) return [.. all]; } }
    public void Save(PairedDevice d) { lock (gate) Write([.. all.Where(x => x.Id != d.Id), d]); }
    public void Remove(string id) { lock (gate) Write([.. all.Where(x => x.Id != id)]); }

    void Write(List<PairedDevice> next)
    {
        all = next;
        try
        {
            Directory.CreateDirectory(Log.Folder);
            var temp = file + ".new";
            File.Delete(temp);
            using (var to = new FileStream(temp, new FileStreamOptions
            {
                Mode = FileMode.CreateNew, Access = FileAccess.Write, UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite,
            })) JsonSerializer.Serialize(to, next);
            File.Move(temp, file, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Add(Lang.T("配对没有存到磁盘：{0}", e.Message)); }
    }
}
