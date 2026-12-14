namespace QuotaPilotTray.Core;

/// <summary>
/// Notices that a quota window reset, from readings the tray already takes of the user's own account. Nothing is requested: it only compares
/// the previous reading of a window with the current one. The same rule, constants and cases exist in the macOS app
/// (<c>Sources/UsageCore/QuotaReset.swift</c>, <c>QuotaResetTests.swift</c>); keep them identical.
///
/// A reset is reported when the window's reset time moved on (or vanished) AND either the used percentage fell sharply (at least 20 points and
/// to at most half of before), or the previous reset time had arrived and the used percentage fell by at least 5 points from 10% or more.
/// A drop with an unchanged or earlier reset time is another account or a stale cache, not a reset. A first reading never reports, unusable and
/// stale readings are skipped without touching the state, and one window reports at most once per reset.
/// </summary>
public sealed class QuotaResetTracker
{
    /// <summary>A passive reading older than this is not current (the same five minutes as the alerts and the router).</summary>
    public const double MaxObservationAge = 300;
    /// <summary>Two reset times closer than this are the same reset.</summary>
    public const double ResetTolerance = 60;
    public const double SharpDropPoints = 20, SharpDropRatio = 0.5, RolledMinPrevious = 10, RolledMinDrop = 5;
    /// <summary>A window never reports twice within this time, however its readings flap between two sources.</summary>
    public const double MinGap = 1800;

    readonly Dictionary<string, (double Used, double? ResetsAt)> last = new();
    readonly Dictionary<string, (double At, double? ResetsAt)> sent = new();
    readonly Dictionary<string, string> accountOf = new();

    /// <summary>The key a window is tracked under: the account is part of it, so a different account's numbers are never compared with the previous one's.</summary>
    public static string TrackingId(string windowId, string? account) => string.IsNullOrEmpty(account) ? windowId : windowId + "|" + account;

    /// <summary>Like <see cref="DidReset(string,double?,double?,double?,double)"/> for a window whose account is known: when the account changed since the last reading
    /// the window starts over (the switch itself is never reported as a reset).</summary>
    public bool DidReset(string windowId, string? account, double? used, double? resetsAt, double? observedAt, double now)
    {
        if (!string.IsNullOrEmpty(account))
        {
            if (accountOf.TryGetValue(windowId, out var before) && before != account) Forget(TrackingId(windowId, before));
            accountOf[windowId] = account;
        }
        return DidReset(TrackingId(windowId, account), used, resetsAt, observedAt, now);
    }

    void Forget(string key) { last.Remove(key); sent.Remove(key); }

    /// <summary>The rule alone: did a window with the previous reading turn into the current one by a reset?</summary>
    public static bool IsReset(double previousUsed, double? previousResetsAt, double used, double? resetsAt, double now)
    {
        var moved = (previousResetsAt, resetsAt) switch
        {
            ({ } p, { } c) => c > p + ResetTolerance,
            ({ }, null) => true,
            (null, { }) => true,
            _ => false,
        };
        if (!moved) return false;
        var sharp = previousUsed - used >= SharpDropPoints && used <= previousUsed * SharpDropRatio;
        var rolled = previousUsed >= RolledMinPrevious && previousUsed - used >= RolledMinDrop
                     && previousResetsAt is { } at && at <= now + ResetTolerance;
        return sharp || rolled;
    }

    /// <summary>Feed one reading of a window; true exactly when this reading shows a reset that has not been reported yet.</summary>
    public bool DidReset(string windowId, double? used, double? resetsAt, double? observedAt, double now)
    {
        if (used is not { } u || !double.IsFinite(u) || u < 0 || u > 100 || !double.IsFinite(now)) return false;
        if (resetsAt is { } r && (!double.IsFinite(r) || r <= now)) return false;   // a reset time already past: the backend has not caught up
        if (observedAt is { } o && (now - o > MaxObservationAge || o > now + 5)) return false;
        var had = last.TryGetValue(windowId, out var previous);
        last[windowId] = (u, resetsAt);
        if (!had || !IsReset(previous.Used, previous.ResetsAt, u, resetsAt, now)) return false;
        if (sent.TryGetValue(windowId, out var earlier))
        {
            if (now - earlier.At < MinGap) return false;
            if (earlier.ResetsAt is { } was && resetsAt is { } next && next <= was + ResetTolerance) return false;
        }
        sent[windowId] = (now, resetsAt);
        return true;
    }

