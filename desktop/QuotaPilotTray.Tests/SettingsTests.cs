using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

public class CliConfigParserTests
{
    // What `quotapilot config` prints in 0.9.10.
    const string Released =
        "claude-plan: on\nagent-logs: off\nmode: preferCodex\nrule web: codex\nrule review: codex\nrule plan: claude\nrule implement: auto\n" +
        "(macOS: the QuotaPilot app's settings take precedence when it is installed)\n";

    // The next CLI adds orchestrator, reserve and local lines.
    const string Newer =
        "claude-plan: off\nagent-logs: on\nmode: steady\norchestrator: claude\nrule web: auto\nrule review: claude\nrule plan: codex\nrule implement: auto\n" +
        "reserve codex: 10.0%\nreserve claude: 15.0%\nlocal-rule web: cloud\nlocal-min-size: any\n";

    [Fact]
    public void ParsesTheReleasedOutput()
    {
        var c = CliConfig.Parse(Released)!;
        Assert.False(c.AgentLogs);
        Assert.Equal("preferCodex", c.Mode);
        Assert.Equal("codex", c.RuleFor("web"));
        Assert.Equal("claude", c.RuleFor("plan"));
        Assert.Equal("auto", c.RuleFor("implement"));
        Assert.False(c.OrchestratorSupported);
    }

    [Fact]
    public void ParsesTheNewerOutputAndIgnoresLinesItDoesNotShow()
    {
        var c = CliConfig.Parse(Newer)!;
        Assert.True(c.AgentLogs);
        Assert.Equal("steady", c.Mode);
        Assert.Equal("claude", c.Orchestrator);
        Assert.True(c.OrchestratorSupported);
        Assert.Equal("claude", c.RuleFor("review"));
        Assert.Equal(4, c.Rules.Count);
    }

    [Fact]
    public void OrchestratorNotSetMeansNone() =>
        Assert.Equal("none", CliConfig.Parse("claude-plan: on\norchestrator: not set (quotapilot config orchestrator <codex|claude|none>)\n")!.Orchestrator);

    [Fact]
    public void ToleratesWindowsLineEndings() =>
        Assert.NotNull(CliConfig.Parse(Released.Replace("\n", "\r\n")));

    [Theory]
    [InlineData("")]
    [InlineData("Unknown command config\n")]
    [InlineData("{\"windows\":[]}")]
    public void UnrelatedOutputIsNotAConfig(string text) => Assert.Null(CliConfig.Parse(text));

    [Fact]
    public void FlagsAreReadByFirstToken() =>
        Assert.False(CliConfig.Parse("claude-plan: on (set by app)\nagent-logs: off (default)\n")!.AgentLogs);

    [Fact]
    public void UnknownOrchestratorValueIsKept() =>
        Assert.Equal("local", CliConfig.Parse("claude-plan: on\norchestrator: local\n")!.Orchestrator);

    [Fact]
    public void MissingRuleDefaultsToAuto() => Assert.Equal("auto", CliConfig.Parse("claude-plan: on\n")!.RuleFor("web"));

}

