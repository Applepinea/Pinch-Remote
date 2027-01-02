using Foundation;
using PinchRemote.Core;

namespace PinchRemote;

/// Starting after login, for this user only. Off until asked for.
static class Autostart
{
    static readonly string file = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Library/LaunchAgents/app.pinchremote.mac.plist");

    public static bool On
    {
        get => File.Exists(file);
        set
        {
            try
            {
                if (!value) { File.Delete(file); return; }
                Directory.CreateDirectory(Path.GetDirectoryName(file)!);
                var app = System.Security.SecurityElement.Escape(NSBundle.MainBundle.BundlePath);
                File.WriteAllText(file, $"""
                    <?xml version="1.0" encoding="UTF-8"?>
                    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                    <plist version="1.0"><dict>
                      <key>Label</key><string>app.pinchremote.mac</string>
                      <key>ProgramArguments</key><array><string>/usr/bin/open</string><string>{app}</string><string>--args</string><string>quiet</string></array>
                      <key>RunAtLoad</key><true/>
                    </dict></plist>
                    """);
            }
            catch (Exception e) when (e is UnauthorizedAccessException or IOException) { Log.Add(Lang.T("开机自启没有改成：{0}", e.Message)); }
        }
    }

    /// The program may have been moved or replaced by a newer one in another folder.
    public static void Follow() { if (On) On = true; }
}
