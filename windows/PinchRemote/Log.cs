namespace PinchRemote;

/// Recent lines for the window, and a small file for troubleshooting. No keys or addresses.
public static class Log
{
    public static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolderOption.DoNotVerify), "PinchRemote");
    static readonly string file = Path.Combine(Folder, "log.txt");
    static readonly Lock gate = new();
    static readonly Queue<string> recent = [];

    public static int Version { get; private set; }

    public static void Add(string text, bool keep = true)
    {
        lock (gate)
        {
            recent.Enqueue($"{DateTime.Now:HH:mm:ss}  {text}");
            while (recent.Count > 100) recent.Dequeue();
            Version++;
            if (!keep) return;
            try
            {
                Directory.CreateDirectory(Folder);
                if (File.Exists(file) && new FileInfo(file).Length > 1_000_000) File.Delete(file);
                File.AppendAllText(file, $"{DateTime.Now:yyyy-MM-dd HH:mm:ss.fff} {text}{Environment.NewLine}");
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    public static string[] Recent() { lock (gate) return [.. recent.Reverse()]; }
}
