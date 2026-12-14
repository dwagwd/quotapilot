using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

public class AlertTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-alert-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    const double Reset = 1_800_000_000;

    static QuotaForecast? Exhausting => new(100, Reset - 100);

    [Fact]
    public void HighUsageFiresAtNinetyOncePerCycle()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Empty(t.Evaluate("w", 89.9, Reset, null));
        Assert.Equal([AlertKind.HighUsage], t.Evaluate("w", 90, Reset, null));
        Assert.Empty(t.Evaluate("w", 95, Reset, null));
        Assert.Empty(t.Evaluate("w", 100, Reset + 30, null)); // sub-minute jitter of the reset time is the same cycle
    }

    [Fact]
    public void TwoUnknownWindowsOfOneAgentKeepSeparateAlertCycles()
    {
        // `status --json` gives windows of unknown shape a stable opaque id (`<agent>:x<8 hex>`), so one never shares a cycle with another.
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Equal([AlertKind.HighUsage], t.Evaluate("antigravity:x1a2b3c4d", 95, Reset, null));
        Assert.Equal([AlertKind.HighUsage], t.Evaluate("antigravity:x5e6f7a8b", 95, Reset, null));
        Assert.Empty(t.Evaluate("antigravity:x1a2b3c4d", 96, Reset, null));
    }

    [Fact]
    public void ProjectedExhaustionFiresBelowNinetyAndNotAgainOnceHighUsageTakesOver()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Equal([AlertKind.ProjectedExhaustion], t.Evaluate("w", 50, Reset, Exhausting));
        Assert.Empty(t.Evaluate("w", 55, Reset, Exhausting));
        Assert.Equal([AlertKind.HighUsage], t.Evaluate("w", 91, Reset, Exhausting)); // a different kind is still due once
    }

    [Fact]
    public void NewResetTimeOrDropInUsageStartsANewCycle()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Single(t.Evaluate("w", 95, Reset, null));
        Assert.Single(t.Evaluate("w", 95, Reset + 18000, null)); // next cycle
        Assert.Empty(t.Evaluate("w", 96, Reset + 18000, null));
        Assert.Empty(t.Evaluate("w", 10, Reset + 18000, null)); // dropped: new cycle, nothing due
        Assert.Single(t.Evaluate("w", 92, Reset + 18000, null));
    }

    [Fact]
    public void ASmallDipIsNotANewCycle()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Single(t.Evaluate("w", 92, Reset, null));
        Assert.Empty(t.Evaluate("w", 91, Reset, null)); // rounded or stale reading
        Assert.Empty(t.Evaluate("w", 92, Reset, null));
    }

    [Fact]
    public void AnAlertThatWasNotDeliveredIsTriedAgain()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Single(t.Evaluate("w", 95, Reset, null));
        t.Unmark("w", AlertKind.HighUsage);
        Assert.Single(t.Evaluate("w", 95, Reset, null));
    }

    [Fact]
    public void DamagedStateIsNormalized()
    {
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "s.json");
        File.WriteAllText(path, """{"Cycles":{"a":null,"b":{"Reset":1,"LastUsed":5,"Sent":null}},"LastUpdateCheck":-4}""");
        var s = AlertState.Load(path);
        Assert.Equal(["b"], s.Cycles.Keys);
        Assert.Empty(s.Cycles["b"].Sent);
        Assert.Equal(0, s.LastUpdateCheck);
        File.WriteAllText(path, "{\"Cycles\":null}");
        Assert.Empty(AlertState.Load(path).Cycles);
    }

    [Fact]
    public void WindowsAreIndependentAndBadValuesAreIgnored()
    {
        var t = new QuotaAlertTracker(new AlertState());
        Assert.Single(t.Evaluate("a", 95, Reset, null));
        Assert.Single(t.Evaluate("b", 95, Reset, null));
        Assert.Empty(t.Evaluate("c", null, Reset, null));
        Assert.Empty(t.Evaluate("c", 120, Reset, null));
        Assert.Empty(t.Evaluate("c", double.NaN, Reset, null));
    }

    [Fact]
    public void SentAlertsSurviveARestart()
    {
        var path = Path.Combine(dir, "tray-state.json");
        var state = new AlertState();
        Assert.Single(new QuotaAlertTracker(state).Evaluate("w", 95, Reset, null));
        state.Save(path);
        var again = new QuotaAlertTracker(AlertState.Load(path));
        Assert.Empty(again.Evaluate("w", 96, Reset, null));
        Assert.Single(again.Evaluate("w", 96, Reset + 18000, null));
    }

    [Fact]
    public void CorruptStateFileMeansNoState()
    {
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "tray-state.json");
        File.WriteAllText(path, "{nope");
        Assert.Empty(AlertState.Load(path).Cycles);
    }

    [Fact]
    public void ForecastMatchesTheMacRule()
    {
        Assert.Null(QuotaForecast.Compute(null, 5, Reset, 0));
        Assert.Null(QuotaForecast.Compute(50, 5, Reset, Reset)); // reset already passed
        Assert.Equal(100, QuotaForecast.Compute(100, 0, Reset, 0)!.ProjectedUsedAtReset);
        var onTrack = QuotaForecast.Compute(10, 1, Reset, Reset - 3600 * 5)!; // 10 + 5
        Assert.False(onTrack.Exhausts);
        Assert.Equal(15, onTrack.ProjectedUsedAtReset, 3);
        var f = QuotaForecast.Compute(50, 25, Reset, Reset - 3600 * 5)!; // 100% in 2 h
        Assert.True(f.Exhausts);
        Assert.Equal(Reset - 3600 * 5 + 7200, f.ExhaustsAt!.Value, 3);
    }

    [Fact]
    public void PaceNeedsFiveMinutesAndResetsWithTheCycle()
    {
        var p = new PaceTracker();
        p.Record("w", 10, Reset, 0);
        Assert.Null(p.PerHour("w", 0));
        p.Record("w", 10.5, Reset, 120);
        Assert.Null(p.PerHour("w", 120));
        p.Record("w", 12, Reset, 600);
        Assert.Null(p.PerHour("w", 600)); // under 15 minutes
        p.Record("w", 13, Reset, 1200);
        Assert.Equal(9, p.PerHour("w", 1200)!.Value, 3); // 3 points in 20 minutes
        p.Record("w", 1, Reset + 18000, 1260); // new cycle
        Assert.Null(p.PerHour("w", 1260));
    }

    [Fact]
    public void AOnePointTickIsNotAPace()
    {
        var p = new PaceTracker();
        p.Record("w", 20, Reset, 0);
        p.Record("w", 21, Reset, 1200); // 1 point in 20 minutes would project to 3/h: too little movement to trust
        Assert.Null(p.PerHour("w", 1200));
    }

    [Fact]
    public void ServiceAlertsFromAReadingWithWording()
    {
        var state = new AlertState();
        var svc = new QuotaAlertService(state, new PaceTracker());
        var snap = Load("ok.json"); // codex 5h at 92% resets in 1h 20m
        var found = svc.Evaluate(snap, Now, En);
        Assert.Contains(found, a => a.Kind == AlertKind.HighUsage && a.Title.StartsWith("Codex · Plus"));
        var high = found.First(a => a.Kind == AlertKind.HighUsage);
        Assert.Equal("92% used · Reset 1h 20m", QuotaAlertService.Body(high, Now, En));
        Assert.Empty(svc.Evaluate(snap, Now + 60, En)); // once per cycle
        Assert.Equal("92% 已使用 · 重置 1小時20分", QuotaAlertService.Body(high, Now, Zh));
    }

    [Fact]
    public void ExhaustionBodyUsesTheMacWording()
    {
        var a = new QuotaAlert("w", "Codex", AlertKind.ProjectedExhaustion, 50, Reset, new QuotaForecast(100, 7200));
        Assert.Equal("100% in 2h 0m · before reset at this pace", QuotaAlertService.Body(a, 0, En));
    }

    // ---- updates ----

    [Theory]
    [InlineData("0.10.0", "0.9.2", true)]
    [InlineData("0.9.12", "0.9.11", true)]
    [InlineData("1.0", "0.9.99", true)]
    [InlineData("0.9.11", "0.9.11", false)]
    [InlineData("0.9.10", "0.9.11", false)]
    [InlineData("0.9.11", "0.9.11+abc123", false)]
    [InlineData("0.9.12", "0.9.11-dev", true)]
    [InlineData("0.9.11.1", "0.9.11", true)]
    public void VersionComparisonIsNumeric(string candidate, string current, bool newer) =>
        Assert.Equal(newer, UpdateCheck.IsNewer(candidate, current));

    [Fact]
    public void LatestReleaseJsonIsParsedAndSafetyChecked()
    {
        var ok = UpdateCheck.Parse("""{"tag_name":"v0.9.12","html_url":"https://github.com/dwagwd/quotapilot/releases/tag/v0.9.12","draft":false,"prerelease":false}""");
        Assert.Equal("0.9.12", ok!.Version);
        Assert.Equal("https://github.com/dwagwd/quotapilot/releases/tag/v0.9.12", ok.PageUrl);
        Assert.Null(UpdateCheck.Parse("""{"tag_name":"v0.9.12","html_url":"https://evil.example/x"}"""));
        Assert.Null(UpdateCheck.Parse("""{"tag_name":"v../../x","html_url":"https://github.com/a/b"}"""));
        Assert.Null(UpdateCheck.Parse("""{"tag_name":"v0.9.12","html_url":"http://github.com/a/b"}"""));
        Assert.Null(UpdateCheck.Parse("""{"tag_name":"v0.9.12","html_url":"https://github.com/a/b","prerelease":true}"""));
        Assert.Null(UpdateCheck.Parse("not json"));
    }

    [Fact]
    public void CheckIsDueOncePerDayAndOnlyWhenEnabled()
    {
        Assert.True(UpdateCheck.Due(true, 0, 86400));
        Assert.False(UpdateCheck.Due(true, 1000, 1000 + 86399));
        Assert.False(UpdateCheck.Due(false, 0, 1e9));
        Assert.True(UpdateCheck.Due(true, 5e9, 1000)); // a stamp in the future (clock skew) is due
    }

    [Fact]
    public void DevelopmentBuildsNeverClaimAnUpdate()
    {
        Assert.False(UpdateCheck.CanCompare("0.0.0"));
        Assert.False(UpdateCheck.CanCompare("unknown"));
        Assert.True(UpdateCheck.CanCompare("0.9.11+abc"));
        Assert.Null(UpdateCheck.Parse("""{"tag_name":"v0.9.12","html_url":"https://github.com/other/repo/releases/tag/v0.9.12"}"""));
    }

    [Theory]
    [InlineData("<1m", "&lt;1m")]
    [InlineData("a & b > c", "a &amp; b &gt; c")]
    public void LinuxBodyMarkupIsEscaped(string body, string expected) => Assert.Equal(expected, LinuxNotifier.EscapeMarkup(body));

    [Fact]
    public void NullNotifierReportsNotDelivered() => Assert.False(new NullNotifier().Show("t", "b", () => { }));

    [Fact]
    public void DefaultsMatchMacOs()
    {
        var s = new TraySettings();
        Assert.False(s.QuotaAlerts);
        Assert.True(s.UpdateChecks);
        var m = new SettingsModel(new FakeCli(), new FakeAutostart(), En, s, Path.Combine(dir, "t.json"));
        m.SetQuotaAlerts(true); m.SetUpdateChecks(false);
        var back = TraySettings.Load(Path.Combine(dir, "t.json"));
        Assert.True(back.QuotaAlerts);
        Assert.False(back.UpdateChecks);
    }
}
