namespace QuotaPilotTray.Core;

/// <summary>
/// Which agents are installed and whether QuotaPilot's status-line bridge is connected, found the way the macOS app does (<c>AgentDetection</c>):
/// Claude Code keeps <c>~/.claude/settings.json</c>, Antigravity CLI <c>~/.gemini/antigravity-cli/settings.json</c>, and a connected bridge is a
/// <c>statusLine.command</c> that runs <c>…\bridges\&lt;agent&gt;-statusline.py</c> from QuotaPilot's state folder. Only that one field of those files is read.
/// </summary>
public static class BridgeState
{
    public static readonly string[] Providers = ["claude", "antigravity"];

    public static string Home(string? home = null) => home ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public static string Folder(string provider, string? home = null) =>
        provider == "claude" ? Path.Combine(Home(home), ".claude") : Path.Combine(Home(home), ".gemini", "antigravity-cli");

    public static bool Installed(string provider, string? home = null) => Directory.Exists(Folder(provider, home));

    /// <summary>What <c>statusLine</c> holds in the agent's settings file (Free when there is no file or it cannot be read; only that one field is looked at).</summary>
    public static ClaudeSlot SlotOf(string provider, string? home = null)
    {
        try
        {
            var path = Path.Combine(Folder(provider, home), "settings.json");
            if (!File.Exists(path) || new FileInfo(path).Length > 1_000_000) return ClaudeSlot.Free;
            return ClaudeAdvice.SlotOf(File.ReadAllText(path), provider);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return ClaudeSlot.Free; }
    }

    public static bool Connected(string provider, string? home = null) => SlotOf(provider, home) == ClaudeSlot.Bridge;

    /// <summary>Installed, not connected yet, and the status line is free or a command (a status line of another type is never overwritten).</summary>
    public static bool Pending(string provider, string? home = null) =>
        Installed(provider, home) && SlotOf(provider, home) is ClaudeSlot.Free or ClaudeSlot.Command;

    public static IReadOnlyList<string> PendingProviders(string? home = null) => Providers.Where(p => Pending(p, home)).ToList();
}
