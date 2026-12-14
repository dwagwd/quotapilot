using System.Globalization;
using System.Text.Json;

namespace QuotaPilotTray.Core;

// "Budget by model" for the Codex 5-hour and weekly windows (docs/PLAN-model-budget.md, B3): the tray's side of the section the macOS app shows. It reads the
// `budget` block of `status --json` (schema quotapilot.budget/1, an estimate from the local logs and OpenAI's public rate card) and never feeds routing, alerts,
// the collapsed card or notifications. A window that is not converted, or a block with `unavailable` set, shows no numbers.

public sealed record BudgetShare(string Name, double? Percent);
public sealed record BudgetOutlook(string Name, int TurnsLeft, double? TokensLeft);

/// <summary>One Codex window of the budget block. Every number is null when the block did not carry it (or carried it as null).</summary>
public sealed record BudgetWindowInfo(string Id, string Window, bool Converted, double? RemainingPercent, double? RemainingCredits, double? UnexplainedPercent,
                                  double? ObservedAt, double? ResetsAt, double? ReadingAgeSeconds, int CalibrationSamples, int CalibrationNeeded, double? CalibrationAgeSeconds,
                                  IReadOnlyList<BudgetShare> ByModel, IReadOnlyList<BudgetOutlook> Outlook, IReadOnlyList<string> Notes, bool LimitReached = false);

/// <summary><c>ReadAt</c> is the rate card's read date, <c>NewestTokenAt</c> the end of the recorded Codex token use.</summary>
public sealed record BudgetStatus(string ReadAt, double? NewestTokenAt, IReadOnlyList<BudgetWindowInfo> Windows);

public static class BudgetParser
{
    /// <summary>The <c>budget</c> block of a parsed <c>status --json</c>, or null when it is missing, of another schema, unavailable (<c>unavailable</c> is not null), not the
    /// live account's confirmed one, violates a semantic invariant (<see cref="Problem"/>) or has no Codex window. Unknown or mistyped fields that no invariant needs are skipped.
    /// The invariants are the ones of <c>BudgetBlock.semanticProblem</c> in the Swift core and are tested with the same fixtures (Tests/Fixtures/budget-semantic.json).</summary>
    public static BudgetStatus? Parse(JsonElement root)
    {
        if (!root.TryGetProperty("budget", out var b) || b.ValueKind != JsonValueKind.Object) return null;
        if (Problem(b) is not null) return null;
        var list = b.GetProperty("windows");
        var windows = new List<BudgetWindowInfo>();
        foreach (var w in list.EnumerateArray())
        {
            var id = Str(w, "id")!; var kind = Str(w, "window")!;
            var calibration = w.GetProperty("calibration");
            var byModel = new List<BudgetShare>();
            if (w.TryGetProperty("byModel", out var shares) && shares.ValueKind == JsonValueKind.Array)
                foreach (var s in shares.EnumerateArray())
                    if (s.ValueKind == JsonValueKind.Object && Name(s) is { } name) byModel.Add(new BudgetShare(name, Num(s, "percent")));
            var outlook = new List<BudgetOutlook>();
            if (w.TryGetProperty("outlook", out var items) && items.ValueKind == JsonValueKind.Array)
                foreach (var o in items.EnumerateArray())
                    if (o.ValueKind == JsonValueKind.Object && Name(o) is { } name && Num(o, "turnsLeft") is { } turns && turns >= 0)
                        outlook.Add(new BudgetOutlook(name, (int)Math.Min(turns, int.MaxValue), Num(o, "tokensLeft")));
            var notes = new List<string>();
            if (w.TryGetProperty("notes", out var codes) && codes.ValueKind == JsonValueKind.Array)
                foreach (var n in codes.EnumerateArray()) if (n.ValueKind == JsonValueKind.String && n.GetString() is { } code) notes.Add(code);
            windows.Add(new BudgetWindowInfo(id, kind, Bool(w, "converted"), Num(w, "remainingPercent"), Num(w, "remainingCredits"), Num(w, "notFromThisComputerPercent"),
                Num(w, "observedAt"), Num(w, "resetsAt"), Num(w, "readingAgeSeconds"),
                (int)(Num(calibration, "samples") ?? 0), (int)(Num(calibration, "samplesNeeded") ?? 8), Num(calibration, "ageSeconds"), byModel, outlook, notes, Bool(w, "limitReached")));
        }
        if (windows.Count == 0) return null;
        var readAt = b.TryGetProperty("rateCard", out var card) && card.ValueKind == JsonValueKind.Object ? Str(card, "readAt") ?? "" : "";
        return new BudgetStatus(readAt, Num(b, "newestTokenAt"), windows);
    }

