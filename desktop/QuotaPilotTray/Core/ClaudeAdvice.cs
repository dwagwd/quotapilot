using System.Text.Json;

namespace QuotaPilotTray.Core;

/// <summary>What <c>statusLine</c> holds in Claude Code's settings file.</summary>
public enum ClaudeSlot
{
    /// <summary>No <c>statusLine</c> (or an empty object): QuotaPilot may add its bridge.</summary>
    Free,
    /// <summary>A command of the person's own: the bridge wraps it and keeps it working.</summary>
    Command,
    /// <summary>QuotaPilot's bridge is already there.</summary>
    Bridge,
    /// <summary>A <c>statusLine</c> that is not a command object (<c>false</c>, a string, another type): never replaced.</summary>
    Occupied,
}

/// <summary>
/// What to tell the person about Claude Code's status line, decided from facts on this computer only. The status line is how Claude quota
/// reaches QuotaPilot: Claude Code runs it after a reply, so it works only on the computer where Claude Code itself runs. A PC whose Claude
/// sessions run remotely on another computer has <c>~\.claude</c> (even with hundreds of old log files) but no live session, and "connect
/// the status line" is advice that cannot work there. The Swift core (<c>ClaudeStatusAdvice</c>) holds the same rules and the same test cases.
/// </summary>
public static class ClaudeAdvice
{
    /// <summary>Session files newer than this many days mean Claude Code runs here.</summary>
    public const int RecentDays = 14;

    /// <summary>How many session files the scan looks at at most. The scan stops at the first recent file whatever the order the folders list them in, so
    /// the limit only matters on a computer with no recent file; it is high so that a heavy user's thousands of old subagent files cannot hide a recent one.</summary>
    public const int DefaultFileLimit = 200_000;

    public static readonly string[] Codes = ["notInstalled", "connected", "remote", "occupied", "waiting", "available", "needsPython"];

    /// <summary>The state as the code <c>claude.state</c> carries in <c>status --json</c>. <c>needsPython</c> is tray-only: the automatic connection found no Python.</summary>
    public static string State(bool installed, bool recentSessions, ClaudeSlot slot, bool hasReading)
    {
        if (!installed) return "notInstalled";
        if (hasReading) return "connected";
        // "Not used here" beats "occupied" and "connect it": neither can work on a computer that does not run Claude Code.
        if (!recentSessions) return "remote";
        if (slot == ClaudeSlot.Occupied) return "occupied";
        if (slot == ClaudeSlot.Bridge) return "waiting";
        return "available";
    }

    /// <summary>Why automatic connection leaves an agent alone, as a fixed code for the log; null when it will connect it.</summary>
    public static string? SkipReason(bool installed, ClaudeSlot slot) =>
        !installed ? "notInstalled" : slot == ClaudeSlot.Bridge ? "alreadyConnected" : slot == ClaudeSlot.Occupied ? "statusLineOccupied" : null;

    /// <summary>The slot from the settings file's text (null = no file). Only the <c>statusLine</c> field is looked at.</summary>
    public static ClaudeSlot SlotOf(string? settingsJson, string provider = "claude")
    {
        if (settingsJson is null) return ClaudeSlot.Free;
        try
        {
            using var doc = JsonDocument.Parse(settingsJson);
            if (doc.RootElement.ValueKind != JsonValueKind.Object || !doc.RootElement.TryGetProperty("statusLine", out var s)) return ClaudeSlot.Free;
            if (s.ValueKind != JsonValueKind.Object) return ClaudeSlot.Occupied;
            if (s.TryGetProperty("command", out var c) && c.ValueKind == JsonValueKind.String && IsBridge(c.GetString() ?? "", provider)) return ClaudeSlot.Bridge;
            if (s.TryGetProperty("type", out var t) && t.ValueKind == JsonValueKind.String && t.GetString() != "command") return ClaudeSlot.Occupied;
            return s.EnumerateObject().Any() ? ClaudeSlot.Command : ClaudeSlot.Free;
        }
        catch (JsonException) { return ClaudeSlot.Free; }
    }

