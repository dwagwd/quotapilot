using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The share text model and its privacy rules, the offer rules, the placement and the settings (0.10.0 C4); the cases of <c>Tests/UsageCoreTests/CompanionShareTests.swift</c>.</summary>
public class CompanionShareTests
{
    const double T = 1_000_000.0;

    static CompanionWindow W(string id, double used, int? mins = 300, bool reached = false, string? name = null) =>
        new(id, name ?? (id.StartsWith("claude") ? "Claude" : "Codex"), used, reached, false, false, 1_003_600, mins, null);

    static CompanionState State(IReadOnlyList<CompanionWindow> items, IReadOnlyList<CompanionReset>? resets = null) => Companion.State(items, T, null, null, "all", resets);

    static CompanionReset Reset(string id, double at = T - 10) => new(id, at);

    [Fact]
    public void ResetHeadlinesNameTheAgentAndTheWindow()
    {
        var reset = new[] { Reset("codex:primary") };
        var weekly = CompanionShareContent.Make(State([W("codex:primary", 1, 10080)], reset), En)!;
        Assert.Equal(CompanionShareKind.Reset, weekly.Kind);
        Assert.Equal(CompanionMood.Celebrating, weekly.Mood);
        Assert.Equal("Codex weekly quota reset", weekly.Headline);
        Assert.Equal("wk", weekly.WindowTag);
        var hours = CompanionShareContent.Make(State([W("codex:primary", 1)], reset), En)!;
        Assert.Equal("Codex 5-hour quota reset", hours.Headline);
        Assert.Equal("5h", hours.WindowTag);
        var generic = CompanionShareContent.Make(State([W("codex:primary", 1, null)], reset), En)!;
        Assert.Equal("Codex quota reset", generic.Headline);
        Assert.Equal("", generic.WindowTag);
        Assert.Equal("Coderation", weekly.Wordmark);
        Assert.Equal("github.com/dwagwd/coderation", weekly.Address);
        Assert.Equal("Reset", hours.Pill);
    }

    [Fact]
    public void ModelOnlyBucketsAreNotShared()
    {
        var reset = new[] { Reset("codex_spark:primary") };
        Assert.Null(CompanionShareContent.Make(State([W("codex_spark:primary", 28)]), En));
        Assert.Null(CompanionShareContent.Make(State([W("codex_spark:primary", 1)], reset), En));
        Assert.Null(CompanionShareContent.Make(State([W("grok:session", 28)]), En));
        Assert.NotNull(CompanionShareContent.Make(State([W("codex:primary", 28)]), En));
        Assert.Equal("", CompanionShareContent.Make(State([W("codex:primary", 28)]), En)!.Pill);   // no pill on the status card: the headline has the window
    }

    [Fact]
    public void OnDemandHeadlineIsTheShareLeft()
    {
        var cruising = CompanionShareContent.Make(State([W("codex:primary", 28)]), En)!;
        Assert.Equal(CompanionShareKind.Status, cruising.Kind);
        Assert.Equal("Codex 5h: 72% left", cruising.Headline);
        Assert.Equal("Claude 5h: 7% left", CompanionShareContent.Make(State([W("claude:five_hour:primary", 93)]), En)!.Headline);
        Assert.Equal("Codex 5h: limit reached", CompanionShareContent.Make(State([W("codex:primary", 40, reached: true)]), En)!.Headline);
        Assert.Null(CompanionShareContent.Make(State([]), En));
        Assert.Equal("Share image: Codex 5h: 72% left", cruising.AccessibilityLabel);
        Assert.Equal(new[] { "Codex 5h: 72% left", "Coderation", "github.com/dwagwd/coderation" }, cruising.Strings);
    }

