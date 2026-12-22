using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Styling;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>Tests never write into the real log folder: every run starts on a private one, and the log tests (which swap it) run one at a time.</summary>
static class TestLog
{
    public static readonly string Default = Path.Combine(Path.GetTempPath(), "qp-test-log-" + Guid.NewGuid().ToString("N"));
    [System.Runtime.CompilerServices.ModuleInitializer] public static void Init() => TrayLog.UseFolder(Default);
}

/// <summary>Tests that read or set <see cref="TrayLog"/>'s shared folder and level. They run alone, because every settings model another test loads also sets the level.</summary>
[CollectionDefinition("TrayLog", DisableParallelization = true)]
public class TrayLogCollection;

[Collection("TrayLog")]
public class TrayLogTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-log-" + Guid.NewGuid().ToString("N"));
    public TrayLogTests() { TrayLog.UseFolder(dir, @"C:\Users\Dan"); TrayLog.StoredLevel = "normal"; }
    public void Dispose() { TrayLog.UseFolder(TestLog.Default); TrayLog.StoredLevel = "normal"; try { Directory.Delete(dir, true); } catch (IOException) { } }

    [Theory]
    [InlineData("sk" + "-proj-AbCdEf1234567890abcdefghijklmnop")]
    [InlineData("sk" + "-ant-api03-ZZZZZZZZZZZZZZZZZZZZZZZZZZ")]
    [InlineData("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop")]
    [InlineData("ghp" + "_0123456789abcdefghijABCDEFGHIJ012345")]
    [InlineData("AKIAABCDEFGHIJKLMNOP")]
    [InlineData("0123456789abcdef0123456789abcdef0123abcd")]
    public void RedactionRemovesFakeSecrets(string secret) =>
        Assert.DoesNotContain(secret, TrayLog.Redact("codex failed key=" + secret + " done"));

    [Fact]
    public void RedactionHidesAuthorizationPasswordsIdsAndAddresses()
    {
        var line = TrayLog.Redact("Authorization: Bearer abc.def.ghi-123456 and password=hunter2 and token: tok_12345678 account 123e4567-e89b-12d3-a456-426614174000 mail dan@example.com");
        foreach (var leaked in new[] { "abc.def.ghi-123456", "hunter2", "tok_12345678", "123e4567-e89b-12d3-a456-426614174000", "dan@example.com" }) Assert.DoesNotContain(leaked, line);
        Assert.Equal("exit=1 ready=false code=serviceStopped", TrayLog.Redact("exit=1 ready=false code=serviceStopped"));
    }

    [Fact]
    public void HomeFolderBecomesTildeInEitherSlashStyle()
    {
        Assert.Equal(@"path=~\.codex\x", TrayLog.Redact(@"path=C:\Users\Dan\.codex\x", @"C:\Users\Dan"));
        Assert.Equal("path=~/.codex", TrayLog.Redact("path=c:/users/dan/.codex", @"C:\Users\Dan"));
    }

    [Fact]
    public void WrittenLinesNeverHoldTheSecretOrTheUserName()
    {
        TrayLog.Info("provider.connect", ("path", @"C:\Users\Dan\bin\codex.exe"), ("note", "token=sk" + "-live-SECRETSECRETSECRET1234"));
        var text = File.ReadAllText(TrayLog.FilePath);
        Assert.Contains(@"~\bin\codex.exe", text);
        Assert.DoesNotContain("SECRETSECRET", text); Assert.DoesNotContain("Dan", text.Replace("Debug", ""));
        Assert.Matches(@"^\d{4}-\d\d-\d\dT[\d:.]+Z INFO tray provider\.connect ", text);
    }

    [Fact]
    public void DebugLinesNeedDebugLevel()
    {
        TrayLog.Debug("quiet"); TrayLog.Info("loud");
        TrayLog.StoredLevel = "debug"; TrayLog.Debug("detail");
        var text = File.ReadAllText(TrayLog.FilePath);
        Assert.DoesNotContain("quiet", text); Assert.Contains("loud", text); Assert.Contains("detail", text);
    }

    [Fact]
    public void RotationKeepsAFewFiles()
    {
        for (var i = 0; i < 12000; i++) TrayLog.Info("event." + i, ("pad", new string('x', 300)));
        var files = Directory.GetFiles(dir).Select(Path.GetFileName).OrderBy(f => f).ToArray();
        Assert.Equal(["tray.log", "tray.log.1", "tray.log.2", "tray.log.3"], files);
        foreach (var f in Directory.GetFiles(dir)) Assert.True(new FileInfo(f).Length <= TrayLog.MaxBytes + 700);
    }

    [Fact]
    public void FolderIsPerOperatingSystem()
    {
        var folder = TrayLog.DefaultDirectory;
        if (OperatingSystem.IsWindows()) Assert.EndsWith(Path.Combine("QuotaPilot", "logs"), folder);
        else if (OperatingSystem.IsMacOS()) Assert.EndsWith(Path.Combine("Application Support", "QuotaPilot", "logs"), folder);
        else Assert.EndsWith(Path.Combine("quotapilot", "logs"), folder);
    }
}

