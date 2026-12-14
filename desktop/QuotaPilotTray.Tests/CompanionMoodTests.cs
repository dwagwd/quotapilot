using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

/// <summary>The quota companion's mood (0.10.0 C4): the same cases as <c>Tests/UsageCoreTests/CompanionMoodTests.swift</c>. More than 50% left cruises, 20 to 50 alert, under 20 worried,
/// a reached limit or exactly 100% used grounded.</summary>
public class CompanionMoodTests
{
    const double T = 1_000_000.0;

    static CompanionWindow W(string id, double? used, int? mins = 300, bool reached = false, bool estimate = false, double? observed = null, double? resets = 1_003_600, string? name = null) =>
        new(id, name ?? (id.StartsWith("claude") ? "Claude" : "Codex"), used, reached, estimate, false, resets, mins, observed);

    static CompanionState Mood(IReadOnlyList<CompanionWindow> items, IReadOnlyList<CompanionReset>? resets = null, string mode = "all", string[]? ticked = null) =>
        Companion.State(items, T, ticked, null, mode, resets);

    static CompanionReset Reset(string id, double at) => new(id, at);

    [Fact]
    public void ACelebrationNeedsAFreshExactReadingOfThatVeryWindow()
    {
        var reset = new[] { Reset("codex:primary", T - 20) };
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", 0, estimate: true)], reset).Mood);
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", null)], reset).Mood);
        Assert.Equal(CompanionMood.Celebrating, Mood([W("codex:primary", 0)], reset).Mood);
    }

    [Fact]
    public void TickedIdsOfAnAgentThatIsGoneFallBackToEveryWindow()
    {
        var items = new[] { W("codex:primary", 10) };
        // The card shows every window when no ticked id matches; Pilot follows (the core rule itself stays the Swift one: nothing shown).
        Assert.Equal(CompanionMood.Unknown, Mood(items, ticked: ["claude:five_hour"]).Mood);
        var ticked = Companion.EffectiveTicked(items, ["claude:five_hour"]);
        Assert.Empty(ticked);
        Assert.Equal(CompanionMood.Cruising, Mood(items, ticked: ticked.ToArray()).Mood);
        Assert.Equal(["codex:primary", "claude:five_hour"], Companion.EffectiveTicked(items, ["codex:primary", "claude:five_hour"]));
        Assert.Empty(Companion.EffectiveTicked(items, []));
    }

    [Theory]
    [InlineData(0.0, CompanionMood.Cruising)]
    [InlineData(49.4, CompanionMood.Cruising)]
    [InlineData(49.5, CompanionMood.Cruising)]
    [InlineData(49.6, CompanionMood.Alert)]
    [InlineData(50.0, CompanionMood.Alert)]
    [InlineData(79.5, CompanionMood.Alert)]
    [InlineData(80.0, CompanionMood.Alert)]
    [InlineData(80.5, CompanionMood.Alert)]
    [InlineData(80.6, CompanionMood.Worried)]
    [InlineData(99.0, CompanionMood.Worried)]
    [InlineData(99.4, CompanionMood.Worried)]
    [InlineData(99.5, CompanionMood.Worried)]
    [InlineData(99.6, CompanionMood.Worried)]
    [InlineData(99.99, CompanionMood.Worried)]
    [InlineData(100.0, CompanionMood.Grounded)]
    public void Boundaries(double used, CompanionMood expected) =>
        Assert.Equal(expected, Mood([W("codex:primary", used)]).Mood);

    [Fact]
    public void LimitReachedGroundsBelowFullUsage()
    {
        var s = Mood([W("codex:primary", 40, reached: true)]);
        Assert.Equal(CompanionMood.Grounded, s.Mood);
        Assert.Equal(0.0, s.LeftPercent);
    }

    [Fact]
    public void ReportsTheDecidingWindowAndItsResetTime()
    {
        var s = Mood([W("codex:secondary", 20, 10080, resets: 1_500_000), W("codex:primary", 85, resets: 1_002_000)]);
        Assert.Equal(CompanionMood.Worried, s.Mood);
        Assert.Equal("codex:primary", s.WindowId);
        Assert.Equal(1_002_000.0, s.ResetsAt);
        Assert.Equal(15, s.LeftPercent ?? -1, 3);
    }

