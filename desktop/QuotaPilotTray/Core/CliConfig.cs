namespace QuotaPilotTray.Core;

/// <summary>
/// The settings the bundled CLI keeps (<c>quotapilot config</c>). The tray only reads them from the CLI's output and
/// changes them by running <c>quotapilot config ...</c>; it never touches the CLI's own settings file.
/// <c>Orchestrator</c> is null when this CLI does not know that setting (older <c>quotapilot</c>).
/// </summary>
public sealed record CliConfig(bool AgentLogs, string Mode, IReadOnlyDictionary<string, string> Rules, string? Orchestrator)
{
    /// <summary>The modes every CLI knows. Newer CLIs add <c>prefer:&lt;agent&gt;</c>; the window builds its list with <see cref="RouterOptions"/>.</summary>
    public static readonly string[] Modes = ["auto", "preferCodex", "preferClaude"];
    public static readonly string[] Tasks = ["web", "review", "plan", "implement"];
    /// <summary>Rule values of every CLI; newer CLIs also accept any detected agent id.</summary>
    public static readonly string[] Assignees = ["auto", "codex", "claude"];
    public static readonly string[] Orchestrators = ["none", "codex", "claude"];

    /// <summary>Folders and program the person chose by hand (null = automatic detection); null too when this CLI does not know them.</summary>
    /// <summary>API usage and cost switch (<c>api-usage: on</c>); off by default and when this CLI does not know it.</summary>
    public bool ApiUsage { get; init; }
    /// <summary>Include the Claude desktop app's usage file as an estimate (<c>claude-desktop: on</c>); on when the CLI does not know the setting.</summary>
    public bool ClaudeDesktop { get; init; } = true;
    /// <summary>Notify when a quota window resets (<c>reset-notify: on</c>); on when the CLI does not know the setting.</summary>
    public bool ResetNotify { get; init; } = true;
    /// <summary>Local log detail (<c>log-level: debug</c>); normal when the CLI does not know the setting.</summary>
    public string LogLevel { get; init; } = "normal";
    /// <summary>Import Antigravity/Grok Build usage from their status-line bridges (<c>bridges: on</c>); off when the CLI does not know it.</summary>
    public bool Bridges { get; init; }
    /// <summary>The CLI's own switch for connecting detected agents (<c>auto-connect: on</c>). The tray also needs the person's consent, see <c>TraySettings.AutoConnectConsent</c>.</summary>
    public bool AutoConnect { get; init; }
    /// <summary>"Show quota as" (<c>quota-display: used|remaining</c>); used when the CLI does not know the setting.</summary>
    public QuotaDisplay QuotaDisplay { get; init; } = QuotaDisplayFormat.Default;
    public string? CodexHome { get; init; }
    public string? CodexPath { get; init; }
    public string? ClaudeHome { get; init; }

    public bool OrchestratorSupported => Orchestrator is not null;
    public string RuleFor(string task) => Rules.TryGetValue(task, out var v) ? v : "auto";

    /// <summary>
    /// Parses the lines of <c>quotapilot config</c>: <c>agent-logs: off</c>, <c>mode: auto</c>,
    /// <c>rule web: codex</c> and (newer CLIs) <c>orchestrator: claude</c>. Other lines are ignored.
    /// Returns null when the text has none of the known settings, so a wrong program or an error page is not taken as "all off".
    /// </summary>
    public static CliConfig? Parse(string output)
    {
        bool? logs = null; var sawClaudePlan = false;
        var quotaDisplay = QuotaDisplayFormat.Default; bool apiUsage = false, claudeDesktop = true, resetNotify = true, bridges = false, autoConnect = false; string logLevel = "normal"; string? mode = null, orchestrator = null, codexHome = null, codexPath = null, claudeHome = null;
        var rules = new Dictionary<string, string>();
        foreach (var raw in output.Split('\n', StringSplitOptions.TrimEntries))
        {
            var colon = raw.IndexOf(':');
            if (colon <= 0) continue;
            var key = raw[..colon].Trim();
            var value = raw[(colon + 1)..].Trim();
            switch (key)
            {
                // Older CLIs printed "claude-plan:"; the setting is retired and ignored (the line still shows this is a config).
                case "claude-plan": sawClaudePlan = true; break;
                case "agent-logs": logs = value.Split(' ')[0] == "on"; break;
                case "mode": if (value.Length > 0) mode = value.Split(' ')[0]; break;
                // Paths can contain spaces: the whole value, and "auto" means nothing was chosen.
                case "claude-desktop": claudeDesktop = value.Split(' ')[0] != "off"; break;
                case "quota-display": quotaDisplay = QuotaDisplayFormat.Parse(value.Split(' ')[0]); break;
                case "reset-notify": resetNotify = value.Split(' ')[0] != "off"; break;
                case "log-level": logLevel = value.Split(' ')[0] == "debug" ? "debug" : "normal"; break;
                case "bridges": bridges = value.Split(' ')[0] == "on"; break;
                case "auto-connect": autoConnect = value.Split(' ')[0] == "on"; break;
                case "api-usage": apiUsage = value.Split(' ')[0] == "on"; break;
                case "codex-home": codexHome = value is "" or "auto" ? null : value; break;
                case "codex-path": codexPath = value is "" or "auto" ? null : value; break;
                case "claude-home": claudeHome = value is "" or "auto" ? null : value; break;
                case "orchestrator":
                    var first = value.Split(' ')[0];
                    // "not set (...)" means none; any other word is kept so the window can show what is stored.
                    orchestrator = first is "not" or "" ? "none" : first;
                    break;
                default:
                    if (key.StartsWith("rule ", StringComparison.Ordinal) && value.Length > 0)
                        rules[key["rule ".Length..].Trim()] = value.Split(' ')[0];
                    break;
            }
        }
        if (!sawClaudePlan && logs is null && mode is null && rules.Count == 0) return null;
        return new CliConfig(logs ?? false, mode ?? "auto", rules, orchestrator) { ApiUsage = apiUsage, ClaudeDesktop = claudeDesktop, ResetNotify = resetNotify, LogLevel = logLevel, Bridges = bridges, AutoConnect = autoConnect, QuotaDisplay = quotaDisplay, CodexHome = codexHome, CodexPath = codexPath, ClaudeHome = claudeHome };
    }
}

