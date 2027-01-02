using System.Diagnostics;
using PinchRemote.Core;

namespace PinchRemote;

/// A second copy of this program that only remembers which keys are down. If the main
/// program is killed the pipe closes and the guard releases them.
sealed class Guard : IDisposable
{
    readonly Lock gate = new();
    Process? process;

    public Guard() => Start();

    void Start()
    {
        process = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "guard")
        {
            RedirectStandardInput = true,
            UseShellExecute = false,
        });
    }

    public void Report(ushort[] down)
    {
        lock (gate)
        {
            for (var attempt = 0; attempt < 2; attempt++)
            {
                try
                {
                    process!.StandardInput.WriteLine(string.Join(' ', down));
                    process.StandardInput.Flush();
                    return;
                }
                catch (Exception e) when (e is IOException or InvalidOperationException)
                {
                    Log.Add(Lang.T("防卡键守护已重启"));
                    Start();
                }
            }
        }
    }

    public void Dispose()
    {
        lock (gate)
        {
            try { process?.StandardInput.Close(); } catch (IOException) { }
            process?.WaitForExit(1000);
            process?.Dispose();
        }
    }

    public static void Run(Action<ushort> release)
    {
        ushort[] down = [];
        try
        {
            using var input = new StreamReader(Console.OpenStandardInput());
            while (input.ReadLine() is { } line)
                down = [.. line.Split(' ', StringSplitOptions.RemoveEmptyEntries).Select(ushort.Parse)];
        }
        catch (Exception e) when (e is IOException or FormatException) { }
        foreach (var k in down.Where(k => !KeyCodes.IsPad(k))) release(k);
    }
}