    /// <summary>The notification could not be shown: forget that it was reported so a later reading can try again.</summary>
    public void Unmark(string windowId) => sent.Remove(windowId);
}

/// <summary>How a window is named in the notification: "weekly", "N-hour" or just the agent.</summary>
public readonly record struct QuotaResetWindowKind(string Kind, int Hours = 0)
{
    public static QuotaResetWindowKind From(int? durationMins)
    {
        if (durationMins is not { } m || m <= 0) return new("generic");
        if (m >= 6 * 1440 && m <= 8 * 1440) return new("weekly");
        if (m >= 60 && m <= 48 * 60 && m % 60 == 0) return new("hours", m / 60);
        return new("generic");
    }
}

/// <summary>Turns a status snapshot into reset notifications ("Your weekly Codex quota just reset.").</summary>
public sealed class QuotaResetService
{
    readonly QuotaResetTracker tracker = new();
    public sealed record Notice(string WindowId, string Title, string Body, string? Account = null);

    /// <summary>Windows with a reading to compare. Grok numbers are display-only session usage; an old or stale reading is skipped.</summary>
    public IReadOnlyList<Notice> Evaluate(StatusSnapshot snapshot, double now, Loc loc)
    {
        var notices = new List<Notice>();
        foreach (var w in snapshot.Windows)
        {
            if (w.Id.StartsWith("grok", StringComparison.OrdinalIgnoreCase)) continue;
            if (w.Stale || QuotaAlertService.IsOld(w, now)) continue;
            // Codex is the one agent with an account key; its windows are tracked per account.
            var account = w.Id.StartsWith("codex", StringComparison.OrdinalIgnoreCase) ? snapshot.CodexAccount : null;
            if (!tracker.DidReset(w.Id, account, w.UsedPercent, w.ResetsAt, w.ObservedAt, now)) continue;
            var parts = new List<string> { w.Name };
            if (!string.IsNullOrEmpty(w.PlanName)) parts.Add(w.PlanName!);
            if (Format.DurationLabel(w.WindowDurationMins, loc) is { } d) parts.Add(d);
            notices.Add(new Notice(w.Id, string.Join(" · ", parts), Body(w.Name, w.WindowDurationMins, loc), account));
        }
        return notices;
    }

    /// <summary>The account of the fresh Codex readings of a snapshot, or null when there is none (every Codex window stale or old, or the account unknown): what Pilot's reset log
    /// is reconciled against after every refresh.</summary>
    public static string? FreshCodexAccount(StatusSnapshot snapshot, double now) =>
        snapshot.Windows.Any(w => w.Id.StartsWith("codex", StringComparison.OrdinalIgnoreCase) && !w.Stale && !QuotaAlertService.IsOld(w, now)) && !string.IsNullOrWhiteSpace(snapshot.CodexAccount)
            ? snapshot.CodexAccount : null;

    public void Unmark(Notice notice) => tracker.Unmark(QuotaResetTracker.TrackingId(notice.WindowId, notice.Account));

    public static string Body(string agent, int? durationMins, Loc loc)
    {
        var kind = QuotaResetWindowKind.From(durationMins);
        return kind.Kind switch
        {
            "weekly" => loc.Format("reset.weekly", agent),
            "hours" => loc.Format("reset.hours", agent, kind.Hours),
            _ => loc.Format("reset.generic", agent),
        };
    }
}