    [Fact]
    public void WindowsAreNeverAddedTogether()
    {
        var s = Mood([W("codex:primary", 60), W("codex:secondary", 60, 10080)]);
        Assert.Equal(CompanionMood.Alert, s.Mood);
        Assert.Equal("codex:primary", s.WindowId);   // the shorter window wins a tie
    }

    [Fact]
    public void MixedAgentsTightestWins()
    {
        var s = Mood([W("codex:primary", 10), W("claude:five_hour", 90)]);
        Assert.Equal(CompanionMood.Worried, s.Mood);
        Assert.Equal("claude:five_hour", s.WindowId);
        Assert.Equal("Claude", s.AgentName);
    }

    [Fact]
    public void TickedWindowChoosesItsAgentSoOtherAgentsAreNotConsidered()
    {
        var items = new[] { W("codex:primary", 10), W("claude:five_hour", 95) };
        Assert.Equal(CompanionMood.Cruising, Mood(items, ticked: ["codex:primary"]).Mood);
        Assert.Equal(CompanionMood.Worried, Mood(items).Mood);
    }

    [Fact]
    public void TightestModeDecidesTheSame()
    {
        var items = new[] { W("codex:primary", 100), W("codex:secondary", 20, 10080) };
        Assert.Equal(CompanionMood.Grounded, Mood(items, mode: "tightest").Mood);
        Assert.Equal(CompanionMood.Grounded, Mood(items, mode: "all").Mood);
    }

    [Fact]
    public void EstimateNeverDecides()
    {
        Assert.Equal(CompanionMood.Unknown, Mood([W("claude:five_hour:desktop", 99, estimate: true)]).Mood);
        var s = Mood([W("claude:five_hour:desktop", 99, estimate: true), W("codex:primary", 10)]);
        Assert.Equal(CompanionMood.Cruising, s.Mood);
        Assert.Equal("codex:primary", s.WindowId);
    }

    [Fact]
    public void StaleReadingIsUnknownButAFreshOneStillDecides()
    {
        var stale = W("claude:five_hour", 30, observed: T - 10_000);
        Assert.Equal(CompanionMood.Unknown, Mood([stale]).Mood);
        // A reset time already past makes a passive reading stale.
        Assert.Equal(CompanionMood.Unknown, Mood([W("claude:five_hour", 30, observed: T - 10, resets: T - 1)]).Mood);
        var s = Mood([stale, W("codex:primary", 70, observed: T - 10)]);
        Assert.Equal(CompanionMood.Alert, s.Mood);
        Assert.Equal("codex:primary", s.WindowId);
    }

    [Fact]
    public void StaleFlagMakesAWindowUnknown()
    {
        var flagged = W("codex:primary", 30) with { Stale = true };
        Assert.Equal(CompanionMood.Unknown, Mood([flagged]).Mood);
    }

    [Fact]
    public void NoDataAndUnusablePercent()
    {
        Assert.Equal(new CompanionState(CompanionMood.Unknown), Mood([]));
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", null)]).Mood);
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", 140)]).Mood);   // an out-of-range percent is no reading
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", -3)]).Mood);
        Assert.Equal(CompanionMood.Unknown, Mood([W("codex:primary", double.NaN)]).Mood);
    }

    [Theory]
    [InlineData(0.0, CompanionMood.Celebrating)]
    [InlineData(299.0, CompanionMood.Celebrating)]
    [InlineData(300.0, CompanionMood.Celebrating)]
    [InlineData(300.5, CompanionMood.Alert)]
    [InlineData(3600.0, CompanionMood.Alert)]
    public void ResetInsideAndOutsideTheWindow(double age, CompanionMood expected)
    {
        var items = new[] { W("codex:primary", 2), W("codex:secondary", 60, 10080) };
        Assert.Equal(expected, Mood(items, [Reset("codex:primary", T - age)]).Mood);
    }

    [Fact]
    public void CelebratingNamesTheResetWindow()
    {
        var items = new[] { W("codex:primary", 2), W("codex:secondary", 60, 10080) };
        var s = Mood(items, [Reset("codex:primary", T - 60)]);
        Assert.Equal("codex:primary", s.WindowId);
        Assert.Equal(1_003_600.0, s.ResetsAt);
    }

