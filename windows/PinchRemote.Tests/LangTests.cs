using System.Runtime.CompilerServices;
using System.Text.RegularExpressions;
using PinchRemote.Core;
using Xunit;

namespace PinchRemote.Tests;

/// Lang.Current belongs to the whole program, so these do not run beside other tests.
[CollectionDefinition("language", DisableParallelization = true)] public class Alone;

[Collection("language")]
public sealed partial class LangTests : IDisposable
{
    static readonly string[] others = ["zh-Hant", "en", "ja"];
    static string Here([CallerFilePath] string at = "") => Path.Combine(Path.GetDirectoryName(at)!, "..");

    public void Dispose() => Lang.Current = Lang.Source;

    [GeneratedRegex("[\u3000-\u9fff\uff00-\uffef]")] private static partial Regex Chinese();
    [GeneratedRegex("""(\$?)"((?:[^"\\\n]|\\.)*)["]""")] private static partial Regex Literal();
    [GeneratedRegex("""\{\d(:[^}]*)?\}""")] private static partial Regex Hole();

    [Fact] public void Every_text_in_the_program_is_translated()
    {
        var missing = new List<string>();
        foreach (var file in new[] { "PinchRemote", "PinchRemote.Core", "../desktop/Common", "../desktop/Linux", "../desktop/Mac" }.SelectMany(d => Directory.GetFiles(Path.Combine(Here(), d), "*.cs")))
        {
            if (Path.GetFileName(file) == "SelfTest.cs") continue;
            foreach (Match m in Literal().Matches(File.ReadAllText(file)))
                if (Chinese().IsMatch(m.Groups[2].Value) && (m.Groups[1].Length > 0 || !Lang.Table.ContainsKey(Regex.Unescape(m.Groups[2].Value))))
                    missing.Add($"{Path.GetFileName(file)}: {m.Value}");
        }
        Assert.Empty(missing);
    }

    [Fact] public void Every_text_on_the_page_is_translated()
    {
        var page = File.ReadAllText(Path.Combine(Here(), "PinchRemote", "index.html"));
        var (body, script) = (page.IndexOf("</style>", StringComparison.Ordinal), page.IndexOf("<script>", StringComparison.Ordinal));
        var texts = Regex.Matches(page[body..script], """>([^<>]+)<|(?:title|aria-label)="([^"]+)["]""").Select(m => (m.Groups[1].Value + m.Groups[2].Value).Trim())
            .Concat(Regex.Matches(page[script..], "tr\\('([^']*)'").Select(m => m.Groups[1].Value));
        Assert.DoesNotContain(texts, t => Chinese().IsMatch(t) && !Lang.Table.ContainsKey(t));
        // In the script nothing Chinese may stand outside tr('…').
        var rest = Regex.Replace(Regex.Replace(page[script..], "tr\\('[^']*'", ""), "(?m)^\\s*//.*$", "");
        Assert.DoesNotMatch(Chinese(), rest);
    }

    [Fact] public void Translations_are_complete_and_take_the_same_values()
    {
        static string[] Holes(string s) => [.. Hole().Matches(s).Select(m => m.Value).Order()];
        foreach (var (text, all) in Lang.Table)
        {
            Assert.Equal(others.Order(), all.Keys.Order());
            foreach (var t in all.Values) { Assert.NotEqual("", t.Trim()); Assert.Equal(Holes(text), Holes(t)); }
        }
    }

    [Theory]
    [InlineData("zh-Hans", "zh-CN")]
    [InlineData("zh-Hans", "zh-Hans-HK")]
    [InlineData("zh-Hans", "zh-SG", "en-US")]
    [InlineData("zh-Hant", "zh-TW")]
    [InlineData("zh-Hant", "zh-Hant-HK", "en-US")]
    [InlineData("ja", "ja-JP")]
    [InlineData("ja", "fr-FR", "ja-JP", "en-US")]
    [InlineData("en", "en-GB", "zh-CN")]
    [InlineData("en", "fr-FR")]
    [InlineData("en")]
    public void The_language_follows_windows_and_falls_back_to_english(string want, params string[] wanted) =>
        Assert.Equal(want, Lang.Choose(wanted));

    [Fact] public void Windows_says_which_language_it_is_in()
    {
        if (OperatingSystem.IsWindows()) Assert.Matches("^[a-zA-Z]{2,3}(-|$)", Lang.OfWindows()[0]);
        else Assert.Empty(Lang.OfWindows());
    }

    [Theory]
    [InlineData("zh-Hans", "zh_CN.UTF-8", null)]
    [InlineData("zh-Hant", "zh_TW.UTF-8", null)]
    [InlineData("ja", "ja_JP.UTF-8", "")]
    [InlineData("ja", "en_US.UTF-8", "fr:ja:en")]
    [InlineData("en", "de_DE.UTF-8@euro", null)]
    [InlineData("en", "C.UTF-8", "ja")]
    [InlineData("en", null, null)]
    public void The_language_follows_linux(string want, string? lang, string? list) =>
        Assert.Equal(want, Lang.Choose(Lang.OfLinux(v => v switch { "LANG" => lang, "LANGUAGE" => list, _ => null })));

    /// The page shows what is wrong in large letters and what to do below it.
    [Fact] public void What_stands_in_the_way_has_two_parts_in_every_language()
    {
        foreach (var (text, all) in Lang.Table.Where(t => t.Key.StartsWith("还不能按键，", StringComparison.Ordinal)))
            foreach (var l in others)
            {
                var at = all[l].IndexOf(Lang.In(l, "，"), StringComparison.Ordinal);
                Assert.True(at > 0 && at < all[l].Length - 5, $"{l}: {text}");
            }
    }

    [Fact] public void Names_logs_and_the_page_change_with_the_language()
    {
        Assert.Equal(("鼠标左键", "左键", "手柄 A"), (KeyCodes.Name(0x101), KeyCodes.Brief(0x101), KeyCodes.Name(0x201)));
        Assert.Contains("<html lang=\"zh-Hans\">", Web.Html());
        Lang.Current = "en";
        Assert.Equal(("Left click", "Left click", "Gamepad A"), (KeyCodes.Name(0x101), KeyCodes.Brief(0x101), KeyCodes.Name(0x201)));
        Assert.Equal("Paired: Anna", Lang.T("已配对：{0}", "Anna"));
        Assert.Contains("<html lang=\"en\">", Web.Html());
        Assert.Contains("\"Receiver\"", Web.Html());
    }

    [Fact] public void Recordings_read_the_same_in_every_language()
    {
        var server = new LinkServer(new InputEngine(new Keys(), () => 0), new Store(), () => 0);
        string kept = "", shown = "";
        server.Pinched += t => kept = t;
        server.Log += t => shown = t;
        var w = new Watch(server);
        server.OpenPairing();
        Assert.True(w.Pair());
        w.Hello();
        Lang.Current = "en";
        w.Raw(FrameType.Note, 1, 0, 0x2C, 1, 0, 0, 0, 0, 0, 0, 0, 0);
        Assert.Equal("捏合 单击 力度 0.30", kept);
        Assert.Equal("Pinch: single, strength 0.30", shown);
    }
}
