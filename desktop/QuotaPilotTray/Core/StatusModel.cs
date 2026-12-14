using System.Text.Json;

namespace QuotaPilotTray.Core;

/// <summary>One quota window from <c>quotapilot status --json</c>.</summary>
public sealed record QuotaWindow(string Id, string Name, string? PlanName, double? UsedPercent, double? ResetsAt,
                                 int? WindowDurationMins, bool LimitReached, double? RemainingAmount = null, bool Stale = false, double? ObservedAt = null);

/// <summary>Tokens the session logs on this computer hold for the last <c>Hours</c>. <c>Known</c> is false when nothing was logged here (0, not a finite number
/// above zero): the agents may run on another computer, so the card shows "—" and not "0".</summary>
public sealed record TokenTotals(double Hours, double Total)
{
    public bool Known => double.IsFinite(Total) && Total > 0;
}

/// <summary>An agent the router can use, from <c>router.routable</c> in <c>status --json</c> (<c>HasQuota</c>: it has quota windows, so Automatic can rank it).</summary>
public sealed record RoutableAgent(string Id, string Name, bool Detected, bool HasQuota);

public sealed record RouterInfo(string? Agent, string? Reason, IReadOnlyList<RoutableAgent>? Routable = null);

/// <summary>Where Claude's numbers come from: Claude Code's status line. <c>UpdatedAt</c> is null when it never wrote any; <c>Hint</c> asks to connect it.</summary>
public sealed record ClaudeSource(double? UpdatedAt, bool Stale, string? Hint, ClaudeEstimate? Estimate = null)
{
    /// <summary>What to tell the person about the status line (<see cref="ClaudeAdvice.Codes"/>): <c>claude.state</c> of <c>status --json</c>, or the tray's own decision (<see cref="ClaudeAdvice.Apply"/>). Null from an older CLI.</summary>
    public string? State { get; init; }
}

/// <summary>One approximate Claude window (<c>claudeEstimate.windows</c> in <c>status --json</c>): the Claude desktop app's own anchor, plus an estimate from local
/// logs. Display only: it is never part of <c>Windows</c>, so alerts and the router never see it.</summary>
public sealed record EstimateWindow(string Id, string Name, double UsedPercent, int? WindowDurationMins, bool Estimated, double? AnchorAt = null);

/// <summary><c>AsOf</c> is the time of the newest anchor behind the numbers.</summary>
public sealed record ClaudeEstimate(double AsOf, IReadOnlyList<EstimateWindow> Windows);

/// <summary>DeepSeek's prepaid balance from the official balance API (<c>deepSeek</c> in <c>status --json</c>; null when no key is stored). Amounts only, never the key.</summary>
public sealed record DeepSeekBalanceLine(string Currency, double Total);
public sealed record DeepSeekInfo(IReadOnlyList<DeepSeekBalanceLine> Balances, string? Error);

/// <summary>The parts of <c>status --json</c> the tray shows. Everything else in the output is ignored.</summary>
public sealed record StatusSnapshot(string? Version, double GeneratedAt, IReadOnlyList<QuotaWindow> Windows,
                                    TokenTotals? Tokens, RouterInfo? Router, IReadOnlyDictionary<string, string> Errors,
                                    IReadOnlyList<ApiUsageLine>? Api = null, ClaudeSource? Claude = null, DeepSeekInfo? DeepSeek = null)
{
    /// <summary>"Show quota as" (<c>quotaDisplay</c> of <c>status --json</c>). The windows always carry the used percentage; this only says what to draw. Used when the CLI does not send it.</summary>
    public QuotaDisplay Display { get; init; } = QuotaDisplayFormat.Default;
    /// <summary>A short hash of the Codex account (<c>codexAccount</c> of <c>status --json</c>), so a switch of account is not taken for a quota reset. Null from an older CLI or when unknown.</summary>
    public string? CodexAccount { get; init; }
    /// <summary>The per-model budget of the Codex windows (<c>budget</c> of <c>status --json</c>, an estimate; see <see cref="BudgetParser"/>). Null when missing or unavailable. Display only.</summary>
    public BudgetStatus? Budget { get; init; }
}

public static class StatusParser
{
    /// <summary>Parses the JSON; throws <see cref="FormatException"/> when it is not a status object.</summary>
    public static StatusSnapshot Parse(string json)
    {
        JsonDocument doc;
        try { doc = JsonDocument.Parse(json); }
        catch (JsonException e) { throw new FormatException("Not JSON: " + e.Message, e); }
        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) throw new FormatException("Status JSON is not an object");
            if (!root.TryGetProperty("windows", out var windowsElement) && !root.TryGetProperty("errors", out _))
                throw new FormatException("Status JSON has neither windows nor errors");

            var windows = new List<QuotaWindow>();
            if (windowsElement.ValueKind == JsonValueKind.Array)
            {
                foreach (var w in windowsElement.EnumerateArray())
                {
                    if (w.ValueKind != JsonValueKind.Object) continue;
                    var id = Str(w, "id") ?? "";
                    windows.Add(new QuotaWindow(id, Str(w, "name") ?? id, Str(w, "planName"), Num(w, "usedPercent"),
                        Num(w, "resetsAt"), Num(w, "windowDurationMins") is { } m ? (int)m : null,
                        w.TryGetProperty("limitReached", out var lr) && lr.ValueKind == JsonValueKind.True,
                        Num(w, "remainingAmount"), w.TryGetProperty("stale", out var stale) && stale.ValueKind == JsonValueKind.True,
                        Num(w, "observedAt")));
                }
            }

