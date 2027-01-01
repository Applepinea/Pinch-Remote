using Microsoft.Win32;
using PinchRemote.Core;

namespace PinchRemote;

/// Starting with Windows, for this user only. Off until asked for.
static class Autostart
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run", Name = "PinchRemote";
    static string Command => $"\"{Environment.ProcessPath}\"";

    public static bool On
    {
        get { using var k = Registry.CurrentUser.OpenSubKey(Key); return k?.GetValue(Name) is string; }
        set
        {
            try
            {
                using var k = Registry.CurrentUser.CreateSubKey(Key);
                if (value) k.SetValue(Name, Command); else k.DeleteValue(Name, false);
            }
            catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or IOException)
            {
                Log.Add(Lang.T("开机自启没有改成：{0}", e.Message));
            }
        }
    }

    /// The program may have been moved or replaced by a newer one in another folder.
    public static void Follow() { if (On) On = true; }
}