public class TraySettingsTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-tray-settings-" + Guid.NewGuid().ToString("N"));
    string File_ => Path.Combine(dir, "tray-settings.json");
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    [Fact]
    public void DefaultsWhenNoFile()
    {
        var s = TraySettings.Load(File_);
        Assert.Equal("system", s.Language);
        Assert.Equal(TimeSpan.FromSeconds(60), s.Interval);
        Assert.False(s.EnergySaver);
    }

    [Fact]
    public void SavesAndLoadsAllValues()
    {
        var s = new TraySettings { Language = "zh-Hant", RefreshValue = 5, RefreshUnit = "minutes", EnergySaver = true };
        Assert.True(s.Save(File_));
        var back = TraySettings.Load(File_);
        Assert.Equal(s, back);
        Assert.Equal(TimeSpan.FromMinutes(5), back.Interval);
        Assert.False(File.Exists(File_ + ".tmp"));
    }

    [Fact]
    public void CorruptFileGivesDefaults()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, "{ not json");
        Assert.Equal(new TraySettings(), TraySettings.Load(File_));
    }

    [Fact]
    public void InvalidStoredValuesFallBackFieldByField()
    {
        Directory.CreateDirectory(dir);
        File.WriteAllText(File_, "{\"Language\":\"xx\",\"RefreshValue\":0,\"RefreshUnit\":\"weeks\",\"EnergySaver\":true}");
        var s = TraySettings.Load(File_);
        Assert.Equal("system", s.Language);
        Assert.Equal(1, s.RefreshValue);
        Assert.Equal("minutes", s.RefreshUnit);
        Assert.True(s.EnergySaver);
    }

    [Theory]
    [InlineData("30", "seconds", true)]
    [InlineData("29", "seconds", false)]
    [InlineData("1", "minutes", true)]
    [InlineData(" 15 ", "minutes", true)]
    [InlineData("24", "hours", true)]
    [InlineData("25", "hours", false)]
    [InlineData("1440", "minutes", true)]
    [InlineData("1441", "minutes", false)]
    [InlineData("0", "minutes", false)]
    [InlineData("-5", "minutes", false)]
    [InlineData("1.5", "minutes", false)]
    [InlineData("abc", "minutes", false)]
    [InlineData("", "minutes", false)]
    [InlineData("5", "weeks", false)]
    [InlineData("99999999999", "seconds", false)]
    public void IntervalValidation(string text, string unit, bool valid) =>
        Assert.Equal(valid, TraySettings.TryParseInterval(text, unit, out _));

    [Fact]
    public void EnergySaverRaisesShortIntervalsTo120Seconds()
    {
        Assert.Equal(TimeSpan.FromSeconds(120), new TraySettings { EnergySaver = true }.EffectiveInterval);
        Assert.Equal(TimeSpan.FromMinutes(10), new TraySettings { EnergySaver = true, RefreshValue = 10 }.EffectiveInterval);
        Assert.Equal(TimeSpan.FromSeconds(60), new TraySettings().EffectiveInterval);
    }

    [Fact]
    public void LanguageChoiceSelectsTheStrings()
    {
        Assert.Equal("en", new TraySettings { Language = "en" }.ToLoc().Language);
        Assert.Equal("zh-Hant", new TraySettings { Language = "zh-Hant" }.ToLoc().Language);
    }
}

sealed class FakeCli : ICliConfig
{
    public CliConfig? Config = new(false, "auto", new Dictionary<string, string>(), null);
    public List<string> Writes = [];
    public CliWriteResult NextResult = new(true);
    public string? ShareOutput = "[]";
    public string? DoctorJson, DoctorText;
    /// <summary>What the CLI says about API keys; Inputs records what was written to standard input (the test checks no key is in Writes).</summary>
    public string ApiKeyJson = "{\"enabled\":false,\"storeAvailable\":true,\"providers\":[{\"id\":\"openai\",\"name\":\"OpenAI\",\"hasKey\":false,\"masked\":null},{\"id\":\"anthropic\",\"name\":\"Anthropic\",\"hasKey\":false,\"masked\":null}]}";
    /// <summary>What <c>deepseek key status --json</c> and <c>logs --tail N</c> print.</summary>
    public string DeepSeekJson = "{\"storeAvailable\":true,\"hasKey\":false,\"masked\":null}";
    public string? LogText = "2026-12-02T10:00:00.000Z INFO cli codex.program.chosen path=~\\codex.exe";
    public List<string> Inputs = [];
    public Func<IReadOnlyList<string>, string, CliWriteResult>? OnInput;
    public Task<CliWriteResult> RunWithInputAsync(IReadOnlyList<string> args, string input)
    {
        Writes.Add("input:" + string.Join(' ', args)); Inputs.Add(input);
        return Task.FromResult(OnInput?.Invoke(args, input) ?? new CliWriteResult(true));
    }

    public Task<CliConfig?> ReadAsync() => Task.FromResult(Config);
    public Task<CliWriteResult> WriteAsync(IReadOnlyList<string> args)
    {
        Writes.Add(string.Join(' ', args));
        if (!NextResult.Ok || Config is null) return Task.FromResult(NextResult);
        var c = Config;
        switch (args[0])
        {
            case "agent-logs": Config = c with { AgentLogs = args[1] == "on" }; break;
            case "mode": Config = c with { Mode = args[1] }; break;
            case "rule": Config = c with { Rules = new Dictionary<string, string>(c.Rules) { [args[1]] = args[2] } }; break;
            case "orchestrator": Config = c with { Orchestrator = args[1] }; break;
            case "codex-home": Config = c with { CodexHome = args[1] == "auto" ? null : args[1] }; break;
            case "codex-path": Config = c with { CodexPath = args[1] == "auto" ? null : args[1] }; break;
            case "claude-home": Config = c with { ClaudeHome = args[1] == "auto" ? null : args[1] }; break;
            case "api-usage": Config = c with { ApiUsage = args[1] == "on" }; break;
            case "log-level": Config = c with { LogLevel = args[1] }; break;
            case "bridges": Config = c with { Bridges = args[1] == "on" }; break;
            case "auto-connect": Config = c with { AutoConnect = args[1] == "on" }; break;
            case "quota-display": Config = c with { QuotaDisplay = QuotaDisplayFormat.Parse(args[1]) }; break;
            case "reset-notify": Config = c with { ResetNotify = args[1] == "on" }; break;
        }
        return Task.FromResult(NextResult);
    }
    public Task<string?> RunAsync(IReadOnlyList<string> args) =>
        Task.FromResult(args[0] == "doctor" ? (args.Contains("--json") ? DoctorJson : DoctorText) : args[0] == "api-usage" ? ApiKeyJson
            : args[0] == "deepseek" ? DeepSeekJson : args[0] == "logs" ? LogText : ShareOutput);
}