    /// <summary>A command that runs <c>…/bridges/&lt;provider&gt;-statusline.py</c> from QuotaPilot's state folder (either slash).</summary>
    public static bool IsBridge(string command, string provider) =>
        command.Replace('\\', '/').Contains("/bridges/" + provider + "-statusline.py", StringComparison.OrdinalIgnoreCase);

    /// <summary>Whether any session file below <paramref name="root"/> (Claude Code's <c>projects</c> folder) changed in the last <see cref="RecentDays"/> days.
    /// Looks at file times only, never at contents, and stops after <paramref name="fileLimit"/> files.</summary>
    public static bool HasRecentSessions(string root, double now, int fileLimit = DefaultFileLimit)
    {
        var since = DateTimeOffset.FromUnixTimeSeconds((long)now).UtcDateTime - TimeSpan.FromDays(RecentDays);
        var seen = 0;
        bool Walk(string dir, int depth)
        {
            try
            {
                foreach (var file in System.IO.Directory.EnumerateFiles(dir, "*.jsonl"))
                {
                    if (++seen > fileLimit) return false;
                    if (File.GetLastWriteTimeUtc(file) >= since) return true;
                }
                if (depth == 0) return false;
                foreach (var sub in System.IO.Directory.EnumerateDirectories(dir))
                    if (Walk(sub, depth - 1)) return true;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            return false;
        }
        return System.IO.Directory.Exists(root) && Walk(root, 3);
    }

    static readonly object Gate = new();
    static (double At, string Root, bool Recent)? cache;

    /// <summary>The session check, kept for five minutes (the tray polls often).</summary>
    static bool RecentCached(string root, double now)
    {
        lock (Gate)
        {
            if (cache is { } c && c.Root == root && now - c.At is >= 0 and <= 300) return c.Recent;
        }
        var recent = HasRecentSessions(root, now);
        lock (Gate) cache = (now, root, recent);
        return recent;
    }

    /// <summary>The state on this computer for the home folder given (default: the person's) and the Claude folder the person chose (null: <c>~\.claude</c>).</summary>
    public static string Current(bool hasReading, double now, string? home = null, string? lastAutoConnect = null, string? claudeFolder = null)
    {
        var installed = BridgeState.Installed("claude", home, claudeFolder);
        var recent = installed && !hasReading && RecentCached(Path.Combine(BridgeState.Folder("claude", home, claudeFolder), "projects"), now);
        var state = State(installed, recent, installed ? BridgeState.SlotOf("claude", home, claudeFolder) : ClaudeSlot.Free, hasReading);
        return state == "available" && lastAutoConnect == "NoPython" ? "needsPython" : state;
    }

    /// <summary>The snapshot with <c>Claude.State</c>. The CLI's own answer (<c>claude.state</c>, decided with the Claude folder it uses) is kept; only the tray-only
    /// <c>needsPython</c> (the automatic connection found no Python) replaces "available". An older CLI that sends no state gets the tray's own decision from this
    /// computer's files, in the chosen Claude folder.</summary>
    public static StatusSnapshot Apply(StatusSnapshot s, double now, string? home = null, string? lastAutoConnect = null, string? claudeFolder = null)
    {
        string state;
        if (s.Claude?.State is { Length: > 0 } cli && Array.IndexOf(Codes, cli) >= 0)
            state = cli == "available" && lastAutoConnect == "NoPython" ? "needsPython" : cli;
        else
            state = Current(s.Claude?.UpdatedAt is not null, now, home, lastAutoConnect, claudeFolder);
        if (s.Claude is null && state is "notInstalled" or "connected") return s;
        return s with { Claude = (s.Claude ?? new ClaudeSource(null, false, null)) with { State = state } };
    }
}
