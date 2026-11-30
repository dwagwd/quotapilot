using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class ApiUsageTests
{
    // Built from parts so the repository never contains a key-shaped string.
    static readonly string Key = "sk" + "-admin-" + "TESTKEYMATERIAL0123456789abcdef";
    static readonly Loc En = new("en");

    static string TempFile() => Path.Combine(Path.GetTempPath(), "qp-api-" + Guid.NewGuid().ToString("N") + ".json");

    static bool HasKeyMaterial(string? text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        for (var i = 0; i + 8 <= Key.Length; i++) if (text.Contains(Key.Substring(i, 8), StringComparison.Ordinal)) return true;
        return false;
    }

    [Fact]
    public void KeyStatusAndStatusJsonAreParsed()
    {
        var status = ApiKeyStatus.Parse(new FakeCli().ApiKeyJson)!;
        Assert.True(status.StoreAvailable); Assert.False(status.Enabled);
        Assert.Equal(["openai", "anthropic"], status.Providers.Select(p => p.Id));
        Assert.Null(ApiKeyStatus.Parse("not json")); Assert.Null(ApiKeyStatus.Parse("{\"x\":1}"));

        const string json = "{\"windows\":[],\"apiUsage\":{\"enabled\":true,\"providers\":[{\"provider\":\"openai\",\"error\":null,\"today\":{\"costUSD\":1.234},\"last7Days\":{\"costUSD\":8.9}},{\"provider\":\"anthropic\",\"error\":\"keyRejected\"}]}}";
        var snapshot = StatusParser.Parse(json);
        Assert.Equal("OpenAI $1.23 today · $8.90 7 d", ApiUsageFormat.Line(snapshot.Api![0], En));
        Assert.Equal("Anthropic: key rejected", ApiUsageFormat.Line(snapshot.Api[1], En));
        Assert.Empty(StatusParser.Parse("{\"windows\":[]}").Api!);
        Assert.Equal(["OpenAI $1.23 today · $8.90 7 d", "Anthropic: key rejected"], CardModel.From(snapshot, 0, En).ApiLines);
    }

    [Fact]
    public void ConfigParserReadsTheSwitchAndItIsOffWhenMissing()
    {
        Assert.True(CliConfig.Parse("claude-plan: on\nagent-logs: on\nmode: auto\napi-usage: on\n")!.ApiUsage);
        Assert.False(CliConfig.Parse("claude-plan: on\nagent-logs: on\nmode: auto\napi-usage: off\n")!.ApiUsage);
        Assert.False(CliConfig.Parse("claude-plan: on\nagent-logs: on\nmode: auto\n")!.ApiUsage);
    }

    [Fact]
    public async Task TheKeyTravelsOnStandardInputOnlyAndNoMessageContainsIt()
    {
        var cli = new FakeCli();
        cli.OnInput = (_, input) => new CliWriteResult(false, "err.cliFailed", "rejected " + input);   // a CLI that echoes the key
        var settingsFile = TempFile();
        var m = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), settingsFile);
        Assert.False(await m.SetApiKeyAsync("openai", Key));
        Assert.Equal(["input:api-usage key set openai --stdin"], cli.Writes);          // the command line has no key
        Assert.Equal([Key], cli.Inputs);                                                // it went to standard input
        var outputs = new List<string?> { m.VisibleError, m.ApiMessage, File.Exists(settingsFile) ? File.ReadAllText(settingsFile) : "", string.Join("\n", cli.Writes) };
        Assert.DoesNotContain(outputs, HasKeyMaterial);
        Assert.Equal(En["set.api.invalidKey"], m.ApiMessage);

        cli.OnInput = (_, _) => new CliWriteResult(false, "err.cliFailed", "No system secret store is available");
        Assert.False(await m.SetApiKeyAsync("anthropic", Key));
        Assert.Equal(En["set.api.storeUnavailable"], m.ApiMessage);
        cli.OnInput = null;
        Assert.True(await m.SetApiKeyAsync("anthropic", Key));
        Assert.Null(m.ApiMessage);
    }

    [Fact]
    public async Task TheSwitchIsOffByDefaultAndGoesThroughConfig()
    {
        var cli = new FakeCli();
        var m = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), TempFile());
        await m.ReloadAsync();
        Assert.False(m.Cli!.ApiUsage);
        Assert.True(await m.SetApiUsageAsync(true));
        Assert.Contains("api-usage on", cli.Writes);
        Assert.True(m.Cli!.ApiUsage);
        Assert.True(await m.SetApiUsageAsync(false));
        Assert.False(m.Cli!.ApiUsage);
    }

    [Fact]
    public async Task DeleteIsOneCallAndMaskedKeysShowOnlyTheLastFour()
    {
        var cli = new FakeCli { ApiKeyJson = "{\"enabled\":true,\"storeAvailable\":true,\"providers\":[{\"id\":\"openai\",\"name\":\"OpenAI\",\"hasKey\":true,\"masked\":\"••••cdef\"}]}" };
        var m = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings(), TempFile());
        await m.ReloadAsync();
        Assert.Equal("••••cdef", m.ApiKeys!.Providers[0].Masked);
        Assert.False(HasKeyMaterial(m.ApiKeys.Providers[0].Masked));
        cli.ApiKeyJson = "{\"enabled\":true,\"storeAvailable\":true,\"providers\":[{\"id\":\"openai\",\"name\":\"OpenAI\",\"hasKey\":false,\"masked\":null}]}";
        Assert.True(await m.DeleteApiKeyAsync("openai"));
        Assert.Contains("input:api-usage key delete openai", cli.Writes);
        Assert.False(m.ApiKeys!.Providers[0].HasKey);
    }

    [Fact]
    public void RedactorRemovesTheTypedKeyAndAnythingKeyShaped()
    {
        Assert.False(HasKeyMaterial(KeyRedactor.Clean("failed: " + Key, Key)));
        Assert.False(HasKeyMaterial(KeyRedactor.Clean("failed: " + Key)));
        Assert.Equal("plain words", KeyRedactor.Clean("plain words"));
    }

    [Fact]
    public async Task InputReachesTheChildProcessOnStandardInput()
    {
        if (OperatingSystem.IsWindows()) return;   // /bin/cat
        var r = await CliRunner.RunAsync("/bin/cat", [], TimeSpan.FromSeconds(10), CancellationToken.None, "hello key-free text");
        Assert.Equal(0, r.Code);
        Assert.Equal("hello key-free text", r.Stdout);
    }

    [Fact]
    public void ApiStringsExistInAllLanguages()
    {
        foreach (var lang in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it" })
        {
            var loc = new Loc(lang);
            foreach (var key in new[] { "title", "enable", "warning", "setKey", "deleteKey", "save", "noKey", "keyPrompt", "storeUnavailable", "invalidKey", "today", "days7", "err.keyRejected" })
                Assert.NotEqual("set.api." + key, loc["set.api." + key]);
            Assert.Contains("{0}", loc["set.api.keyPrompt"]);
        }
        Assert.Contains("high-privilege", En["set.api.warning"]);
        Assert.Contains("separate key", En["set.api.warning"]);
    }
}
