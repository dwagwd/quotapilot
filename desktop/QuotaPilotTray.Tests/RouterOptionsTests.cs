using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class RouterOptionsTests
{
    static readonly Loc En = new("en");
    static StatusSnapshot Multi() => StatusParser.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "multi-agent.json")));
    static StatusSnapshot Plain() => StatusParser.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "ok.json")));

    [Fact]
    public void ParserReadsTheRoutableList()
    {
        var routable = Multi().Router!.Routable!;
        Assert.Equal(["codex", "claude", "antigravity", "deepseek", "gemini"], routable.Select(a => a.Id));
        Assert.True(routable[2].HasQuota);
        Assert.False(routable[4].HasQuota);
        Assert.Null(Plain().Router!.Routable);   // an older CLI has no list
    }

    [Fact]
    public void ModeListHasAutomaticAndEveryAgentWithQuota()
    {
        var choices = RouterOptions.ModeChoices(En, Multi(), "prefer:antigravity");
        Assert.Equal(["auto", "preferCodex", "preferClaude", "prefer:antigravity"], choices.Select(c => c.Value));
        Assert.Equal(["Automatic", "Codex first", "Claude first", "Antigravity first"], choices.Select(c => c.Label));
    }

    [Fact]
    public void RulesListEveryDetectedAgentIncludingThoseWithoutQuota()
    {
        var choices = RouterOptions.RuleChoices(En, Multi(), "auto");
        Assert.Equal(["auto", "codex", "claude", "antigravity", "deepseek", "gemini"], choices.Select(c => c.Value));
        Assert.True(RouterOptions.HasAgentWithoutQuota(Multi()));
    }

    [Fact]
    public void StoredAgentThatIsNotDetectedStaysVisibleAndUnchanged()
    {
        var mode = RouterOptions.ModeChoices(En, Multi(), "prefer:grok");
        Assert.Equal(new RouterChoice("prefer:grok", "Grok Build TUI (not detected)"), mode[^1]);
        var rule = RouterOptions.RuleChoices(En, Multi(), "grok");
        Assert.Equal(new RouterChoice("grok", "Grok Build TUI (not detected)"), rule[^1]);
        // A rule saved for Cursor keeps its id and shows the product's new name.
        Assert.Equal(new RouterChoice("cursor", "Grok Build (not detected)"), RouterOptions.RuleChoices(En, Multi(), "cursor")[^1]);
    }

    [Theory]
    [InlineData("cursor", "Grok Build")]
    [InlineData("grok", "Grok Build TUI")]
    [InlineData("gemini", "Gemini")]
    [InlineData("deepseek", "DeepSeek")]
    [InlineData("kimi", "Kimi")]
    [InlineData("qwen", "Qwen")]
    [InlineData("somethingnew", "Somethingnew")]
    public void StoredAgentIsNeverShownAsAnotherAgent(string id, string name)
    {
        Assert.Equal(new RouterChoice(id, name + " (not detected)"), RouterOptions.RuleChoices(En, Plain(), id)[^1]);
        Assert.Equal(new RouterChoice("prefer:" + id, name + " (not detected)"), RouterOptions.ModeChoices(En, Plain(), "prefer:" + id)[^1]);
    }

    [Fact]
    public void OlderCliOrNoStatusOffersCodexAndClaude()
    {
        foreach (var status in new StatusSnapshot?[] { null, Plain() })
        {
            Assert.Equal(["auto", "preferCodex", "preferClaude"], RouterOptions.ModeChoices(En, status, "auto").Select(c => c.Value));
            Assert.Equal(["auto", "codex", "claude"], RouterOptions.RuleChoices(En, status, "auto").Select(c => c.Value));
        }
    }

    [Fact]
    public void ModeValuesMapToAgentsBothWays()
    {
        Assert.Equal("codex", RouterOptions.AgentOfMode("preferCodex"));
        Assert.Equal("antigravity", RouterOptions.AgentOfMode("prefer:antigravity"));
        Assert.Null(RouterOptions.AgentOfMode("auto"));
        Assert.Equal("preferClaude", RouterOptions.ModeFor("claude"));
        Assert.Equal("prefer:cursor", RouterOptions.ModeFor("cursor"));
    }

    [Fact]
    public void ConfigOutputWithNewValuesIsUnderstood()
    {
        var c = CliConfig.Parse("claude-plan: on\nagent-logs: on\nmode: prefer:antigravity\nrule web: gemini\nrule review: auto\n")!;
        Assert.Equal("prefer:antigravity", c.Mode);
        Assert.Equal("gemini", c.RuleFor("web"));
    }

    [Fact]
    public void LabelsExistInAllLanguages()
    {
        foreach (var lang in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it" })
        {
            var loc = new Loc(lang);
            Assert.Contains("{0}", loc["set.router.preferAgent"]);
            Assert.Contains("{0}", loc["set.router.notDetected"]);
            Assert.NotEqual("set.router.noQuotaNote", loc["set.router.noQuotaNote"]);
        }
    }

    [Fact]
    public void BothGrokBuildProductsAreToldApartInEveryLanguageAndList()
    {
        var both = Plain() with { Router = new RouterInfo("codex", null,
            [new("codex", "Codex", true, true), new("cursor", AgentCatalog.DisplayName("cursor"), true, true), new("grok", AgentCatalog.DisplayName("grok"), true, true)]) };
        foreach (var lang in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it" })
        {
            var loc = new Loc(lang);
            foreach (var status in new[] { both, Plain() })   // detected, and saved but not detected
            {
                string Mode(string id) => RouterOptions.ModeChoices(loc, status, "prefer:" + id).Single(c => c.Value == "prefer:" + id).Label;
                string Rule(string id) => RouterOptions.RuleChoices(loc, status, id).Single(c => c.Value == id).Label;
                foreach (var label in new Func<string, string>[] { Mode, Rule })
                {
                    Assert.Contains("Grok Build", label("cursor")); Assert.DoesNotContain("TUI", label("cursor"));
                    Assert.Contains("Grok Build TUI", label("grok"));
                }
            }
        }
    }

    [Fact]
    public void TraySettingsAndRulesSavedBy0_11_1Load()
    {
        // The command line's output and the tray's own file as 0.11.1 wrote them.
        var c = CliConfig.Parse("mode: prefer:cursor\nrule web: cursor\nrule review: grok\nrule plan: gemini\nrule implement: auto\n")!;
        Assert.Equal("prefer:cursor", c.Mode); Assert.Equal("cursor", c.RuleFor("web")); Assert.Equal("grok", c.RuleFor("review"));
        var path = Path.Combine(Path.GetTempPath(), "tray-" + Guid.NewGuid().ToString("N") + ".json");
        try
        {
            File.WriteAllText(path, "{\"PinnedProvider\":\"cursor\"}");
            Assert.Equal("cursor", TraySettings.Load(path).PinnedProvider);
        }
        finally { File.Delete(path); }
    }
}