    [Fact]
    public void ResetMatchesTrackerKeyAndOnlyShownWindows()
    {
        var items = new[] { W("codex:primary", 2), W("claude:five_hour", 10) };
        Assert.Equal(CompanionMood.Celebrating, Mood(items, [Reset("codex:primary|abc123", T - 5)]).Mood);
        Assert.Equal(CompanionMood.Cruising, Mood(items, [Reset("gemini:primary", T - 5)]).Mood);   // unknown window
        Assert.Equal(CompanionMood.Cruising, Mood(items, [Reset("claude:five_hour", T - 5)], ticked: ["codex:primary"]).Mood);   // an agent the card does not show
        Assert.Equal(CompanionMood.Cruising, Mood(items, [Reset("codex:primary", T + 600)]).Mood);   // a reset from the future is ignored
    }

    [Fact]
    public void GroundedBeatsCelebrating()
    {
        var items = new[] { W("codex:primary", 1), W("codex:secondary", 100, 10080) };
        Assert.Equal(CompanionMood.Grounded, Mood(items, [Reset("codex:primary", T - 5)]).Mood);
    }

    [Fact]
    public void CelebratingNeedsNoFreshReadingOfOtherWindows()
    {
        var items = new[] { W("codex:primary", 0, observed: T - 20) };
        Assert.Equal(CompanionMood.Celebrating, Mood(items, [Reset("codex:primary", T - 20)]).Mood);
    }

    [Fact]
    public void TightestModeStillCelebratesAResetOfAHiddenWindow()
    {
        // Weekly just reset (0%), the 5-hour window is at 30%: tightest mode shows only the 5h window, the weekly reset still celebrates.
        var weeklyReset = new[] { W("codex:primary", 30), W("codex:secondary", 0, 10080, resets: 1_600_000) };
        var s = Mood(weeklyReset, [Reset("codex:secondary", T - 30)], "tightest");
        Assert.Equal(CompanionMood.Celebrating, s.Mood);
        Assert.Equal("codex:secondary", s.WindowId);
        Assert.Equal(1_600_000.0, s.ResetsAt);
        var fiveReset = new[] { W("codex:primary", 0), W("codex:secondary", 40, 10080) };
        Assert.Equal(CompanionMood.Celebrating, Mood(fiveReset, [Reset("codex:primary", T - 30)], "tightest").Mood);
        // Without the reset the same readings are not celebrating, and the other agent stays out.
        Assert.Equal(CompanionMood.Cruising, Mood(fiveReset, mode: "tightest").Mood);
        var other = new[] { W("codex:primary", 5), W("claude:five_hour", 0) };
        Assert.Equal(CompanionMood.Cruising, Mood(other, [Reset("claude:five_hour", T - 30)], "tightest", ["codex:primary"]).Mood);
    }

    [Fact]
    public void NewestResetWinsAndCelebratingOverridesWorried()
    {
        var items = new[] { W("codex:primary", 0), W("codex:secondary", 90, 10080), W("claude:five_hour", 0) };
        var resets = new[] { Reset("codex:primary", T - 200), Reset("claude:five_hour", T - 20) };
        var s = Mood(items, resets);
        Assert.Equal(CompanionMood.Celebrating, s.Mood);   // celebrating overrides worried
        Assert.Equal("claude:five_hour", s.WindowId);   // the newest reset
        Assert.Equal("claude:five_hour", Mood(items, resets.Reverse().ToArray()).WindowId);   // input order does not matter
    }

    [Fact]
    public void CallerCanSupplyItsOwnStaleness()
    {
        var items = new[] { W("codex:primary", 95, observed: T - 10) };
        Assert.Equal(CompanionMood.Worried, Companion.State(items, T).Mood);
        Assert.Equal(CompanionMood.Unknown, Companion.State(items, T, isStale: _ => true).Mood);
    }

    [Fact]
    public void TheLineIsFilledIn()
    {
        var s = Mood([W("codex:primary", 28)]);
        Assert.Equal("Pilot is cruising: Codex 5h has 72% left.", Companion.Line(s, TestSupport.En));
        Assert.Equal("Pilot has no signal: no fresh quota reading yet.", Companion.Line(new CompanionState(CompanionMood.Unknown), TestSupport.En));
        foreach (var language in TraySettings.Languages.Where(l => l != TraySettings.FollowSystem))
            Assert.DoesNotContain("{", Companion.Line(s, new Loc(language)));
    }

