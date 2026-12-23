namespace QuotaPilotTray.Core;

/// <summary>The mood of the quota companion ("Pilot", 0.10.0): one word for how much quota is left. The same rule, thresholds and test cases as the macOS app
/// (<c>Sources/UsageCore/CompanionMood.swift</c>, <c>CompanionMoodTests.swift</c>); keep them identical.</summary>
public enum CompanionMood { Cruising, Alert, Worried, Grounded, Celebrating, Unknown }

public static class CompanionMoods
{
    /// <summary>How long after a seen reset the companion celebrates (five minutes, inclusive).</summary>
    public const double CelebrationWindow = 300;
    /// <summary>More than this share left is cruising; this share and below is alert.</summary>
    public const double CruisingAboveLeft = 50;
    /// <summary>Less than this share left is worried; this share and above is alert.</summary>
    public const double WorriedBelowLeft = 20;
    /// <summary>A passive reading older than this is no longer fresh (<c>BridgeSnapshots.freshFor</c>).</summary>
    public const double FreshFor = 300;

    /// <summary>Every mood in the order of the Swift <c>CompanionMood.allCases</c>.</summary>
    public static readonly CompanionMood[] All =
        [CompanionMood.Cruising, CompanionMood.Alert, CompanionMood.Worried, CompanionMood.Grounded, CompanionMood.Celebrating, CompanionMood.Unknown];

    /// <summary>The lower-case name the Swift raw value and the golden fixture use.</summary>
    public static string Name(CompanionMood mood) => mood switch
    {
        CompanionMood.Cruising => "cruising",
        CompanionMood.Alert => "alert",
        CompanionMood.Worried => "worried",
        CompanionMood.Grounded => "grounded",
        CompanionMood.Celebrating => "celebrating",
        _ => "unknown",
    };
}

/// <summary>One quota window as the companion rule reads it (the Swift <c>WindowItem</c>): the tray fills it from the status snapshot with <see cref="CompanionWindows.From"/>.</summary>
public sealed record CompanionWindow(string Id, string Name, double? Used, bool LimitReached, bool Estimate, bool Stale, double? ResetsAt, int? DurationMins, double? ObservedAt = null)
{
    /// <summary>The used share when it is a finite number from 0 to 100 (<c>validUsedPercent</c>).</summary>
    public double? ValidUsed => Used is { } u && double.IsFinite(u) && u >= 0 && u <= 100 ? u : null;

    /// <summary>How used a window is for ranking: 100 when the limit is reached, else the valid used share; null when unknown.</summary>
    public double? EffectiveUsed => LimitReached ? 100 : ValidUsed;

    /// <summary>A passive reading that is no longer fresh, or whose reset time has passed (<c>isBridgeStale</c>).</summary>
    public bool IsBridgeStale(double now) =>
        ObservedAt is { } observed && (!(observed <= now && now - observed <= CompanionMoods.FreshFor) || (ResetsAt is { } at && at <= now));
}

/// <summary>A reset the tray has seen (<see cref="QuotaResetService"/> finds them), kept for the celebration window.</summary>
public sealed record CompanionReset(string WindowId, double At, string? Account = null);

public sealed record CompanionState(CompanionMood Mood, string? WindowId = null, double? ResetsAt = null, string? AgentName = null,
                                    int? WindowDurationMins = null, double? LeftPercent = null);

public static class CompanionWindows
{
    /// <summary>The windows of a status snapshot, exact readings first and then the approximate Claude desktop ones (which never decide a mood).</summary>
    public static IReadOnlyList<CompanionWindow> From(StatusSnapshot snapshot)
    {
        static string Provider(string id) { var i = id.IndexOf(':'); return (i > 0 ? id[..i] : id).ToLowerInvariant(); }
        var list = new List<CompanionWindow>();
        foreach (var w in snapshot.Windows)
        {
            var stale = w.Stale || (snapshot.Claude is { Stale: true } && Provider(w.Id) == "claude");
            list.Add(new CompanionWindow(w.Id, w.Name, w.UsedPercent, w.LimitReached, false, stale, w.ResetsAt, w.WindowDurationMins, w.ObservedAt));
        }
        if (snapshot.Claude?.Estimate is { } estimate)
            foreach (var w in estimate.Windows)
                list.Add(new CompanionWindow(w.Id, w.Name, w.UsedPercent, false, true, true, null, w.WindowDurationMins));
        return list;
    }
}

