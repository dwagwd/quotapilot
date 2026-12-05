using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The Claude desktop app's approximate numbers (<c>claudeEstimate</c> in status --json): labelled, greyed and never used for alerts or sorting.</summary>
public class ClaudeEstimateTests
{
    const double AsOf = 1795850000;

    static string Json(string extra = "", string windows = "") => $$"""
        {"version":"0.9.16","generatedAt":{{Now}},"errors":{},"windows":[{{windows}}],
         "claude":{"source":"Claude Code status line","updatedAt":null,"stale":null,"hint":"connect the Claude Code status line"}
         {{extra}}}
        """;

    const string Estimate = """
        ,"claudeEstimate":{"estimate":true,"source":"claude-desktop-anchor","asOf":1795850000,"note":"includes Claude desktop app usage",
          "windows":[{"id":"claude:five_hour:desktop","name":"Claude Code","usedPercent":34.5,"windowDurationMins":300,"kind":"estimate","anchorPercent":30,"anchorAt":1795850000},
                     {"id":"claude:seven_day:desktop","name":"Claude Code","usedPercent":60,"windowDurationMins":10080,"kind":"anchor","anchorPercent":60,"anchorAt":1795850000}]}
        """;

    [Fact]
    public void ParserReadsTheEstimateAndKeepsItOutOfTheExactWindows()
    {
        var s = StatusParser.Parse(Json(Estimate));
        Assert.Empty(s.Windows);
        var e = s.Claude!.Estimate!;
        Assert.Equal(AsOf, e.AsOf);
        Assert.Equal(2, e.Windows.Count);
        Assert.True(e.Windows[0].Estimated); Assert.False(e.Windows[1].Estimated);
    }

    [Fact]
    public void CardUsesEachWindowAnchorAndTooltipRecognizesEstimateOnlyStatus()
    {
        var json = Json(Estimate.Replace("\"anchorPercent\":60,\"anchorAt\":1795850000", "\"anchorPercent\":60,\"anchorAt\":1795842800"));
        var snapshot = StatusParser.Parse(json);
        var rows = CardModel.From(snapshot, Now, En).Rows;
        string Time(long seconds) => DateTimeOffset.FromUnixTimeSeconds(seconds).ToLocalTime().ToString("HH:mm");
        Assert.Contains(Time(1795850000), rows.Single(row => row.Id == "claude:five_hour:desktop").ResetLine);
        Assert.Contains(Time(1795842800), rows.Single(row => row.Id == "claude:seven_day:desktop").ResetLine);
        Assert.Contains("≈60%", Format.Tooltip(snapshot, Now, En));
    }

    [Fact]
    public void ParserIgnoresMissingOrMalformedEstimates()
    {
        Assert.Null(StatusParser.Parse(Json()).Claude!.Estimate);
        Assert.Null(StatusParser.Parse(Json(",\"claudeEstimate\":null")).Claude!.Estimate);
        Assert.Null(StatusParser.Parse(Json(",\"claudeEstimate\":{\"asOf\":1,\"windows\":[{\"id\":\"x\",\"usedPercent\":\"high\"}]}")).Claude!.Estimate);
        Assert.Null(StatusParser.Parse(Json(",\"claudeEstimate\":{\"windows\":[]}")).Claude!.Estimate);
    }

    [Fact]
    public void CardShowsEstimatesWithApproxPrefixGreyedAndWithoutAUsedValue()
    {
        var m = CardModel.From(StatusParser.Parse(Json(Estimate)), Now, En);
        Assert.Equal(2, m.Rows.Count);
        var five = m.Rows[0];
        Assert.Equal("≈" + Format.Percent(34.5), five.Percent);
        Assert.StartsWith("≈", five.Percent);
        Assert.StartsWith("≈", five.Compact);
        Assert.True(five.Stale);              // drawn in the muted colour
        Assert.True(five.Estimate);
        Assert.Null(five.Used);               // sorting by use, alerts and the router never see a number
        Assert.Equal(Severity.Unknown, five.Severity);
        Assert.Contains("includes Claude desktop app usage, as of", five.ResetLine);
        Assert.Equal("claude", five.Provider);
        Assert.Contains("includes Claude desktop app usage, as of", m.ClaudeNote);
        Assert.Contains("not connected yet", m.ClaudeNote);   // the route to exact numbers stays visible next to the estimate
    }

    [Fact]
    public void NoteIsTranslated()
    {
        var m = CardModel.From(StatusParser.Parse(Json(Estimate)), Now, Zh);
        Assert.Contains("估算", m.ClaudeNote);
        Assert.Contains("Claude 桌面版", m.ClaudeNote);
    }

    [Fact]
    public void StatusLineRowsAndEstimateRowsShareOneClaudeGroup()
    {
        var windows = "{\"id\":\"claude:seven_day:primary\",\"name\":\"Claude Code\",\"planName\":null,\"usedPercent\":41.2,\"resetsAt\":1795940000,\"windowDurationMins\":10080,\"limitReached\":false}";
        var onlyFive = ",\"claudeEstimate\":{\"asOf\":1795850000,\"windows\":[{\"id\":\"claude:five_hour:desktop\",\"name\":\"Claude Code\",\"usedPercent\":34.5,\"windowDurationMins\":300,\"kind\":\"estimate\"}]}";
        var m = CardModel.From(StatusParser.Parse(Json(onlyFive, windows)), Now, En);
        Assert.Single(m.Groups);
        Assert.Equal(["claude:five_hour:desktop", "claude:seven_day:primary"], m.Groups[0].Rows.Select(r => r.Id).OrderBy(x => x).ToArray());
        Assert.Contains(m.Groups[0].Rows, r => !r.Estimate && r.Used == 41.2);
    }

    [Fact]
    public void AlertsAndTheRouterOnlyEverSeeExactWindows()
    {
        // The tray alerts on StatusSnapshot.Windows and takes the router's choice from the CLI; neither contains an estimate.
        var s = StatusParser.Parse(Json(Estimate));
        Assert.DoesNotContain(s.Windows, w => w.Id.EndsWith(":desktop"));
        Assert.Null(s.Router);
    }

    [Fact]
    public void ClaudeDesktopSettingParsesFromConfigAndDefaultsToOn()
    {
        Assert.False(CliConfig.Parse("agent-logs: on\nclaude-desktop: off\nmode: auto\n")!.ClaudeDesktop);
        Assert.True(CliConfig.Parse("agent-logs: on\nclaude-desktop: on\nmode: auto\n")!.ClaudeDesktop);
        Assert.True(CliConfig.Parse("agent-logs: on\nmode: auto\n")!.ClaudeDesktop);   // an older CLI does not know the line
    }
}