            TokenTotals? tokens = null;
            if (root.TryGetProperty("tokens", out var t) && t.ValueKind == JsonValueKind.Object)
            {
                double total = 0;
                if (t.TryGetProperty("total", out var tt) && tt.ValueKind == JsonValueKind.Object) total = Num(tt, "total") ?? 0;
                tokens = new TokenTotals(Num(t, "hours") ?? 24, total);
            }

            RouterInfo? router = null;
            if (root.TryGetProperty("router", out var r) && r.ValueKind == JsonValueKind.Object)
            {
                // Older CLIs have no list: null makes the dropdowns fall back to Codex and Claude.
                List<RoutableAgent>? routable = null;
                if (r.TryGetProperty("routable", out var list) && list.ValueKind == JsonValueKind.Array)
                {
                    routable = [];
                    foreach (var a in list.EnumerateArray())
                    {
                        if (a.ValueKind != JsonValueKind.Object || Str(a, "id") is not { Length: > 0 } id) continue;
                        routable.Add(new RoutableAgent(id, Str(a, "name") ?? id, Bool(a, "detected"), Bool(a, "hasQuota")));
                    }
                }
                router = new RouterInfo(Str(r, "agent"), Str(r, "reason"), routable);
            }

            var errors = new SortedDictionary<string, string>(StringComparer.Ordinal);
            if (root.TryGetProperty("errors", out var e) && e.ValueKind == JsonValueKind.Object)
                foreach (var p in e.EnumerateObject())
                    if (p.Value.ValueKind == JsonValueKind.String) errors[p.Name] = p.Value.GetString() ?? "";

            return new StatusSnapshot(Str(root, "version"), Num(root, "generatedAt") ?? 0, windows, tokens, router, errors, ApiUsageFormat.ParseStatus(root), ParseClaude(root), ParseDeepSeek(root))
            {
                Display = QuotaDisplayFormat.Parse(Str(root, "quotaDisplay")),
                CodexAccount = Str(root, "codexAccount") is { Length: > 0 } account ? account : null,
                Budget = BudgetParser.Parse(root),
            };
        }
    }

    static DeepSeekInfo? ParseDeepSeek(JsonElement root)
    {
        if (!root.TryGetProperty("deepSeek", out var d) || d.ValueKind != JsonValueKind.Object || !Bool(d, "hasKey")) return null;
        var balances = new List<DeepSeekBalanceLine>();
        if (d.TryGetProperty("balances", out var list) && list.ValueKind == JsonValueKind.Array)
            foreach (var b in list.EnumerateArray())
                if (b.ValueKind == JsonValueKind.Object && Str(b, "currency") is { Length: > 0 } c && Num(b, "total") is { } t && double.IsFinite(t)) balances.Add(new DeepSeekBalanceLine(c, t));
        return new DeepSeekInfo(balances, Str(d, "error"));
    }

    static ClaudeSource? ParseClaude(JsonElement root)
    {
        var estimate = ParseEstimate(root);
        if (!root.TryGetProperty("claude", out var c) || c.ValueKind != JsonValueKind.Object)
            return estimate is null ? null : new ClaudeSource(null, false, null, estimate);
        return new ClaudeSource(Num(c, "updatedAt"), Bool(c, "stale"), Str(c, "hint"), estimate) { State = Str(c, "state") };
    }

    static ClaudeEstimate? ParseEstimate(JsonElement root)
    {
        if (!root.TryGetProperty("claudeEstimate", out var e) || e.ValueKind != JsonValueKind.Object || UnixTime(e, "asOf") is not { } asOf) return null;
        if (!e.TryGetProperty("windows", out var list) || list.ValueKind != JsonValueKind.Array) return null;
        var windows = new List<EstimateWindow>();
        foreach (var w in list.EnumerateArray())
        {
            if (w.ValueKind != JsonValueKind.Object || Str(w, "id") is not { Length: > 0 } id || Num(w, "usedPercent") is not { } used || !double.IsFinite(used)) continue;
            windows.Add(new EstimateWindow(id, Str(w, "name") ?? "Claude Code", Math.Clamp(used, 0, 100),
                Num(w, "windowDurationMins") is { } m ? (int)m : null, Str(w, "kind") == "estimate", UnixTime(w, "anchorAt")));
        }
        return windows.Count == 0 ? null : new ClaudeEstimate(asOf, windows);
    }

    static double? UnixTime(JsonElement o, string name) =>
        Num(o, name) is { } seconds && seconds is >= 0 and <= 253402300799 ? seconds : null;

    static string? Str(JsonElement o, string name) =>
        o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    static bool Bool(JsonElement o, string name) => o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;

    static double? Num(JsonElement o, string name) =>
        o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) ? d : null;
}
