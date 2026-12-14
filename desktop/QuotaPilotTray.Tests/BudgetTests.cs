using Avalonia;
using Avalonia.VisualTree;
using System.Text.Json;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>"Budget by model" (docs/PLAN-model-budget.md, B3): the tolerant parser of the status JSON block, the section text in every language, and the window.</summary>
public class BudgetTests
{
    static readonly string[] All = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"];

    static JsonElement Root(string json) => JsonDocument.Parse(json).RootElement.Clone();
    static string WithBudget(string budget) => "{\"windows\":[],\"errors\":{},\"budget\":" + budget + "}";

    [Fact]
    public void ParsesTheBlockOfStatusJson()
    {
        var b = Load("budget.json").Budget;
        Assert.NotNull(b);
        Assert.Equal("2026-12-14", b!.ReadAt);
        Assert.Equal(2, b.Windows.Count);
        var five = b.Windows[0];
        Assert.True(five.Converted);
        Assert.Equal(58.9, five.RemainingPercent); Assert.Equal(1840, five.RemainingCredits); Assert.Equal(6, five.UnexplainedPercent);
        Assert.Equal(["gpt-6.2-astra", "gpt-6.2-sol", "gpt-6-luna"], five.ByModel.Select(s => s.Name));
        Assert.Equal(26, five.Outlook[0].TurnsLeft);
        Assert.Equal(86, five.CalibrationSamples); Assert.Equal(9000, five.CalibrationAgeSeconds);
        Assert.False(b.Windows[1].Converted);
    }

    [Theory]
    [InlineData("null")]
    [InlineData("[]")]
    [InlineData("\"x\"")]
    [InlineData("{}")]
    [InlineData("{\"schema\":\"other/1\",\"windows\":[{\"id\":\"codex:primary\"}]}")]
    [InlineData("{\"schema\":\"quotapilot.budget/1\",\"unavailable\":\"accountChanged\",\"windows\":[{\"id\":\"codex:primary\",\"converted\":true}]}")]
    [InlineData("{\"schema\":\"quotapilot.budget/1\",\"unavailable\":null,\"windows\":[]}")]
    [InlineData("{\"schema\":\"quotapilot.budget/1\",\"unavailable\":null,\"windows\":\"oops\"}")]
    [InlineData("{\"schema\":\"quotapilot.budget/1\",\"unavailable\":null,\"windows\":[{\"id\":\"claude:five_hour:primary\"},7,null]}")]
    public void MissingOtherOrUnavailableBlocksGiveNothing(string budget)
    {
        Assert.Null(BudgetParser.Parse(Root(WithBudget(budget))));
        Assert.Null(StatusParser.Parse(WithBudget(budget)).Budget);
        Assert.Null(BudgetSection.Build(StatusParser.Parse(WithBudget(budget)).Budget, En));
    }

    [Theory]
    [InlineData("quotapilot.budget/9")]
    [InlineData("quotapilot.budget/")]
    [InlineData("quotapilot.budget/1x")]
    [InlineData("quotapilot.budget")]
    public void OnlyTheSupportedSchemaVersionIsRead(string schema)
    {
        var json = "{\"windows\":[],\"errors\":{},\"budget\":{\"schema\":\"" + schema + "\",\"unavailable\":null,\"windows\":[{\"id\":\"codex:primary\",\"window\":\"5h\"}]}}";
        var s = StatusParser.Parse(json);
        Assert.Null(s.Budget); Assert.NotNull(s.Windows);   // the rest of the status stays usable
    }

    [Theory]
    [InlineData("codex:secondary", "")]
    [InlineData("codex:secondary", ",\"window\":null")]
    [InlineData("codex:secondary", ",\"window\":\"5h\"")]
    [InlineData("codex:primary", ",\"window\":\"monthly\"")]
    [InlineData("codex:primary", ",\"window\":7")]
    public void AMissingInvalidOrMismatchedWindowKindIsSkippedNotInvented(string id, string kind)
    {
        var json = WithBudget("{\"schema\":\"quotapilot.budget/1\",\"unavailable\":null,\"windows\":[{\"id\":\"" + id + "\"" + kind + ",\"converted\":false}]}");
        Assert.Null(StatusParser.Parse(json).Budget);
    }

