using PinchRemote.Core;

namespace PinchRemote;

/// Starting with the desktop, for this user only. Off until asked for.
static class Autostart
{
    static readonly string file = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData, Environment.SpecialFolderOption.DoNotVerify), "autostart", "pinch-remote.desktop");

    /// Inside quotes, and with % doubled, as desktop files want it.
    static string Quoted(string path) =>
        "\"" + path.Replace("\\", "\\\\\\\\").Replace("\"", "\\\\\"").Replace("`", "\\\\`").Replace("$", "\\\\$").Replace("%", "%%") + "\"";

    public static bool On
    {
        get => File.Exists(file);
        set
        {
            try
            {
                if (!value) { File.Delete(file); return; }
                Directory.CreateDirectory(Path.GetDirectoryName(file)!);
                File.WriteAllText(file, $"[Desktop Entry]\nType=Application\nName=Pinch Remote\nExec={Quoted(Environment.ProcessPath!)} quiet\nX-GNOME-Autostart-enabled=true\n");
            }
            catch (Exception e) when (e is UnauthorizedAccessException or IOException) { Log.Add(Lang.T("开机自启没有改成：{0}", e.Message)); }
        }
    }

    /// The program may have been moved or replaced by a newer one in another folder.
    public static void Follow() { if (On) On = true; }
}
