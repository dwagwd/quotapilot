using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>"Show quota as: Used / Remaining". The cases are the same as <c>QuotaDisplayTests</c> of the Swift core (Tests/UsageCoreTests).</summary>
public class QuotaDisplayTests
{
    [Theory]
    [InlineData(QuotaDisplay.Used, 61.0, false, false, "61%")]
    [InlineData(QuotaDisplay.Used, 61.0, false, true, "61%")]
    [InlineData(QuotaDisplay.Remaining, 61.0, false, false, "39%")]
    [InlineData(QuotaDisplay.Remaining, 61.0, false, true, "39% left")]
    [InlineData(QuotaDisplay.Remaining, 0.0, false, false, "100%")]
    [InlineData(QuotaDisplay.Remaining, 0.0, false, true, "100% left")]
    [InlineData(QuotaDisplay.Remaining, 100.0, false, false, "0%")]
    [InlineData(QuotaDisplay.Remaining, 100.0, false, true, "0% left")]
    [InlineData(QuotaDisplay.Used, 100.0, false, false, "100%")]
    [InlineData(QuotaDisplay.Used, 0.0, false, false, "0%")]
    // Half rounds away from zero in both modes and on both platforms (12.5 -> 13, not the half-to-even 12); the Swift table holds the same rows.
    [InlineData(QuotaDisplay.Used, 12.5, false, false, "13%")]
    [InlineData(QuotaDisplay.Remaining, 87.5, false, false, "13%")]
    [InlineData(QuotaDisplay.Remaining, 12.5, false, false, "88%")]
    [InlineData(QuotaDisplay.Used, 0.5, false, false, "1%")]
    [InlineData(QuotaDisplay.Used, 99.5, false, false, "100%")]
    [InlineData(QuotaDisplay.Used, 7.0, true, false, "≈7%")]
    [InlineData(QuotaDisplay.Used, 7.0, true, true, "≈7%")]
    [InlineData(QuotaDisplay.Remaining, 7.0, true, false, "≈93%")]
    [InlineData(QuotaDisplay.Remaining, 7.0, true, true, "≈93% left")]
    [InlineData(QuotaDisplay.Remaining, 120.0, false, false, "0%")]
    [InlineData(QuotaDisplay.Remaining, -5.0, false, false, "100%")]
    [InlineData(QuotaDisplay.Used, 120.0, false, false, "100%")]
    [InlineData(QuotaDisplay.Used, -5.0, false, false, "0%")]
    public void PercentTextInBothModes(QuotaDisplay mode, double used, bool estimate, bool isLong, string expected) =>
        Assert.Equal(expected, QuotaDisplayFormat.PercentText(mode, used, En, estimate, isLong));

    [Fact]
    public void NoNumberIsADashInBothModes()
    {
        foreach (var mode in Enum.GetValues<QuotaDisplay>())
        {
            Assert.Equal("—", QuotaDisplayFormat.PercentText(mode, null, En));
            Assert.Equal("—", QuotaDisplayFormat.PercentText(mode, double.NaN, En, isLong: true));
        }
    }

    [Fact]
    public void TheBarAndTheNumberAlwaysAgree()
    {
        for (var used = 0.0; used <= 100; used += 7)
            foreach (var mode in Enum.GetValues<QuotaDisplay>())
                Assert.Equal(QuotaDisplayFormat.PercentText(mode, used, En), Math.Round(QuotaDisplayFormat.Fill(mode, used / 100) * 100, MidpointRounding.AwayFromZero) + "%");
        Assert.Equal(0.39, QuotaDisplayFormat.Fill(QuotaDisplay.Remaining, 0.61), 4);
        Assert.Equal(0.61, QuotaDisplayFormat.Fill(QuotaDisplay.Used, 0.61), 4);
        Assert.Equal(0, QuotaDisplayFormat.Fill(QuotaDisplay.Remaining, 0.61, known: false));
    }

    [Fact]
    public void TheTwoReadingsAddUpToOneHundred()
    {
        foreach (var used in new[] { 0.0, 1, 27, 49, 50.4, 61, 99, 100 })
            Assert.Equal(100, QuotaDisplayFormat.Shown(QuotaDisplay.Used, used) + QuotaDisplayFormat.Shown(QuotaDisplay.Remaining, used), 4);
    }

    [Fact]
    public void ParsingIsStrictAndTheDefaultIsWhatItAlwaysWas()
    {
        Assert.Equal(QuotaDisplay.Used, QuotaDisplayFormat.Default);
        Assert.Equal(QuotaDisplay.Remaining, QuotaDisplayFormat.Parse("remaining"));
        Assert.Equal(QuotaDisplay.Remaining, QuotaDisplayFormat.Parse(" Remaining "));
        Assert.Equal(QuotaDisplay.Used, QuotaDisplayFormat.Parse("USED"));
        Assert.Equal(QuotaDisplay.Used, QuotaDisplayFormat.Parse("left"));
        Assert.Equal(QuotaDisplay.Used, QuotaDisplayFormat.Parse(null));
        Assert.Equal("remaining", QuotaDisplayFormat.Code(QuotaDisplay.Remaining));
        Assert.Equal("used", QuotaDisplayFormat.Code(QuotaDisplay.Used));
    }

