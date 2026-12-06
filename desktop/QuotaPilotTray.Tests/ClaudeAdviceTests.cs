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
        Assert.DoesNotContain("estimate", note);   // no estimate row is shown here, so none is promised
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
        Assert.Contains("desktop estimate is shown here", model.ClaudeNote);   // an estimate row exists: the variant that says so
    }

    [Fact]
    public void TheRemoteHintPromisesAnEstimateOnlyWhenOneIsShown()
    {
        var plain = CardModel.ClaudeHint(new ClaudeSource(null, false, null) { State = "remote" }, En)!;
        var estimate = new ClaudeEstimate(1795850000, [new EstimateWindow("claude:five_hour:estimate", "Claude Code", 7, 300, true)]);
        var withEstimate = CardModel.ClaudeHint(new ClaudeSource(null, false, null, estimate) { State = "remote" }, En)!;
        Assert.DoesNotContain("estimate", plain);
        Assert.Contains("the desktop estimate is shown here", withEstimate);
        foreach (var language in GeneratedStrings.LanguageCodes)
        {
            var loc = new Loc(language);
            Assert.True(loc["card.claude.hint.remote"].Length < loc["card.claude.hint.remoteEstimate"].Length, language);
            if (language != "en") Assert.NotEqual(En["card.claude.hint.remoteEstimate"], loc["card.claude.hint.remoteEstimate"]);
        }
    }

    // ---- the CLI's answer is kept; the chosen Claude folder is used (L8) ----

    [Fact]
    public void TheCliStateIsKeptAndOnlyNeedsPythonReplacesAvailable()
    {
        var home = Home(0, 0);   // ~/.claude is empty here: a local decision would say "remote"
        var cliSaysAvailable = StatusParser.Parse("""{"windows":[],"claude":{"state":"available"},"errors":{}}""");
        Assert.Equal("available", ClaudeAdvice.Apply(cliSaysAvailable, now, home).Claude!.State);
        Assert.Equal("needsPython", ClaudeAdvice.Apply(cliSaysAvailable, now, home, "NoPython").Claude!.State);
        var cliSaysWaiting = StatusParser.Parse("""{"windows":[],"claude":{"state":"waiting"},"errors":{}}""");
        Assert.Equal("waiting", ClaudeAdvice.Apply(cliSaysWaiting, now, home, "NoPython").Claude!.State);
        var cliSaysNotInstalled = StatusParser.Parse("""{"windows":[],"claude":{"state":"notInstalled"},"errors":{}}""");
        Assert.Equal("notInstalled", ClaudeAdvice.Apply(cliSaysNotInstalled, now, Home(500, 0)).Claude!.State);
    }

    [Fact]
    public void TheChosenClaudeFolderIsUsedInsteadOfTheDefaultOne()
    {
        var empty = Path.Combine(dir, "nobody"); Directory.CreateDirectory(empty);   // ~/.claude does not exist here
        var chosen = Path.Combine(dir, "elsewhere", "claude-data");
        var project = Path.Combine(chosen, "projects", "p1"); Directory.CreateDirectory(project);
        File.WriteAllText(Path.Combine(project, "new.jsonl"), "{}");
        Assert.Equal("notInstalled", ClaudeAdvice.Current(false, now, empty));
        Assert.Equal("available", ClaudeAdvice.Current(false, now, empty, null, chosen));
        var raw = StatusParser.Parse("""{"windows":[],"errors":{}}""");
        Assert.Equal("available", ClaudeAdvice.Apply(raw, now, empty, null, chosen).Claude!.State);
        Assert.Equal(chosen, BridgeState.ChosenClaudeFolder(chosen));
        Assert.Equal(chosen, BridgeState.ChosenClaudeFolder(null, chosen));
        Assert.Null(BridgeState.ChosenClaudeFolder("relative/folder", ""));
    }

    // ---- many old files do not hide a recent one (L7) ----

    [Fact]
    public void AThousandsOfOldFilesDoNotHideARecentOne()
    {
        var home = Home(0, 0);
        var projects = Path.Combine(home, ".claude", "projects");
        for (var p = 0; p < 30; p++)
        {
            var folder = Path.Combine(projects, "old" + p); Directory.CreateDirectory(folder);
            for (var i = 0; i < 200; i++)
            {
                var f = Path.Combine(folder, i + ".jsonl"); File.WriteAllText(f, "{}"); File.SetLastWriteTimeUtc(f, DateTime.UtcNow.AddDays(-60));
            }
        }
        var recentFolder = Path.Combine(projects, "zzz-last"); Directory.CreateDirectory(recentFolder);
        File.WriteAllText(Path.Combine(recentFolder, "now.jsonl"), "{}");
        Assert.True(ClaudeAdvice.HasRecentSessions(projects, now), "6,000 old files and one recent file");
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

    // ---- the Microsoft Store python alias is no Python (M3) ----

    [Fact]
    public async Task TheWindowsStoreStubExitingWith9009IsNoPython()
    {
        var app = Path.Combine(dir, "app9009"); var scripts = Path.Combine(app, "cli", "scripts");
        Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var launchers = new List<string>();
        // `py` is missing (-1); python3 and python are the Store alias stub: it starts, says "Python was not found" and exits 9009.
        var result = await ConnectClaude.RunAsync(app, true, default, (exe, _) =>
        {
            launchers.Add(exe);
            return Task.FromResult(exe == "py" ? (-1, "", "", false) : (9009, "", "Python was not found; run without arguments to install from the Microsoft Store", false));
        }, "claude");
        Assert.Equal(ConnectClaude.Outcome.NoPython, result.Outcome);
        Assert.Equal(["py", "python3", "python"], launchers);
        Assert.Equal("NoPython", ConnectClaude.LastOutcome("claude"));
        // ...and the card then says Python is needed, not "connect it" (a status line that is free, with Claude Code running here).
        var home = Home(0, 1);
        Assert.Equal("needsPython", ClaudeAdvice.Current(false, now, home, ConnectClaude.LastOutcome("claude")));
    }

    [Fact]
    public async Task ARealPythonThatFailsIsStillAFailureAndTheStubWithAnotherCodeIsToo()
    {
        var app = Path.Combine(dir, "appFail"); var scripts = Path.Combine(app, "cli", "scripts");
        Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var failed = await ConnectClaude.RunAsync(app, true, default, (_, _) => Task.FromResult((1, "", "boom", false)), "claude");
        Assert.Equal(ConnectClaude.Outcome.Failed, failed.Outcome);
        // 9009 on Linux/macOS is an ordinary exit code of a real Python: not treated as "no Python".
        var linux = await ConnectClaude.RunAsync(app, false, default, (_, _) => Task.FromResult((9009, "", "", false)), "claude");
        Assert.Equal(ConnectClaude.Outcome.Failed, linux.Outcome);
        // A working `py` after a stub still connects.
        var py = await ConnectClaude.RunAsync(app, true, default, (exe, _) => Task.FromResult(exe == "py" ? (9009, "", "", false) : (0, "ok", "", false)), "claude");
        Assert.Equal(ConnectClaude.Outcome.Connected, py.Outcome);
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
        foreach (var key in new[] { "card.claude.hint.remote", "card.claude.hint.remoteEstimate", "card.claude.hint.waiting", "card.claude.hint.occupied", "set.claudeWaiting", "set.claudeRemote", "set.claudeOccupied" })
            foreach (var language in GeneratedStrings.LanguageCodes)
            {
                var text = new Loc(language)[key];
                Assert.NotEqual(key, text);
                if (language != "en") Assert.NotEqual(En[key], text);
            }
    }
}