    [Theory]
    [InlineData(99.5, "1% left", CompanionMood.Worried)]
    [InlineData(49.6, "50% left", CompanionMood.Alert)]
    [InlineData(49.4, "51% left", CompanionMood.Cruising)]
    [InlineData(80.6, "19% left", CompanionMood.Worried)]
    [InlineData(80.5, "20% left", CompanionMood.Alert)]
    public void PrintedPercentMatchesTheMood(double used, string text, CompanionMood expected)
    {
        var s = Mood([W("codex:primary", used)]);
        Assert.Equal(expected, s.Mood);
        Assert.Contains(text, Companion.Line(s, TestSupport.En));
    }

    [Fact]
    public void NearFullUsageNeverPrintsZeroLeftBelowOneHundred()
    {
        foreach (var used in new[] { 99.6, 99.99 })
        {
            var near = Mood([W("codex:primary", used)]);
            Assert.Equal(CompanionMood.Worried, near.Mood);
            Assert.Equal(1.0, near.LeftPercent);
        }
        Assert.Equal(0.0, Mood([W("codex:primary", 100)]).LeftPercent);
    }

    [Fact]
    public void LocalizedWindowTagAndGroundedCountdown()
    {
        var weekly = Mood([W("codex:secondary", 100, 10080, resets: T + 7_800)]);
        Assert.StartsWith("Pilot 停飛了：Codex 週 已達上限。", Companion.Line(weekly, TestSupport.Zh, T));
        Assert.DoesNotContain("wk wk", Companion.Line(weekly, TestSupport.En, T));
        Assert.Equal("Pilot is grounded: Codex wk has reached its limit. Back in 02:10:00.", Companion.Line(weekly, TestSupport.En, T));
        Assert.DoesNotContain("Back in", Companion.Line(weekly, TestSupport.En));   // no clock, no countdown
        var unknownLength = Mood([W("codex:primary", 30, null)]);
        Assert.Equal("Pilot is cruising: Codex has 70% left.", Companion.Line(unknownLength, TestSupport.En));
        var german = new Loc("de");
        Assert.Equal("5" + german["companion.tag.hour"], Companion.WindowTag(300, german));
        Assert.Equal("5小時", Companion.WindowTag(300, TestSupport.Zh));
        Assert.Equal("2d 3h 4min", Companion.Countdown(T + 2 * 86400 + 3 * 3600 + 4 * 60, T, TestSupport.En));
    }

    [Fact]
    public void EveryLanguageHasEveryMoodLineWithItsPlaceholders()
    {
        foreach (var language in TraySettings.Languages.Where(l => l != TraySettings.FollowSystem))
        {
            var loc = new Loc(language);
            foreach (var mood in CompanionMoods.All)
            {
                var text = loc["companion." + CompanionMoods.Name(mood)];
                Assert.False(string.IsNullOrEmpty(text) || text == "companion." + CompanionMoods.Name(mood), $"{mood} {language}");
                if (mood != CompanionMood.Unknown) { Assert.Contains("{agent}", text); Assert.Contains("{window}", text); }
                if (mood is CompanionMood.Cruising or CompanionMood.Alert or CompanionMood.Worried) Assert.Contains("{left}", text);
            }
        }
    }

    // MARK: Next change

    [Fact]
    public void NextChangeIsTheEarliestFutureMoment()
    {
        var items = new[] { W("codex:primary", 10, observed: T - 100, resets: T + 9_000), W("claude:five_hour", 20, observed: T - 10, resets: T + 600) };
        // The older reading turns stale first (observed + 300).
        Assert.Equal((double?)(T + 200), Companion.NextChange(items, [], T));
        // A reset ends its celebration five minutes after it.
        Assert.Equal((double?)(T + 50), Companion.NextChange([W("codex:primary", 10, resets: null)], [Reset("codex:primary", T - 250)], T));
        Assert.Null(Companion.NextChange([W("codex:primary", 10, resets: null)], [], T));
        // A boundary that equals now has not passed yet (the celebration lasts through its fifth minute): the caller must still wake after it.
        Assert.Equal((double?)T, Companion.NextChange([W("codex:primary", 10, resets: null)], [Reset("codex:primary", T - 300)], T));
        Assert.Null(Companion.NextChange([W("codex:primary", 10, resets: null)], [Reset("codex:primary", T - 300.1)], T));
        // A caller's deadline counts; a past or non-finite one does not.
        Assert.Equal((double?)(T + 5), Companion.NextChange([W("codex:primary", 10, resets: null)], [], T, [T + 5, T - 5, double.NaN]));
    }

