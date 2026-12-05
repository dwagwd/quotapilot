using System.Text.Json;

namespace QuotaPilotTray.Core;

public enum AlertKind { HighUsage, ProjectedExhaustion }

/// <summary>Linear projection of the observed pace until the reset (the macOS forecastQuota).</summary>
public sealed record QuotaForecast(double ProjectedUsedAtReset, double? ExhaustsAt)
{
    public bool Exhausts => ExhaustsAt is not null;

    public static QuotaForecast? Compute(double? used, double? perHour, double? resetsAt, double now)
    {
        if (used is not { } u || !double.IsFinite(u) || u < 0 || u > 100) return null;
        if (perHour is not { } r || !double.IsFinite(r) || r < 0) return null;
        if (resetsAt is not { } at || !double.IsFinite(at) || at <= now) return null;
        if (u >= 100) return new QuotaForecast(100, now);
        var projected = u + r * (at - now) / 3600;
        if (projected < 100 || r <= 0) return new QuotaForecast(projected, null);
        return new QuotaForecast(100, now + (100 - u) / r * 3600);
    }
}

/// <summary>
/// Pace per window from the readings the tray itself polls (status --json has no rate): the used percentage over the last hour of
/// the current reset cycle, as the macOS observedRate does. Held in memory only; a restart starts observing again.
/// </summary>
public sealed class PaceTracker
{
    /// <summary>A one-point tick over five minutes would project to a false "runs out"; the pace needs a quarter of an hour and at least two points of movement.</summary>
    public const double Lookback = 3600, MinSpan = 900, MinMovement = 2;
    /// <summary>Readings further apart than this start a new series; follows the refresh interval so a long interval still works.</summary>
    public double MaxGap { get; set; } = 900;
    readonly Dictionary<string, List<(double T, double Used, double? Reset)>> series = new();

    public void Record(string id, double? used, double? reset, double now)
    {
        if (used is not { } u || !double.IsFinite(u)) { series.Remove(id); return; }
        if (!series.TryGetValue(id, out var list)) series[id] = list = [];
        if (list.Count > 0)
        {
            var last = list[^1];
            if (now - last.T > MaxGap || u < last.Used || !QuotaAlertTracker.SameReset(last.Reset, reset)) list.Clear();
            else if (now == last.T) list.RemoveAt(list.Count - 1);
        }
        list.Add((now, u, reset));
        list.RemoveAll(s => s.T < now - 86400);
    }

    /// <summary>Percentage points per hour, or null until 15 minutes with at least two points of movement were observed.</summary>
    public double? PerHour(string id, double now)
    {
        if (!series.TryGetValue(id, out var s) || s.Count < 2 || now < s[^1].T) return null;
        var first = s[0]; var last = s[^1];
        var start = Math.Max(first.T, last.T - Lookback);
        var span = last.T - start;
        if (span < MinSpan) return null;
        var baseline = first.Used;
        for (var i = 1; i < s.Count; i++)
        {
            var a = s[i - 1]; var b = s[i];
            if (a.T <= start && b.T >= start && b.T > a.T) { baseline = a.Used + (b.Used - a.Used) * (start - a.T) / (b.T - a.T); break; }
        }
        if (last.Used - baseline < MinMovement) return null;
        return Math.Max(0, (last.Used - baseline) * 3600 / span);
    }
}

public sealed record QuotaAlert(string WindowId, string Title, AlertKind Kind, double Used, double? ResetsAt, QuotaForecast? Forecast);

/// <summary>
/// Which alerts to send, at most once per kind for each reset cycle of a window: 90% used, or (at the observed pace) the quota would run out
/// before it resets. A changed reset time (60 s tolerance) or a drop in usage starts a new cycle. The state is kept in <see cref="AlertState"/>
/// so a restart does not repeat an alert.
/// </summary>
public sealed class QuotaAlertTracker(AlertState state)
{
    public const double HighUsageAt = 90, ResetTolerance = 60, DropStartsCycle = 5;

    public static bool SameReset(double? a, double? b) =>
        a is null && b is null || a is { } x && b is { } y && Math.Abs(x - y) <= ResetTolerance;

    public IReadOnlyList<AlertKind> Evaluate(string windowId, double? used, double? resetsAt, QuotaForecast? forecast)
    {
        if (used is not { } u || !double.IsFinite(u) || u < 0 || u > 100) return [];
        if (!state.Cycles.TryGetValue(windowId, out var cycle)) cycle = new AlertCycle { Reset = resetsAt, LastUsed = u };
        // A small dip (a rounded or stale reading) is not a new cycle; a real drop or a new reset time is.
        if (!SameReset(cycle.Reset, resetsAt) || u < cycle.LastUsed - DropStartsCycle) cycle = new AlertCycle { Reset = resetsAt, LastUsed = u };
        cycle.LastUsed = Math.Max(cycle.LastUsed, u);
        AlertKind? due = u >= HighUsageAt ? AlertKind.HighUsage : forecast?.Exhausts == true ? AlertKind.ProjectedExhaustion : null;
        var result = new List<AlertKind>();
        if (due is { } k && !cycle.Sent.Contains(k.ToString())) { cycle.Sent = [.. cycle.Sent, k.ToString()]; result.Add(k); }
        state.Cycles[windowId] = cycle;
        return result;
    }