public sealed record CliWriteResult(bool Ok, string? ErrorKey = null, string? Detail = null);

/// <summary>Reads and changes the CLI settings. The real one runs <c>quotapilot</c>; tests use a fake.</summary>
public interface ICliConfig
{
    /// <summary>The stored settings, or null when the CLI cannot be run or its output is not recognised.</summary>
    Task<CliConfig?> ReadAsync();
    /// <summary>Runs <c>quotapilot config &lt;args&gt;</c>.</summary>
    Task<CliWriteResult> WriteAsync(IReadOnlyList<string> args);
    /// <summary>Runs another read-only <c>quotapilot</c> command and returns its output (null when it cannot be run).</summary>
    Task<string?> RunAsync(IReadOnlyList<string> args);
    /// <summary>Runs a <c>quotapilot</c> command and writes <paramref name="input"/> to its standard input (an API key never goes on a command line).</summary>
    Task<CliWriteResult> RunWithInputAsync(IReadOnlyList<string> args, string input);
}

public sealed class CliConfigClient(Func<string?> locate) : ICliConfig
{
    static readonly TimeSpan Timeout = TimeSpan.FromSeconds(30);

    public CliConfigClient() : this(CliRunner.Locate) { }

    public async Task<CliConfig?> ReadAsync()
    {
        if (locate() is not { } cli) return null;
        var r = await CliRunner.RunAsync(cli, ["config"], Timeout, CancellationToken.None).ConfigureAwait(false);
        return r.TimedOut || r.Code != 0 ? null : CliConfig.Parse(r.Stdout);
    }

    public async Task<CliWriteResult> WriteAsync(IReadOnlyList<string> args)
    {
        if (locate() is not { } cli) return new CliWriteResult(false, "err.cliMissing");
        var r = await CliRunner.RunAsync(cli, ["config", .. args], Timeout, CancellationToken.None).ConfigureAwait(false);
        if (r.TimedOut) return new CliWriteResult(false, "err.cliTimeout");
        if (r.Code != 0)
        {
            var line = (r.Stderr + "\n" + r.Stdout).Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).FirstOrDefault();
            return new CliWriteResult(false, "err.cliFailed", line ?? $"exit {r.Code}");
        }
        return new CliWriteResult(true);
    }

    public async Task<CliWriteResult> RunWithInputAsync(IReadOnlyList<string> args, string input)
    {
        if (locate() is not { } cli) return new CliWriteResult(false, "err.cliMissing");
        var r = await CliRunner.RunAsync(cli, args, Timeout, CancellationToken.None, input).ConfigureAwait(false);
        if (r.TimedOut) return new CliWriteResult(false, "err.cliTimeout");
        if (r.Code != 0)
        {
            var line = (r.Stderr + "\n" + r.Stdout).Split('\n', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).FirstOrDefault();
            return new CliWriteResult(false, "err.cliFailed", KeyRedactor.Clean(line ?? $"exit {r.Code}", input));
        }
        return new CliWriteResult(true);
    }

    public async Task<string?> RunAsync(IReadOnlyList<string> args)
    {
        if (locate() is not { } cli) return null;
        var r = await CliRunner.RunAsync(cli, args, Timeout, CancellationToken.None).ConfigureAwait(false);
        return r.TimedOut || r.Code != 0 ? null : r.Stdout;
    }
}
