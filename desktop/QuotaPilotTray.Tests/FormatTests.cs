using System.Globalization;
using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

public class FormatTests
{
    static QuotaWindow W(double? used, bool limit = false, double? reset = null, string name = "Codex") =>
        new("id", name, null, used, reset, 300, limit);

    [Theory]
    [InlineData(4800, "1h 20m")]
    [InlineData(4799, "1h 19m")]
    [InlineData(3600, "1h 0m")]
    [InlineData(2700, "45m")]
    [InlineData(59, "<1m")]
    [InlineData(90000, "1d 1h")]
    [InlineData(172800 + 3 * 3600 + 120, "2d 3h")]
    public void CountdownEnglish(double seconds, string expected) =>
        Assert.Equal(expected, Format.Countdown(Now + seconds, Now, En));

    [Fact]
    public void CountdownChinese() => Assert.Equal("1小時20分", Format.Countdown(Now + 4800, Now, Zh));

    [Fact]
    public void CountdownIsNullWhenUnknownOrPast()
    {
        Assert.Null(Format.Countdown(null, Now, En));
        Assert.Null(Format.Countdown(Now - 5, Now, En));
        Assert.Equal("Reset time unknown", Format.ResetLine(null, Now, En));
        Assert.Equal("resetting now", Format.ResetLine(Now - 5, Now, En));
        Assert.Equal("resets in 45m", Format.ResetLine(Now + 2700, Now, En));
    }

    [Theory]
    [InlineData(92.0, "92%")]
    [InlineData(91.6, "92%")]
    [InlineData(0.0, "0%")]
    [InlineData(100.0, "100%")]
    [InlineData(140.0, "100%")]
    [InlineData(-3.0, "0%")]
    public void PercentRoundsAndClamps(double value, string expected) => Assert.Equal(expected, Format.Percent(value));

    [Fact]
    public void PercentOfNullIsDash() => Assert.Equal("—", Format.Percent(null));

    [Theory]
    [InlineData(null, false, Severity.Unknown)]
    [InlineData(10.0, false, Severity.Ok)]
    [InlineData(74.9, false, Severity.Ok)]
    [InlineData(75.0, false, Severity.Warning)]
    [InlineData(89.9, false, Severity.Warning)]
    [InlineData(90.0, false, Severity.Critical)]
    [InlineData(100.0, false, Severity.Critical)]
    [InlineData(20.0, true, Severity.Critical)]
    [InlineData(null, true, Severity.Critical)]
    public void SeverityThresholds(double? used, bool limit, Severity expected) => Assert.Equal(expected, Format.SeverityOf(W(used, limit)));

    [Theory]
    [InlineData(0.0, "0")]
    [InlineData(999.0, "999")]
    [InlineData(1234.0, "1.2K")]
    [InlineData(766622804.0, "766.6M")]
    [InlineData(2.5e9, "2.5B")]
    public void CompactNumbers(double n, string expected) => Assert.Equal(expected, Format.Compact(n));

    [Theory]
    [InlineData(300, "5h")]
    [InlineData(10080, "7d")]
    [InlineData(45, "45m")]
    public void DurationLabels(int mins, string expected) => Assert.Equal(expected, Format.DurationLabel(mins, En));

    [Fact]
    public void DurationLabelNullForUnknown() => Assert.Null(Format.DurationLabel(null, En));

    [Fact]
    public void TightestPicksHighestUsageAndLimitWins()
    {
        Assert.Equal("Codex", Format.Tightest(Load("ok.json").Windows)!.Name);
        var limited = Load("limit-reached.json").Windows;
        Assert.True(Format.Tightest(limited)!.LimitReached);
        Assert.Null(Format.Tightest([W(null)]));
    }

    [Fact]
    public void TooltipShowsTightestWindow()
    {
        Assert.Equal("Codex 92% · resets 1h 20m", Format.Tooltip(Load("ok.json"), Now, En));
        Assert.Equal("Codex 92% · 1小時20分後重置", Format.Tooltip(Load("ok.json"), Now, Zh));
        Assert.Equal("QuotaPilot", Format.Tooltip(Load("empty.json"), Now, En));
    }