    /// <summary>The notification could not be shown: forget that it was sent so a later reading tries again.</summary>
    public void Unmark(string windowId, AlertKind kind)
    {
        if (state.Cycles.TryGetValue(windowId, out var c)) c.Sent = c.Sent.Where(x => x != kind.ToString()).ToArray();
    }
}

public sealed class AlertCycle
{
    public double? Reset { get; set; }
    public double LastUsed { get; set; }
    public string[] Sent { get; set; } = [];
}

/// <summary>Small JSON file next to the tray settings with what must survive a restart: alerts already sent and update-check progress.</summary>
public sealed class AlertState
{
    public Dictionary<string, AlertCycle> Cycles { get; set; } = new();
    public double LastUpdateCheck { get; set; }
    public string? UpdateNotified { get; set; }
    /// <summary>The version this tray ran as last time; a newer one now means "Updated to X".</summary>
    public string? LastRunVersion { get; set; }
    /// <summary>The release whose automatic install failed or was interrupted ("*" = unknown): never installed again unasked.</summary>
    public string? AutoUpdateFailed { get; set; }
    /// <summary>The <see cref="LastUpdateCheck"/> stamp an automatic install was started for: at most one try per daily check.</summary>
    public double AutoAttemptStamp { get; set; }
    /// <summary>The newest release found by the last completed check and the channel it was found on (shown in Settings without a new request).</summary>
    public ReleaseInfo? LatestRelease { get; set; }
    public string? LatestChannel { get; set; }

    public static string PathNextTo(string? settingsPath) =>
        System.IO.Path.Combine(System.IO.Path.GetDirectoryName(settingsPath ?? TraySettings.DefaultPath)!, "tray-state.json");

    public static AlertState Load(string path)
    {
        try { return (JsonSerializer.Deserialize<AlertState>(File.ReadAllText(path)) ?? new AlertState()).Normalized(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or NotSupportedException) { return new AlertState(); }
    }

    /// <summary>A hand-edited or damaged file must not leave nulls behind.</summary>
    AlertState Normalized()
    {
        Cycles = (Cycles ?? new()).Where(kv => kv.Value is not null).ToDictionary(kv => kv.Key, kv => { kv.Value.Sent ??= []; return kv.Value; });
        if (LastUpdateCheck < 0 || !double.IsFinite(LastUpdateCheck)) LastUpdateCheck = 0;
        if (LatestRelease is null || LatestRelease.Assets is null || !UpdateChannels.IsValid(LatestChannel)) { LatestRelease = null; LatestChannel = null; }
        return this;
    }

    public void Save(string path)
    {
        try
        {
            Directory.CreateDirectory(System.IO.Path.GetDirectoryName(path)!);
            var temp = path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(this));
            File.Move(temp, path, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}

/// <summary>Turns a status reading into notifications (title and body in the macOS wording).</summary>
public sealed class QuotaAlertService(AlertState state, PaceTracker pace)
{
    readonly QuotaAlertTracker tracker = new(state);
    public void Unmark(QuotaAlert a) => tracker.Unmark(a.WindowId, a.Kind);

    /// <summary>The age after which a passive bridge reading no longer counts (the CLI uses the same five minutes).</summary>
    public const double MaxObservationAge = 300;
    internal static bool IsOld(QuotaWindow w, double now) => w.ObservedAt is { } observed && (now - observed > MaxObservationAge || observed > now + 5);

    public IReadOnlyList<QuotaAlert> Evaluate(StatusSnapshot snapshot, double now, Loc loc)
    {
        var alerts = new List<QuotaAlert>();
        foreach (var w in snapshot.Windows)
        {
            // Passive bridge readings arrive on the provider's clock. Polling the CLI does not make them new.
            // The CLI's `stale` flag was true or false when it answered; a reading can age out while the status request was still running
            // (for example waiting for DeepSeek), so the age is checked again here, at alert time.
            if (w.Stale || IsOld(w, now) || (w.ResetsAt is { } at && at <= now)) continue;
            pace.Record(w.Id, w.UsedPercent, w.ResetsAt, w.ObservedAt ?? now);
            var forecast = QuotaForecast.Compute(w.UsedPercent, pace.PerHour(w.Id, now), w.ResetsAt, now);
            foreach (var kind in tracker.Evaluate(w.Id, w.UsedPercent, w.ResetsAt, forecast))
            {
                var parts = new List<string> { w.Name };
                if (!string.IsNullOrEmpty(w.PlanName)) parts.Add(w.PlanName!);
                if (Format.DurationLabel(w.WindowDurationMins, loc) is { } d) parts.Add(d);
                alerts.Add(new QuotaAlert(w.Id, string.Join(" · ", parts), kind, w.UsedPercent!.Value, w.ResetsAt, forecast));
            }
        }
        return alerts;
    }

    public static string Body(QuotaAlert a, double now, Loc loc)
    {
        var countdown = Format.Countdown(a.ResetsAt, now, loc) ?? loc["card.resetUnknown"];
        if (a.Kind == AlertKind.HighUsage)
            return Format.Percent(a.Used) + " " + loc["alert.used"] + " · " + loc["alert.reset"] + " " + countdown;
        var eta = a.Forecast?.ExhaustsAt is { } t ? Format.Countdown(Math.Max(t, now + 60), now, loc) ?? "—" : "—";
        return loc["alert.fullIn"] + " " + eta + " · " + loc["alert.beforeReset"];
    }
}
