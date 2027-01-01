using System.Runtime.Versioning;
using PinchRemote.Core;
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
        if (Supported) device.ConnectionParametersChanged += (_, _) => Log.Add(Lang.T("蓝牙间隔：{0} 毫秒", Interval));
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
        Log.Add(Lang.T("请求更快的蓝牙：{0}，现在 {1} 毫秒", r.Status, Interval));
    }

    public void Dispose() { request?.Dispose(); device.Dispose(); }
}