[Collection("TrayLog")]
public class ParityModelTests : IDisposable
{
    const string FakeKey = "sk" + "-0123456789abcdef0123456789abcdef";   // built at run time: scripts/check-release.py scans sources for key-shaped text
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-parity-" + Guid.NewGuid().ToString("N"));
    readonly FakeCli cli = new();
    public ParityModelTests() { TrayLog.UseFolder(Path.Combine(dir, "logs")); }
    public void Dispose() { TrayLog.UseFolder(TestLog.Default); try { Directory.Delete(dir, true); } catch (IOException) { } }
    SettingsModel Make() => new(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "tray-settings.json"));

    [Fact]
    public void ConfigParserReadsTheNewSwitchesAndDefaultsAreOff()
    {
        var c = CliConfig.Parse("agent-logs: on\nlog-level: debug\nbridges: on\nauto-connect: on\nmode: auto\n")!;
        Assert.Equal("debug", c.LogLevel); Assert.True(c.Bridges); Assert.True(c.AutoConnect);
        var old = CliConfig.Parse("agent-logs: on\nmode: auto\n")!;
        Assert.Equal("normal", old.LogLevel); Assert.False(old.Bridges); Assert.False(old.AutoConnect);
    }

    [Fact]
    public async Task DeepSeekKeyTravelsOnStandardInputOnlyAndNeverAppearsInMessages()
    {
        var key = FakeKey;
        cli.OnInput = (args, input) => args.Contains("set") ? new CliWriteResult(false, "err.cliFailed", "invalid " + input) : new CliWriteResult(true);
        var model = Make();
        Assert.False(await model.SetDeepSeekKeyAsync(key));
        Assert.Equal(["input:deepseek key set --stdin"], cli.Writes);
        Assert.Equal([key], cli.Inputs);
        Assert.DoesNotContain(key, model.DeepSeekMessage ?? "");
        Assert.DoesNotContain(key, string.Join('|', cli.Writes));
        cli.OnInput = null;
        cli.DeepSeekJson = "{\"storeAvailable\":true,\"hasKey\":true,\"masked\":\"••••cdef\"}";
        Assert.True(await model.SetDeepSeekKeyAsync(key));
        Assert.Equal("••••cdef", model.DeepSeekKey!.Masked); Assert.True(model.DeepSeekKey.HasKey);
        cli.DeepSeekJson = "{\"storeAvailable\":true,\"hasKey\":false,\"masked\":null}";
        Assert.True(await model.DeleteDeepSeekKeyAsync());
        Assert.Contains("input:deepseek key delete", cli.Writes);
        Assert.False(model.DeepSeekKey!.HasKey);
        // Nothing of the key reached the log either.
        Assert.DoesNotContain(key, File.ReadAllText(TrayLog.FilePath));
    }

    [Fact]
    public async Task SecretStoreMissingIsSaidPlainly()
    {
        cli.OnInput = (_, _) => new CliWriteResult(false, "err.cliFailed", "No system secret store is available on this computer");
        var model = Make();
        await model.SetDeepSeekKeyAsync(FakeKey);
        Assert.Equal(En["set.api.storeUnavailable"], model.DeepSeekMessage);
    }

    [Fact]
    public async Task LogLevelBridgesAndAutoConnectGoThroughTheCli()
    {
        var model = Make();
        await model.ReloadAsync();
        await model.SetLogLevelAsync("debug"); Assert.Equal("debug", model.Cli!.LogLevel); Assert.Equal("debug", TrayLog.StoredLevel);
        await model.SetBridgesAsync(true); Assert.True(model.Cli.Bridges);
        Assert.False(model.AutoConnectOn);
        await model.SetAutoConnectAsync(true);
        Assert.True(model.AutoConnectOn); Assert.True(model.Tray.AutoConnectConsent);
        Assert.Equal(["log-level debug", "bridges on", "auto-connect on"], cli.Writes);
        await model.SetAutoConnectAsync(false);
        Assert.False(model.AutoConnectOn);
    }

    [Fact]
    public async Task ConsentAloneIsNotEnoughAndTheCliSwitchAloneIsNotEither()
    {
        var model = Make();
        cli.Config = cli.Config! with { AutoConnect = true };    // the CLI says on (macOS default), but this person never agreed in the tray
        await model.ReloadAsync();
        Assert.False(model.AutoConnectOn);
        Assert.False(await model.AutoConnectOnceAsync(dir, true, home: dir));
    }

    [Fact]
    public async Task DiagnosticsAddTheLastTwoHundredLogLines()
    {
        cli.DoctorText = "Coderation doctor · 0.9.17 · Windows";
        var model = Make();
        var text = await model.GetDiagnosticsAsync();
        Assert.StartsWith("Coderation doctor", text);
        Assert.Contains("Log (last 200 lines):", text); Assert.Contains("codex.program.chosen", text);
    }

    [Fact]
    public async Task ConnectingAntigravityRunsTheScriptWithThatProviderAndTurnsImportOn()
    {
        var app = Path.Combine(dir, "app"); var scripts = Path.Combine(app, "cli", "scripts");
        Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var calls = new List<string>();
        var model = Make();
        var result = await model.ConnectBridgeAsync("antigravity", app, true, (exe, args) => { calls.Add(exe + " " + string.Join(' ', args.Select(a => Path.GetFileName(a)))); return Task.FromResult((0, "ok", "", false)); });
        Assert.Equal(ConnectClaude.Outcome.Connected, result.Outcome);
        Assert.Equal("py -3 setup-provider.py antigravity", calls[0]);
        Assert.Contains("bridges on", cli.Writes);
        var claude = await model.ConnectBridgeAsync("claude", app, true, (_, _) => Task.FromResult((0, "ok", "", false)));
        Assert.Equal(ConnectClaude.Outcome.Connected, claude.Outcome);
        Assert.Single(cli.Writes, "bridges on");   // Claude has its own reader: it never switches the import on
        Assert.Equal(ConnectClaude.Outcome.Failed, (await ConnectClaude.RunAsync(app, true, default, null, "cursor")).Outcome);
    }

    [Fact]
    public async Task AutoConnectConnectsOnlyAgentsThatArePendingAfterConsent()
    {
        var home = Path.Combine(dir, "home");
        Directory.CreateDirectory(Path.Combine(home, ".gemini", "antigravity-cli")); Directory.CreateDirectory(Path.Combine(home, ".claude"));
        // Claude Code's status line is already ours; Antigravity's is free.
        File.WriteAllText(Path.Combine(home, ".claude", "settings.json"), "{\"statusLine\":{\"type\":\"command\",\"command\":\"python C:\\\\Users\\\\a\\\\AppData\\\\Local\\\\QuotaPilot\\\\bridges\\\\claude-statusline.py\"}}");
        var app = Path.Combine(dir, "app"); var scripts = Path.Combine(app, "cli", "scripts");
        Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var model = Make();
        await model.ReloadAsync(); await model.SetAutoConnectAsync(true);
        var calls = new List<string>();
        var any = await model.AutoConnectOnceAsync(app, true, home, (exe, args) => { calls.Add(args.Last()); return Task.FromResult((0, "", "", false)); });
        Assert.True(any); Assert.Equal(["antigravity"], calls);
    }
}

