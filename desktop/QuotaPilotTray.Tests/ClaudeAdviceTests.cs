using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>
/// What the tray says about Claude Code's status line. The Windows PC of the report has <c>~\.claude</c> with 500 old log files, Codex limits that read
/// fine and a Claude Code that runs on another computer: "connect the status line" cannot work there and must not be offered. The Swift tests
/// (<c>ClaudeStatusAdviceTests</c>) hold the same table.
/// </summary>
[Collection("TrayLog")]
public class ClaudeAdviceTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-advice-" + Guid.NewGuid().ToString("N"));
    readonly double now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    public ClaudeAdviceTests() { Directory.CreateDirectory(dir); TrayLog.UseFolder(Path.Combine(dir, "logs")); }
    public void Dispose() { TrayLog.UseFolder(TestLog.Default); try { Directory.Delete(dir, true); } catch (IOException) { } }

    // ---- the decision table (identical cases in Swift) ----

    [Theory]
    [InlineData(false, false, ClaudeSlot.Free, false, "notInstalled")]
    [InlineData(false, true, ClaudeSlot.Bridge, true, "notInstalled")]
    [InlineData(true, false, ClaudeSlot.Free, true, "connected")]
    [InlineData(true, true, ClaudeSlot.Bridge, true, "connected")]
    [InlineData(true, false, ClaudeSlot.Free, false, "remote")]
    [InlineData(true, false, ClaudeSlot.Bridge, false, "remote")]
    [InlineData(true, false, ClaudeSlot.Occupied, false, "remote")]
    [InlineData(true, true, ClaudeSlot.Occupied, false, "occupied")]
    [InlineData(true, true, ClaudeSlot.Bridge, false, "waiting")]
    [InlineData(true, true, ClaudeSlot.Free, false, "available")]
    [InlineData(true, true, ClaudeSlot.Command, false, "available")]
    public void TheStateFollowsTheFacts(bool installed, bool recent, ClaudeSlot slot, bool reading, string expected) =>
        Assert.Equal(expected, ClaudeAdvice.State(installed, recent, slot, reading));

    [Theory]
    [InlineData(false, ClaudeSlot.Free, "notInstalled")]
    [InlineData(true, ClaudeSlot.Bridge, "alreadyConnected")]
    [InlineData(true, ClaudeSlot.Occupied, "statusLineOccupied")]
    [InlineData(true, ClaudeSlot.Free, null)]
    [InlineData(true, ClaudeSlot.Command, null)]
    public void TheSkipReasonIsAFixedCode(bool installed, ClaudeSlot slot, string? expected) =>
        Assert.Equal(expected, ClaudeAdvice.SkipReason(installed, slot));

    [Theory]
    [InlineData(null, ClaudeSlot.Free)]
    [InlineData("{}", ClaudeSlot.Free)]
    [InlineData("{\"statusLine\":{}}", ClaudeSlot.Free)]
    [InlineData("not json", ClaudeSlot.Free)]
    [InlineData("{\"statusLine\":false}", ClaudeSlot.Occupied)]
    [InlineData("{\"statusLine\":\"echo hi\"}", ClaudeSlot.Occupied)]
    [InlineData("{\"statusLine\":{\"type\":\"static\",\"text\":\"x\"}}", ClaudeSlot.Occupied)]
    [InlineData("{\"statusLine\":{\"type\":\"command\",\"command\":\"echo hi\"}}", ClaudeSlot.Command)]
    [InlineData("{\"statusLine\":{\"command\":\"echo hi\"}}", ClaudeSlot.Command)]
    [InlineData("{\"statusLine\":{\"type\":\"command\",\"command\":\"python C:\\\\Users\\\\a\\\\AppData\\\\Local\\\\QuotaPilot\\\\bridges\\\\claude-statusline.py\"}}", ClaudeSlot.Bridge)]
    [InlineData("{\"statusLine\":{\"type\":\"command\",\"command\":\"'/usr/bin/python3' '/home/a/.local/state/quotapilot/bridges/claude-statusline.py'\"}}", ClaudeSlot.Bridge)]
    [InlineData("{\"statusLine\":{\"type\":\"command\",\"command\":\"python /x/bridges/antigravity-statusline.py\"}}", ClaudeSlot.Command)]
    public void TheSlotIsReadFromTheStatusLineFieldOnly(string? json, ClaudeSlot expected) => Assert.Equal(expected, ClaudeAdvice.SlotOf(json));

    // ---- recent sessions ----

    string Home(int oldFiles, int recentFiles)
    {
        var home = Path.Combine(dir, "home" + Guid.NewGuid().ToString("N")[..6]);
        var project = Path.Combine(home, ".claude", "projects", "p1");
        Directory.CreateDirectory(project);
        for (var i = 0; i < oldFiles; i++)
        {
            var f = Path.Combine(project, "old" + i + ".jsonl");
            File.WriteAllText(f, "{}");
            File.SetLastWriteTimeUtc(f, DateTime.UtcNow.AddDays(-60));
        }
        for (var i = 0; i < recentFiles; i++) File.WriteAllText(Path.Combine(project, "new" + i + ".jsonl"), "{}");
        return home;
    }

    [Fact]
    public void FiveHundredOldLogFilesAreNotARunningClaudeCode()
    {
        var home = Home(500, 0);
        Assert.False(ClaudeAdvice.HasRecentSessions(Path.Combine(home, ".claude", "projects"), now));
        Assert.Equal("remote", ClaudeAdvice.Current(false, now, home));
    }

    [Fact]
    public void OneRecentSessionFileMeansItRunsHere()
    {
        var home = Home(3, 1);
        Assert.True(ClaudeAdvice.HasRecentSessions(Path.Combine(home, ".claude", "projects"), now));
        Assert.Equal("available", ClaudeAdvice.Current(false, now, home));
    }

    [Fact]
    public void NoClaudeFolderMeansNotInstalled()
    {
        Assert.Equal("notInstalled", ClaudeAdvice.Current(false, now, Path.Combine(dir, "nobody")));
        Assert.False(ClaudeAdvice.HasRecentSessions(Path.Combine(dir, "nobody", ".claude", "projects"), now));
    }

    // ---- what the card says, one test per state ----

    static CardModel Card(string state, string? hint = null, string json = """{"windows":[{"id":"codex:primary","name":"Codex","usedPercent":0,"windowDurationMins":300}]}""")
    {
        var s = StatusParser.Parse(json);
        s = s with { Claude = (s.Claude ?? new ClaudeSource(null, false, hint)) with { State = state } };
        return CardModel.From(s, Now, En);
    }

    [Fact]
    public void RemoteSaysTheStatusLineOnlyWorksWhereClaudeCodeRunsAndDoesNotAskToConnect()
    {
        var note = Card("remote", "connect the Claude Code status line").ClaudeNote!;
        Assert.Contains("only works where Claude Code itself runs", note);
        Assert.Contains("desktop estimate", note);
        Assert.Contains("QuotaPilot on the computer that runs Claude Code", note);
        Assert.DoesNotContain("Choose", note);
        Assert.DoesNotContain("Connect Claude Code status line", note);
    }

    [Fact]
    public void AvailableAsksToConnectWithTheRealMenuItem()
    {
        var note = Card("available", "connect the Claude Code status line").ClaudeNote!;
        Assert.Contains(En["menu.connectClaude"].TrimEnd('…'), note);
    }

    [Fact]
    public void WaitingSaysItIsConnectedAndWhenTheQuotaAppears()
    {
        var note = Card("waiting", "connect the Claude Code status line").ClaudeNote!;
        Assert.Contains("is connected", note);
        Assert.DoesNotContain("Choose", note);
    }

    [Fact]
    public void OccupiedPointsAtTheHandSteps() =>
        Assert.Contains("docs/providers.md", Card("occupied").ClaudeNote!);

    [Fact]
    public void NeedsPythonSaysSoInsteadOfTellingToConnect() =>
        Assert.Equal(En["connectClaude.nopython"], Card("needsPython").ClaudeNote);

    [Theory]
    [InlineData("notInstalled")]
    [InlineData("connected")]
    public void NothingToSayWhenNotInstalledOrConnected(string state) => Assert.Null(Card(state, "connect the Claude Code status line").ClaudeNote);

    [Fact]
    public void AnOlderCliWithoutAStateKeepsTheOldHint()
    {
        var s = StatusParser.Parse("""{"windows":[],"claude":{"hint":"connect the Claude Code status line"},"errors":{}}""");
        Assert.Null(s.Claude!.State);
        Assert.Equal(En["card.claude.hint"], CardModel.From(s, Now, En).ClaudeNote);
    }

    [Fact]
    public void TheCliStateIsParsed() =>
        Assert.Equal("remote", StatusParser.Parse("""{"windows":[],"claude":{"state":"remote"},"errors":{}}""").Claude!.State);

    [Fact]
    public void TheEstimateStaysNextToTheRemoteHint()
    {
        var json = """
            {"windows":[],"errors":{},"claudeEstimate":{"asOf":1795850000,"windows":[{"id":"claude:five_hour:estimate","name":"Claude Code","usedPercent":7,"windowDurationMins":300,"kind":"estimate"}]}}
            """;
        var model = Card("remote", null, json);
        Assert.Contains("≈7%", model.Rows.Single().Percent);
        Assert.Contains("only works where Claude Code itself runs", model.ClaudeNote);
    }

    [Fact]
    public void ApplyDecidesFromThisComputersFiles()
    {
        var home = Home(500, 0);
        var raw = StatusParser.Parse("""{"windows":[{"id":"codex:primary","name":"Codex","usedPercent":0}],"errors":{}}""");
        Assert.Equal("remote", ClaudeAdvice.Apply(raw, now, home).Claude!.State);
        var withReading = raw with { Claude = new ClaudeSource(now - 5, false, null) };
        Assert.Equal("connected", ClaudeAdvice.Apply(withReading, now, home).Claude!.State);
        Assert.Null(ClaudeAdvice.Apply(raw, now, Path.Combine(dir, "nobody")).Claude);
        Assert.Equal("needsPython", ClaudeAdvice.Apply(raw, now, Home(0, 1), "NoPython").Claude!.State);
    }

    [Fact]
    public async Task TheOutcomeOfTheNewestAttemptIsRemembered()
    {
        var app = Path.Combine(dir, "app"); var scripts = Path.Combine(app, "cli", "scripts");
        Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var noScript = await ConnectClaude.RunAsync(Path.Combine(dir, "empty"), true, default, (_, _) => Task.FromResult((-1, "", "", false)), "claude");
        Assert.Equal(ConnectClaude.Outcome.NoScript, noScript.Outcome);
        Assert.Equal("NoScript", ConnectClaude.LastOutcome("claude"));
        var noPython = await ConnectClaude.RunAsync(app, true, default, (_, _) => Task.FromResult((-1, "", "", false)), "claude");
        Assert.Equal(ConnectClaude.Outcome.NoPython, noPython.Outcome);
        Assert.Equal("NoPython", ConnectClaude.LastOutcome("claude"));
        await ConnectClaude.RunAsync(app, true, default, (_, _) => Task.FromResult((0, "ok", "", false)), "claude");
        Assert.Equal("Connected", ConnectClaude.LastOutcome("claude"));
    }

    // ---- the log says why an agent was left alone ----

    [Fact]
    public async Task AutoConnectLogsAFixedReasonForEachAgentItSkips()
    {
        var home = Path.Combine(dir, "h"); Directory.CreateDirectory(Path.Combine(home, ".claude"));
        File.WriteAllText(Path.Combine(home, ".claude", "settings.json"), "{\"statusLine\":false}");
        var cli = new FakeCli();
        var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "t.json"));
        await model.ReloadAsync(); await model.SetAutoConnectAsync(true);
        Assert.False(await model.AutoConnectOnceAsync(dir, true, home, (_, _) => Task.FromResult((0, "", "", false))));
        await model.AutoConnectOnceAsync(dir, true, home, (_, _) => Task.FromResult((0, "", "", false)));   // the same reason is not logged twice
        var log = File.ReadAllText(TrayLog.FilePath);
        Assert.Contains("autoconnect.skip provider=claude reason=statusLineOccupied", log);
        Assert.Contains("autoconnect.skip provider=antigravity reason=notInstalled", log);
        Assert.Equal(1, log.Split("provider=claude reason=statusLineOccupied").Length - 1);
        Assert.DoesNotContain(dir, log.Replace(Path.GetTempPath(), ""), StringComparison.Ordinal);
    }

    [Fact]
    public async Task AutoConnectLogsWhyAWholePassWasSkipped()
    {
        var cli = new FakeCli();
        var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "t.json"));
        await model.ReloadAsync();   // the person never agreed: consent is off
        Assert.False(await model.AutoConnectOnceAsync(dir, true, dir));
        Assert.Contains("autoconnect.skip provider=all reason=consentOff", File.ReadAllText(TrayLog.FilePath));
    }

    [Fact]
    public void TheNewTextsExistInEveryLanguage()
    {
        foreach (var key in new[] { "card.claude.hint.remote", "card.claude.hint.waiting", "card.claude.hint.occupied", "set.claudeWaiting", "set.claudeRemote", "set.claudeOccupied" })
            foreach (var language in GeneratedStrings.LanguageCodes)
            {
                var text = new Loc(language)[key];
                Assert.NotEqual(key, text);
                if (language != "en") Assert.NotEqual(En[key], text);
            }
    }
}
