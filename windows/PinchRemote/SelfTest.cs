using System.Diagnostics;
using PinchRemote.Core;

namespace PinchRemote;

/// Checks this PC without a watch: `PinchRemote.exe selftest <report file>`.
/// Uses only Shift, which does nothing on its own.
static class SelfTest
{
    const ushort Shift = 0x10;

    public static int Run(string report)
    {
        var lines = new List<string>();
        var failed = 0;
        void Check(string name, bool ok) { lines.Add($"{(ok ? "ok  " : "FAIL")} {name}"); if (!ok) failed++; }

        try
        {
            var engine = new InputEngine(new Keys(), () => Environment.TickCount64);
            engine.SetHeld([Shift]);
            Thread.Sleep(50);
            Check("key goes down", WindowsInput.IsDown(Shift));
            engine.Paused = true;
            Thread.Sleep(50);
            Check("pause releases it", !WindowsInput.IsDown(Shift));

            using (var p = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "guard") { RedirectStandardInput = true, UseShellExecute = false })!)
            {
                p.StandardInput.WriteLine(Shift);
                p.StandardInput.Flush();
                WindowsInput.Set(Shift, true);
                Thread.Sleep(200);
                Check("guard leaves it alone while we live", WindowsInput.IsDown(Shift));
                p.StandardInput.Close();
                p.WaitForExit(3000);
                Thread.Sleep(50);
                Check("guard releases it when we die", !WindowsInput.IsDown(Shift));
            }

            var before = Cursor.Position;
            engine.Paused = false;
            engine.Move([(before.X > 100 ? -40 : 40, 0)]);
            Thread.Sleep(50);
            Check("pointer moves", Cursor.Position != before);
            Cursor.Position = before;

            using (var pad = new Gamepad()) Check("virtual gamepad", pad.Plug());

            using var radio = new Radio(new(engine, new None(), () => 0));
            var state = radio.Advertise().GetAwaiter().GetResult();
            Check($"bluetooth: {state}", state == "等待手表连接");
        }
        catch (Exception e) { Check(e.ToString(), false); }
        finally { WindowsInput.Set(Shift, false); }
        File.WriteAllLines(report, lines);
        return failed;
    }

    sealed class Keys : IInputSink
    {
        public void Set(ushort key, bool down) => WindowsInput.Set(key, down);
        public void Move(int dx, int dy) => WindowsInput.Move(dx, dy);
        public void Scroll(int delta) => WindowsInput.Scroll(delta);
        public void Stick(int side, short x, short y) { }
    }

    sealed class None : IDeviceStore
    {
        public IReadOnlyList<PairedDevice> All => [];
        public void Save(PairedDevice device) { }
        public void Remove(string id) { }
    }
}