public class BridgeStateTests : IDisposable
{
    readonly string home = Path.Combine(Path.GetTempPath(), "qp-bridge-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { try { Directory.Delete(home, true); } catch (IOException) { } }
    void Settings(string provider, string json)
    {
        var folder = BridgeState.Folder(provider, home); Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, "settings.json"), json);
    }

    [Fact]
    public void DetectsInstalledConnectedAndPending()
    {
        Assert.False(BridgeState.Installed("antigravity", home)); Assert.Empty(BridgeState.PendingProviders(home));
        Directory.CreateDirectory(BridgeState.Folder("antigravity", home));
        Assert.True(BridgeState.Installed("antigravity", home)); Assert.Equal(["antigravity"], BridgeState.PendingProviders(home));
        Settings("antigravity", "{\"statusLine\":{\"type\":\"command\",\"command\":\"py C:\\\\Users\\\\a\\\\AppData\\\\Local\\\\QuotaPilot\\\\bridges\\\\antigravity-statusline.py\"}}");
        Assert.True(BridgeState.Connected("antigravity", home)); Assert.Empty(BridgeState.PendingProviders(home));
        Settings("claude", "{\"statusLine\":{\"type\":\"command\",\"command\":\"python3 /home/a/.local/state/quotapilot/bridges/claude-statusline.py\"}}");
        Assert.True(BridgeState.Connected("claude", home));
        // The wrong agent's script does not count.
        Settings("claude", "{\"statusLine\":{\"type\":\"command\",\"command\":\"python3 /x/bridges/antigravity-statusline.py\"}}");
        Assert.False(BridgeState.Connected("claude", home));
    }

    [Fact]
    public void ANonCommandStatusLineIsNeverOverwrittenAndBrokenFilesAreHarmless()
    {
        Settings("claude", "{\"statusLine\":{\"type\":\"static\",\"text\":\"hi\"}}");
        Assert.False(BridgeState.Pending("claude", home));
        Settings("claude", "{ not json");
        Assert.True(BridgeState.Pending("claude", home));
        Settings("claude", "{\"statusLine\":{\"type\":\"command\",\"command\":\"my-own-script\"}}");
        Assert.True(BridgeState.Pending("claude", home));
    }
}

