using AppKit;
using Foundation;
using PinchRemote;
using PinchRemote.Core;

Lang.Current = Lang.Choose(NSLocale.PreferredLanguages);

switch (args)
{
    case ["guard"]: Guard.Run(k => Output.Press(k, false)); return 0;
    case ["selftest", ..]: break;
}

NSApplication.Init();
NSApplication.SharedApplication.ActivationPolicy = NSApplicationActivationPolicy.Accessory;
NSApplication.SharedApplication.Delegate = args is ["selftest", var report] ? new SelfTest(report) : new MenuApp(args is ["quiet"]);
NSApplication.SharedApplication.Run();
return 0;
