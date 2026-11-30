using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class DoctorTests
{
    static string Fixture(string name) => File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", name));

    [Fact]
    public void ParsesWhereEachAgentWasFound()
    {
        var d = DoctorInfo.Parse(Fixture("doctor-windows.json"))!;
        Assert.Equal("App package", d.CodexProgram!.Source);
        Assert.EndsWith("codex.exe", d.CodexProgram.Path);
        Assert.Equal(42, d.CodexData!.Files);
        Assert.Null(d.ClaudeData);
    }

    [Theory]
    [InlineData("")]
    [InlineData("not json")]
    [InlineData("{\"windows\":[]}")]
    [InlineData("[]")]
    public void NotADoctorReportIsNull(string text) => Assert.Null(DoctorInfo.Parse(text));

    [Fact]
    public void ConfigParserReadsChosenPathsWithSpaces()
    {
        var c = CliConfig.Parse("claude-plan: on\nagent-logs: on\nmode: auto\ncodex-home: D:\\My Data\\codex\ncodex-path: auto\nclaude-home: auto\n")!;
        Assert.Equal("D:\\My Data\\codex", c.CodexHome);
        Assert.Null(c.CodexPath);
        Assert.Null(c.ClaudeHome);
    }

    [Fact]
    public async Task ChoosingAFolderGoesThroughConfigAndRereadsTheDoctor()
    {
        var cli = new FakeCli { DoctorJson = Fixture("doctor-windows.json") };
        var m = new SettingsModel(cli, new FakeAutostart(), new Loc("en"), new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-doc-" + Guid.NewGuid().ToString("N") + ".json"));
        await m.ReloadAsync();
        Assert.NotNull(m.Doctor);
        Assert.True(await m.SetAgentPathAsync("claude-home", "D:\\claude data"));
        Assert.Contains("claude-home D:\\claude data", cli.Writes);
        Assert.Equal("D:\\claude data", m.Cli!.ClaudeHome);
        Assert.True(await m.SetAgentPathAsync("claude-home", null));
        Assert.Contains("claude-home auto", cli.Writes);
        Assert.Null(m.Cli!.ClaudeHome);
    }

    [Fact]
    public async Task CopyDiagnosticsReturnsTheDoctorTextAndNullWhenItCannotRun()
    {
        var cli = new FakeCli { DoctorText = "QuotaPilot doctor · 0.9.13 · Windows\nCodex program: NOT FOUND\n" };
        var m = new SettingsModel(cli, new FakeAutostart(), new Loc("en"), new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-doc-" + Guid.NewGuid().ToString("N") + ".json"));
        Assert.StartsWith("QuotaPilot doctor", await m.GetDiagnosticsAsync());
        cli.DoctorText = null;
        Assert.Null(await m.GetDiagnosticsAsync());
    }

    [Fact]
    public void DoctorStringsExistInAllLanguages()
    {
        foreach (var lang in new[] { "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it" })
        {
            var loc = new Loc(lang);
            foreach (var key in new[] { "programFound", "dataFound", "notFound", "chooseFolder", "chooseProgram", "useAuto", "copyDiagnostics", "copied" })
                Assert.NotEqual("set.agent." + key, loc["set.agent." + key]);
            Assert.Contains("codex.exe", loc.Format("set.agent.chooseProgram", "codex.exe"));
        }
    }
}
