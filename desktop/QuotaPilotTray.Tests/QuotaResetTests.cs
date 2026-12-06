using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

/// <summary>The reset-detection rule. The same cases, with the same numbers, run in Tests/UsageCoreTests/QuotaResetTests.swift.</summary>
public class QuotaResetTests
{
    const string W = "codex:primary";
    const double R1 = 101_000, R2 = 119_000; // R2 is the next window, five hours later

    static bool Feed(QuotaResetTracker t, double? used, double? reset, double now, double? observed = null, string id = W) =>
        t.DidReset(id, used, reset, observed, now);

    [Fact]
    public void FirstReadingNeverNotifies()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 0, R1, 1_000));
        var restarted = new QuotaResetTracker(); // the app was closed over a reset: the first reading after the start says nothing
        Assert.False(Feed(restarted, 3, R2, 101_100));
    }

    [Fact]
    public void NormalReset()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.False(Feed(t, 85, R1, 100_900));
        Assert.True(Feed(t, 3, R2, 101_100));
        Assert.False(Feed(t, 4, R2, 101_160)); // one notification per reset
    }

    [Fact]
    public void EarlyResetBeforeTheReportedTime()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 90, 110_000, 100_000));
        Assert.True(Feed(t, 1, 118_000, 100_060));
    }

    [Fact]
    public void NoisyReadingsAreNotResets()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.False(Feed(t, 77, R1 + 5, 100_060)); // a rounded dip and a few seconds of reset-time jitter
        Assert.False(Feed(t, 82, R1, 100_120));
        Assert.False(Feed(t, 60, R1, 100_180)); // a fall of 22 points that is not to half
        Assert.False(Feed(t, 2, R1, 100_240)); // a sharp fall with the same reset time is another account or a stale cache
        Assert.False(Feed(t, 80, R1 - 5_000, 100_300));
        Assert.False(Feed(t, 2, R1 - 9_000, 100_360)); // a sharp fall with an earlier reset time
        var small = new QuotaResetTracker();
        Assert.False(Feed(small, 5, R1, 100_000));
        Assert.False(Feed(small, 0, R2, 101_100)); // nothing to reset
        var bare = new QuotaResetTracker();
        Assert.False(Feed(bare, 80, null, 100_000));
        Assert.False(Feed(bare, 2, null, 100_060)); // no reset time on either side
    }

    [Fact]
    public void RolledWindowWithASmallerFall()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 12, R1, 100_000));
        Assert.True(Feed(t, 3, R2, 101_050)); // the old reset time arrived and the window rolled over
        var early = new QuotaResetTracker();
        Assert.False(Feed(early, 12, R1, 90_000));
        Assert.False(Feed(early, 3, R2, 90_060)); // a nine-point fall long before the old reset time is not enough
    }

    [Fact]
    public void MissingDataIsIgnoredAndKeepsTheState()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.False(Feed(t, null, R2, 101_000));
        Assert.False(Feed(t, double.NaN, R2, 101_020));
        Assert.False(Feed(t, 140, R2, 101_040));
        Assert.True(Feed(t, 3, R2, 101_100));
    }

    [Fact]
    public void StaleReadingsAreIgnored()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000, observed: 100_000));
        Assert.False(Feed(t, 3, R2, 101_100, observed: 100_500)); // observed 10 minutes ago
        Assert.False(Feed(t, 3, R2, 101_100, observed: 101_160)); // observed in the future
        Assert.True(Feed(t, 3, R2, 101_100, observed: 101_090)); // the same numbers, fresh
    }

    [Fact]
    public void AReadingWhoseResetTimeHasPassedIsIgnored()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.False(Feed(t, 3, R1, 101_100)); // the backend still reports the old window
        Assert.True(Feed(t, 3, R2, 101_160));
    }

    [Fact]
    public void AVanishedResetTimeCountsAsMoved()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.True(Feed(t, 2, null, 101_100)); // an unused window has no reset time
    }

    [Fact]
    public void FlappingReadingsReportOnce()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.True(Feed(t, 3, R2, 101_100));
        Assert.False(Feed(t, 80, R1, 101_160)); // an old cached reading
        Assert.False(Feed(t, 3, R2, 101_220)); // the new one again
    }

    [Fact]
    public void NextResetIsReportedAgain()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.True(Feed(t, 3, R2, 101_100));
        Assert.False(Feed(t, 90, R2, 118_000));
        Assert.True(Feed(t, 2, R2 + 18_000, 119_100));
    }

    [Fact]
    public void EachWindowIsIndependent()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000, id: "codex:primary"));
        Assert.False(Feed(t, 60, R1, 100_000, id: "codex:secondary"));
        Assert.True(Feed(t, 3, R2, 101_100, id: "codex:primary"));
        Assert.True(Feed(t, 1, R2, 101_100, id: "codex:secondary"));
        Assert.False(Feed(t, 1, R2, 101_100, id: "claude:primary")); // a window seen for the first time
    }

    [Fact]
    public void AFailedNotificationCanBeTriedAgain()
    {
        var t = new QuotaResetTracker();
        Assert.False(Feed(t, 80, R1, 100_000));
        Assert.True(Feed(t, 3, R2, 101_100));
        t.Unmark(W);
        Assert.False(Feed(t, 3, R2, 101_160)); // the comparison already moved on to the new window
    }

    // ---- account switch (L6) ----

    [Fact]
    public void SwitchingAccountIsNotAReset()
    {
        var t = new QuotaResetTracker();
        Assert.False(t.DidReset(W, "A", 80, R1, null, 100_000));
        // Account B: much lower use and a later reset time looks exactly like a reset, but the account changed.
        Assert.False(t.DidReset(W, "B", 10, R2, null, 100_060));
        Assert.False(t.DidReset(W, "A", 85, R1, null, 100_120)); // back to A, whose old reading was forgotten
        Assert.True(t.DidReset(W, "A", 2, R2, null, 101_100));   // a real reset of the same account is still reported
    }

    [Fact]
    public void ServiceDoesNotReportAnAccountSwitchButReportsARealReset()
    {
        var service = new QuotaResetService();
        var loc = new Loc("en");
        StatusSnapshot Snap(double now, string? account, double used, double reset) =>
            new("0.9.20", now, [new QuotaWindow("codex:secondary", "Codex", "Pro", used, reset, 10_080, false)], null, null, new Dictionary<string, string>()) { CodexAccount = account };
        Assert.Empty(service.Evaluate(Snap(100_000, "aaaa", 80, R1), 100_000, loc));
        Assert.Empty(service.Evaluate(Snap(101_100, "bbbb", 5, R2), 101_100, loc));        // another account
        Assert.Single(service.Evaluate(Snap(120_000, "bbbb", 90, R2 + 600_000), 120_000, loc).Concat(service.Evaluate(Snap(121_000, "bbbb", 2, R2 + 1_200_000), 121_000, loc)));
    }

    [Fact]
    public void TheStatusParserReadsTheAccountHash()
    {
        Assert.Equal("0123abcd", StatusParser.Parse("""{"windows":[],"errors":{},"codexAccount":"0123abcd"}""").CodexAccount);
        Assert.Null(StatusParser.Parse("""{"windows":[],"errors":{},"codexAccount":null}""").CodexAccount);
        Assert.Null(StatusParser.Parse("""{"windows":[],"errors":{}}""").CodexAccount);
    }

    [Fact]
    public void TheWindowNameInTheNotification()
    {
        Assert.Equal(new("weekly"), QuotaResetWindowKind.From(10_080));
        Assert.Equal(new("hours", 5), QuotaResetWindowKind.From(300));
        Assert.Equal(new("hours", 24), QuotaResetWindowKind.From(1_440));
        Assert.Equal(new("generic"), QuotaResetWindowKind.From(45));
        Assert.Equal(new("generic"), QuotaResetWindowKind.From(0));
        Assert.Equal(new("generic"), QuotaResetWindowKind.From(null));
        var en = new Loc("en");
        Assert.Equal("Your weekly Codex quota just reset.", QuotaResetService.Body("Codex", 10_080, en));
        Assert.Equal("Your 5-hour Claude quota just reset.", QuotaResetService.Body("Claude", 300, en));
        Assert.Equal("Your Codex quota just reset.", QuotaResetService.Body("Codex", null, en));
    }

    [Fact]
    public void EveryLanguageHasTheTextsAndFillsTheirPlaceholders()
    {
        foreach (var code in GeneratedStrings.LanguageCodes)
        {
            var loc = new Loc(code);
            foreach (var key in new[] { "set.resetNotify", "set.resetNotifyHelp" }) Assert.False(string.IsNullOrEmpty(loc[key]), key + " " + code);
            foreach (var minutes in new int?[] { 10_080, 300, 45 })
            {
                var body = QuotaResetService.Body("Codex", minutes, loc);
                Assert.Contains("Codex", body);
                Assert.DoesNotContain("{", body);
            }
            Assert.Contains("5", QuotaResetService.Body("Codex", 300, loc));
        }
    }

    [Fact]
    public void ServiceNotifiesFromAStatusSnapshotAndSkipsStaleAndGrokWindows()
    {
        var service = new QuotaResetService();
        var loc = new Loc("en");
        static StatusSnapshot Snap(double now, params QuotaWindow[] w) => new("0.9.20", now, w, null, null, new Dictionary<string, string>());
        var before = Snap(100_000, new QuotaWindow("codex:secondary", "Codex", "Pro", 70, R1, 10_080, false),
                                   new QuotaWindow("grok:session", "Grok", null, 70, R1, 10_080, false));
        Assert.Empty(service.Evaluate(before, 100_000, loc));
        var staleAfter = Snap(101_100, new QuotaWindow("codex:secondary", "Codex", "Pro", 2, R2, 10_080, false, Stale: true));
        Assert.Empty(service.Evaluate(staleAfter, 101_100, loc));
        var after = Snap(101_100, new QuotaWindow("codex:secondary", "Codex", "Pro", 2, R2, 10_080, false),
                                  new QuotaWindow("grok:session", "Grok", null, 2, R2, 10_080, false));
        var notices = service.Evaluate(after, 101_100, loc);
        var notice = Assert.Single(notices);
        Assert.Equal("Your weekly Codex quota just reset.", notice.Body);
        Assert.Contains("Codex", notice.Title);
    }

    [Fact]
    public void TheSwitchIsReadFromTheCliConfigAndIsOnByDefault()
    {
        Assert.True(CliConfig.Parse("agent-logs: on\nmode: auto\n")!.ResetNotify);
        Assert.False(CliConfig.Parse("agent-logs: on\nreset-notify: off\nmode: auto\n")!.ResetNotify);
        Assert.True(CliConfig.Parse("agent-logs: on\nreset-notify: on\nmode: auto\n")!.ResetNotify);
    }
}