    [Fact]
    public void TheOfferRule()
    {
        var celebrating = State([W("codex:primary", 1)], [Reset("codex:primary")]);
        var cruising = State([W("codex:primary", 28)]);
        var spark = State([W("codex_spark:primary", 1)], [Reset("codex_spark:primary")]);
        bool Show(CompanionState s, bool pending = true, bool enabled = true, bool shown = true, bool sleeping = false) =>
            CompanionShareOffer.ShouldShow(pending, enabled, shown, sleeping, s, En);
        Assert.True(Show(celebrating));
        Assert.False(Show(celebrating, pending: false));   // once per reset: nothing pending
        Assert.False(Show(celebrating, enabled: false));   // the setting is off
        Assert.False(Show(celebrating, shown: false));   // Pilot is hidden
        Assert.False(Show(celebrating, sleeping: true));
        Assert.False(Show(cruising));   // only while celebrating
        Assert.False(Show(spark));   // nothing to share for a model bucket
        Assert.False(CompanionShareOffer.ShouldHide(celebrating));
        Assert.True(CompanionShareOffer.ShouldHide(cruising));
    }

    [Fact]
    public void EveryLanguageHasEveryShareString()
    {
        string[] keys = ["share.reset.weekly", "share.reset.hours", "share.reset.generic", "share.left", "share.limit", "share.pill.reset", "share.nothingModel", "share.alt", "share.menu",
                         "share.title", "share.save", "share.close", "share.saved", "share.failed", "share.format", "share.wide", "share.square", "share.note", "share.offer", "share.offerDismiss",
                         "share.offerSetting", "companion.menu", "companion.show", "companion.help", "companion.size", "companion.size.small", "companion.size.medium", "companion.size.large",
                         "companion.onTop", "companion.resetPosition", "companion.open", "companion.hide", "companion.offer", "companion.offerNote"];
        foreach (var language in TraySettings.Languages.Where(l => l != TraySettings.FollowSystem))
        {
            var loc = new Loc(language);
            foreach (var key in keys)
            {
                var text = loc[key];
                Assert.False(string.IsNullOrWhiteSpace(text) || text == key, $"{language} {key}");
                // A few words are the same in a language as in English ("Format" in French and German).
                if (language != "en" && !SameAsEnglishOk.Contains(key)) Assert.NotEqual(new Loc("en")[key], text);
            }
        }
    }

    [Fact]
    public void TheImageTextHoldsNoAccountPlanPathTokenModelOrProject()
    {
        // The home folder is built from pieces, so no real path is written in the source.
        var home = "/" + "Users" + "/" + "person" + "/";
        string[] secrets = ["person@example.com", "acct_9f3a77c1", "plus_secret_plan", home + "Projects/ledger", "gpt-5.3-codex-spark", "Project Ledger", "1234567 tokens", "ledger"];
        var dirty = string.Join(" ", secrets);
        var cases = new List<(string Label, IReadOnlyList<CompanionWindow> Items, IReadOnlyList<CompanionReset> Resets)>();
        foreach (var (id, mins, used, reached) in new (string, int, double, bool)[]
        {
            ("codex:primary", 300, 28.0, false),
            ("codex:gpt-5.3-codex-spark-person@example.com" + home + "ledger", 10080, 92.0, false),
            ("claude:seven_day:primary:Project Ledger", 10080, 60.0, true),
            ("antigravity:main:acct_9f3a77c1", 300, 10.0, false),
            ("cursor:monthly:plus_secret_plan", 43200, 55.0, false),
        })
        {
            cases.Add((id, new[] { W(id, used, mins, reached, dirty) }, Array.Empty<CompanionReset>()));
            cases.Add((id + " reset", new[] { W(id, 1, mins, false, dirty) }, new[] { Reset(id + "|acct_9f3a77c1") }));
        }
        var checkedCount = 0;
        foreach (var language in TraySettings.Languages.Where(l => l != TraySettings.FollowSystem))
        {
            var loc = new Loc(language);
            foreach (var (label, items, resets) in cases)
            {
                var content = CompanionShareContent.Make(State(items, resets), loc);
                Assert.True(content is not null, $"{language} {label}");
                var text = string.Join("\n", content!.Strings.Append(content.AccessibilityLabel));
                foreach (var secret in secrets) Assert.False(text.Contains(secret, StringComparison.OrdinalIgnoreCase), $"{language} {label}: \"{secret}\" in the image text");
                foreach (var fragment in new[] { "@", "token", "spark", "gpt", "plan", "~", "acct", home })
                    Assert.False(text.Contains(fragment, StringComparison.OrdinalIgnoreCase), $"{language} {label}: \"{fragment}\" in {text}");
                // Only a fixed agent name, a short tag, a whole percent, the wordmark and the address are ever drawn.
                Assert.Contains(new[] { "Codex", "Claude", "Antigravity", "Grok Build" }, name => content.Headline.Contains(name));
                Assert.Equal(content.Address, content.Strings.Last());
                Assert.Equal("Coderation", content.Wordmark);
                checkedCount++;
            }
        }
        Assert.Equal(10 * 10, checkedCount);
    }