    [Fact]
    public void ErrorTextsUsePlainWords()
    {
        Assert.Equal("Codex not found. Install the desktop app or CLI.", Format.ErrorText("codex", "clientMissing", En));
        Assert.Equal("找不到 Codex，請先安裝桌面 App 或 CLI。", Format.ErrorText("codex", "clientMissing", Zh));
        Assert.Equal("Claude: something went wrong (somethingNew). Try refreshing.", Format.ErrorText("claude", "somethingNew", En));
        Assert.Contains("claude", Format.ErrorText("claude", "claudeLoginMissing", En));
        Assert.DoesNotContain("claudeLoginMissing", Format.ErrorText("claude", "claudeLoginMissing", Zh));
    }

    static string FindRepoRoot()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !Directory.Exists(Path.Combine(d.FullName, "Sources", "QuotaPilotCLI"))) d = d.Parent;
        return d?.FullName ?? throw new DirectoryNotFoundException("repo root");
    }

    [Fact]
    public void EveryCliErrorKeyHasTrayText()
    {
        var root = FindRepoRoot();
        var keys = new HashSet<string>();
        var rx = new System.Text.RegularExpressions.Regex("(?:return \\(\\[\\], |fail\\(|failure ?= ?|case \\.[a-z]+: return \\(\\[\\], )\"([A-Za-z]+)\"");
        foreach (var f in new[] { "Sources/QuotaPilotCLI/main.swift", "Sources/UsageTransport/Client.swift" })
            foreach (System.Text.RegularExpressions.Match m in rx.Matches(File.ReadAllText(Path.Combine(root, f)))) keys.Add(m.Groups[1].Value);
        foreach (var k in new[] { "claudeLoginMissing", "claudeLoginExpired", "claudeLoginNeedsAccessCLI", "claudePlanUnavailable", "timeout", "clientMissing" }) keys.Add(k);
        var text = File.ReadAllText(Path.Combine(root, "Sources/QuotaPilotCLI/main.swift"));
        foreach (System.Text.RegularExpressions.Match m in new System.Text.RegularExpressions.Regex("\\? \"(claude[A-Za-z]+)\" :").Matches(text)) keys.Add(m.Groups[1].Value);
        Assert.True(keys.Count >= 10, string.Join(",", keys));
        foreach (var k in keys)
            foreach (var loc in new[] { En, Zh })
                Assert.True(loc.Has("err." + k), "missing err." + k);
    }

    [Theory]
    [InlineData("zh-TW", "zh-Hant")]
    [InlineData("zh-HK", "zh-Hant")]
    [InlineData("zh-Hant-TW", "zh-Hant")]
    [InlineData("zh-CN", "zh-Hans")]
    [InlineData("zh-SG", "zh-Hans")]
    [InlineData("zh-Hans-CN", "zh-Hans")]
    [InlineData("zh-Hans-HK", "zh-Hans")]
    [InlineData("zh-Hant-HK", "zh-Hant")]
    [InlineData("pt-BR", "pt-BR")]
    [InlineData("pt-PT", "pt-BR")]
    [InlineData("ja-JP", "ja")]
    [InlineData("ko-KR", "ko")]
    [InlineData("es-MX", "es")]
    [InlineData("fr-CA", "fr")]
    [InlineData("it-IT", "it")]
    [InlineData("ru-RU", "en")]
    [InlineData("en-US", "en")]
    [InlineData("de-DE", "de")]
    public void LanguageFollowsSystem(string culture, string expected) =>
        Assert.Equal(expected, Loc.LanguageFor(new CultureInfo(culture)));

    [Fact]
    public void EveryEnglishKeyHasChineseText()
    {
        foreach (var key in Loc.Tables["en"].Keys) Assert.True(Loc.Tables["zh-Hant"].ContainsKey(key), key);
    }
}