    [Fact]
    public void AWindowPastItsResetIsNotShown()
    {
        var status = Load("budget.json").Budget;   // the 5-hour window resets at 1795859166, the weekly one at 1796303691
        Assert.Equal(2, BudgetSection.Build(status, En, Now)!.Windows.Count);
        Assert.Equal(["codex:secondary"], BudgetSection.Build(status, En, 1795859200)!.Windows.Select(w => w.Id));
        Assert.Null(BudgetSection.Build(status, En, 1796400000));
        Assert.Null(CardModel.From(Load("budget.json"), 1796400000, En).Budget);
    }

    [Fact]
    public void NumbersFollowTheLanguageAndSingularFormsAreUsed()
    {
        var de = BudgetSection.Build(Load("budget.json").Budget, new Loc("de"))!.Windows[0];
        Assert.Equal("22%", de.Used[0].Detail); Assert.Equal("3,0%", de.Used[2].Detail); Assert.Equal("Übrig 59% ≈ 1,8K Credits", de.Left);
        Assert.Contains("2,9M", de.Outlook[0].Detail);
        var json = Fixture("budget.json").Replace("\"turnsLeft\": 26", "\"turnsLeft\": 1").Replace("\"tokensLeft\": 2900000", "\"tokensLeft\": 1");
        var one = BudgetSection.Build(StatusParser.Parse(json).Budget, En)!.Windows[0].Outlook[0];
        Assert.Equal("about 1 more turn · about 1 token", one.Detail);
        Assert.Equal("about 180 more turns · about 15.4M tokens", BudgetSection.Build(Load("budget.json").Budget, En)!.Windows[0].Outlook[1].Detail);
        foreach (var lang in All) Assert.DoesNotContain("{", BudgetSection.Build(StatusParser.Parse(json).Budget, new Loc(lang))!.Windows[0].Outlook[0].Detail);
    }

    [AvaloniaFact]
    public void TheHostRedrawsThenClosesTheOpenWindowAndForgetsItOnClose()
    {
        var status = Load("budget.json").Budget;
        var host = new BudgetWindowHost(section => new BudgetWindow(En, section));
        host.Sync(BudgetSection.Build(status, En, Now));   // nothing open: nothing happens
        Assert.Null(host.Current);
        host.Open(BudgetSection.Build(status, En, Now)!);
        var first = host.Current; Assert.NotNull(first);
        host.Open(BudgetSection.Build(status, En, Now)!);
        Assert.Same(first, host.Current);   // repeated activation reuses it
        // Another account's reading replaces the figures in the same window.
        var other = StatusParser.Parse(Fixture("budget.json").Replace("gpt-6.2-astra", "gpt-6.1-terra").Replace("gpt-6-2-astra", "gpt-6-1-terra")).Budget;
        host.Sync(BudgetSection.Build(other, En, Now));
        first!.UpdateLayout();
        Assert.Contains("gpt-6.1-terra", AllText(first!)); Assert.DoesNotContain("gpt-6.2-astra", AllText(first!));
        // An unavailable reading (or one past the reset) closes it and drops the reference.
        var closed = false; first!.Closed += (_, _) => closed = true;
        host.Sync(null);
        Assert.True(closed); Assert.Null(host.Current);
        host.Open(BudgetSection.Build(status, En, Now)!);
        var second = host.Current; Assert.NotSame(first, second);
        second!.Close();
        Assert.Null(host.Current);
    }

    [AvaloniaTheory]
    [InlineData("en")] [InlineData("zh-Hant")] [InlineData("zh-Hans")] [InlineData("ja")] [InlineData("ko")]
    [InlineData("es")] [InlineData("fr")] [InlineData("de")] [InlineData("pt-BR")] [InlineData("it")]
    public void EveryLanguageFitsTheMinimumWidthWithLongModelNames(string lang)
    {
        var loc = new Loc(lang);
        var json = Fixture("budget.json").Replace("gpt-6.2-astra", "gpt-6.2-astra-preview").Replace("gpt-6-2-astra", "gpt-6-2-astra-preview");
        var window = new BudgetWindow(loc, BudgetSection.Build(StatusParser.Parse(json).Budget, loc)!) { Width = 400 };
        window.Show();
        var blocks = new List<TextBlock>();
        void Walk(Avalonia.Visual v) { if (v is TextBlock t && !string.IsNullOrEmpty(t.Text)) blocks.Add(t); foreach (var c in Avalonia.VisualTree.VisualExtensions.GetVisualChildren(v)) Walk((Avalonia.Visual)c); }
        Walk(window);
        Assert.NotEmpty(blocks);
        foreach (var t in blocks)
        {
            Assert.True(t.Bounds.Width > 0 && t.Bounds.Height > 0, $"{lang}: '{t.Text}' has no usable size");
            var right = t.TranslatePoint(new Avalonia.Point(t.Bounds.Width, 0), window)?.X ?? 0;
            Assert.True(right <= window.ClientSize.Width + 1, $"{lang}: '{t.Text}' overflows ({right} > {window.ClientSize.Width})");
        }
        window.Close();
    }

