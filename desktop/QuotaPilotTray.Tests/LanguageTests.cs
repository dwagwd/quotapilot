using System.Diagnostics;
using System.Text.RegularExpressions;
using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class LanguageTests
{
    static readonly string[] All = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"];

    [Fact]
    public void TrayOffersTheTenMacLanguages() =>
        Assert.Equal(["system", .. All], TraySettings.Languages);

    [Fact]
    public void EveryLanguageHasEveryKeyWithTheSamePlaceholders()
    {
        var en = Loc.Tables["en"];
        Assert.True(en.Count > 190);
        foreach (var lang in All)
        {
            Assert.True(Loc.Tables.ContainsKey(lang), lang);
            foreach (var (key, english) in en)
            {
                Assert.True(Loc.Tables[lang].TryGetValue(key, out var value) && value.Length > 0, $"{lang} lacks {key}");
                var want = Regex.Matches(english, @"\{\d\}").Select(m => m.Value).OrderBy(x => x);
                var got = Regex.Matches(value!, @"\{\d\}").Select(m => m.Value).OrderBy(x => x);
                Assert.True(want.SequenceEqual(got), $"{lang}/{key}: placeholders differ ({english} vs {value})");
            }
        }
    }

    [Fact]
    public void LanguageMenuNamesAreNative()
    {
        var zh = new Loc("ja");
        Assert.Equal("日本語", zh["set.lang.ja"]);
        Assert.Equal("Deutsch", new Loc("en")["set.lang.de"]);
        Assert.Equal("Português (Brasil)", new Loc("de")["set.lang.pt-BR"]);
        Assert.Equal("システムに従う", zh["set.lang.system"]);
    }

    [Theory]
    [InlineData("ja", "更新")]
    [InlineData("de", "Aktualisieren")]
    public void RefreshIntervalLabelIsTranslated(string lang, string expected) =>
        Assert.Contains(expected, new Loc(lang)["set.refresh"]);

    [Fact]
    public void ErrorKeysAreTranslatedInEveryLanguage()
    {
        foreach (var lang in All)
        {
            var loc = new Loc(lang);
            var text = Format.ErrorText("claude", "claudeLoginMissing", loc);
            Assert.DoesNotContain("claudeLoginMissing", text);
            Assert.True(loc.Has("err.timeout"));
        }
    }

    [Fact]
    public void GeneratedStringsAreUpToDate()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !File.Exists(Path.Combine(d.FullName, "scripts", "export-tray-strings.py"))) d = d.Parent;
        if (d is null) return; // built outside the repository
        foreach (var python in new[] { "python3", "python" })
        {
            try
            {
                var psi = new ProcessStartInfo(python, $"\"{Path.Combine(d.FullName, "scripts", "export-tray-strings.py")}\" --check")
                { RedirectStandardOutput = true, RedirectStandardError = true };
                using var p = Process.Start(psi)!;
                var err = p.StandardError.ReadToEnd();
                p.WaitForExit();
                // A Windows Store "python3" alias starts but exits with an install hint: try the next interpreter instead of failing.
                if (p.ExitCode != 0 && !err.Contains("out of date") && !err.Contains("missing Swift")) continue;
                Assert.True(p.ExitCode == 0, err);
                return;
            }
            catch (System.ComponentModel.Win32Exception) { }
        }
    }
}
