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

    /// <summary>How used a window is for ranking: 100 when the backend says its limit is reached, else the valid used percent; null when unknown.</summary>
    static double? Effective(WindowRow r) => r.LimitReached ? 100 : r.Used is { } u && double.IsFinite(u) && u is >= 0 and <= 100 ? u : null;

    /// <summary>The window closest to running out: highest used share (a reached limit counts as 100), preferring exact readings that are not stale; a stale exact
    /// reading beats an estimate, and an estimate only wins when nothing exact exists. The shorter window wins a tie (unknown length counts as the longest).
    /// A window without a usable percentage is chosen only when none has one.</summary>
    public static WindowRow? TightestOf(IReadOnlyList<WindowRow> rows)
    {
        if (rows.Count == 0) return null;
        var exact = rows.Where(r => !r.Estimate).ToList();
        var basis = exact.Count > 0 ? exact : rows.ToList();
        var fresh = basis.Where(r => !r.Stale).ToList();
        var pool = fresh.Count > 0 ? fresh : basis;
        var measured = pool.Where(r => Effective(r) is not null).ToList();
        var candidates = measured.Count > 0 ? measured : pool;
        return candidates.OrderByDescending(r => Effective(r) ?? -1).ThenBy(r => r.DurationMins ?? int.MaxValue).First();
    }
}
