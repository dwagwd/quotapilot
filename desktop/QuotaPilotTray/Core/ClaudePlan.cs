namespace QuotaPilotTray.Core;

/// <summary>
/// The Claude plan usage opt-in, kept by the CLI (<c>quotapilot config claude-plan on|off</c>) exactly as on macOS,
/// where the first launch asks before Claude Code's saved login is read. The tray only remembers that it asked.
/// </summary>
public static class ClaudePlan
{
    public static bool ClaudeInstalled =>
        Directory.Exists(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude"));

    static string AskedFile(string? stateDir = null) =>
        Path.Combine(stateDir ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QuotaPilot"), "tray-claude-plan-asked");

    public static bool WasAsked(string? stateDir = null) => File.Exists(AskedFile(stateDir));

    public static void MarkAsked(string? stateDir = null)
    {
        try
        {
            var file = AskedFile(stateDir);
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            File.WriteAllText(file, DateTimeOffset.UtcNow.ToString("o"));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>Reads "claude-plan: on|off" from <c>quotapilot config</c>; null when the CLI cannot be run or says nothing.</summary>
    public static bool? Parse(string configOutput)
    {
        foreach (var line in configOutput.Split('\n', StringSplitOptions.TrimEntries))
            if (line.StartsWith("claude-plan:", StringComparison.Ordinal))
                return line["claude-plan:".Length..].Trim() == "on";
        return null;
    }

    public static async Task<bool?> IsEnabledAsync(string? cli)
    {
        if (cli is null) return null;
        var r = await CliRunner.RunAsync(cli, ["config"], TimeSpan.FromSeconds(15), CancellationToken.None);
        return r.TimedOut || r.Code != 0 ? null : Parse(r.Stdout);
    }

    public static async Task<bool> SetAsync(string? cli, bool on)
    {
        if (cli is null) return false;
        var r = await CliRunner.RunAsync(cli, ["config", "claude-plan", on ? "on" : "off"], TimeSpan.FromSeconds(15), CancellationToken.None);
        return !r.TimedOut && r.Code == 0;
    }
}
