using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

public class CardOptionsTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-card-" + Guid.NewGuid().ToString("N"));
    string File_ => Path.Combine(dir, "tray-settings.json");
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    static CardModel Model(CardOptions? o = null) => CardModel.From(Load("ok.json"), Now, En, null, o);

    // ---- settings ----

    [Fact]
    public void DefaultsMatchMacOs()
    {
        var s = new TraySettings();
        Assert.True(s.AlwaysOnTop);
        Assert.False(s.Collapsed);
        Assert.Null(s.CardX);
        Assert.Equal("bars", s.CardStyle);
    }

    [Fact]
    public void CardSettingsRoundTrip()
    {
        var s = new TraySettings
        {
            AlwaysOnTop = false, Collapsed = true, CardX = -1200, CardY = 40, CardStyle = "compact", MultipleQuotas = true,
            WindowIds = ["codex:primary"], QuotaSort = "mostUsed", PinnedProvider = "claude", CustomColors = true, TextColor = "#112233", BackgroundColor = "#AABBCC",
        };
        Assert.True(s.Save(File_));
        var back = TraySettings.Load(File_);
        Assert.False(back.AlwaysOnTop);
        Assert.True(back.Collapsed);
        Assert.Equal((-1200, 40), (back.CardX!.Value, back.CardY!.Value));
        Assert.Equal("compact", back.CardStyle);
        Assert.Equal(["codex:primary"], back.WindowIds);
        Assert.Equal("mostUsed", back.QuotaSort);
        Assert.Equal("claude", back.PinnedProvider);
        Assert.True(back.CustomColors);
        Assert.Equal("#112233", back.TextColor);
    }

    [Fact]
    public void InvalidCardValuesFallBackFieldByField()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, """
        {"Language":"en","CardStyle":"fancy","QuotaSort":"x","PinnedProvider":"nobody","TextColor":"red","BackgroundColor":"#12","CardX":5,"CardY":9999999,"WindowIds":null,"AlwaysOnTop":false}
        """);
        var s = TraySettings.Load(File_);
        Assert.Equal("en", s.Language);
        Assert.False(s.AlwaysOnTop);
        Assert.Equal("bars", s.CardStyle);
        Assert.Equal("detected", s.QuotaSort);
        Assert.Equal("", s.PinnedProvider);
        Assert.Equal(CardOptions.DefaultText, s.TextColor);
        Assert.Equal(CardOptions.DefaultBackground, s.BackgroundColor);
        Assert.Null(s.CardX);
        Assert.Null(s.CardY);
        Assert.Empty(s.WindowIds);
    }

    [Fact]
    public void OldSettingsFileGetsOverlayDefaults()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, """{"Language":"zh-Hant","RefreshValue":5,"RefreshUnit":"minutes","EnergySaver":true}""");
        var s = TraySettings.Load(File_);
        Assert.Equal("zh-Hant", s.Language);
        Assert.True(s.AlwaysOnTop);
    }

    [Fact]
    public void ModelSettersPersistAndValidate()
    {
        var m = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings(), File_);
        var tray = 0;
        m.TrayChanged += () => tray++;
        m.SetCardStyle("compact"); m.SetCardStyle("nonsense");
        m.SetQuotaSort("name"); m.SetPinnedProvider("codex"); m.SetPinnedProvider("zzz");
        m.SetCustomColors(true); m.SetColors("#abcdef", "bad");
        m.SetAlwaysOnTop(false); m.SetCollapsed(true);
        m.SetCardPosition(10, 20);
        Assert.Equal(7, tray); // the move is quiet: the card needs no redraw
        var back = TraySettings.Load(File_);
        Assert.Equal("compact", back.CardStyle);
        Assert.Equal("name", back.QuotaSort);
        Assert.Equal("codex", back.PinnedProvider);
        Assert.Equal("#ABCDEF", back.TextColor);
        Assert.Equal(CardOptions.DefaultBackground, back.BackgroundColor);
        Assert.False(back.AlwaysOnTop);
        Assert.True(back.Collapsed);
        Assert.Equal((10, 20), (back.CardX!.Value, back.CardY!.Value));
    }

    [Fact]
    public void TickingWindowsStartsFromAllAndGoesBackToNothingTicked()
    {
        var m = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings(), File_) { Status = Load("ok.json") };
        m.SetWindowTicked("codex:secondary", false);
        Assert.Equal(["codex:primary", "claude:five_hour:primary", "claude:seven_day:primary"], m.Tray.WindowIds);
        m.SetWindowTicked("codex:secondary", true);
        Assert.Empty(m.Tray.WindowIds);
    }

    // ---- placement ----

    static readonly PixelArea Main = new(0, 0, 1920, 1040);
    static readonly PixelArea Right = new(1920, 0, 1920, 1040);

    [Fact]
    public void VisiblePositionIsKept() => Assert.Equal((100, 50), CardPlacement.Clamp(100, 50, 320, 200, [Main]));

    [Fact]
    public void PositionOnRemovedMonitorMovesBackOntoTheScreen()
    {
        // Saved on a second monitor to the right, which is gone now.
        Assert.Equal((1600, 840), CardPlacement.Clamp(2500, 900, 320, 200, [Main]));
        Assert.Equal((0, 0), CardPlacement.Clamp(-3000, -500, 320, 200, [Main]));
    }

    [Fact]
    public void SecondMonitorKeepsItsPositionAndPartlyOffScreenIsPulledIn()
    {
        Assert.Equal((2500, 800), CardPlacement.Clamp(2500, 800, 320, 200, [Main, Right]));
        var (x, _) = CardPlacement.Clamp(1900, 100, 320, 200, [Main, Right]);
        Assert.True(x + 320 <= 1920 || x >= 1920);
    }

    [Fact]
    public void DefaultSpotIsBottomRightWithMargin() =>
        Assert.Equal((1920 - 320 - 12, 1040 - 200 - 12), CardPlacement.DefaultSpot(Main, 320, 200, 12));

    // ---- card model ----

    [Fact]
    public void DefaultOptionsKeepTheCliOrder()
    {
        var m = Model();
        Assert.Equal(["Codex", "Claude"], m.Groups.Select(g => g.Name));
        Assert.Equal(4, m.Rows.Count);
    }

    [Fact]
    public void TickingAWindowChoosesItsAgentAndShowsAllItsWindows()
    {
        // Only Codex's 5-hour window is ticked: Claude (no tick) is hidden, Codex shows both of its windows.
        var m = Model(new CardOptions { WindowIds = ["codex:primary"] });
        Assert.Equal(["codex:primary", "codex:secondary"], m.Rows.Select(r => r.Id));
        // Only the weekly window ticked: the 5-hour window (the one that may bind) still shows.
        var weekly = Model(new CardOptions { WindowIds = ["codex:secondary"] });
        Assert.Equal(["codex:primary", "codex:secondary"], weekly.Rows.Select(r => r.Id));
        Assert.Equal(4, Model(new CardOptions { WindowIds = ["codex:primary", "claude:seven_day:primary"] }).Rows.Count);
    }

    [Fact]
    public void AWindowTheBackendNoLongerReportsKeepsThatAgentVisible()
    {
        var m = Model(new CardOptions { WindowIds = ["codex:primary", "claude:gone"] });
        Assert.Equal(["codex:primary", "codex:secondary", "claude:five_hour:primary", "claude:seven_day:primary"], m.Rows.Select(r => r.Id));
    }

    [Fact]
    public void MostUsedPutsTheBusiestAgentFirstAndPinWins()
    {
        // Codex peaks at 92, Claude at 78.
        Assert.Equal(["Codex", "Claude"], Model(new CardOptions { Sort = "mostUsed" }).Groups.Select(g => g.Name));
        Assert.Equal(["Claude", "Codex"], Model(new CardOptions { Sort = "mostUsed", Pinned = "claude" }).Groups.Select(g => g.Name));
        Assert.Equal(["Claude", "Codex"], Model(new CardOptions { Sort = "name" }).Groups.Select(g => g.Name));
    }

    [Fact]
    public void ResetSoonestUsesTheNearestFutureReset()
    {
        var m = Model(new CardOptions { Sort = "resetSoonest" });
        var soonest = m.Rows.Where(r => r.ResetsAt > Now).OrderBy(r => r.ResetsAt).First();
        Assert.Equal(soonest.Agent, m.Groups[0].Name);
    }

    [Fact]
    public void CompactLineListsEveryWindowOfTheAgent()
    {
        var line = Model().Groups[1].Line;
        Assert.StartsWith("Claude  5h 45%", line);
        Assert.Contains("wk 78%", line);
    }

    [Fact]
    public void DetailedHasAPrimaryWindowAndExtraLinesOnlyWithMultiple()
    {
        var single = Model(new CardOptions { Style = "detailed" });
        Assert.Equal("codex:primary", single.Primary!.Id);
        Assert.Empty(single.ExtraLines);
        var many = Model(new CardOptions { Style = "detailed", Multiple = true });
        Assert.Equal(2, many.ExtraLines.Count);
        Assert.StartsWith("Codex  wk 51%", many.ExtraLines[0]);
        Assert.StartsWith("Claude  5h 45%", many.ExtraLines[1]);
    }

    // ---- windows per agent (same cases as Tests/UsageCoreTests/WindowsPerAgentTests.swift) ----

    [Fact]
    public void TightestKeepsOneWindowPerAgentWithItsTag()
    {
        var m = Model(new CardOptions { WindowsPerAgent = "tightest" });
        Assert.Equal(["codex:primary", "claude:seven_day:primary"], m.Rows.Select(r => r.Id));   // 92% beats 51%; 78% beats 45%
        Assert.StartsWith("Codex  5h 92%", m.Groups[0].Line);
        Assert.Equal("Codex 5h 92%", m.CollapsedText);
    }

    [Fact]
    public void TightestWithOnlyTheWeeklyTickedStillShowsTheBindingWindow()
    {
        var m = Model(new CardOptions { WindowsPerAgent = "tightest", WindowIds = ["codex:secondary"] });
        Assert.Equal(["codex:primary"], m.Rows.Select(r => r.Id));
    }

    [Fact]
    public void AllIsTheDefaultAndKeepsEveryWindow()
    {
        Assert.Equal("all", new CardOptions().WindowsPerAgent);
        Assert.Equal(4, Model(new CardOptions { WindowsPerAgent = "all" }).Rows.Count);
        Assert.Equal(4, Model(new CardOptions { WindowsPerAgent = "banana" }).Rows.Count);
    }

    static WindowRow Row(string id, double? used, int? mins, bool stale = false, bool estimate = false, bool limit = false) =>
        new(id, "", 0, Severity.Ok, "", "A", null, "t", "", id, "a", used, null, mins, stale, estimate, limit);

    [Fact]
    public void AnEstimateNeverBeatsAnExactReadingAndAReachedLimitCountsAsFull()
    {
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", 92, 300), Row("a:w", 95, 10080, stale: true, estimate: true)])!.Id);
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", 10, 300, stale: true), Row("a:w", 95, 10080, stale: true, estimate: true)])!.Id);
        Assert.Equal("a:w", WindowsPerAgentMode.TightestOf([Row("a:w", 95, 10080, stale: true, estimate: true)])!.Id);
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", 40, 300, limit: true), Row("a:w", 90, 10080)])!.Id);
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", null, 300, limit: true), Row("a:w", 90, 10080)])!.Id);
    }

    [Fact]
    public void TightestPicksTheHighestUsedThenTheShorterWindow()
    {
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:w", 40, 10080), Row("a:p", 40, 300)])!.Id);
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", 40, 300), Row("a:w", 40, 10080)])!.Id);
        Assert.Equal("a:y", WindowsPerAgentMode.TightestOf([Row("a:x", 40, null), Row("a:y", 40, 60)])!.Id);   // unknown length counts as the longest
        Assert.Equal("a:w", WindowsPerAgentMode.TightestOf([Row("a:p", 20, 300), Row("a:w", 60, 10080)])!.Id);
        Assert.Null(WindowsPerAgentMode.TightestOf([]));
    }

    [Fact]
    public void TightestPrefersFreshWindowsAndIgnoresInvalidPercentages()
    {
        Assert.Equal("a:w", WindowsPerAgentMode.TightestOf([Row("a:p", 95, 300, stale: true), Row("a:w", 30, 10080)])!.Id);
        Assert.Equal("a:p", WindowsPerAgentMode.TightestOf([Row("a:p", 95, 300, stale: true), Row("a:w", 30, 10080, stale: true)])!.Id);
        Assert.Equal("a:z", WindowsPerAgentMode.TightestOf([Row("a:x", null, 60), Row("a:y", 150, 120), Row("a:z", 3, 300)])!.Id);
        Assert.Equal("a:x", WindowsPerAgentMode.TightestOf([Row("a:y", null, 300), Row("a:x", null, 60)])!.Id);   // no percentage anywhere: the shortest
    }

    [Fact]
    public void CollapsedCardListsTheWindowsOfTheFirstAgent()
    {
        var all = Model(new CardOptions { Collapsed = true });
        Assert.Equal("Codex 5h 92% · wk 51%", all.CollapsedText);
        Assert.Equal(Severity.Critical, all.CollapsedSeverity);
        Assert.Contains("\n", all.CollapsedTooltip);   // one line per window, each with its reset
        Assert.Equal("Codex 5h 92%", Model(new CardOptions { Collapsed = true, WindowsPerAgent = "tightest" }).CollapsedText);
    }

    [Fact]
    public void WindowsPerAgentIsStoredSanitizedAndOldFilesReadAll()
    {
        Assert.Equal("all", new TraySettings().WindowsPerAgent);
        var dir2 = Path.Combine(Path.GetTempPath(), "qp-wpa-" + Guid.NewGuid().ToString("N"));
        try
        {
            var path = Path.Combine(dir2, "tray-settings.json");
            Directory.CreateDirectory(dir2);
            File.WriteAllText(path, "{\"Language\":\"en\"}");
            Assert.Equal("all", TraySettings.Load(path).WindowsPerAgent);
            File.WriteAllText(path, "{\"WindowsPerAgent\":\"sum\"}");
            Assert.Equal("all", TraySettings.Load(path).WindowsPerAgent);
            Assert.True(new TraySettings { WindowsPerAgent = "tightest" }.Save(path));
            Assert.Equal("tightest", TraySettings.Load(path).WindowsPerAgent);
            Assert.Equal("tightest", CardOptions.From(new TraySettings { WindowsPerAgent = "tightest" }).WindowsPerAgent);
        }
        finally { try { Directory.Delete(dir2, true); } catch (IOException) { } }
    }

    [Theory]
    [InlineData("bars", false, 320)]
    [InlineData("compact", false, 360)]
    [InlineData("detailed", false, 320)]
    [InlineData("bars", true, 230)]
    public void CardWidthFollowsStyleAndCollapse(string style, bool collapsed, double width) =>
        Assert.Equal(width, new CardOptions { Style = style, Collapsed = collapsed }.Width);

    [Fact]
    public void OptionsComeFromTraySettings()
    {
        var o = CardOptions.From(new TraySettings { CardStyle = "detailed", Collapsed = true, PinnedProvider = "codex", CustomColors = true });
        Assert.Equal("detailed", o.Style);
        Assert.True(o.Collapsed);
        Assert.Equal("codex", o.Pinned);
        Assert.True(o.CustomColors);
    }
}