    [Fact]
    public void AnAgentNameOfSeveralWordsCountsAsOneWord()
    {
        Assert.Equal(2, CompanionShareContent.WordCount("Codex の週間使用枠がリセット"));
        Assert.Equal(2, CompanionShareContent.WordCount("Grok Build の週間使用枠がリセット"));
        Assert.Equal(4, CompanionShareContent.WordCount("Grok Build TUI weekly quota reset"));
    }

    [Fact]
    public void ChineseAndJapaneseHeadlinesAreNeverTreatedAsSpaced()
    {
        Assert.False(CompanionShareContent.IsSpaced("Grok Build : 残り 100%"));
        Assert.False(CompanionShareContent.IsSpaced("Grok Build 每週 : 剩下 100%"));
        Assert.True(CompanionShareContent.IsSpaced("Grok Build TUI weekly quota reset"));
        Assert.True(CompanionShareContent.IsSpaced("Grok Build 주간 한도 초기화"));
    }

    [Fact]
    public void AgentNamesComeOnlyFromTheWindowIdPrefix()
    {
        Assert.Equal("Codex", CompanionShareContent.AgentName("codex:primary"));
        Assert.Equal("Codex", CompanionShareContent.AgentName("codex_spark:primary"));
        Assert.Equal("Claude", CompanionShareContent.AgentName("claude:five_hour:primary"));
        Assert.Equal("Grok Build", CompanionShareContent.AgentName("cursor:monthly"));
        Assert.Equal("Grok Build TUI", CompanionShareContent.AgentName("grok:session"));
        Assert.Equal("", CompanionShareContent.AgentName(""));
        Assert.Equal("", CompanionShareContent.AgentName(null));
    }

    // MARK: First-run offer

    static readonly HashSet<string> SameAsEnglishOk = ["share.format"];

    [Fact]
    public void TheFirstRunDecisionReadsTheSettingsFileBeforeItIsLoaded()
    {
        // No settings file and no stored version: offered. A saved file, a stored version or a start that opens the card: not.
        Assert.True(TrayController.ShouldOfferCompanion(false, false, null));
        Assert.False(TrayController.ShouldOfferCompanion(true, false, null));
        Assert.False(TrayController.ShouldOfferCompanion(false, false, "0.9.22"));
        Assert.False(TrayController.ShouldOfferCompanion(false, true, null));
    }

    [Fact]
    public void TheCompanionIsOfferedOnlyToANewInstallOnce()
    {
        Assert.True(CompanionOffer.IsNewInstall(false, false, null));
        Assert.True(CompanionOffer.IsNewInstall(false, false, ""));
        Assert.False(CompanionOffer.IsNewInstall(true, false, null));   // settings saved by an earlier run
        Assert.False(CompanionOffer.IsNewInstall(false, true, null));   // already asked
        Assert.False(CompanionOffer.IsNewInstall(false, false, "0.9.22"));   // a version of an earlier run is stored
        Assert.True(CompanionOffer.ShouldOffer(true, false));
        Assert.False(CompanionOffer.ShouldOffer(true, true));
        Assert.False(CompanionOffer.ShouldOffer(false, false));
    }

    // MARK: Placement

    static readonly CompanionScreen Primary = new("1920x1080@1", new PixelArea(0, 0, 1920, 1040));
    static readonly CompanionScreen Side = new("1280x1024@1", new PixelArea(1920, 0, 1280, 984));

    [Fact]
    public void TheDefaultSpotIsTheLowerRightLeftOfTheCard()
    {
        var spot = CompanionPlacement.Frame(64, new Dictionary<string, double[]>(), null, [Primary, Side], 24, 332);
        Assert.Equal((1920 - 64 - 24 - 332, 1040 - 64 - 24), spot);
    }

