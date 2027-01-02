using System.Diagnostics;
using PinchRemote.Core;

namespace PinchRemote;

/// `sudo PinchRemote setup`: lets whoever sits at this computer create virtual keyboards.
/// `sudo PinchRemote unsetup` takes it back.
static class Setup
{
    public const string Rule = "/etc/udev/rules.d/70-pinch-remote.rules";
    const string Module = "/etc/modules-load.d/pinch-remote.conf";

    public static int Run(bool add)
    {
        try
        {
            if (add)
            {
                File.WriteAllText(Rule, "KERNEL==\"uinput\", SUBSYSTEM==\"misc\", OPTIONS+=\"static_node=uinput\", TAG+=\"uaccess\"\n");
                Directory.CreateDirectory(Path.GetDirectoryName(Module)!);
                File.WriteAllText(Module, "uinput\n");
                Do("modprobe", "uinput");
            }
            else { File.Delete(Rule); File.Delete(Module); }
        }
        catch (UnauthorizedAccessException) { Console.Error.WriteLine(Lang.T("要加 sudo 运行。")); return 1; }
        catch (IOException e) { Console.Error.WriteLine(Lang.T("没有成功：{0}", e.Message)); return 1; }
        Do("udevadm", "control", "--reload");
        Do("udevadm", "trigger", "--name-match=uinput", "--settle");
        Console.WriteLine(add ? Lang.T("设置好了。正在运行的 Pinch Remote 会自动开始工作；如果没有，注销后重新登录。") : Lang.T("已经撤销。"));
        return 0;
    }

    static void Do(string name, params string[] args)
    {
        try { using var p = Process.Start(name, args); p.WaitForExit(10_000); }
        catch (System.ComponentModel.Win32Exception) { Console.Error.WriteLine(Lang.T("没有找到 {0}，跳过。", name)); }
    }
}
