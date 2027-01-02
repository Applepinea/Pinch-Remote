using PinchRemote;
using PinchRemote.Core;

Lang.Current = Lang.Choose(Lang.OfWindows());

switch (args)
{
    case ["guard"]: Guard.Run(k => WindowsInput.Set(k, false)); return 0;
    case ["selftest", var report]: return SelfTest.Run(report);
}

using var only = new Mutex(true, @"Local\PinchRemote", out var first);
if (!first)
{
    MessageBox.Show(Lang.T("Pinch Remote 已经在运行，请看任务栏右下角的托盘图标。"), "Pinch Remote");
    return 0;
}

// WinForms needs a single-threaded apartment, which top-level statements do not give.
var ui = new Thread(() =>
{
    ApplicationConfiguration.Initialize();
    Application.Run(new TrayApp());
});
ui.SetApartmentState(ApartmentState.STA);
ui.Start();
ui.Join();
return 0;