    [Fact]
    public void TheExpiryTimerTargetIsTheEarliestResetStillAhead()
    {
        var status = Load("budget.json").Budget;   // resets 1795859166 (5 h) and 1796303691 (weekly)
        Assert.Equal(1795859166, BudgetWindowHost.NextReset(status, Now));
        Assert.Equal(1796303691, BudgetWindowHost.NextReset(status, 1795859200));
        Assert.Null(BudgetWindowHost.NextReset(status, 1796400000));
        Assert.Null(BudgetWindowHost.NextReset(null, 0));
    }

    [AvaloniaFact]
    public void TheEstimateLineIsPinnedOutsideTheScrollingContent()
    {
        var window = new BudgetWindow(En, BudgetSection.Build(Load("budget.json").Budget, En)!) { Height = 320 };
        window.Show();
        var pinned = window.GetVisualDescendants().OfType<Border>().First(b => b.Name == "PinnedEstimate");
        Assert.DoesNotContain(window.GetVisualDescendants().OfType<ScrollViewer>(), sv => sv.GetVisualDescendants().Contains(pinned));
        Assert.True(pinned.Bounds.Height > 0);
        var scroll = window.GetVisualDescendants().OfType<ScrollViewer>().First();
        scroll.Offset = new Vector(0, 100000);   // scrolled to the very end
        window.UpdateLayout();
        Assert.True(pinned.IsVisible && pinned.TranslatePoint(new Point(0, 0), window)!.Value.Y >= 0);
        Assert.Contains("Estimate", string.Concat(pinned.GetVisualDescendants().OfType<TextBlock>().Select(t => t.Text)));
        window.Close();
    }

    [Theory]
    [InlineData("en")] [InlineData("zh-Hant")] [InlineData("zh-Hans")] [InlineData("ja")] [InlineData("ko")]
    [InlineData("es")] [InlineData("fr")] [InlineData("de")] [InlineData("pt-BR")] [InlineData("it")]
    public void TurnsAndTokensKeepTheirNumberForZeroOneAndTwo(string lang)
    {
        var loc = new Loc(lang);
        foreach (var n in new[] { 0, 1, 2 })
        {
            var json = Fixture("budget.json").Replace("\"turnsLeft\": 26", $"\"turnsLeft\": {n}").Replace("\"tokensLeft\": 2900000", $"\"tokensLeft\": {n}");
            var detail = BudgetSection.Build(StatusParser.Parse(json).Budget, loc)!.Windows[0].Outlook[0].Detail;
            var parts = detail.Split(" · ");
            Assert.Equal(2, parts.Length);
            foreach (var part in parts)
            {
                Assert.Contains(n.ToString(), part); Assert.DoesNotContain("{", part);
                if (n != 1) Assert.DoesNotContain("1", part);
            }
        }
    }

    [AvaloniaFact]
    public void TheCloseButtonIsAtLeast44Square()
    {
        var window = new BudgetWindow(En, BudgetSection.Build(Load("budget.json").Budget, En)!);
        window.Show();
        Button? close = null;
        // Only the window's own Close button: a ScrollViewer's scrollbar arrows are RepeatButtons (Button subclasses) of 16 px on Windows, where scrollbars do not overlay.
        void Walk(Avalonia.Visual v) { if (v is Button b && v is not Avalonia.Controls.RepeatButton && b.IsCancel) close = b; foreach (var c in Avalonia.VisualTree.VisualExtensions.GetVisualChildren(v)) Walk((Avalonia.Visual)c); }
        Walk(window);
        Assert.NotNull(close);
        Assert.True(close!.Bounds.Width >= 44 && close.Bounds.Height >= 44, close.Bounds.ToString());
        window.Close();
    }