public static class Companion
{
    /// <summary>The first part of a window id (<c>codex</c> of <c>codex:primary</c>), as the Swift <c>QuotaWindowSelection.provider</c>.</summary>
    public static string Provider(string id) => id.Split(':', StringSplitOptions.RemoveEmptyEntries).FirstOrDefault() ?? "";

    /// <summary>The share left as the line prints it: whole percent, half away from zero; 0 only at exactly 100% used, never below 1 otherwise.</summary>
    public static double LeftRounded(double used) => used >= 100 ? 0 : Math.Max(1, Math.Round(100 - used, MidpointRounding.AwayFromZero));

    /// <summary>Fixed display names of the agents (never a window's own, provider-supplied name; the Swift <c>Companion.agentName</c>).</summary>
    public static string AgentName(string windowId) => CompanionAgents.AgentId(windowId) switch
    {
        "codex" => "Codex", "claude" => "Claude", "antigravity" => "Antigravity", "cursor" => "Grok Build", "grok" => "Grok Build TUI", _ => "",
    };

    /// <summary>The tracker keys a window as <c>id|account</c>; resets are matched on the plain window id.</summary>
    public static string PlainId(string id)
    {
        var i = id.IndexOf('|');
        return i < 0 ? id : id[..i];
    }

    /// <summary>The window of a group that is closest to running out (the Swift <c>QuotaWindowSelection.tightest</c>): highest used share (a reached limit counts as 100),
    /// exact readings before estimates, fresh before stale, the shorter window on a tie.</summary>
    public static CompanionWindow? Tightest(IReadOnlyList<CompanionWindow> group, Func<CompanionWindow, bool> isStale)
    {
        if (group.Count == 0) return null;
        var exact = group.Where(w => !w.Estimate).ToList();
        var basis = exact.Count == 0 ? group.ToList() : exact;
        var fresh = basis.Where(w => !isStale(w)).ToList();
        var pool = fresh.Count == 0 ? basis : fresh;
        var measured = pool.Where(w => w.EffectiveUsed is not null).ToList();
        var candidates = measured.Count == 0 ? pool : measured;
        return candidates.OrderByDescending(w => w.EffectiveUsed ?? -1).ThenBy(w => w.DurationMins ?? int.MaxValue).First();
    }

    /// <summary>The ticked ids the tray card really uses: when none of the ticked ids belongs to an agent in this reading, the card falls back to every window (see CardModel), so Pilot does too.
    /// <see cref="Groups"/> itself stays identical to the Swift rule.</summary>
    public static IReadOnlyList<string> EffectiveTicked(IReadOnlyList<CompanionWindow> items, IReadOnlyList<string> ticked)
    {
        if (ticked.Count == 0) return ticked;
        var present = items.Select(i => Provider(i.Id)).ToHashSet();
        return ticked.Any(id => present.Contains(Provider(id))) ? ticked : [];
    }

