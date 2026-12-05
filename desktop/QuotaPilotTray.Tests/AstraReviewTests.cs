using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>Regression tests for the Codex Astra review of f0371ee..431068c (docs/REVIEW-ASTRA-2026-12-04-0918.md): the tray-side findings.</summary>
[Collection("TrayLog")]
public class AstraReviewTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-astra-" + Guid.NewGuid().ToString("N"));
    public AstraReviewTests() { TrayLog.UseFolder(Path.Combine(dir, "logs")); Directory.CreateDirectory(dir); }
    public void Dispose() { TrayLog.UseFolder(TestLog.Default); try { Directory.Delete(dir, true); } catch (IOException) { } }

    static StatusSnapshot Snapshot(QuotaWindow w) => new("0.9.19", 0, [w], null, null, new Dictionary<string, string>());

    // ---- finding 9: a reading that aged out while the status request was running never alerts ----
    [Fact]
    public void ReadingOlderThanFiveMinutesAtAlertTimeNeverAlerts()
    {
        const double now = 2_000_000_000;
        QuotaWindow Window(double observed) => new("antigravity:pro:primary", "Antigravity", null, 95, now + 3600, 300, false, null, Stale: false, ObservedAt: observed);
        var service = new QuotaAlertService(new AlertState(), new PaceTracker());
        Assert.Empty(service.Evaluate(Snapshot(Window(now - 301)), now, En));          // marked fresh by the CLI, but 301 s old now
        var fresh = new QuotaAlertService(new AlertState(), new PaceTracker());
        Assert.NotEmpty(fresh.Evaluate(Snapshot(Window(now - 299)), now, En));         // 299 s: still current
        var future = new QuotaAlertService(new AlertState(), new PaceTracker());
        Assert.Empty(future.Evaluate(Snapshot(Window(now + 600)), now, En));           // a clock-skewed stamp is not trusted either
    }

    // ---- finding 4: a status line that is not an object is the person's choice ----
    [Theory]
    [InlineData("{\"statusLine\":false}")]
    [InlineData("{\"statusLine\":null}")]
    [InlineData("{\"statusLine\":\"off\"}")]
    public void NonObjectStatusLineIsNeverPending(string json)
    {
        BridgeState.Folder("antigravity", dir).ToString();
        Directory.CreateDirectory(BridgeState.Folder("antigravity", dir));
        File.WriteAllText(Path.Combine(BridgeState.Folder("antigravity", dir), "settings.json"), json);
        Assert.False(BridgeState.Pending("antigravity", dir)); Assert.Empty(BridgeState.PendingProviders(dir));
        File.WriteAllText(Path.Combine(BridgeState.Folder("antigravity", dir), "settings.json"), "{\"statusLine\":{}}");
        Assert.True(BridgeState.Pending("antigravity", dir), "an empty object is a free status line");
        File.WriteAllText(Path.Combine(BridgeState.Folder("antigravity", dir), "settings.json"), "{}");
        Assert.True(BridgeState.Pending("antigravity", dir), "an absent field is free");
    }

    // ---- finding 5: revoking auto-connect stops the next pass ----
    [Fact]
    public async Task RevokedAutoConnectIsNotInstalledOnTheNextTick()
    {
        var home = Path.Combine(dir, "home"); Directory.CreateDirectory(Path.Combine(home, ".gemini", "antigravity-cli"));
        var app = Path.Combine(dir, "app"); var scripts = Path.Combine(app, "cli", "scripts"); Directory.CreateDirectory(scripts);
        File.WriteAllText(Path.Combine(scripts, "setup-provider.py"), ""); File.WriteAllText(Path.Combine(scripts, "provider_bridge.py"), "");
        var cli = new FakeCli();
        var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "t.json"));
        await model.ReloadAsync(); await model.SetAutoConnectAsync(true);
        // `quotapilot config auto-connect off` runs outside the tray: its cached copy is still on.
        cli.Config = cli.Config! with { AutoConnect = false };
        var calls = new List<string>();
        Assert.False(await model.AutoConnectOnceAsync(app, true, home, (exe, args) => { calls.Add(args.Last()); return Task.FromResult((0, "", "", false)); }));
        Assert.Empty(calls);
        // A failed read skips the pass instead of trusting the old copy.
        cli.Config = cli.Config! with { AutoConnect = true };
        var flaky = new FlakyCli(cli);
        var flakyModel = new SettingsModel(flaky, new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "t2.json"));
        await flakyModel.ReloadAsync(); await flakyModel.SetAutoConnectAsync(true);
        flaky.FailReads = true;
        Assert.False(await flakyModel.AutoConnectOnceAsync(app, true, home, (exe, args) => { calls.Add(args.Last()); return Task.FromResult((0, "", "", false)); }));
        Assert.Empty(calls);
    }

    // ---- finding 12: Reconnect for an older bridge ----
    [Fact]
    public void DoctorReportsAnOutdatedBridge()
    {
        var json = """
        {"codex":{"program":{"found":null}, "data":{"found":null}}, "claude":{"data":{"found":null}},
         "usageSources":{"antigravity":{"state":"bridgeUpdateRequired"},"claude":{"state":"freshQuota"}}}
        """;
        var info = DoctorInfo.Parse(json)!;
        Assert.True(info.BridgeNeedsUpdate("antigravity")); Assert.False(info.BridgeNeedsUpdate("claude")); Assert.False(info.BridgeNeedsUpdate("grok"));
        Assert.False(DoctorInfo.Parse(json.Replace("bridgeUpdateRequired", "freshQuota"))!.BridgeNeedsUpdate("antigravity"));
        var source = File.ReadAllText(Path.Combine(SourceRoot(), "UI", "SettingsWindow.cs"));
        Assert.Contains("set.reconnectAntigravity", source);
        Assert.Contains("BridgeNeedsUpdate(\"antigravity\")", source);
    }

    // ---- finding 14: the DeepSeek prompt is the DeepSeek one, in every language ----
    [Fact]
    public void DeepSeekPromptIsNotTheAdminKeyPromptAndExistsInAllLanguages()
    {
        var source = File.ReadAllText(Path.Combine(SourceRoot(), "UI", "SettingsWindow.cs"));
        Assert.DoesNotContain("loc.Format(\"set.api.keyPrompt\", \"DeepSeek\")", source);
        foreach (var code in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it" })
        {
            var loc = new Loc(code);
            Assert.Contains("DeepSeek", loc["set.deepSeekKeyPrompt"]);
            Assert.NotEqual("set.reconnectAntigravity", loc["set.reconnectAntigravity"]);
            Assert.NotEqual("set.bridgeOutdated", loc["set.bridgeOutdated"]);
        }
    }

    [Fact]
    public void BasicAuthorizationIsRedactedInTheTrayLogToo() =>
        Assert.DoesNotContain("dXNlcjpwYXNz", TrayLog.Redact("Authorization: Basic dXNlcjpwYXNzd29yZA=="));

    static string SourceRoot()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !File.Exists(Path.Combine(d.FullName, "QuotaPilotTray", "QuotaPilotTray.csproj"))) d = d.Parent;
        return Path.Combine(d!.FullName, "QuotaPilotTray");
    }
}