    [Fact]
    public void ARememberedSpotIsPerScreenAndTheLastScreenComesFirst()
    {
        var saved = new Dictionary<string, double[]> { [Primary.Key] = [100, 200, 1], [Side.Key] = [10, 20, 2] };
        Assert.Equal((100, 200), CompanionPlacement.Frame(64, saved, Primary.Key, [Primary, Side], 24));
        Assert.Equal((1920 + 10, 20), CompanionPlacement.Frame(64, saved, Side.Key, [Primary, Side], 24));
        // A screen that is gone: the other one with a spot is used.
        Assert.Equal((100, 200), CompanionPlacement.Frame(64, saved, Side.Key, [Primary], 24));
    }

    [Fact]
    public void ASpotIsPulledBackOntoAScreen()
    {
        var off = new Dictionary<string, double[]> { [Primary.Key] = [5000, 5000, 1] };
        Assert.Equal((1920 - 64, 1040 - 64), CompanionPlacement.Frame(64, off, Primary.Key, [Primary], 24));
        Assert.Equal((0, 0), CompanionPlacement.Dropped(-300, -10, 64, [Primary]));
        var broken = new Dictionary<string, double[]> { [Primary.Key] = [double.NaN, 1, 1] };
        Assert.Equal((1920 - 64 - 24, 1040 - 64 - 24), CompanionPlacement.Frame(64, broken, Primary.Key, [Primary], 24));
    }

    [Fact]
    public void RecordAndResizeKeepTheCentre()
    {
        var spot = CompanionPlacement.Record(1950, 30, 64, [Primary, Side]).Value;
        Assert.Equal(Side.Key, spot.Key);
        Assert.Equal((30.0, 30.0), (spot.X, spot.Y));
        Assert.Equal((200 + (64 - 96) / 2, 300 + (64 - 96) / 2), CompanionPlacement.Resized(200, 300, 64, 96, [Primary]));
        Assert.Equal((0, 0), CompanionPlacement.Resized(0, 0, 64, 96, [Primary]));
    }

    [Fact]
    public void TheOfferSitsAbovePilotBelowItAtTheTopAndStaysOnScreen()
    {
        var screen = new PixelArea(0, 0, 1440, 875);
        var normal = CompanionPlacement.OfferSpot(180, 30, 1300, 700, 64, screen);
        Assert.Equal((1300 + 64 - 180, 700 - 30 - 6), normal);   // right edges line up
        var top = CompanionPlacement.OfferSpot(180, 30, 600, 5, 64, screen);
        Assert.True(top.Y > 5, "no room above: below Pilot");
        var left = CompanionPlacement.OfferSpot(180, 30, 0, 400, 40, screen);
        Assert.True(left.X >= 4, "never off the left edge");
    }

    [Fact]
    public void RememberedSpotsKeepTheEightMostRecentScreens()
    {
        var stored = new Dictionary<string, double[]>();
        for (var i = 0; i < 10; i++) stored = CompanionPlacement.Remember(stored, "screen" + i, i, i, i + 1);
        Assert.Equal(8, stored.Count);
        Assert.False(stored.ContainsKey("screen0"));
        Assert.True(stored.ContainsKey("screen9"));
        // Damaged entries are dropped.
        var cleaned = CompanionPlacement.Sanitize(new Dictionary<string, double[]> { ["a"] = [1], ["b"] = [double.NaN, 2, 3], ["c"] = [4, 5, 6], [""] = [1, 2, 3] });
        Assert.Equal(new[] { "c" }, cleaned.Keys.ToArray());
    }

    [Fact]
    public void ScreenKeysAreNumberedWhenTwoScreensLookAlike()
    {
        Assert.Equal(new[] { "1920x1080@1", "1920x1080@1#2", "2560x1440@1.5" }, CompanionPlacement.ScreenKeys([(1920, 1080, 1.0), (1920, 1080, 1.0), (2560, 1440, 1.5)]));
    }
}

