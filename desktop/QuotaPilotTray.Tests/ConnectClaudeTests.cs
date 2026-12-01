using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class ConnectClaudeTests
{
    [Fact]
    public void WindowsTriesThePyLauncherFirst()
    {
        var names = ConnectClaude.PythonCandidates(true).Select(c => c.Exe + " " + string.Join(' ', c.Prefix)).ToArray();
        Assert.Equal(["py -3", "python3 ", "python "], names);
        Assert.Equal(["python3", "python"], ConnectClaude.PythonCandidates(false).Select(c => c.Exe));
    }

    [Fact]
    public void FindsTheScriptInCliScriptsOrASourceCheckout()
    {
        var installed = Path.Combine("C", "QuotaPilot", "cli", "scripts");
        Func<string, bool> has = p => p == Path.Combine(installed, "setup-provider.py") || p == Path.Combine(installed, "provider_bridge.py");
        Assert.Equal(Path.Combine(installed, "setup-provider.py"), ConnectClaude.FindScript(Path.Combine("C", "QuotaPilot"), has));
        Assert.Null(ConnectClaude.FindScript(Path.Combine("C", "Other"), has));
        Assert.Null(ConnectClaude.FindScript(null, has));
    }

    [Fact]
    public void FindScriptNeverLooksInParentFolders()
    {
        var root = Path.Combine("C", "scripts");
        bool has(string p) => p == Path.Combine(root, "setup-provider.py") || p == Path.Combine(root, "provider_bridge.py");
        Assert.Null(ConnectClaude.FindScript(Path.Combine("C", "Users", "me", "QuotaPilot"), has, overrideDirectory: ""));
    }

    static string MakeCheckout()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-cc-" + Guid.NewGuid().ToString("N"), "cli", "scripts");
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, "setup-provider.py"), "");
        File.WriteAllText(Path.Combine(dir, "provider_bridge.py"), "");
        return Path.GetDirectoryName(Path.GetDirectoryName(dir))!;
    }

    [Fact]
    public async Task FallsBackToTheNextPythonAndReportsNoPythonWhenNoneStarts()
    {
        var app = MakeCheckout();
        var tried = new List<string>();
        var ok = await ConnectClaude.RunAsync(app, true, default, (exe, args) =>
        {
            tried.Add(exe);
            return Task.FromResult(exe == "python3" ? (0, "Bridge installed.", "", false) : (-1, "", "not found", false));
        });
        Assert.Equal(ConnectClaude.Outcome.Connected, ok.Outcome);
        Assert.Equal(["py", "python3"], tried);
        var none = await ConnectClaude.RunAsync(app, true, default, (_, _) => Task.FromResult((-1, "", "not found", false)));
        Assert.Equal(ConnectClaude.Outcome.NoPython, none.Outcome);
        var failed = await ConnectClaude.RunAsync(app, false, default, (_, _) => Task.FromResult((1, "", "boom", false)));
        Assert.Equal(ConnectClaude.Outcome.Failed, failed.Outcome);
        Assert.Contains("boom", failed.Output);
        Assert.Equal(ConnectClaude.Outcome.NoScript, (await ConnectClaude.RunAsync(Path.Combine(Path.GetTempPath(), "qp-none"), true)).Outcome);
    }
}