    // ---- the card, in both modes ----

    const string Json = """
        {"quotaDisplay":"remaining","windows":[
          {"id":"codex:primary","name":"Codex","planName":"Plus","usedPercent":92,"windowDurationMins":300,"resetsAt":1795858000},
          {"id":"codex:secondary","name":"Codex","usedPercent":27,"windowDurationMins":10080,"resetsAt":1796200000},
          {"id":"antigravity:pro","name":"Pro","remainingAmount":12,"usedPercent":null},
          {"id":"claude:five_hour:primary","name":"Claude","usedPercent":100,"limitReached":true,"windowDurationMins":300}],
         "claudeEstimate":{"asOf":1795850000,"windows":[{"id":"claude:five_hour:estimate","name":"Claude Code","usedPercent":7,"windowDurationMins":300,"kind":"estimate"}]},
         "errors":{}}
        """;

    static StatusSnapshot Snapshot(QuotaDisplay mode) => StatusParser.Parse(Json) with { Display = mode };

    [Fact]
    public void UsedIsTheDefaultAndShowsWhatItAlwaysDid()
    {
        var s = StatusParser.Parse(Json.Replace("\"quotaDisplay\":\"remaining\",", ""));
        Assert.Equal(QuotaDisplay.Used, s.Display);
        var rows = CardModel.From(s, Now, En).Rows;
        Assert.Equal(["92%", "27%", "12 left", "100%", "≈7%"], rows.Select(r => r.Percent));
        Assert.Equal(0.92, rows[0].Fraction, 3);
    }

    [Fact]
    public void RemainingShowsTheRestOnEveryRowBarAndEstimate()
    {
        var model = CardModel.From(Snapshot(QuotaDisplay.Remaining), Now, En);
        var rows = model.Rows.ToDictionary(r => r.Id);
        Assert.Equal("8% left", rows["codex:primary"].Percent);
        Assert.Equal("73% left", rows["codex:secondary"].Percent);
        Assert.Equal("12 left", rows["antigravity:pro"].Percent);     // an amount is a remaining figure already
        Assert.Equal("0% left", rows["claude:five_hour:primary"].Percent);
        Assert.Equal("≈93% left", rows["claude:five_hour:estimate"].Percent);
        Assert.Equal(0.08, rows["codex:primary"].Fraction, 3);
        Assert.Equal(0.73, rows["codex:secondary"].Fraction, 3);
        Assert.Equal(0, rows["claude:five_hour:primary"].Fraction, 3);
        Assert.Equal(0, rows["antigravity:pro"].Fraction);            // no percentage: an empty bar in both modes
        Assert.Equal(0.93, rows["claude:five_hour:estimate"].Fraction, 3);
        Assert.StartsWith("8% left ↻", rows["codex:primary"].Compact);  // compact lines say "left" too: a bare "8%" reads as used
        Assert.StartsWith("≈93% left", rows["claude:five_hour:estimate"].Compact);
        // At the limit the bar is empty but the row is critical, so the view draws the track in the severity colour.
        Assert.True(rows["claude:five_hour:primary"].EmptyButCritical);
        Assert.False(rows["codex:primary"].EmptyButCritical);
        Assert.False(CardModel.From(Snapshot(QuotaDisplay.Used), Now, En).Rows.ToDictionary(r => r.Id)["claude:five_hour:primary"].EmptyButCritical);
    }

    [Fact]
    public void SeverityOrderingAndUsedValuesKeepTheirOwnMeaning()
    {
        var used = CardModel.From(Snapshot(QuotaDisplay.Used), Now, En).Rows.ToDictionary(r => r.Id);
        var remaining = CardModel.From(Snapshot(QuotaDisplay.Remaining), Now, En).Rows.ToDictionary(r => r.Id);
        foreach (var id in used.Keys)
        {
            Assert.Equal(used[id].Severity, remaining[id].Severity);
            Assert.Equal(used[id].Used, remaining[id].Used);
        }
        Assert.Equal(Severity.Critical, remaining["codex:primary"].Severity);
        Assert.Equal(92, remaining["codex:primary"].Used);
    }

