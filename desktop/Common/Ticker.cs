using System.Diagnostics;
using PinchRemote.Core;

namespace PinchRemote;

/// Drives the engine. Sleeping is precise enough here, unlike on Windows.
sealed class Ticker : IDisposable
{
    volatile bool stop;
    readonly Thread thread;

    public static long Now() => Stopwatch.GetTimestamp() / (Stopwatch.Frequency / 1000);

    public Ticker(InputEngine engine)
    {
        thread = new(() =>
        {
            while (!stop) { Thread.Sleep(engine.Moving ? 4 : 10); engine.Tick(); }
        }) { IsBackground = true, Priority = ThreadPriority.AboveNormal };
        thread.Start();
    }

    public void Dispose() { stop = true; thread.Join(500); }
}
