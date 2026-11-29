using System.Globalization;

namespace QuotaPilotTray.Core;

/// <summary>String tables per language, English as the fallback.</summary>
public sealed class Loc
{
    public string Language { get; }
    public Loc(string language) { Language = Tables.ContainsKey(language) ? language : "en"; }

    /// <summary>
    /// The language for a culture, as on macOS: Traditional Chinese for zh-TW, zh-HK, zh-MO and zh-Hant; Simplified Chinese for every other zh
    /// (zh-CN, zh-SG, zh-Hans); Brazilian Portuguese for any pt; ja, ko, es, fr, de and it by language; everything else English.
    /// </summary>
    public static string LanguageFor(CultureInfo culture)
    {
        var name = culture.Name;
        var language = culture.TwoLetterISOLanguageName.ToLowerInvariant();
        if (language == "zh")
        {
            if (name.Contains("Hans", StringComparison.OrdinalIgnoreCase)) return "zh-Hans"; // zh-Hans-HK is still Simplified
            var traditional = name.Contains("Hant", StringComparison.OrdinalIgnoreCase) || name.EndsWith("-TW", StringComparison.OrdinalIgnoreCase) ||
                              name.EndsWith("-HK", StringComparison.OrdinalIgnoreCase) || name.EndsWith("-MO", StringComparison.OrdinalIgnoreCase);
            return traditional ? "zh-Hant" : "zh-Hans";
        }
        return language switch { "pt" => "pt-BR", "ja" or "ko" or "es" or "fr" or "de" or "it" => language, _ => "en" };
    }

    public static Loc FromSystem()
    {
        var forced = Environment.GetEnvironmentVariable("QUOTAPILOT_TRAY_LANG");
        return new Loc(!string.IsNullOrEmpty(forced) ? LanguageFor(new CultureInfo(forced)) : LanguageFor(CultureInfo.CurrentUICulture));
    }

    public string this[string key] => Lookup(key) ?? key;
    string? Lookup(string key) =>
        Tables.TryGetValue(Language, out var t) && t.TryGetValue(key, out var v) ? v : (Tables["en"].TryGetValue(key, out var e) ? e : null);
    public string Format(string key, params object[] args) => string.Format(CultureInfo.InvariantCulture, this[key], args);
    public bool Has(string key) => Lookup(key) is not null;

    /// <summary>All ten languages, generated from the macOS tables (see scripts/export-tray-strings.py); English is the fallback for a missing key.</summary>
    internal static readonly Dictionary<string, Dictionary<string, string>> Tables = GeneratedStrings.Build();
}