public class ParityStatusTests
{
    [Fact]
    public void StatusParserReadsDeepSeekAndAntigravityWindows()
    {
        var s = Load("deepseek-antigravity.json");
        Assert.Equal([new DeepSeekBalanceLine("USD", 12.5)], s.DeepSeek!.Balances);
        Assert.Contains(s.Windows, w => w.Id.StartsWith("antigravity:"));
        Assert.Null(Load("ok.json").DeepSeek);
    }

    [Fact]
    public void CardShowsTheBalanceAndNeverAKey()
    {
        var model = CardModel.From(Load("deepseek-antigravity.json"), Now, En);
        Assert.Contains("DeepSeek balance: 12.50 USD", model.ApiLines);
        Assert.DoesNotContain("0123456789", string.Join(' ', model.ApiLines));
        var err = StatusParser.Parse("{\"errors\":{},\"windows\":[],\"deepSeek\":{\"hasKey\":true,\"balances\":[],\"error\":\"keyRejected\"}}");
        Assert.Contains(En["card.deepSeekError"], CardModel.From(err, Now, En).ApiLines);
    }

    [Theory]
    [InlineData("en", "npm install -g @openai/codex")]
    [InlineData("zh-Hant", "npm install -g @openai/codex")]
    [InlineData("ja", "npm install -g @openai/codex")]
    [InlineData("de", "npm install -g @openai/codex")]
    public void UnusableCodexCardIsActionableNotAnEndlessReconnect(string lang, string command)
    {
        var loc = new Loc(lang);
        var model = CardModel.From(Load("client-unusable.json"), Now, loc);
        var text = string.Join('\n', model.Errors);
        Assert.Contains(command, text);
        Assert.DoesNotContain(loc["err.serviceStopped"], text);
    }