    /// <summary>The semantic invariants of <c>quotapilot.budget/1</c> for a live consumer; null when the block is acceptable, else a short code (same list as the Swift
    /// <c>BudgetBlock.semanticProblem</c>): schema, estimate, scope currentAccount, account match, unavailable null; per window the kind of its id, percentages in 0..100 that
    /// agree (remaining is 0 when the limit is reached), finite positive times with the reset after the reading, and for a converted window a ready calibration that meets its
    /// thresholds, a positive rate, finite non-negative credits (0 when the limit is reached, then no outlook) and a split that adds up to the used percent; a window that is not
    /// converted carries no conversion at all.</summary>
    public static string? Problem(JsonElement b)
    {
        if (Str(b, "schema") != "quotapilot.budget/1") return "schema";   // additive fields inside /1 are ignored; another version is not guessed at
        if (!Bool(b, "estimate")) return "estimate";
        if (Str(b, "scope") != "currentAccount") return "scope";
        if (Str(b, "account") != "match") return "account";
        if (!b.TryGetProperty("unavailable", out var unavailable) || unavailable.ValueKind != JsonValueKind.Null) return "unavailable";
        if (Num(b, "generatedAt") is null) return "generatedAt";
        if (!b.TryGetProperty("windows", out var list) || list.ValueKind != JsonValueKind.Array) return "windows";
        foreach (var w in list.EnumerateArray())
        {
            if (w.ValueKind != JsonValueKind.Object) return "window";
            // The kind must be a known one and agree with the id (primary is the 5-hour window, secondary the weekly one).
            var id = Str(w, "id");
            if (id is not ("codex:primary" or "codex:secondary") || Str(w, "window") != (id == "codex:primary" ? "5h" : "weekly") || !Bool(w, "estimate")) return "window";
            if (Num(w, "usedPercent") is not { } used || Num(w, "remainingPercent") is not { } remaining || used < 0 || used > 100 || remaining < 0 || remaining > 100) return "percent";
            if (Num(w, "observedAt") is not { } observed || Num(w, "resetsAt") is not { } reset || observed <= 0 || reset <= observed) return "timestamps";
            if (!w.TryGetProperty("limitReached", out var lr) || lr.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) return "limitReached";
            var reached = lr.ValueKind == JsonValueKind.True;
            if (reached ? remaining != 0 : Math.Abs(remaining - (100 - used)) > 0.02) return "remaining";
            if (!w.TryGetProperty("calibration", out var c) || c.ValueKind != JsonValueKind.Object) return "calibration";
            var outlook = w.TryGetProperty("outlook", out var o) && o.ValueKind == JsonValueKind.Array ? o : default;
            var shares = w.TryGetProperty("byModel", out var m) && m.ValueKind == JsonValueKind.Array ? m : default;
            if (!w.TryGetProperty("converted", out var cv) || cv.ValueKind is not (JsonValueKind.True or JsonValueKind.False)) return "converted";
            foreach (var list2 in new[] { shares, outlook })
                if (list2.ValueKind == JsonValueKind.Array)
                    foreach (var m2 in list2.EnumerateArray())
                        if (m2.ValueKind != JsonValueKind.Object || !PublicModel(Str(m2, "model"), Str(m2, "displayName"))) return "model";
            if (cv.ValueKind == JsonValueKind.True)
            {
                var needed = Num(c, "samplesNeeded");
                if (Str(c, "state") != "ready" || Num(c, "samples") is not { } samples || needed is null || samples < needed || samples < 8
                    || Num(c, "totalDeltaPercent") is not { } total || Num(c, "minTotalDeltaPercent") is not { } minTotal || total < minTotal || total < 5
                    || Num(c, "percentPer1000Credits") is not { } rate || rate <= 0) return "calibration";
                if (Num(w, "remainingCredits") is not { } credits || credits < 0) return "remainingCredits";
                var expectedCredits = remaining / rate * 1000;
                if (Math.Abs(credits - expectedCredits) > Math.Max(0.5, 0.03 * expectedCredits)) return "remainingCredits";
                if (reached && (credits != 0 || (outlook.ValueKind == JsonValueKind.Array && outlook.GetArrayLength() > 0))) return "limitReached";
                if (Num(w, "explainedPercent") is not { } explained || Num(w, "notFromThisComputerPercent") is not { } unexplained
                    || explained < 0 || unexplained < 0 || Math.Abs(explained + unexplained - used) > 0.1) return "split";
                if (shares.ValueKind == JsonValueKind.Array)
                    foreach (var s in shares.EnumerateArray()) if (s.ValueKind == JsonValueKind.Object && Num(s, "percent") is { } p && (p < 0 || p > 100)) return "share";
                if (outlook.ValueKind == JsonValueKind.Array)
                    foreach (var t in outlook.EnumerateArray()) if (t.ValueKind == JsonValueKind.Object && (Num(t, "turnsLeft") is { } turns && turns < 0 || Num(t, "tokensLeft") is { } tokensLeft && tokensLeft < 0)) return "outlook";
            }
            else
            {
                var hasNumber = (string key) => w.TryGetProperty(key, out var v) && v.ValueKind != JsonValueKind.Null;
                if (hasNumber("remainingCredits") || hasNumber("explainedPercent") || hasNumber("notFromThisComputerPercent")
                    || (outlook.ValueKind == JsonValueKind.Array && outlook.GetArrayLength() > 0)) return "conversion";
                if (shares.ValueKind == JsonValueKind.Array)
                    foreach (var s in shares.EnumerateArray()) if (s.ValueKind == JsonValueKind.Object && s.TryGetProperty("percent", out var p) && p.ValueKind != JsonValueKind.Null) return "conversion";
            }
        }
        return null;
    }

