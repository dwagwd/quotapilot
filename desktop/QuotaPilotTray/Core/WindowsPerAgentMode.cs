namespace QuotaPilotTray.Core;

/// <summary>"Windows per agent": <c>all</c> shows every quota window an agent reports (a 5-hour and a weekly limit side by side), <c>tightest</c> only the one
/// closest to running out. Windows are never added together: they are different limits, and the one that runs out first is what stops you.
/// The same rules and test cases as the macOS app (<c>QuotaWindowSelection</c> in <c>Sources/UsageCore/WindowsPerAgent.swift</c>).</summary>
public static class WindowsPerAgentMode
{
    public const string All = "all", Tightest = "tightest";
    public static readonly string[] Modes = [All, Tightest];

    /// <summary>"all" or "tightest" (any case); anything else reads as <c>all</c>, what every version before this setting showed.</summary>
    public static string Normalize(string? value)
    {
        var v = value?.Trim().ToLowerInvariant();
        return v is not null && Modes.Contains(v) ? v : All;
    }

    static bool Valid(WindowRow r) => r.Used is { } u && double.IsFinite(u) && u is >= 0 and <= 100;

    /// <summary>The window closest to running out: highest valid used percent, preferring windows that are not stale (a stale reading only wins when every
    /// window is stale), the shorter window on a tie (unknown length counts as the longest). A window without a valid percentage is chosen only when none has one.</summary>
    public static WindowRow? TightestOf(IReadOnlyList<WindowRow> rows)
    {
        if (rows.Count == 0) return null;
        var fresh = rows.Where(r => !r.Stale).ToList();
        var pool = fresh.Count > 0 ? fresh : rows.ToList();
        var measured = pool.Where(Valid).ToList();
        var candidates = measured.Count > 0 ? measured : pool;
        return candidates.OrderByDescending(r => Valid(r) ? r.Used!.Value : -1).ThenBy(r => r.DurationMins ?? int.MaxValue).First();
    }
}