    /// <summary>The agents the card shows, each with the windows it shows (the Swift <c>QuotaWindowSelection.groups</c>): ticking a window chooses its agent, nothing ticked shows every agent,
    /// <c>all</c> keeps every window of an agent and <c>tightest</c> one per agent.</summary>
    public static IReadOnlyList<IReadOnlyList<CompanionWindow>> Groups(IReadOnlyList<CompanionWindow> items, IReadOnlyList<string> ticked, string? current, string mode,
                                                                        Func<CompanionWindow, bool> isStale)
    {
        var chosen = ticked.Select(Provider).ToHashSet();
        if (current is not null) chosen.Add(Provider(current));
        var visible = ticked.Count == 0 ? items.ToList() : items.Where(i => chosen.Contains(Provider(i.Id))).ToList();
        var order = new List<string>();
        var map = new Dictionary<string, List<CompanionWindow>>();
        foreach (var item in visible)
        {
            var key = Provider(item.Id);
            if (!map.TryGetValue(key, out var list)) { map[key] = list = []; order.Add(key); }
            list.Add(item);
        }
        var result = new List<IReadOnlyList<CompanionWindow>>();
        var all = WindowsPerAgentMode.Normalize(mode) == WindowsPerAgentMode.All;
        foreach (var key in order)
        {
            var sorted = map[key].OrderBy(i => i.DurationMins ?? int.MaxValue).ToList();
            if (all) { result.Add(sorted); continue; }
            if (Tightest(sorted, isStale) is { } one) result.Add(new[] { one });
        }
        return result;
    }

    /// <summary>The companion's mood (the Swift <c>Companion.state</c>). Windows are never added together; an exact, fresh reading decides, an estimate never does; a reached limit
    /// (or exactly 100% used) grounds Pilot; a reset of a window of a shown agent seen in the last five minutes celebrates (grounded beats it); no fresh exact reading is unknown.</summary>
    /// <param name="ticked">The windows ticked in Settings; <paramref name="current"/> is the card's selected window (the tray has none).</param>
    /// <param name="isStale">The caller's staleness rule; the default is a stale flag or a bridge reading that is no longer fresh.</param>
    public static CompanionState State(IReadOnlyList<CompanionWindow> items, double now, IReadOnlyList<string>? ticked = null, string? current = null,
                                       string mode = WindowsPerAgentMode.All, IReadOnlyList<CompanionReset>? resets = null, Func<CompanionWindow, bool>? isStale = null)
    {
        ticked ??= Array.Empty<string>();
        resets ??= Array.Empty<CompanionReset>();
        var stale = isStale ?? (w => w.Stale || w.IsBridgeStale(now));
        var shown = Groups(items, ticked, current, mode, stale).SelectMany(g => g).ToList();
        // A reset window is usually the one "Tightest only" hides (it has the lowest used share), so resets are matched against every window of the agents the card shows.
        var ofShownAgents = Groups(items, ticked, current, WindowsPerAgentMode.All, stale).SelectMany(g => g).ToList();
        var usable = shown.Where(w => !w.Estimate && !stale(w) && w.EffectiveUsed is not null).ToList();
        var decider = Tightest(usable, stale);

        CompanionState Make(CompanionMood mood, CompanionWindow? item)
        {
            if (item is null) return new CompanionState(mood);
            var used = item.EffectiveUsed;
            return new CompanionState(mood, item.Id, item.ResetsAt, AgentName(item.Id), item.DurationMins, used is { } u ? LeftRounded(u) : null);
        }

        var grounded = decider is not null && (decider.LimitReached || (decider.EffectiveUsed is { } d && LeftRounded(d) <= 0));
        if (grounded) return Make(CompanionMood.Grounded, decider);

        // A reset seen within the window, on a window the card shows; the newest wins.
        if (double.IsFinite(now))
        {
            var recent = resets.Where(r => double.IsFinite(r.At) && r.At <= now + 5 && now - r.At <= CompanionMoods.CelebrationWindow).OrderByDescending(r => r.At);
            foreach (var reset in recent)
            {
                var plain = PlainId(reset.WindowId);
                var hit = ofShownAgents.FirstOrDefault(w => w.Id == plain && !w.Estimate && !stale(w) && w.EffectiveUsed is not null);   // a fresh, exact reading of that very window
                if (hit is not null) return Make(CompanionMood.Celebrating, hit);
            }
        }

        if (decider is null || decider.EffectiveUsed is not { } usedShare) return new CompanionState(CompanionMood.Unknown);
        var left = LeftRounded(usedShare);
        var result = left > CompanionMoods.CruisingAboveLeft ? CompanionMood.Cruising : left >= CompanionMoods.WorriedBelowLeft ? CompanionMood.Alert : CompanionMood.Worried;
        return Make(result, decider);
    }