    /// <summary>A model id as the section shows it: the placeholders of the block are named in the interface language.</summary>
    internal static string ModelLabel(string id, Loc loc) => id switch { "other" => loc["budget.otherModel"], "unknown" => loc["budget.unknownModel"], _ => id };

    /// <summary>Whether a model id of the block is public (QP-A-4): <c>unknown</c>, <c>other</c> or the shape of an OpenAI rate-card model, the same rule as the Swift <c>ModelIdentity.isPublicOrPlaceholder</c>.</summary>
    public static bool PublicModel(string? id, string? display) =>
        id is not null && (id is "unknown" or "other" || PublicShape.IsMatch(id) && id.Length <= 40) && display == PublicDisplay(id);

    static readonly System.Text.RegularExpressions.Regex PublicShape = new(@"^gpt-\d{1,2}(-\d{1,2})?(-(astra|sol|terra|luna|codex)(-(mini|nano|pro|max|spark|preview|turbo|latest))?)?$", System.Text.RegularExpressions.RegexOptions.CultureInvariant);

    static string? PublicDisplay(string id)
    {
        if (id is "unknown" or "other") return null;
        var parts = id.Split('-');
        return parts.Length >= 3 && parts[0] == "gpt" && int.TryParse(parts[1], out _) && int.TryParse(parts[2], out _)
            ? "gpt-" + parts[1] + "." + parts[2] + (parts.Length > 3 ? "-" + string.Join("-", parts[3..]) : "") : id;
    }

    // The model id as the logs name it (displayName), else the canonical id.
    static string? Name(JsonElement o) => Str(o, "displayName") is { Length: > 0 } shown ? shown : Str(o, "model") is { Length: > 0 } model ? model : null;
    static string? Str(JsonElement o, string name) => o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
    static bool Bool(JsonElement o, string name) => o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
    static double? Num(JsonElement o, string name) =>
        o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) && double.IsFinite(d) ? d : null;
}

