namespace QuotaPilotTray.Core;

/// <summary>
/// "Connect Claude Code status line": runs the bundled <c>setup-provider.py claude</c> with whatever Python is installed, so a Windows
/// or Linux user does not need to open a terminal. The scripts ship in <c>cli\scripts</c> (zip and installer).
/// </summary>
public static class ConnectClaude
{
    public enum Outcome { Connected, NoPython, NoScript, Failed }
    public sealed record Result(Outcome Outcome, string Output);

    /// <summary>The Python launchers to try, in order: the Windows <c>py -3</c> launcher first, then <c>python3</c>, then <c>python</c>.</summary>
    public static IReadOnlyList<(string Exe, string[] Prefix)> PythonCandidates(bool windows) =>
        windows
            ? [("py", ["-3"]), ("python3", []), ("python", [])]
            : [("python3", []), ("python", [])];

    /// <summary>The installer script: <c>cli\scripts</c> next to the tray (zip, installer), <c>scripts</c> there, or a <c>scripts</c> folder above it (a source checkout).</summary>
    public static string? FindScript(string? appDirectory, Func<string, bool>? exists = null)
    {
        exists ??= File.Exists;
        if (string.IsNullOrEmpty(appDirectory)) return null;
        for (var dir = appDirectory; dir is not null; dir = Path.GetDirectoryName(dir))
        {
            foreach (var relative in new[] { Path.Combine("cli", "scripts"), "scripts" })
            {
                var path = Path.Combine(dir, relative, "setup-provider.py");
                if (exists(path) && exists(Path.Combine(dir, relative, "provider_bridge.py"))) return path;
            }
        }
        return null;
    }

    public static async Task<Result> RunAsync(string? appDirectory, bool windows, CancellationToken ct = default,
        Func<string, IEnumerable<string>, Task<(int Code, string Stdout, string Stderr, bool TimedOut)>>? run = null)
    {
        var script = FindScript(appDirectory);
        if (script is null) return new Result(Outcome.NoScript, "");
        run ??= (exe, args) => CliRunner.RunAsync(exe, args, TimeSpan.FromSeconds(60), ct);
        var started = false;
        var output = "";
        foreach (var (exe, prefix) in PythonCandidates(windows))
        {
            var (code, stdout, stderr, timedOut) = await run(exe, [.. prefix, script, "claude"]).ConfigureAwait(false);
            if (code == -1 && !timedOut) continue;  // the program does not exist on this computer
            started = true;
            output = (stdout.Trim() + "\n" + stderr.Trim()).Trim();
            if (code == 0 && !timedOut) return new Result(Outcome.Connected, output);
            // The Microsoft Store "python.exe" stub starts but is not a Python: try the next launcher before giving up.
        }
        return started ? new Result(Outcome.Failed, output) : new Result(Outcome.NoPython, "");
    }
}