    /// <summary>The next moment the mood can change with no new reading: a reading turns stale, a window's reset time passes, a celebration ends, or a deadline the caller adds.
    /// Null when nothing is due (the Swift <c>Companion.nextChange</c>).</summary>
    public static double? NextChange(IReadOnlyList<CompanionWindow> items, IReadOnlyList<CompanionReset> resets, double now, IReadOnlyList<double>? deadlines = null)
    {
        var candidates = new List<double>(deadlines ?? Array.Empty<double>());
        foreach (var item in items)
        {
            if (item.ObservedAt is { } observed) candidates.Add(observed + CompanionMoods.FreshFor);
            if (item.ResetsAt is { } reset) candidates.Add(reset);
        }
        candidates.AddRange(resets.Select(r => r.At + CompanionMoods.CelebrationWindow));
        // A boundary equal to now counts: at that instant a celebration (fifth minute) or a fresh reading (last second) has not ended yet, and the caller must wake just after it.
        var due = candidates.Where(c => double.IsFinite(c) && c >= now).ToList();
        return due.Count == 0 ? null : due.Min();
    }

    /// <summary>The state the share image is made from (the Swift <c>Companion.shareState</c>): the companion's own state, but when the deciding window is a model-only bucket
    /// (Spark and the like) or Grok's session usage, the main windows of the agents decide instead. Null when nothing shareable remains.</summary>
    public static CompanionState? ShareState(IReadOnlyList<CompanionWindow> items, double now, IReadOnlyList<string>? ticked = null, string? current = null,
                                             string mode = WindowsPerAgentMode.All, IReadOnlyList<CompanionReset>? resets = null, Func<CompanionWindow, bool>? isStale = null)
    {
        var own = State(items, now, ticked, current, mode, resets, isStale);
        if (own.Mood == CompanionMood.Unknown) return null;
        if (own.WindowId is { } id && CompanionAgents.DecidesHeadroom(id)) return own;
        var main = State(items.Where(w => CompanionAgents.DecidesHeadroom(w.Id)).ToList(), now, ticked, current, mode, resets, isStale);
        return main.Mood == CompanionMood.Unknown ? null : main;
    }

    // MARK: Text

    /// <summary>The window length as a short tag in the interface language ("5h", "wk", "5小時"); empty when the length is unknown.</summary>
    public static string WindowTag(int? minutes, Loc loc)
    {
        if (minutes is not { } m || m <= 0) return "";
        if (m == 10080) return loc["companion.tag.week"];
        if (m % 1440 == 0) return (m / 1440) + loc["companion.tag.day"];
        if (m % 60 == 0)
        {
            // Chinese writes the full word (5小時), as the reset headline does; the one-character 時 reads as "o'clock" on its own.
            return loc.Language switch
            {
                "zh-Hant" => (m / 60) + "小時",
                "zh-Hans" => (m / 60) + "小时",
                _ => (m / 60) + loc["companion.tag.hour"],
            };
        }
        return m + loc["companion.tag.minute"];
    }

    /// <summary>The time to a reset as the mood line prints it: "02:10:00", or "2d 3h 4m" from a day on (the Swift <c>L10n.countdown</c>).</summary>
    public static string Countdown(double reset, double now, Loc loc)
    {
        var seconds = (long)Math.Min(reset - now, 315360000);
        if (seconds >= 86400)
            return (seconds / 86400) + loc["companion.tag.day"] + " " + (seconds % 86400 / 3600) + loc["companion.tag.hour"] + " " + (seconds % 3600 / 60) + loc["companion.tag.minute"];
        return string.Create(System.Globalization.CultureInfo.InvariantCulture, $"{seconds / 3600:00}:{seconds % 3600 / 60:00}:{seconds % 60:00}");
    }

