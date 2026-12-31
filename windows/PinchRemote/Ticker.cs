using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using PinchRemote.Core;

namespace PinchRemote;

/// Drives the engine. Ordinary timers wake every 15.6 ms, too coarse for a smooth pointer.
sealed class Ticker : IDisposable
{
    readonly IntPtr timer;
    volatile bool stop;
    readonly Thread thread;

    public static long Now() => Stopwatch.GetTimestamp() / (Stopwatch.Frequency / 1000);

    public Ticker(InputEngine engine)
    {
        const uint highResolution = 2, allAccess = 0x1F0003;
        timer = CreateWaitableTimerExW(0, null, highResolution, allAccess);
        if (timer == 0) timer = CreateWaitableTimerExW(0, null, 0, allAccess);
        if (timer == 0) throw new Win32Exception();
        thread = new(() =>
        {
            while (!stop)
            {
                long due = engine.Moving ? -40_000 : -100_000;  // 4 or 10 ms, in 100 ns
                if (SetWaitableTimer(timer, ref due, 0, 0, 0, false)) _ = WaitForSingleObject(timer, 100);
                else Thread.Sleep(10);
                engine.Tick();
            }
        }) { IsBackground = true, Priority = ThreadPriority.AboveNormal };
        thread.Start();
    }

    public void Dispose() { stop = true; thread.Join(500); CloseHandle(timer); }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateWaitableTimerExW(IntPtr security, string? name, uint flags, uint access);
    [DllImport("kernel32.dll")] static extern bool SetWaitableTimer(IntPtr timer, ref long due, int period, IntPtr routine, IntPtr arg, bool resume);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr handle, uint ms);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
}