    [Fact]
    public void ShareStateFallsBackToTheMainWindowOfAModelBucket()
    {
        // The deciding window is a Spark bucket; the main Codex window decides instead.
        var items = new[] { W("codex_spark:primary", 95, name: "Spark"), W("codex:primary", 30) };
        Assert.Equal("codex_spark:primary", Companion.State(items, T).WindowId);
        var share = Companion.ShareState(items, T);
        Assert.NotNull(share);
        Assert.Equal("codex:primary", share!.WindowId);
        Assert.Null(Companion.ShareState([W("codex_spark:primary", 95, name: "Spark")], T));
        Assert.Null(Companion.ShareState([], T));
    }

    [Fact]
    public void ResetLogKeepsFiveMinutes()
    {
        var log = new CompanionResetLog();
        Assert.True(log.Observe([("codex:primary", "A")], "A", T));
        Assert.False(log.Observe([], "A", T + 10));
        Assert.Single(log.Resets);
        log.Prune(T + 301);
        Assert.Empty(log.Resets);
    }

    [Fact]
    public void WindowsFromAStatusSnapshotKeepEstimatesOutOfTheDecision()
    {
        var snapshot = TestSupport.Load("ok.json");
        var items = CompanionWindows.From(snapshot);
        Assert.NotEmpty(items);
        Assert.All(items.Where(i => i.Estimate), i => Assert.True(i.Stale));
    }
}

/// <summary>QP-A-12: the same scenarios as <c>Tests/UsageCoreTests/CompanionAccountTests.swift</c> (shared file <c>Tests/Fixtures/companion-account.json</c>).</summary>
public class CompanionAccountTests
{
    public static IEnumerable<object[]> Names()
    {
        using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "companion-account.json")));
        foreach (var c in doc.RootElement.GetProperty("cases").EnumerateArray()) yield return [c.GetProperty("name").GetString()!];
    }

    [Theory]
    [MemberData(nameof(Names))]
    public void TheSharedScenarioGivesTheSameMood(string name)
    {
        using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "companion-account.json")));
        var root = doc.RootElement; var baseTime = root.GetProperty("base").GetDouble();
        var c = root.GetProperty("cases").EnumerateArray().First(x => x.GetProperty("name").GetString() == name);
        var tracker = new QuotaResetTracker(); var log = new CompanionResetLog();
        var state = new CompanionState(CompanionMood.Unknown);
        var mode = WindowsPerAgentMode.Normalize(c.GetProperty("mode").GetString());
        foreach (var step in c.GetProperty("steps").EnumerateArray())
        {
            var now = baseTime + step.GetProperty("now").GetDouble();
            var account = step.GetProperty("account").ValueKind == System.Text.Json.JsonValueKind.Null ? null : step.GetProperty("account").GetString();
            var items = new List<CompanionWindow>(); var stale = new HashSet<string>(); var found = new List<(string, string?)>();
            string? current = null;
            foreach (var w in step.GetProperty("windows").EnumerateArray())
            {
                var id = w.GetProperty("id").GetString()!; var used = w.GetProperty("used").GetDouble(); var resets = now + w.GetProperty("resets").GetDouble();
                var estimate = w.GetProperty("estimate").GetBoolean(); var isStale = w.GetProperty("stale").GetBoolean();
                items.Add(new CompanionWindow(id, id.StartsWith("claude") ? "Claude" : "Codex", used, false, estimate, false, resets, (int)w.GetProperty("mins").GetDouble()));
                if (isStale) { stale.Add(id); continue; }
                if (estimate) continue;
                var codex = CompanionAgents.AgentId(id) == "codex";
                if (codex) current = account;
                if (tracker.DidReset(id, codex ? account : null, used, resets, null, now)) found.Add((id, codex ? account : null));
            }
            log.Observe(found, current, now);
            state = Companion.State(items, now, null, null, mode, log.Resets, w => stale.Contains(w.Id));
        }
        var expect = c.GetProperty("expect");
        Assert.Equal(expect.GetProperty("mood").GetString(), CompanionMoods.Name(state.Mood));
        Assert.Equal(expect.GetProperty("window").ValueKind == System.Text.Json.JsonValueKind.Null ? null : expect.GetProperty("window").GetString(), state.WindowId);
    }

}