    /// <summary>"Pilot is cruising: Codex 5h has 72% left." in the interface language; a grounded line adds when the window resets when <paramref name="now"/> is given.</summary>
    public static string Line(CompanionState state, Loc loc, double? now = null)
    {
        var left = state.LeftPercent is { } l ? ((int)l).ToString(System.Globalization.CultureInfo.InvariantCulture) : "";
        var line = loc["companion." + CompanionMoods.Name(state.Mood)]
            .Replace("{agent}", state.AgentName ?? "")
            .Replace("{window}", WindowTag(state.WindowDurationMins, loc))
            .Replace("{left}", left)
            .Replace("  ", " ");
        if (state.Mood == CompanionMood.Grounded && now is { } at && state.ResetsAt is { } reset && reset > at)
            line += " " + loc["companion.back"].Replace("{time}", Countdown(reset, at, loc));
        return line;
    }
}

/// <summary>Which agent a window belongs to (the Swift <c>AgentRouter.agentID</c> and <c>decidesHeadroom</c>).</summary>
public static class CompanionAgents
{
    static readonly HashSet<string> OtherQuotaProviders = new() { "claude", "antigravity", "cursor", "grok" };

    /// <summary>Windows whose id starts with a known provider belong to it; every other id is a Codex limit-id bucket (<c>codex</c>, <c>codex_spark</c>, ...) of the agent <c>codex</c>.</summary>
    public static string AgentId(string windowId)
    {
        var first = Companion.Provider(windowId);
        if (first.Length == 0) return "";
        return OtherQuotaProviders.Contains(first) ? first : "codex";
    }

    /// <summary>Whether a window counts as its agent's main limit: Codex model-only buckets and Grok's session usage do not.</summary>
    public static bool DecidesHeadroom(string windowId)
    {
        var agent = AgentId(windowId);
        if (agent == "grok") return false;
        return agent != "codex" || Companion.Provider(windowId) == "codex";
    }
}

/// <summary>The resets the companion celebrates: every reset the tray finds is kept for the celebration window, whatever the notification setting. The same rule as the Swift
/// <c>CompanionResetLog.observe</c> (shared fixture <c>companion-account.json</c>): a Codex reset is kept under the account of its reading and only while that account is still the one
/// the fresh readings show; with no fresh Codex reading, or no known account, no Codex reset is kept.</summary>
public sealed class CompanionResetLog
{
    readonly List<CompanionReset> resets = [];
    public IReadOnlyList<CompanionReset> Resets => resets;

    static string? Clean(string? account) => string.IsNullOrWhiteSpace(account) ? null : account;

    /// <summary>Keeps the resets <paramref name="found"/> at <paramref name="now"/> (window id and the account of its reading) and forgets the old ones and the Codex ones of any other
    /// account than <paramref name="currentCodexAccount"/> (null when no fresh Codex reading is left). True when a new reset was added.</summary>
    public bool Observe(IEnumerable<(string WindowId, string? Account)> found, string? currentCodexAccount, double now)
    {
        var added = false;
        foreach (var (id, account) in found)
        {
            if (CompanionAgents.AgentId(id) == "codex")
            {
                if (Clean(account) is not { } known) continue;
                resets.Add(new CompanionReset(id, now, known));
            }
            else resets.Add(new CompanionReset(id, now));
            added = true;
        }
        var current = Clean(currentCodexAccount);
        resets.RemoveAll(r => !(now - r.At <= CompanionMoods.CelebrationWindow)
                              || (CompanionAgents.AgentId(r.WindowId) == "codex" && (r.Account is null || r.Account != current)));
        return added && resets.Count > 0;
    }

    /// <summary>Forgets the resets past the celebration window.</summary>
    public void Prune(double now) => resets.RemoveAll(r => !(now - r.At <= CompanionMoods.CelebrationWindow));
}
