namespace QuotaPilotTray.Core;

/// <summary>One quota window. <c>Agent</c>, <c>Plan</c>, <c>Tag</c> and <c>Compact</c> feed the macOS-style bar rows ("5h", "7% ↻4h42m").</summary>
public sealed record WindowRow(string Title, string Percent, double Fraction, Severity Severity, string ResetLine,
                               string Agent = "", string? Plan = null, string Tag = "?", string Compact = "",
                               string Id = "", string Provider = "", double? Used = null, double? ResetsAt = null, int? DurationMins = null, bool Stale = false,
                               bool Estimate = false, bool LimitReached = false)
{
    /// <summary>The bar is empty (remaining mode at the limit) but the window is critical: the view draws the track in the warning colour so the state stays visible.</summary>
    public bool EmptyButCritical => Fraction <= 0 && Severity == Severity.Critical;
}

/// <summary>One agent's windows, in display order. <c>Line</c> is the compact one-line text ("Claude  5h 24% ↻2h10m  wk 95% ↻4h5m").</summary>
public sealed record CardGroup(string Provider, string Name, string? Plan, IReadOnlyList<WindowRow> Rows, string Line);

/// <summary>Everything the card shows, already formatted; the view only draws it.</summary>
public sealed record CardModel(IReadOnlyList<WindowRow> Rows, string? TokensLine, string? RouterLine, IReadOnlyList<string> Errors,
                               string StatusLine, string Title, string? HeaderLine = null,
                               IReadOnlyList<CardGroup>? GroupList = null, CardOptions? Opts = null)
{
    public CardOptions Options => Opts ?? new CardOptions();
    /// <summary>The system readings line (<c>CPU 54% · RAM 78%</c>); null when no reading is selected.</summary>
    public string? SystemText { get; init; }
    /// <summary>API usage and cost lines (<c>OpenAI $1.23 today · $8.90 7 d</c>); empty unless the person turned the feature on.</summary>
    public IReadOnlyList<string> ApiLines { get; init; } = [];
    /// <summary>Claude's source and last update ("Claude Code status line · Updated 14:05"), or the hint to connect the status line; null when there is nothing to say.</summary>
    public string? ClaudeNote { get; init; }
    /// <summary>The "Budget by model" estimate of the Codex windows (tooltips of their rows and the Budget by model window); null when there is none. Display only.</summary>
    public BudgetSection? Budget { get; init; }
    public CardModel WithApi(IReadOnlyList<string> lines) => this with { ApiLines = lines };
    public CardModel WithSystem(string? text) => this with { SystemText = string.IsNullOrEmpty(text) ? null : text };
    /// <summary>Rows grouped by agent in display order (every row when the model was built without options).</summary>
    public IReadOnlyList<CardGroup> Groups => GroupList ?? Rows.GroupBy(r => r.Agent).Select(g => new CardGroup(g.First().Provider, g.Key, g.First().Plan, g.ToList(), CompactLine(g.Key, g))).ToList();
    /// <summary>The window the Detailed style shows large: the first one in display order.</summary>
    public WindowRow? Primary => Groups.FirstOrDefault()?.Rows.FirstOrDefault();
    /// <summary>Detailed style with "multiple quotas": the other windows, one compact line per agent.</summary>
    public IReadOnlyList<string> ExtraLines
    {
        get
        {
            if (!Options.Multiple || Primary is not { } p) return [];
            return Groups.Select(g => (g, rows: g.Rows.Where(r => r != p).ToList())).Where(x => x.rows.Count > 0)
                         .Select(x => CompactLine(x.g.Name, x.rows)).ToList();
        }
    }

    /// <summary>The collapsed card: the first agent with its windows ("Codex 5h 92% · wk 51%", or just the tightest one) in the color of its tightest window.</summary>
    public string CollapsedText => Groups.FirstOrDefault() is { } g ? g.Name + " " + string.Join(" · ", g.Rows.Select(r => r.Tag + " " + r.Percent)) : Title;
    public Severity CollapsedSeverity => Groups.FirstOrDefault() is { } g ? g.Rows.Max(r => r.Severity) : Severity.Unknown;
    /// <summary>One line per window of that agent with its reset time.</summary>
    public string CollapsedTooltip => Groups.FirstOrDefault() is { } g ? string.Join("\n", g.Rows.Select(r => r.Title + " · " + r.ResetLine)) : StatusLine;

    public static string CompactLine(string name, IEnumerable<WindowRow> rows) =>
        name + "  " + string.Join("  ", rows.Select(r => r.Tag + " " + (string.IsNullOrEmpty(r.Compact) ? r.Percent : r.Compact)));

    public CardModel WithOptions(CardOptions o) => this with { Opts = o };

    public static CardModel Loading(Loc loc) =>
        new([], null, null, [], loc["card.loading"], loc["app.name"]);

    /// <summary>A failed read; keeps the last good snapshot visible when there is one.</summary>
    public static CardModel Failed(string message, StatusSnapshot? last, double now, Loc loc, CardOptions? options = null)
    {
        var baseModel = last is null ? Loading(loc) with { StatusLine = "", Opts = options } : From(last, now, loc, null, options);
        return baseModel with { Errors = [message, .. baseModel.Errors] };
    }

    public static CardModel From(StatusSnapshot s, double now, Loc loc, double? readAt = null, CardOptions? options = null)
    {
        options ??= new CardOptions();
        var display = s.Display;
        var rows = s.Windows.Select(w =>
        {
            var parts = new List<string> { w.Name };
            if (!string.IsNullOrEmpty(w.PlanName)) parts.Add(w.PlanName!);
            if (Format.DurationLabel(w.WindowDurationMins, loc) is { } d) parts.Add(d);
            // Used or remaining as the person chose: the row's own text and the compact line say "39% left" (no second number beside them; a bare "8%" reads as used).
            // An amount ("12 left") is a remaining figure already and reads the same in both modes. Severity, sorting and alerts keep using the used share.
            var amountOnly = w.UsedPercent is null && w.RemainingAmount is { } amount && double.IsFinite(amount) && amount >= 0;
            var percent = w.LimitReached ? QuotaDisplayFormat.PercentText(display, 100, loc, isLong: true)
                : amountOnly ? Format.Compact(w.RemainingAmount!.Value) + " " + loc["card.remaining"] : QuotaDisplayFormat.PercentText(display, w.UsedPercent, loc, isLong: true);
            var plain = w.LimitReached ? QuotaDisplayFormat.PercentText(display, 100, loc, isLong: true)
                : amountOnly ? percent : QuotaDisplayFormat.PercentText(display, w.UsedPercent, loc, isLong: true);
            var reset = Format.ResetLine(w.ResetsAt, now, loc);
            if (w.LimitReached) reset = loc["card.limit"] + " · " + reset;
            var compact = plain + Format.ShortCountdown(w.ResetsAt, now);
            return new WindowRow(string.Join(" · ", parts), percent, QuotaDisplayFormat.Fill(display, Format.Fraction(w), w.LimitReached || w.UsedPercent is not null), Format.SeverityOf(w), reset,
                                 w.Name, w.PlanName, Format.ShortWindow(w.WindowDurationMins, loc), compact,
                                 w.Id, ProviderOf(w), w.UsedPercent, w.ResetsAt, w.WindowDurationMins,
                                 Stale: w.Stale || (s.Claude is { Stale: true } && ProviderOf(w) == "claude"), LimitReached: w.LimitReached);
        }).ToList();
        // Approximate Claude numbers (the Claude desktop app's anchors): shown after the exact rows with "≈", greyed (Stale), never given a
        // Used value, so sorting by use, alerts and the router treat them as unknown.
        if (s.Claude?.Estimate is { } est)
        {
            foreach (var w in est.Windows)
            {
                var percent = QuotaDisplayFormat.PercentText(display, w.UsedPercent, loc, estimate: true, isLong: true);
                var plain = QuotaDisplayFormat.PercentText(display, w.UsedPercent, loc, estimate: true, isLong: true);
                var tag = Format.ShortWindow(w.WindowDurationMins, loc);
                var duration = Format.DurationLabel(w.WindowDurationMins, loc);
                rows.Add(new WindowRow(string.Join(" · ", new[] { w.Name, duration }.Where(x => !string.IsNullOrEmpty(x))), percent, QuotaDisplayFormat.Fill(display, Math.Clamp(w.UsedPercent, 0, 100) / 100),
                                       Severity.Unknown, loc.Format("card.claude.estimate", Hm(w.AnchorAt ?? est.AsOf)), w.Name, null, tag, plain,
                                       w.Id, "claude", null, null, w.WindowDurationMins, Stale: true, Estimate: true));
            }
        }
        var groups = Arrange(rows, options, now);
        rows = groups.SelectMany(g => g.Rows).ToList();

        // The total sums the session logs on this computer. Nothing logged here (agents that run on another computer) is "—" with the
        // reason, never "0": zero would claim that no tokens were used.
        string? tokens = s.Tokens is { } t
            ? t.Known ? loc.Format("card.tokens", t.Hours.ToString("0.##", System.Globalization.CultureInfo.InvariantCulture)) + ": " + Format.Compact(t.Total) : loc["card.noTokens"]
            : null;

        string? router = null;
        if (s.Router is { } r)
        {
            if (r.Agent is { Length: > 0 } agent)
            {
                router = loc["card.suggest"] + ": " + Format.AgentName(agent, loc);
                if (r.Reason is { } reason && loc.Has("reason." + reason)) router += " (" + loc["reason." + reason] + ")";
            }
            else
            {
                router = loc["card.suggest.none"];
            }
        }

        var errors = s.Errors.Select(e => Format.ErrorText(e.Key, e.Value, loc)).ToList();
        var time = DateTimeOffset.FromUnixTimeSeconds((long)(readAt ?? s.GeneratedAt)).ToLocalTime().ToString("HH:mm");
        var status = rows.Count == 0 && errors.Count == 0 ? loc["card.noWindows"] : loc.Format("card.updated", time);
        // Card title as on macOS: "All agents 766.6M".
        string? header = s.Tokens is { } tt ? loc["card.allAgents"] + " " + (tt.Known ? Format.Compact(tt.Total) : "—") : null;
        string? claudeNote = null;
        if (s.Claude is { UpdatedAt: { } at })
        {
            var when = DateTimeOffset.FromUnixTimeSeconds((long)at).ToLocalTime().ToString(DateTimeOffset.UtcNow.ToUnixTimeSeconds() - at > 86400 ? "MM-dd HH:mm" : "HH:mm");
            claudeNote = loc["card.claude.source"] + " · " + (s.Claude.Stale ? loc["card.stale"] + " · " : "") + loc.Format("card.updated", when);
        }
        else if (s.Claude is not null) claudeNote = ClaudeHint(s.Claude, loc);
        // The note says where the approximate numbers come from; the status line's own note stays when it also has a reading.
        if (s.Claude?.Estimate is { } estimate)
        {
            var asOf = loc.Format("card.claude.estimate", Hm(estimate.AsOf));
            claudeNote = claudeNote is null ? asOf : claudeNote + "\n" + asOf;
        }
        return new CardModel(rows, tokens, router, errors, status, loc["app.name"], header, groups, options)
        {
            ClaudeNote = claudeNote,
            Budget = BudgetSection.Build(s.Budget, loc, now),
            ApiLines = (s.Api ?? []).Select(a => ApiUsageFormat.Line(a, loc)).Concat(DeepSeekLines(s.DeepSeek, loc)).ToList(),
        };
    }

    /// <summary>The note under the card when Claude Code's status line gave no reading: what is true here and, only where it can work, what to do. A CLI that does not
    /// report <c>state</c> keeps the old behaviour (its hint, when it sends one, asks to connect).</summary>
    public static string? ClaudeHint(ClaudeSource claude, Loc loc) => claude.State switch
    {
        // The desktop estimate is promised only when one is really shown (not on Linux, without the Claude desktop app, or with claude-desktop off).
        "remote" => loc[claude.Estimate is not null ? "card.claude.hint.remoteEstimate" : "card.claude.hint.remote"],
        "waiting" => loc["card.claude.hint.waiting"],
        "occupied" => loc["card.claude.hint.occupied"],
        "needsPython" => loc["connectClaude.nopython"],
        "available" => loc["card.claude.hint"],
        "notInstalled" or "connected" => null,
        _ => claude.Hint is { Length: > 0 } ? loc["card.claude.hint"] : null,
    };

    /// <summary>"DeepSeek balance: 12.50 USD" per currency, or the plain error line (as on macOS). No key, no line.</summary>
    static IEnumerable<string> DeepSeekLines(DeepSeekInfo? d, Loc loc)
    {
        if (d is null) yield break;
        foreach (var b in d.Balances) yield return loc["card.deepSeekBalance"] + ": " + b.Total.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture) + " " + b.Currency;
        if (d.Error is not null && d.Balances.Count == 0) yield return loc["card.deepSeekError"];
    }

    static string Hm(double seconds) => DateTimeOffset.FromUnixTimeSeconds((long)seconds).ToLocalTime().ToString("HH:mm");

    static string ProviderOf(QuotaWindow w)
    {
        var i = w.Id.IndexOf(':');
        return (i > 0 ? w.Id[..i] : w.Name).ToLowerInvariant();
    }

    /// <summary>Applies "which windows" (ticked ids; none ticked shows all), groups by agent, sorts windows by length and agents by the chosen order with the pinned agent first (macOS sortQuotaGroups).</summary>
    public static IReadOnlyList<CardGroup> Arrange(IReadOnlyList<WindowRow> rows, CardOptions o, double now)
    {
        // Ticking a window chooses its agent: every window that agent reports is considered (an unticked 5-hour limit must not hide the limit that
        // binds), also when the ticked id is one the backend no longer reports. Nothing ticked shows every agent.
        static string Prov(string id) { var i = id.IndexOf(':'); return (i > 0 ? id[..i] : id).ToLowerInvariant(); }
        var chosen = o.WindowIds.Select(Prov).ToHashSet();
        var visible = o.WindowIds.Count == 0 ? rows.ToList() : rows.Where(r => chosen.Contains(r.Provider)).ToList();
        // Ticked ids that match nothing (an agent that went away) must not leave an empty card.
        if (visible.Count == 0 && rows.Count > 0) visible = rows.ToList();
        var order = new List<string>();
        var byAgent = new Dictionary<string, List<WindowRow>>();
        foreach (var r in visible)
        {
            if (!byAgent.TryGetValue(r.Agent, out var list)) { byAgent[r.Agent] = list = []; order.Add(r.Agent); }
            list.Add(r);
        }
        var groups = order.Select(k => byAgent[k].OrderBy(r => r.DurationMins ?? int.MaxValue).ToList()).ToList();
        // "Windows per agent: Tightest only" keeps the one window of each agent that is closest to running out.
        if (WindowsPerAgentMode.Normalize(o.WindowsPerAgent) == WindowsPerAgentMode.Tightest)
            groups = groups.Select(g => new List<WindowRow> { WindowsPerAgentMode.TightestOf(g)! }).ToList();

        double MaxUsed(List<WindowRow> g) => g.Where(r => r.Used is { } u && double.IsFinite(u) && u is >= 0 and <= 100).Select(r => r.Used!.Value).DefaultIfEmpty(-1).Max();
        double NextReset(List<WindowRow> g) => g.Where(r => r.ResetsAt is { } t && t > now).Select(r => r.ResetsAt!.Value).DefaultIfEmpty(double.PositiveInfinity).Min();
        int PinRank(List<WindowRow> g) => o.Pinned.Length > 0 && g[0].Provider == o.Pinned ? 0 : 1;
        var indexed = groups.Select((g, i) => (g, i)).ToList();
        IOrderedEnumerable<(List<WindowRow> g, int i)> sorted = indexed.OrderBy(x => PinRank(x.g));
        sorted = o.Sort switch
        {
            "mostUsed" => sorted.ThenByDescending(x => MaxUsed(x.g)),
            "resetSoonest" => sorted.ThenBy(x => NextReset(x.g)),
            "name" => sorted.ThenBy(x => x.g[0].Agent, StringComparer.CurrentCultureIgnoreCase),
            _ => sorted,
        };
        return sorted.ThenBy(x => x.i).Select(x => new CardGroup(x.g[0].Provider, x.g[0].Agent, x.g[0].Plan, x.g, CompactLine(x.g[0].Agent, x.g))).ToList();
    }
}