public class CompanionSettingsTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-companion-settings-" + Guid.NewGuid().ToString("N"));
    string File_ => Path.Combine(dir, "tray-settings.json");
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    [Fact]
    public void DefaultsAreOffForExistingUsersAndOnForTheRest()
    {
        var s = new TraySettings();
        Assert.False(s.CompanionEnabled);
        Assert.Equal("medium", s.CompanionSize);
        Assert.True(s.CompanionOnTop);
        Assert.True(s.CompanionShareOnReset);
        Assert.False(s.CompanionOffered);
        Assert.Empty(s.CompanionPositions);
        Assert.Null(s.CompanionLastScreen);
    }

    [Fact]
    public void AnOlderFileWithoutTheCompanionKeysReadsAsOffAndKeepsItsValues()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, "{\"Language\":\"ja\",\"RefreshValue\":5,\"RefreshUnit\":\"minutes\",\"WindowsPerAgent\":\"tightest\"}");
        var s = TraySettings.Load(File_);
        Assert.Equal("ja", s.Language);
        Assert.Equal("tightest", s.WindowsPerAgent);
        Assert.False(s.CompanionEnabled);
        Assert.False(s.CompanionOffered);
        Assert.Equal("medium", s.CompanionSize);
        Assert.True(s.CompanionOnTop);
    }

    [Fact]
    public void RoundTripsEveryCompanionValue()
    {
        var s = new TraySettings
        {
            CompanionEnabled = true, CompanionSize = "large", CompanionOnTop = false, CompanionShareOnReset = false, CompanionOffered = true,
            CompanionPositions = new Dictionary<string, double[]> { ["1920x1080@1"] = [120, 340, 5] }, CompanionLastScreen = "1920x1080@1",
        };
        Assert.True(s.Save(File_));
        var back = TraySettings.Load(File_);
        Assert.True(back.CompanionEnabled);
        Assert.Equal("large", back.CompanionSize);
        Assert.False(back.CompanionOnTop);
        Assert.False(back.CompanionShareOnReset);
        Assert.True(back.CompanionOffered);
        Assert.Equal("1920x1080@1", back.CompanionLastScreen);
        Assert.Equal(new[] { 120.0, 340.0, 5.0 }, back.CompanionPositions["1920x1080@1"]);
    }

    [Fact]
    public void InvalidStoredValuesFallBack()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, "{\"CompanionSize\":\"huge\",\"CompanionPositions\":{\"a\":[1],\"b\":[10,20,3]},\"CompanionLastScreen\":\"\"}");
        var s = TraySettings.Load(File_);
        Assert.Equal("medium", s.CompanionSize);
        Assert.Equal(new[] { "b" }, s.CompanionPositions.Keys.ToArray());
        Assert.Null(s.CompanionLastScreen);
        File.WriteAllText(File_, "{\"CompanionPositions\":null,\"CompanionSize\":\"SMALL\"}");
        Assert.Equal("small", TraySettings.Load(File_).CompanionSize);
    }

    [Fact]
    public void TheModelSavesTheCompanionSettingsAndTheSpotQuietly()
    {
        var m = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings(), File_);
        var changes = 0;
        m.TrayChanged += () => changes++;
        m.SetCompanionEnabled(true); m.SetCompanionSize("small"); m.SetCompanionOnTop(false); m.SetCompanionShareOnReset(false);
        Assert.Equal(4, changes);
        m.SetCompanionOffered();
        m.RememberCompanionSpot("1920x1080@1", 10, 20, 3);
        Assert.Equal(4, changes);   // the offer flag and the spot redraw nothing
        var back = TraySettings.Load(File_);
        Assert.True(back.CompanionEnabled); Assert.Equal("small", back.CompanionSize); Assert.False(back.CompanionOnTop); Assert.False(back.CompanionShareOnReset);
        Assert.True(back.CompanionOffered);
        Assert.Equal("1920x1080@1", back.CompanionLastScreen);
        Assert.Equal(10.0, back.CompanionPositions["1920x1080@1"][0]);
        m.ForgetCompanionSpot("1920x1080@1");
        Assert.Empty(TraySettings.Load(File_).CompanionPositions);
    }
}
