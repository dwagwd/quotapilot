using System.Text.Json;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

/// <summary>
/// Which agents are installed and whether QuotaPilot's status-line bridge is connected, found the way the macOS app does (<c>AgentDetection</c>):
/// Claude Code keeps <c>~/.claude/settings.json</c>, Antigravity CLI <c>~/.gemini/antigravity-cli/settings.json</c>, and a connected bridge is a
/// <c>statusLine.command</c> that runs <c>…\bridges\&lt;agent&gt;-statusline.py</c> from QuotaPilot's state folder. Only that one field of those files is read.
/// </summary>
public static class BridgeState
{
    public static readonly string[] Providers = ["claude", "antigravity"];
    static Regex Script(string provider) => new(@"[/\\]bridges[/\\]" + provider + @"-statusline\.py", RegexOptions.IgnoreCase);

    public static string Home(string? home = null) => home ?? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);

    public static string Folder(string provider, string? home = null) =>
        provider == "claude" ? Path.Combine(Home(home), ".claude") : Path.Combine(Home(home), ".gemini", "antigravity-cli");

    public static bool Installed(string provider, string? home = null) => Directory.Exists(Folder(provider, home));

    /// <summary>The <c>statusLine</c> object of the agent's settings file, or null when there is none or the file cannot be read.</summary>
    static JsonElement? StatusLine(string provider, string? home)
    {
        try
        {
            var path = Path.Combine(Folder(provider, home), "settings.json");
            if (!File.Exists(path) || new FileInfo(path).Length > 1_000_000) return null;
            using var doc = JsonDocument.Parse(File.ReadAllText(path));
            if (doc.RootElement.ValueKind == JsonValueKind.Object && doc.RootElement.TryGetProperty("statusLine", out var s) && s.ValueKind == JsonValueKind.Object) return s.Clone();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { }
        return null;
    }

    /// <summary>True when the file has a <c>statusLine</c> that is not an object (<c>false</c>, <c>null</c>, a string): the person's own choice, never replaced.</summary>
    static bool HasNonObjectStatusLine(string provider, string? home)
    {
        try
        {
            var path = Path.Combine(Folder(provider, home), "settings.json");
            if (!File.Exists(path) || new FileInfo(path).Length > 1_000_000) return false;
            using var doc = JsonDocument.Parse(File.ReadAllText(path));
            return doc.RootElement.ValueKind == JsonValueKind.Object && doc.RootElement.TryGetProperty("statusLine", out var s) && s.ValueKind != JsonValueKind.Object;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { return false; }
    }

    public static bool Connected(string provider, string? home = null) =>
        StatusLine(provider, home) is { } s && s.TryGetProperty("command", out var c) && c.ValueKind == JsonValueKind.String && Script(provider).IsMatch(c.GetString() ?? "");

    /// <summary>Installed, not connected yet, and the status line is free or a command (a status line of another type is never overwritten).</summary>
    public static bool Pending(string provider, string? home = null)
    {
        if (!Installed(provider, home) || Connected(provider, home) || HasNonObjectStatusLine(provider, home)) return false;
        return StatusLine(provider, home) is not { } s || !s.TryGetProperty("type", out var t) || t.ValueKind != JsonValueKind.String || t.GetString() == "command";
    }

    public static IReadOnlyList<string> PendingProviders(string? home = null) => Providers.Where(p => Pending(p, home)).ToList();
}