    [Fact]
    public void EveryNewKeyExistsInAllTenLanguages()
    {
        foreach (var lang in TraySettings.Languages.Where(l => l != "system"))
            foreach (var key in new[] { "err.clientUnusable", "set.log.title", "set.log.level", "set.log.normal", "set.log.debug", "set.log.open", "set.log.copy", "set.log.help",
                                        "set.deepSeekKeyPrompt", "set.autoConnectHelp", "set.bridgesHelp", "set.autoContinueNote", "connectAntigravity.ok", "card.deepSeekBalance", "card.deepSeekError", "set.agent.noSessions" })
            {
                var loc = new Loc(lang);
                Assert.True(loc.Has(key), lang + " " + key);
                if (lang != "en" && key != "set.log.normal") Assert.NotEqual(new Loc("en")[key], loc[key]);
            }
        // No "not available in the tray yet" wording is left for the three features.
        Assert.DoesNotContain("not available in the tray app yet: connecting", En["set.autoContinueNote"]);
    }

    [Fact]
    public void RemoteCodexWithoutSessionFilesIsExplainedNotShownAsBroken()
    {
        Assert.Contains("another computer", En["set.agent.noSessions"]);
        Assert.Contains("另一台電腦", Zh["set.agent.noSessions"]);
    }
}

/// <summary>PNGs of the tray pages that changed (screenshots/ or QUOTAPILOT_SCREENSHOT_DIR).</summary>
public class ParityRenderTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    [AvaloniaTheory]
    [InlineData(2, "agents", "en")]
    [InlineData(2, "agents", "zh")]
    [InlineData(4, "advanced", "en")]
    [InlineData(4, "advanced", "zh")]
    public void RendersTheChangedSettingsPages(int tab, string name, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var root = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cli = new FakeCli
            {
                Config = new CliConfig(true, "auto", new Dictionary<string, string>(), "claude") { Bridges = true, AutoConnect = true, LogLevel = "debug" },
                DeepSeekJson = "{\"storeAvailable\":true,\"hasKey\":true,\"masked\":\"••••cdef\"}",
                DoctorJson = Fixture("doctor-windows.json"),
            };
            var model = new SettingsModel(cli, new FakeAutostart(), loc, new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en", AutoConnectConsent = true },
                Path.Combine(root, "tray-settings.json")) { Status = Load("deepseek-antigravity.json"), ClaudeInstalled = true };
            model.ReloadAsync().GetAwaiter().GetResult();
            var window = new SettingsWindow(model, tab) { Height = 1100 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            var path = Path.Combine(OutDir(), $"settings-{name}-{lang}.png");
            frame!.Save(path);
            Assert.True(new FileInfo(path).Length > 8000, "PNG looks blank: " + path);
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }

    [AvaloniaTheory]
    [InlineData("client-unusable.json", "en")]
    [InlineData("client-unusable.json", "zh")]
    [InlineData("deepseek-antigravity.json", "en")]
    public void RendersTheCards(string fixture, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var window = new Window
        {
            Content = new CardView(CardModel.From(Load(fixture), Now, loc), loc), Width = CardView.CardWidth, SizeToContent = SizeToContent.Height,
            RequestedThemeVariant = ThemeVariant.Dark, Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse("#2B3A55")),
        };
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var path = Path.Combine(OutDir(), $"card-{Path.GetFileNameWithoutExtension(fixture)}-{lang}.png");
        frame!.Save(path);
        Assert.True(new FileInfo(path).Length > 3000);
        window.Close();
    }
}