/// <summary>A line of the section: a name, an optional bar (0..100) and the text beside it.</summary>
public sealed record BudgetRow(string Name, double? Percent, string Detail);

/// <summary>What the section shows for one window, in the person's language.</summary>
public sealed record BudgetWindowView(string Id, string Title, string EstimateLabel, string? NotEnough, IReadOnlyList<BudgetRow> Used, BudgetRow? Unexplained,
                                      string? Left, IReadOnlyList<BudgetRow> Outlook, string Calibration, IReadOnlyList<string> Notes)
{
    /// <summary>The window as plain lines (card tooltip): title and the estimate label first; only that and one line when there is not enough data.</summary>
    public IReadOnlyList<string> Lines(string usedByModel)
    {
        var lines = new List<string> { Title + " · " + EstimateLabel };
        if (NotEnough is not null) { lines.Add(NotEnough); return lines; }
        if (Used.Count > 0 || Unexplained is not null)
        {
            lines.Add(usedByModel);
            foreach (var r in Used.Concat(Unexplained is null ? [] : [Unexplained])) lines.Add("  " + r.Name + "  " + r.Detail);
        }
        if (Left is not null) lines.Add(Left);
        foreach (var r in Outlook) lines.Add("  " + r.Name + "  " + r.Detail);
        lines.Add(Calibration);
        lines.AddRange(Notes);
        return lines;
    }
}

public sealed record BudgetSection(string Title, string UsedByModel, IReadOnlyList<BudgetWindowView> Windows, string Rates)
{
    /// <summary>The plain text of one window followed by the rates line (the card's tooltip), or null when there is no such window.</summary>
    public string? Text(string windowId) =>
        Windows.FirstOrDefault(w => w.Id == windowId) is { } w ? string.Join("\n", w.Lines(UsedByModel).Append(Rates)) : null;

    /// <summary>Null when there is nothing to show (no block, an unavailable one, no Codex window).</summary>
    public static BudgetSection? Build(BudgetStatus? status, Loc loc, double? now = null)
    {
        // A window past its reset time is not shown (its split belongs to the cycle that ended).
        var current = status?.Windows.Where(w => now is not { } t || w.ResetsAt is not { } reset || reset > t).ToList();
        if (status is null || current is null || current.Count == 0) return null;
        var windows = current.OrderBy(w => w.Id == "codex:primary" ? 0 : 1).Select(w => BuildWindow(status, w, loc)).ToList();
        return new BudgetSection(loc["budget.title"], loc["budget.usedByModel"], windows, loc.Format("budget.rates", status.ReadAt));
    }

    /// <summary>The language's number conventions (decimal comma in es, fr, de, pt-BR, it, as on macOS); invariant when the runtime has no such culture.</summary>
    static CultureInfo Culture(Loc loc)
    {
        try { return CultureInfo.GetCultureInfo(loc.Language); } catch (CultureNotFoundException) { return CultureInfo.InvariantCulture; }
    }

    static string Percent(double v, Loc loc) => v.ToString(v >= 10 || v == 0 ? "0" : "0.0", Culture(loc)) + "%";

    static string Compact(double n, Loc loc)
    {
        var abs = Math.Abs(n);
        (double div, string unit) = abs >= 1e12 ? (1e12, "T") : abs >= 1e9 ? (1e9, "B") : abs >= 1e6 ? (1e6, "M") : abs >= 1e3 ? (1e3, "K") : (1, "");
        return div == 1 ? Math.Round(n).ToString("0", Culture(loc)) : (n / div).ToString("0.0", Culture(loc)) + unit;
    }

    static string Credits(double v, Loc loc) => v >= 1000 ? Compact(v, loc) : v.ToString(v >= 10 ? "0" : v >= 1 ? "0.0" : "0.00", Culture(loc));

