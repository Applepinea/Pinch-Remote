using System.Security.Cryptography;
using System.Text.Json;
using PinchRemote.Core;

namespace PinchRemote;

/// Paired watches, encrypted for the current Windows user.
sealed class DeviceStore : IDeviceStore
{
    static readonly string file = Path.Combine(Log.Folder, "devices.dat");
    readonly Lock gate = new();
    List<PairedDevice> all = [];

    public DeviceStore()
    {
        if (!File.Exists(file)) return;
        try
        {
            all = JsonSerializer.Deserialize<List<PairedDevice>>(
                ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser)) ?? [];
        }
        catch (Exception e) when (e is CryptographicException or JsonException or IOException)
        {
            Log.Add(Lang.T("读不出已配对的手表，请重新配对"));
        }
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
            File.WriteAllBytes(temp, ProtectedData.Protect(JsonSerializer.SerializeToUtf8Bytes(next), null, DataProtectionScope.CurrentUser));
            File.Move(temp, file, true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Log.Add(Lang.T("配对没有存到磁盘：{0}", e.Message)); }
    }
}