    [Fact]
    public void TheCompactLineAndTheTooltipFollowTheSetting()
    {
        var model = CardModel.From(Snapshot(QuotaDisplay.Remaining), Now, En);
        Assert.Contains("5h 8% left ↻", model.Groups.First(g => g.Name == "Codex").Line);
        Assert.Equal("Claude 0% left", Format.Tooltip(Snapshot(QuotaDisplay.Remaining), Now, En));
        Assert.Equal("Claude 100%", Format.Tooltip(Snapshot(QuotaDisplay.Used), Now, En));
        var codexOnly = StatusParser.Parse("""{"windows":[{"id":"codex:primary","name":"Codex","usedPercent":92,"resetsAt":1795859166}],"quotaDisplay":"remaining","errors":{}}""");
        Assert.Equal("Codex 8% left · resets 1h 20m", Format.Tooltip(codexOnly, Now, En));
        Assert.Equal("Codex 92% · resets 1h 20m", Format.Tooltip(codexOnly with { Display = QuotaDisplay.Used }, Now, En));
    }

    [Fact]
    public void TheEstimateOnlyTooltipFollowsTheSetting()
    {
        var s = StatusParser.Parse("""{"windows":[],"errors":{},"claudeEstimate":{"asOf":1795850000,"windows":[{"id":"claude:five_hour:estimate","name":"Claude Code","usedPercent":7,"kind":"estimate"}]}}""");
        Assert.Equal("Claude Code ≈7%", Format.Tooltip(s, Now, En));
        Assert.Equal("Claude Code ≈93% left", Format.Tooltip(s with { Display = QuotaDisplay.Remaining }, Now, En));
    }

    [Fact]
    public void AlertsKeepTheirOwnMeaningInBothModes()
    {
        string[] Fire(QuotaDisplay mode)
        {
            var service = new QuotaAlertService(new AlertState(), new PaceTracker());
            return service.Evaluate(Snapshot(mode), Now, En).Select(a => a.ToString() ?? "").ToArray();
        }
        Assert.Equal(Fire(QuotaDisplay.Used), Fire(QuotaDisplay.Remaining));
        Assert.NotEmpty(Fire(QuotaDisplay.Remaining));   // 92% used still fires, whatever is shown
    }

    // ---- storage: the CLI's shared settings ----

    [Fact]
    public void TheCliConfigCarriesTheSetting()
    {
        Assert.Equal(QuotaDisplay.Used, CliConfig.Parse("agent-logs: on\nmode: auto\n")!.QuotaDisplay);
        Assert.Equal(QuotaDisplay.Used, CliConfig.Parse("agent-logs: on\nquota-display: used\n")!.QuotaDisplay);
        Assert.Equal(QuotaDisplay.Remaining, CliConfig.Parse("agent-logs: on\nquota-display: remaining\n")!.QuotaDisplay);
        Assert.Equal(QuotaDisplay.Used, CliConfig.Parse("agent-logs: on\nquota-display: garbage\n")!.QuotaDisplay);
    }

    [Fact]
    public async Task TheSettingGoesThroughTheCliAndIsReadBack()
    {
        var cli = new FakeCli();
        var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-qd-" + Guid.NewGuid().ToString("N"), "t.json"));
        await model.ReloadAsync();
        Assert.Equal(QuotaDisplay.Used, model.Cli!.QuotaDisplay);
        Assert.True(await model.SetQuotaDisplayAsync(QuotaDisplay.Remaining));
        Assert.Equal(["quota-display remaining"], cli.Writes);
        Assert.Equal(QuotaDisplay.Remaining, model.Cli!.QuotaDisplay);
        Assert.True(await model.SetQuotaDisplayAsync(QuotaDisplay.Used));
        Assert.Equal(QuotaDisplay.Used, model.Cli!.QuotaDisplay);
    }

    [Fact]
    public async Task AFailedWriteIsReportedAndLeavesTheStoredValueSoTheWindowCanPutTheControlBack()
    {
        var cli = new FakeCli();
        var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-qd-" + Guid.NewGuid().ToString("N"), "t.json"));
        await model.ReloadAsync();
        cli.NextResult = new CliWriteResult(false, "err.cliFailed", "disk full");
        Assert.False(await model.SetQuotaDisplayAsync(QuotaDisplay.Remaining));
        Assert.Equal(QuotaDisplay.Used, model.Cli!.QuotaDisplay);              // the control is put back to this
        Assert.False(string.IsNullOrEmpty(model.VisibleError));               // and this error text is shown
        Assert.False(await model.SetResetNotifyAsync(false));
        Assert.True(model.Cli!.ResetNotify);
        cli.NextResult = new CliWriteResult(true);
        Assert.True(await model.SetResetNotifyAsync(false));
        Assert.False(model.Cli!.ResetNotify);
        Assert.True(string.IsNullOrEmpty(model.VisibleError));
    }

    [Fact]
    public void TheSettingTextsExistInEveryLanguage()
    {
        foreach (var key in new[] { "set.quotaDisplay", "set.quotaDisplayUsed", "set.quotaDisplayRemaining", "set.quotaDisplayHelp" })
            foreach (var language in GeneratedStrings.LanguageCodes)
            {
                var text = new Loc(language)[key];
                Assert.NotEqual(key, text);
                if (language != "en") Assert.NotEqual(En[key], text);
            }
    }
}
