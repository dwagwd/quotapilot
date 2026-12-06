namespace QuotaPilotTray.Core;

/// <summary>
/// "Connect Claude Code status line" (and, with <c>provider: "antigravity"</c>, the Antigravity one): runs the bundled <c>setup-provider.py claude</c> with whatever Python is installed, so a Windows
/// or Linux user does not need to open a terminal. The scripts ship in <c>cli\scripts</c> (zip and installer).
/// </summary>
public static class ConnectClaude
{
    public enum Outcome { Connected, NoPython, NoScript, Failed }

    /// <summary>Exit code of the Windows App Execution Alias stub for <c>python</c>/<c>python3</c> when Python is not installed (cmd's "command not found").</summary>
    public const int StoreAliasExitCode = 9009;

    /// <summary>The outcome of the newest attempt per agent (this run only): the card says "Python is needed" instead of "connect it" after <see cref="Outcome.NoPython"/>.</summary>
    public static string? LastOutcome(string provider) { lock (outcomes) return outcomes.GetValueOrDefault(provider); }
    static readonly Dictionary<string, string> outcomes = [];
    static Result Remember(string provider, Result result) { lock (outcomes) outcomes[provider] = result.Outcome.ToString(); return result; }
    public sealed record Result(Outcome Outcome, string Output);

    /// <summary>The Python launchers to try, in order: the Windows <c>py -3</c> launcher first, then <c>python3</c>, then <c>python</c>.</summary>
    public static IReadOnlyList<(string Exe, string[] Prefix)> PythonCandidates(bool windows) =>
        windows
            ? [("py", ["-3"]), ("python3", []), ("python", [])]
            : [("python3", []), ("python", [])];

    /// <summary>The installer script, looked up only in the app's own folder (<c>cli\scripts</c>, then <c>scripts</c>) — never in parent
    /// folders, so a script planted higher up (for example <c>C:\scripts</c>) is never run. A source checkout can point at its
    /// <c>scripts</c> folder with <c>QUOTAPILOT_SCRIPTS_DIR</c>.</summary>
    public static string? FindScript(string? appDirectory, Func<string, bool>? exists = null, string? overrideDirectory = null)
    {
        exists ??= File.Exists;
        overrideDirectory ??= Environment.GetEnvironmentVariable("QUOTAPILOT_SCRIPTS_DIR");
        var folders = new List<string>();
        if (!string.IsNullOrEmpty(appDirectory))
        {
            folders.Add(Path.Combine(appDirectory, "cli", "scripts"));
            folders.Add(Path.Combine(appDirectory, "scripts"));
        }
        if (!string.IsNullOrEmpty(overrideDirectory) && Path.IsPathRooted(overrideDirectory)) folders.Add(overrideDirectory);
        foreach (var folder in folders)
        {
            var path = Path.Combine(folder, "setup-provider.py");
            if (exists(path) && exists(Path.Combine(folder, "provider_bridge.py"))) return path;
        }
        return null;
    }

    public static async Task<Result> RunAsync(string? appDirectory, bool windows, CancellationToken ct = default,
        Func<string, IEnumerable<string>, Task<(int Code, string Stdout, string Stderr, bool TimedOut)>>? run = null, string provider = "claude")
    {
        if (provider is not ("claude" or "antigravity")) return new Result(Outcome.Failed, "");
        var script = FindScript(appDirectory);
        if (script is null) { TrayLog.Warn("bridge.connect.noScript", ("provider", provider)); return Remember(provider, new Result(Outcome.NoScript, "")); }
        run ??= (exe, args) => CliRunner.RunAsync(exe, args, TimeSpan.FromSeconds(60), ct);
        var started = false;
        var output = "";
        foreach (var (exe, prefix) in PythonCandidates(windows))
        {
            var (code, stdout, stderr, timedOut) = await run(exe, [.. prefix, script, provider]).ConfigureAwait(false);
            if (code == -1 && !timedOut) continue;  // the program does not exist on this computer
            // The Microsoft Store "python.exe" alias (a clean Windows PC without Python) starts, prints "Python was not found" and exits 9009: that is no Python.
            if (windows && code == StoreAliasExitCode && !timedOut) continue;
            started = true;
            output = (stdout.Trim() + "\n" + stderr.Trim()).Trim();
            if (code == 0 && !timedOut) { TrayLog.Info("bridge.connect.ok", ("provider", provider), ("launcher", exe)); return Remember(provider, new Result(Outcome.Connected, output)); }
            TrayLog.Warn("bridge.connect.failed", ("provider", provider), ("launcher", exe), ("exit", code.ToString()), ("timedOut", timedOut.ToString()));
            // The Microsoft Store "python.exe" stub starts but is not a Python: try the next launcher before giving up.
        }
        if (!started) TrayLog.Warn("bridge.connect.noPython", ("provider", provider));
        return Remember(provider, started ? new Result(Outcome.Failed, output) : new Result(Outcome.NoPython, ""));
    }
}
