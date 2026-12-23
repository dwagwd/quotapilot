using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The tray icon and tooltip follow the agent chosen under "Show first" (a user chose Claude and the tray showed Codex).</summary>
public class PinnedTrayTests
{
    static QuotaWindow W(string id, string name, double used) => new(id, name, null, used, Now + 4800, 300, false);

    static StatusSnapshot Snap(ClaudeSource? claude = null, params QuotaWindow[] windows) =>
        new("0.10.2", Now, windows, null, null, new Dictionary<string, string>(), Claude: claude) { Display = QuotaDisplay.Used };

    static readonly QuotaWindow Codex = W("codex:5h", "Codex", 23);
    static readonly QuotaWindow Claude = W("claude:5h", "Claude", 7);

    [Fact]
    public void PinnedClaudeShowsClaudeEvenWhenCodexIsTighter()
    {
        var s = Snap(null, Codex, Claude);
        Assert.Equal("7", TrayIconModel.From(s, "claude")!.Text);
        Assert.StartsWith("Claude 7%", Format.Tooltip(s, Now, En, "claude"));
    }

    [Fact]
    public void PinnedCodexShowsCodex()
    {
        var s = Snap(null, Codex, Claude);
        Assert.Equal("23", TrayIconModel.From(s, "codex")!.Text);
        Assert.StartsWith("Codex 23%", Format.Tooltip(s, Now, En, "codex"));
    }

    [Fact]
    public void RenamedAgentHasItsNewNameInTheTooltipAndTheSuggestionInEveryLanguage()
    {
        var s = Snap(null, W("cursor:spend:primary", "Grok Build", 61), W("grok:session", "Grok Build TUI", 5)) with { Router = new RouterInfo("cursor", null) };
        foreach (var language in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de" })
        {
            var loc = new Loc(language);
            Assert.StartsWith("Grok Build ", Format.Tooltip(s, Now, loc, "cursor"));   // a pin saved before the rename
            Assert.StartsWith("Grok Build TUI ", Format.Tooltip(s, Now, loc, "grok"));
            Assert.Equal("Grok Build", Format.AgentName("cursor", loc));
            Assert.Equal("Grok Build TUI", Format.AgentName("grok", loc));
            Assert.EndsWith(": Grok Build", CardModel.From(s, Now, loc).RouterLine);
        }
        // A bucket's own name keeps the capitals it came with.
        Assert.StartsWith("GPT-5 Spark ", Format.Tooltip(Snap(null, W("codex_spark:primary", "GPT-5 Spark", 50)), Now, En));
    }

    [Fact]
    public void NoPinKeepsTheTightestOfAll()
    {
        var s = Snap(null, Codex, Claude);
        Assert.Equal("23", TrayIconModel.From(s)!.Text);
        Assert.Equal("23", TrayIconModel.From(s, "")!.Text);
        Assert.StartsWith("Codex 23%", Format.Tooltip(s, Now, En));
    }

    [Fact]
    public void PinnedAgentWithoutDataFallsBackToTheTightest()
    {
        var s = Snap(null, Codex);
        Assert.Equal("23", TrayIconModel.From(s, "claude")!.Text);
        Assert.Equal("23", TrayIconModel.From(s, "cursor")!.Text);
    }

    [Fact]
    public void PinnedClaudeWithOnlyAnEstimateShowsTheEstimateNotCodex()
    {
        var estimate = new ClaudeSource(Now, false, null, new ClaudeEstimate(Now, [new EstimateWindow("claude:5h", "Claude Code", 11, 300, true)]));
        var s = Snap(estimate, Codex);
        Assert.Equal("11", TrayIconModel.From(s, "claude")!.Text);
        Assert.Contains("≈11%", Format.Tooltip(s, Now, En, "claude"));
        Assert.Equal("23", TrayIconModel.From(s)!.Text);
    }
}

public class PresentAfterSettingsTests
{
    [Theory]
    [InlineData(true, false, false, true)]   // just switched on: show it
    [InlineData(true, true, true, true)]     // already on and shown: put back on top
    [InlineData(true, true, false, false)]   // hidden with the button: an unrelated setting must not reopen it
    [InlineData(false, true, true, false)]
    [InlineData(false, false, false, false)]
    public void HiddenCardStaysHidden(bool on, bool was, bool visible, bool expected) =>
        Assert.Equal(expected, QuotaPilotTray.TrayController.ShouldPresentAfterSettings(on, was, visible));
}