    [Fact]
    public void ADamagedBlockGivesNothingAndNeverThrows()
    {
        var json = WithBudget("""
            {"schema":"quotapilot.budget/1","unavailable":null,"newestTokenAt":"x","rateCard":5,
             "windows":[{"id":"codex:primary","window":"5h","converted":"yes","remainingPercent":"a","calibration":[],"byModel":[1,{"model":7},{"model":"m","percent":"z"},{"percent":3}],
                         "outlook":[{"model":"m","turnsLeft":-1},{"model":"m","turnsLeft":"x"},{"model":"m","turnsLeft":4,"tokensLeft":null}],"notes":[1,"fastTier",null]}]}
            """);
        Assert.Null(StatusParser.Parse(json).Budget);
        // Mistyped entries inside an otherwise sound window are skipped, never an error.
        var odd = Fixture("budget.json").Replace("\"notes\": [\n    \"tokenHistoryBehind\",\n    \"assumedRate\"", "\"notes\": [\n    7, null, \"tokenHistoryBehind\",\n    \"assumedRate\"");
        var b = StatusParser.Parse(odd).Budget;
        Assert.NotNull(b);
        Assert.Equal(["tokenHistoryBehind", "assumedRate", "roughCalibration"], b!.Windows[0].Notes);
    }

    [Fact]
    public void ConvertedWindowShowsSplitLeftOutlookCalibrationNotesAndTheEstimateLabel()
    {
        var section = BudgetSection.Build(Load("budget.json").Budget, En)!;
        Assert.Equal("Budget by model", section.Title);
        var w = section.Windows[0];
        Assert.Equal("5-hour", w.Title); Assert.Equal("Estimate", w.EstimateLabel); Assert.Null(w.NotEnough);
        Assert.Equal("gpt-6.2-astra", w.Used[0].Name); Assert.Equal("22%", w.Used[0].Detail); Assert.Equal("gpt-6-luna", w.Used[2].Name); Assert.Equal("3.0%", w.Used[2].Detail);
        Assert.Equal("Unexplained by local logs", w.Unexplained!.Name); Assert.Equal("6.0%", w.Unexplained.Detail);
        Assert.Equal("Left 59% ≈ 1.8K credits", w.Left);
        Assert.Equal("about 26 more turns · about 2.9M tokens", w.Outlook[0].Detail);
        Assert.Equal("Calibration: 86 samples, 2h 30m old", w.Calibration);
        Assert.Contains("Assumed rate (model not on the rate card)", w.Notes); Assert.Contains("Rough: the samples disagree", w.Notes);
        Assert.Equal("Rates: OpenAI rate card, read 2026-12-14, used as ratios", section.Rates);
        var text = section.Text("codex:primary")!;
        Assert.StartsWith("5-hour · Estimate\nUsed by model\n", text); Assert.EndsWith(section.Rates, text);
        Assert.Null(section.Text("claude:five_hour:primary"));
    }

    [Fact]
    public void NotEnoughDataShowsOneLineAndNoNumbers()
    {
        var w = BudgetSection.Build(Load("budget.json").Budget, En)!.Windows[1];
        Assert.Equal("Weekly", w.Title);
        Assert.Equal("Not enough data yet (3 of 8 samples)", w.NotEnough);
        Assert.Empty(w.Used); Assert.Null(w.Unexplained); Assert.Null(w.Left); Assert.Empty(w.Outlook); Assert.Empty(w.Notes);
        Assert.Equal(["Weekly · Estimate", "Not enough data yet (3 of 8 samples)"], w.Lines("Used by model"));
    }

    [Fact]
    public void TheTokenGapNoteNamesHowLongTheHistoryStopsBeforeTheReading()
    {
        var five = BudgetSection.Build(Load("budget.json").Budget, En)!.Windows[0];
        Assert.Contains("Token history stops 8h 18m before the reading", five.Notes);
    }

    [Fact]
    public void EveryLanguageHasTheBudgetTextsAndTheSectionBuilds()
    {
        foreach (var lang in All)
        {
            var loc = new Loc(lang);
            var section = BudgetSection.Build(Load("budget.json").Budget, loc)!;
            Assert.DoesNotContain("budget.", section.Title + section.Rates + section.Windows[0].Left + section.Windows[0].Calibration + section.Windows[1].NotEnough);
            Assert.DoesNotContain("{", section.Windows[0].Left + section.Windows[0].Calibration + section.Windows[1].NotEnough + section.Rates + string.Join("", section.Windows[0].Notes));
            if (lang != "en") { Assert.NotEqual("Budget by model", section.Title); Assert.NotEqual("Estimate", section.Windows[0].EstimateLabel); }
            Assert.EndsWith("…", loc["menu.budget"]);
        }
        Assert.Equal("各模型額度用量", BudgetSection.Build(Load("budget.json").Budget, Zh)!.Title);
    }

