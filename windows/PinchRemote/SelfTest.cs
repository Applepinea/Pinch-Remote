using System.Diagnostics;
using PinchRemote.Core;

namespace PinchRemote;

/// Checks this PC without a watch: `PinchRemote.exe selftest <report file>`.
/// Uses only Shift, which does nothing on its own.
static class SelfTest
{
    const ushort Shift = 0x10;

    sealed class Steps : IInputSink
    {
        public readonly List<double> At = [];
        public void Set(ushort key, bool down) { }
        public void Move(int dx, int dy) => At.Add(Stopwatch.GetTimestamp() * 1000.0 / Stopwatch.Frequency);
        public void Scroll(int delta) { }
        public void ScrollSideways(int delta) { }
        public void Stick(int side, short x, short y) { }
    }

    /// Opens the real window for a moment and keeps a picture of it.
    static bool Window(InputEngine engine, string png)
    {
        var ok = false;
        var ui = new Thread(() =>
        {
            ApplicationConfiguration.Initialize();
            var server = new LinkServer(engine, new None(), Ticker.Now);
            var form = new MainForm(new Panel(server, engine, new DeviceStore(), new Activity(server, engine, () => "自检"),
                new Pointing(engine, server), new Recorder(server), () => { }, () => { }, () => false, _ => { }));
            form.Shown += async (_, _) =>
            {
                try
                {
                    ok = await form.Opened.WaitAsync(TimeSpan.FromSeconds(20));
                    await Task.Delay(700);
                    if (ok) await form.Picture(png);
                }
                catch (Exception e) { Log.Add($"自检窗口：{e.Message}"); ok = false; }
                form.Close();
            };
            Application.Run(form);
        });
        ui.SetApartmentState(ApartmentState.STA);
        ui.Start();
        ui.Join();
        return ok;
    }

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
            engine.Tick();
            Thread.Sleep(50);
            engine.Tick();
            Thread.Sleep(20);
            Check("pointer moves", Cursor.Position != before);
            Cursor.Position = before;

            var steps = new Steps();
            var smooth = new InputEngine(steps, Ticker.Now);
            using (new Ticker(smooth))
            {
                // Four steps every 40 ms on average, up to 15 ms late, like the radio.
                var start = Ticker.Now();
                for (var i = 1; i <= 25; i++)
                {
                    smooth.Move([(1, 0), (1, 0), (1, 0), (1, 0)]);
                    while (Ticker.Now() < start + 40 * i) Thread.Sleep(1);
                }
                Thread.Sleep(200);
            }
            var gaps = steps.At.Zip(steps.At.Skip(1), (a, b) => b - a).Order().ToArray();
            Check($"pointer plays evenly: {steps.At.Count} steps, middle gap {gaps[gaps.Length / 2]:0.0} ms, 95% under {gaps[gaps.Length * 95 / 100]:0.0} ms",
                gaps[gaps.Length / 2] < 13 && gaps[gaps.Length * 95 / 100] < 25);
            Check("window shows the page", Window(engine, report + ".png"));

            using (var pad = new Gamepad()) Check("virtual gamepad", pad.Plug());

            // Fails while the program itself is running, which holds the radio.
            using var radio = new Radio(new(engine, new None(), () => 0));
            var state = radio.Advertise().GetAwaiter().GetResult();
            Check($"bluetooth: {state}", state == Lang.T("等待手表连接"));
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
        public void ScrollSideways(int delta) => WindowsInput.ScrollSideways(delta);
        public void Stick(int side, short x, short y) { }
    }

    sealed class None : IDeviceStore
    {
        public IReadOnlyList<PairedDevice> All => [];
        public void Save(PairedDevice device) { }
        public void Remove(string id) { }
    }
}
