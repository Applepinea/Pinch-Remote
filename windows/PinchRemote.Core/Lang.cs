using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace PinchRemote.Core;

/// Texts people see, in the language of their computer. The Chinese text in the code is also the
/// key into strings.json. Nothing stored, sent or compared may go through here.
public static class Lang
{
    /// The language the keys are written in.
    public const string Source = "zh-Hans";
    static readonly string[] known = [Source, "zh-Hant", "en", "ja"];
    public static readonly IReadOnlyDictionary<string, Dictionary<string, string>> Table = Load();

    /// Set once, when the program starts.
    public static string Current { get; set; } = Source;

    static Dictionary<string, Dictionary<string, string>> Load()
    {
        using var s = typeof(Lang).Assembly.GetManifestResourceStream("strings.json")!;
        return JsonSerializer.Deserialize<Dictionary<string, Dictionary<string, string>>>(s)!;
    }

    public static string T(string text, params object?[] args) => In(Current, text, args);

    public static string In(string language, string text, params object?[] args)
    {
        if (Table.TryGetValue(text, out var all) && all.TryGetValue(language, out var other)) text = other;
        return args.Length == 0 ? text : string.Format(CultureInfo.InvariantCulture, text, args);
    }

    /// For the page, which looks texts up by itself.
    public static string Json() => JsonSerializer.Serialize(
        Table.Where(t => t.Value.ContainsKey(Current)).ToDictionary(t => t.Key, t => t.Value[Current]));

    /// The first wanted language there is a translation for, otherwise English.
    public static string Choose(IEnumerable<string> wanted) => wanted.Select(Match).FirstOrDefault(l => l is not null) ?? "en";

    static string? Match(string tag)
    {
        var parts = tag.Split('-');
        bool Has(params string[] any) => parts.Skip(1).Any(p => any.Contains(p, StringComparer.OrdinalIgnoreCase));
        if (!parts[0].Equals("zh", StringComparison.OrdinalIgnoreCase))
            return known.FirstOrDefault(l => l.Equals(parts[0], StringComparison.OrdinalIgnoreCase));
        return Has("Hans") ? Source : Has("Hant", "CHT", "TW", "HK", "MO") ? "zh-Hant" : Source;
    }

    /// The display languages of this Windows user, favourite first. Asked of Windows itself,
    /// because the program runs without .NET's own language data.
    public static string[] OfWindows()
    {
        const uint names = 8;
        uint size = 0;
        if (!OperatingSystem.IsWindows() || !GetUserPreferredUILanguages(names, out _, null, ref size)) return [];
        var list = new char[size];
        return GetUserPreferredUILanguages(names, out _, list, ref size)
            ? new string(list).Split('\0', StringSplitOptions.RemoveEmptyEntries) : [];
    }

    /// The same from the environment of a Linux session. Like other programs there, it takes the
    /// list in LANGUAGE only when a language is set at all.
    public static string[] OfLinux(Func<string, string?> variable)
    {
        string? Get(string name) => variable(name) is { Length: > 0 } v ? v : null;
        var one = (Get("LC_ALL") ?? Get("LC_MESSAGES") ?? Get("LANG") ?? "C").Split('.', '@')[0];
        if (one is "C" or "POSIX") return [];
        return [.. (Get("LANGUAGE") ?? one).Split(':', StringSplitOptions.RemoveEmptyEntries).Append(one).Select(l => l.Split('.', '@')[0].Replace('_', '-'))];
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool GetUserPreferredUILanguages(uint flags, out uint count, [Out] char[]? list, ref uint size);
}