    [Fact]
    public void TheCardModelCarriesTheSectionAndTheRowsAndCollapsedCardAreUnchanged()
    {
        var with = CardModel.From(Load("budget.json"), Now, En);
        var without = CardModel.From(Load("ok.json"), Now, En);
        Assert.NotNull(with.Budget); Assert.Null(without.Budget);
        Assert.Equal(without.Rows, with.Rows); Assert.Equal(without.CollapsedText, with.CollapsedText); Assert.Equal(without.CollapsedTooltip, with.CollapsedTooltip);
        Assert.Equal(without.StatusLine.Length, with.StatusLine.Length);
    }

    [AvaloniaFact]
    public void TheWindowShowsEveryWindowWithItsEstimateLabelAndBarsHaveNames()
    {
        var section = BudgetSection.Build(Load("budget.json").Budget, En)!;
        var window = new BudgetWindow(En, section);
        window.Show();
        var texts = AllText(window);
        Assert.Contains("Budget by model", texts); Assert.Contains("± Estimate", texts); Assert.Contains("Not enough data yet (3 of 8 samples)", texts); Assert.Contains("Left 59% ≈ 1.8K credits", texts);
        // Beside the title of each window and again beside the used-by-model and left groups of the converted one: 2 + 2.
        Assert.Equal(5, texts.Count(t => t == "± Estimate"));   // the pinned line, then 2 + 2
        window.Close();
    }

    static List<string> AllText(Control root)
    {
        var list = new List<string>();
        void Walk(Avalonia.Visual v)
        {
            if (v is TextBlock t && t.Text is { } s) list.Add(s);
            foreach (var child in Avalonia.VisualTree.VisualExtensions.GetVisualChildren(v)) Walk((Avalonia.Visual)child);
        }
        Walk(root);
        return list;
    }
}

/// <summary>The shared semantic fixtures of <c>quotapilot.budget/1</c> (Tests/Fixtures/budget-semantic.json): the Swift core, its cache and the macOS panel read the same file.</summary>
public class BudgetSemanticTests
{
    public static IEnumerable<object[]> Cases()
    {
        using var doc = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "budget-semantic.json")));
        foreach (var c in doc.RootElement.GetProperty("cases").EnumerateArray())
            yield return [c.GetProperty("name").GetString()!, c.GetProperty("valid").GetBoolean(), c.GetProperty("block").GetRawText()];
    }

    [Theory]
    [MemberData(nameof(Cases))]
    public void TheTrayAcceptsExactlyWhatTheSwiftCoreAccepts(string name, bool valid, string block)
    {
        var parsed = BudgetParser.Parse(JsonDocument.Parse("{\"budget\":" + block + "}").RootElement);
        // A valid block with no windows is accepted by the core but gives the tray nothing to show.
        var hasWindows = JsonDocument.Parse(block).RootElement.GetProperty("windows").GetArrayLength() > 0;
        Assert.True((parsed is not null) == (valid && hasWindows), name + " -> " + BudgetParser.Problem(JsonDocument.Parse(block).RootElement));
        Assert.Equal(valid, BudgetParser.Problem(JsonDocument.Parse(block).RootElement) is null);
    }

    [Fact]
    public void AReachedLimitShowsNothingLeftAndNoConversion()
    {
        var node = System.Text.Json.Nodes.JsonNode.Parse(Fixture("budget.json"))!;
        var w = node["budget"]!["windows"]![0]!;
        w["limitReached"] = true; w["remainingPercent"] = 0; w["converted"] = false; w["remainingCredits"] = null;
        w["explainedPercent"] = null; w["notFromThisComputerPercent"] = null; w["outlook"] = new System.Text.Json.Nodes.JsonArray();
        foreach (var share in w["byModel"]!.AsArray()) share!["percent"] = null;
        var loc = new Loc("en");
        var status = StatusParser.Parse(node.ToJsonString()).Budget;
        var section = BudgetSection.Build(status, loc)!;
        Assert.Equal(loc["budget.limitReached"], section.Windows[0].Left);
        Assert.Null(section.Windows[0].NotEnough);
        Assert.Empty(section.Windows[0].Outlook);
        // A converted window that still shows credits at a reached limit, or credits that disagree with the percent and rate, is not accepted.
        w["limitReached"] = false; w["remainingPercent"] = 58.9; w["converted"] = true; w["remainingCredits"] = 9999;
        Assert.Null(StatusParser.Parse(node.ToJsonString()).Budget);
    }
}