public class ReviewFixTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-rev-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    [Fact]
    public void AllUnknownTickedWindowsFallBackToAllRows()
    {
        var m = CardModel.From(TestSupport.Load("ok.json"), TestSupport.Now, TestSupport.En, null, new CardOptions { WindowIds = ["gone:1", "gone:2"] });
        Assert.Equal(4, m.Rows.Count);
    }

    [Fact]
    public void NoOverlapFallsBackToThePrimaryScreen()
    {
        var left = new PixelArea(-1920, 0, 1920, 1040);
        var main = new PixelArea(0, 0, 1920, 1040);
        Assert.Equal((1600, 840), CardPlacement.Clamp(9000, 9000, 320, 200, [left, main], main));
        Assert.Equal((-1920, 100), CardPlacement.Clamp(-2000, 100, 320, 200, [left, main], main)); // overlaps the left monitor at negative X
        Assert.Equal((0, 0), CardPlacement.Clamp(5, 5, 4000, 3000, [main], main)); // larger than the area
    }

    [Fact]
    public void OutOfRangePositionKeepsTheOtherSettings()
    {
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "t.json");
        File.WriteAllText(path, """{"Language":"zh-Hant","RefreshValue":5,"RefreshUnit":"minutes","CardX":99999999999,"CardY":4,"CardStyle":"compact"}""");
        var s = TraySettings.Load(path);
        Assert.Equal("zh-Hant", s.Language);
        Assert.Equal(5, s.RefreshValue);
        Assert.Equal("compact", s.CardStyle);
        Assert.Null(s.CardX);
    }
}