    /// <summary>"2d 3h", "4h 10m", "12m": the same units as the reset countdown.</summary>
    static string Age(double seconds, Loc loc)
    {
        var minutes = (long)Math.Floor(Math.Max(0, Math.Min(seconds, 1e9)) / 60);
        var days = minutes / 1440;
        var hours = minutes % 1440 / 60;
        if (days > 0) return loc.Format("time.dh", days, hours);
        if (hours > 0) return loc.Format("time.hm", hours, minutes % 60);
        return loc.Format("time.m", Math.Max(1, minutes));
    }

    static BudgetWindowView BuildWindow(BudgetStatus status, BudgetWindowInfo w, Loc loc)
    {
        var title = loc[w.Window == "weekly" ? "budget.window.weekly" : "budget.window.5h"];
        var estimate = loc["budget.estimate"];
        // A window at its limit has nothing left to convert: it says so, with no credits, turns or "not enough data".
        if (w.LimitReached) return new BudgetWindowView(w.Id, title, estimate, null, [], null, loc["budget.limitReached"], [], "", []);
        if (!w.Converted || w.RemainingPercent is not { } left || w.RemainingCredits is not { } credits)
            return new BudgetWindowView(w.Id, title, estimate, loc.Format("budget.notEnough", w.CalibrationSamples, w.CalibrationNeeded), [], null, null, [], "", []);
        var used = w.ByModel.Where(s => s.Percent is > 0).OrderByDescending(s => s.Percent)
            .Select(s => new BudgetRow(BudgetParser.ModelLabel(s.Name, loc), Math.Clamp(s.Percent!.Value, 0, 100), Percent(s.Percent.Value, loc))).ToList();
        var unexplained = w.UnexplainedPercent is { } u ? new BudgetRow(loc["budget.unexplained"], Math.Clamp(u, 0, 100), Percent(u, loc)) : null;
        var outlook = w.Outlook.Select(o =>
        {
            var parts = new List<string> { loc.Format(o.TurnsLeft == 1 ? "budget.turnsOne" : "budget.turns", Compact(o.TurnsLeft, loc)) };
            if (o.TokensLeft is { } t) parts.Add(loc.Format(Compact(t, loc) == "1" ? "budget.tokensOne" : "budget.tokens", Compact(t, loc)));
            return new BudgetRow(BudgetParser.ModelLabel(o.Name, loc), null, string.Join(" · ", parts));
        }).ToList();
        var calibration = w.CalibrationAgeSeconds is { } age ? loc.Format("budget.calibration", w.CalibrationSamples, Age(age, loc)) : loc.Format("budget.calibrationNoAge", w.CalibrationSamples);
        var notes = new List<string>();
        foreach (var code in w.Notes)
        {
            switch (code)
            {
                case "roughCalibration": notes.Add(loc["budget.note.rough"]); break;
                case "assumedRate": notes.Add(loc["budget.note.assumed"]); break;
                case "fastTier": notes.Add(loc["budget.note.fast"]); break;
                case "scaledToUsed": notes.Add(loc["budget.note.scaled"]); break;
                case "unratedModels": notes.Add(loc["budget.note.unrated"]); break;
                case "staleCalibration": if (w.CalibrationAgeSeconds is { } a) notes.Add(loc.Format("budget.note.staleCalibration", Age(a, loc))); break;
                case "calibrationBehindTokens": notes.Add(loc["budget.note.behind"]); break;
                case "partialAccountWindow": notes.Add(loc["budget.note.partial"]); break;
                case "staleReading": if (w.ReadingAgeSeconds is { } r) notes.Add(loc.Format("budget.note.staleReading", Age(r, loc))); break;
                case "tokenHistoryBehind":
                    notes.Add(status.NewestTokenAt is { } newest && w.ObservedAt is { } at ? loc.Format("budget.note.tokensBehind", Age(at - newest, loc)) : loc["budget.note.noTokens"]);
                    break;
            }
        }
        var leftLine = w.LimitReached ? loc["budget.limitReached"] : loc.Format("budget.left", Percent(left, loc), Credits(credits, loc));
        return new BudgetWindowView(w.Id, title, estimate, null, used, unexplained, leftLine, w.LimitReached ? [] : outlook, calibration, notes);
    }
}
