using System.Diagnostics;
using AppKit;
using CoreGraphics;
using Foundation;
using PinchRemote.Core;
using WebKit;

namespace PinchRemote;

/// Checks this Mac without a watch: `PinchRemote selftest <report file>`. Presses only Shift.
sealed class SelfTest(string report) : NSApplicationDelegate
{
    const ushort Shift = 0x10;
    readonly List<string> lines = [];

    void Check(string name, bool ok) { lines.Add($"{(ok ? "ok  " : "FAIL")} {name}"); File.WriteAllLines(report, lines); }

    public override async void DidFinishLaunching(NSNotification _)
    {
        try { await Run(); }
        catch (Exception e) { Check(e.ToString(), false); }
        File.WriteAllLines(report, lines);
        Environment.Exit(lines.Count(l => l.StartsWith("FAIL", StringComparison.Ordinal)));
    }

    async Task Run()
    {
        Check("shortcuts", Shortcuts.Translate([0x11, 0x43]).SequenceEqual(new ushort[] { 0x5B, 0x43 })
            && Shortcuts.Translate([0x10, 0x5B, 0x53]).SequenceEqual(new ushort[] { 0x10, 0x5B, 0x34 })
            && Shortcuts.Translate([0x11]).SequenceEqual(new ushort[] { 0x11 }));

        lines.Add($"     language: {Lang.Current}, of {string.Join(" ", NSLocale.PreferredLanguages)}");
        var trusted = Output.Trusted(false);
        lines.Add($"     may press keys: {trusted}");
        if (trusted)
        {
            var output = new Output();
            var engine = new InputEngine(output, Ticker.Now);
            engine.SetHeld([Shift]);
            await Task.Delay(100);
            Check("key goes down", Output.IsDown(Shift));
            engine.Paused = true;
            await Task.Delay(100);
            Check("pause releases it", !Output.IsDown(Shift));

            using (var p = Process.Start(new ProcessStartInfo(Environment.ProcessPath!, "guard") { RedirectStandardInput = true, UseShellExecute = false })!)
            {
                p.StandardInput.WriteLine(Shift);
                p.StandardInput.Flush();
                Output.Press(Shift, true);
                await Task.Delay(300);
                Check("guard leaves it alone while we live", Output.IsDown(Shift));
                p.StandardInput.Close();
                await p.WaitForExitAsync();
                await Task.Delay(100);
                Check("guard releases it when we die", !Output.IsDown(Shift));
                Output.Press(Shift, false);
            }

            var before = Output.Pointer;
            output.Move(before.X > 100 ? -40 : 40, 0);
            await Task.Delay(100);
            Check($"pointer moves: {before} to {Output.Pointer}", Math.Abs(Output.Pointer.X - before.X) is > 30 and < 50);
            output.Move(100_000, 0);
            await Task.Delay(100);
            var edge = Output.Pointer;
            Check($"pointer stays on the screen: {edge}", edge.X < 20_000);
            output.Move((int)(before.X - edge.X), 0);
        }

        // The real program, with its page in a real window.
        PageWindow? window = null;
        Shortcuts.Name();
        using var host = new Host(new Output(), s => new Radio(s), url => (window = new()).Show(url), Shortcuts.Translate);
        host.Open();
        var shown = false;
        for (var i = 0; i < 100 && !shown; i++)
        {
            await Task.Delay(100);
            var text = await window!.View.EvaluateJavaScriptAsync("document.getElementById('bpause') && !document.getElementById('bpause').hidden ? document.getElementById('state').textContent : ''");
            shown = text is NSString s && s.Length > 0 && s.ToString() != Lang.T("正在连接程序…");
        }
        Check("window shows the page with its controls", shown);
        await window!.View.EvaluateJavaScriptAsync("say('pause');0");
        await Task.Delay(700);
        Check("a button on the page works", host.Engine.Paused);
        host.TogglePause();
        await Task.Delay(3000);
        lines.Add($"     bluetooth: {host.State}");
        var picture = await window.View.TakeSnapshotAsync(new WKSnapshotConfiguration());
        using var bits = new NSBitmapImageRep(picture!.AsTiff()!);
        bits.RepresentationUsingTypeProperties(NSBitmapImageFileType.Png)!.Save(NSUrl.FromFilename(report + ".png"), true);
    }
}