sealed class FlakyCli(FakeCli inner) : ICliConfig
{
    public bool FailReads;
    public Task<CliConfig?> ReadAsync() => FailReads ? Task.FromResult<CliConfig?>(null) : inner.ReadAsync();
    public Task<CliWriteResult> WriteAsync(IReadOnlyList<string> args) => inner.WriteAsync(args);
    public Task<string?> RunAsync(IReadOnlyList<string> args) => inner.RunAsync(args);
    public Task<CliWriteResult> RunWithInputAsync(IReadOnlyList<string> args, string input) => inner.RunWithInputAsync(args, input);
}

sealed class FakeAutostart : IAutostart
{
    public bool IsSupported => true;
    public bool IsEnabled { get; private set; }
    public bool Fail;
    public void Set(bool enabled) { if (Fail) throw new UnauthorizedAccessException(); IsEnabled = enabled; }
}

public class SettingsModelTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-settings-model-" + Guid.NewGuid().ToString("N"));
    readonly FakeCli cli = new();
    readonly FakeAutostart autostart = new();
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }
    string Path_ => Path.Combine(dir, "tray-settings.json");
    SettingsModel Make(Loc? loc = null) => new(cli, autostart, loc ?? En, new TraySettings(), Path_);

    [Fact]
    public async Task WriteThenReadBackShowsTheStoredState()
    {
        var m = Make();
        var refreshes = 0;
        m.CardRefreshNeeded += () => refreshes++;
        await m.ReloadAsync();
        Assert.False(m.Cli!.AgentLogs);
        Assert.True(await m.SetAgentLogsAsync(true));
        Assert.Equal(["agent-logs on"], cli.Writes);
        Assert.True(m.Cli!.AgentLogs);
        Assert.Equal(1, refreshes);
        Assert.Equal("", m.VisibleError);
    }

    [Fact]
    public async Task ModeRulesAndOrchestratorUseTheConfigCommand()
    {
        var m = Make();
        await m.SetModeAsync("preferClaude");
        await m.SetRuleAsync("review", "codex");
        await m.SetOrchestratorAsync("codex");
        Assert.Equal(["mode preferClaude", "rule review codex", "orchestrator codex"], cli.Writes);
        Assert.Equal("preferClaude", m.Cli!.Mode);
        Assert.Equal("codex", m.Cli.RuleFor("review"));
        Assert.Equal("codex", m.Cli.Orchestrator);
    }

    [Fact]
    public async Task FailedWriteKeepsTheStoredStateAndShowsTheError()
    {
        var m = Make();
        cli.NextResult = new CliWriteResult(false, "err.cliFailed", "usage: quotapilot config mode");
        Assert.False(await m.SetModeAsync("auto"));
        Assert.Contains("usage: quotapilot config mode", m.VisibleError);
        Assert.Equal("auto", m.Cli!.Mode);
        cli.NextResult = new CliWriteResult(true);
        Assert.True(await m.SetModeAsync("preferCodex"));
        Assert.Equal("", m.VisibleError);
    }

    [Fact]
    public async Task MissingCliShowsItsMessage()
    {
        var m = Make();
        cli.NextResult = new CliWriteResult(false, "err.cliMissing");
        cli.Config = null;
        await m.ReloadAsync();
        Assert.Null(m.Cli);
        Assert.True(m.CliReadFailed);
        Assert.False(await m.SetAgentLogsAsync(true));
        Assert.Equal(En["err.cliMissing"], m.VisibleError);
    }

    [Fact]
    public void InvalidIntervalIsRejectedKeptStoredAndErrorStaysUntilAValidEdit()
    {
        var m = Make();
        Assert.False(m.TrySetRefresh("abc", "minutes"));
        Assert.Equal(1, m.Tray.RefreshValue);
        Assert.Equal(En["set.invalidInterval"], m.VisibleError);
        // Putting the stored value back (the window does this) must not clear the message.
        Assert.False(m.TrySetRefresh("1", "minutes"));
        Assert.Equal(En["set.invalidInterval"], m.VisibleError);
        var trayChanged = 0;
        m.TrayChanged += () => trayChanged++;
        Assert.True(m.TrySetRefresh("5", "minutes"));
        Assert.Equal("", m.VisibleError);
        Assert.Equal(1, trayChanged);
        Assert.Equal(5, TraySettings.Load(Path_).RefreshValue);
    }

    [Fact]
    public void OutOfRangeIntervalIsRejected()
    {
        var m = Make();
        Assert.False(m.TrySetRefresh("5", "seconds"));
        Assert.False(m.TrySetRefresh("48", "hours"));
        Assert.Equal(TimeSpan.FromSeconds(60), m.Tray.Interval);
    }

    [Fact]
    public void LanguageChangeIsStoredAndRebuildsStrings()
    {
        var m = Make();
        var rebuilt = 0;
        m.LanguageChanged += () => rebuilt++;
        m.SetLanguage("zh-Hant");
        Assert.Equal(1, rebuilt);
        Assert.Equal("zh-Hant", m.Loc.Language);
        Assert.Equal("zh-Hant", TraySettings.Load(Path_).Language);
        m.SetLanguage("zh-Hant");
        Assert.Equal(1, rebuilt);
        m.SetLanguage("klingon");
        Assert.Equal("zh-Hant", m.Tray.Language);
    }

    [Fact]
    public void EnergySaverIsStoredAndTellsTheTray()
    {
        var m = Make();
        var trayChanged = 0;
        m.TrayChanged += () => trayChanged++;
        m.SetEnergySaver(true);
        Assert.True(TraySettings.Load(Path_).EnergySaver);
        Assert.Equal(1, trayChanged);
    }

    [Fact]
    public void StartAtLoginFailureShowsAnErrorAndLeavesItOff()
    {
        var m = Make();
        autostart.Fail = true;
        m.SetAutostart(true);
        Assert.False(m.AutostartEnabled);
        Assert.Equal(En["set.loginFailed"], m.VisibleError);
        autostart.Fail = false;
        m.SetAutostart(true);
        Assert.True(m.AutostartEnabled);
        Assert.Equal("", m.VisibleError);
    }

    [Fact]
    public async Task SharePreviewShowsNothingToSendForAnEmptyList()
    {
        var m = Make();
        Assert.Equal(En["set.sharePreviewNothing"], await m.PreviewShareAsync());
        cli.ShareOutput = "[ { \"type\": \"speed\" } ]";
        Assert.Contains("speed", await m.PreviewShareAsync());
        cli.ShareOutput = null;
        Assert.Null(await m.PreviewShareAsync());
        foreach (var empty in new[] { "[\n\n]", "  \n", "[ ]", "[]\n" })
        {
            cli.ShareOutput = empty;
            Assert.Equal(En["set.sharePreviewNothing"], await m.PreviewShareAsync());
        }
    }

    [Fact]
    public async Task FailedReadBackAfterASuccessfulWriteKeepsTheLastSettings()
    {
        var m = Make();
        await m.ReloadAsync();
        var inner = cli.Config;
        var flaky = new FlakyCli(cli);
        var model = new SettingsModel(flaky, autostart, En, new TraySettings(), Path_);
        await model.ReloadAsync();
        flaky.FailReads = true;
        Assert.True(await model.SetModeAsync("preferClaude"));
        Assert.NotNull(model.Cli);
        Assert.True(model.CliReadFailed);
        Assert.Equal("", model.VisibleError);
        flaky.FailReads = false;
        await model.ReloadAsync();
        Assert.False(model.CliReadFailed);
        Assert.Equal("preferClaude", model.Cli!.Mode);
        Assert.NotNull(inner);
    }

    [Fact]
    public void EditingTheIntervalAgainClearsTheError()
    {
        var m = Make();
        Assert.False(m.TrySetRefresh("abc", "minutes"));
        Assert.NotEqual("", m.VisibleError);
        m.ClearIntervalError();
        Assert.Equal("", m.VisibleError);
    }

    [Fact]
    public void EveryNewStringExistsInBothLanguages()
    {
        var en = Loc.Tables["en"]; var zh = Loc.Tables["zh-Hant"];
        Assert.Empty(en.Keys.Except(zh.Keys));
        Assert.Empty(zh.Keys.Except(en.Keys));
    }
}
