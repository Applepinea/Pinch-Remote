using System.Runtime.Versioning;
using Windows.Devices.Bluetooth;

namespace PinchRemote;

/// Keeps the connection to one watch at the shortest interval both sides accept.
/// Does nothing before Windows 11, which cannot ask for it.
sealed class FastLink : IDisposable
{
    readonly BluetoothLEDevice device;
    IDisposable? request;

    [SupportedOSPlatformGuard("windows10.0.22000.0")]
    static bool Supported => OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000);

    public FastLink(BluetoothLEDevice device)
    {
        this.device = device;
        if (Supported) device.ConnectionParametersChanged += (_, _) => Log.Add($"蓝牙间隔：{Interval} 毫秒");
    }

    public double Interval
    {
        get { try { return !Supported ? 0 : device.GetConnectionParameters().ConnectionInterval * 1.25; } catch (Exception) { return 0; } }
    }

    public void Set(bool on)
    {
        request?.Dispose();
        request = null;
        if (!on || !Supported) return;
        var r = device.RequestPreferredConnectionParameters(BluetoothLEPreferredConnectionParameters.ThroughputOptimized);
        request = r;
        Log.Add($"请求更快的蓝牙：{r.Status}，现在 {Interval} 毫秒");
    }

    public void Dispose() { request?.Dispose(); device.Dispose(); }
}
