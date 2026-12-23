namespace QuotaPilotTray.Core;

public enum CompanionShareKind { Reset, Status }

/// <summary>
/// What is written on the companion's share image. Pure: the renderer draws exactly these strings, so this is also the privacy boundary. The same rules and test
/// cases as the macOS app (<c>Sources/UsageCore/CompanionShare.swift</c>).
/// The text model is built from a <see cref="CompanionState"/> and the interface language only, and uses nothing but:
///  - the agent's fixed display name ("Codex", "Claude", ...), taken from the window id's agent, never from the window's own name (which can carry a model name or an
///    account) or the plan;
///  - the window length as a short tag ("5h", "wk") and the share left as a whole percent;
///  - the app's wordmark and its public repository address.
/// No account e-mail or id, plan id, path, token count, model name or project name can reach the image.
/// </summary>
public sealed record CompanionShareContent(CompanionMood Mood, CompanionShareKind Kind, string Headline, string WindowTag, string Pill, string Wordmark, string Address,
                                           string AccessibilityLabel)
{
    public const string WordmarkText = "Coderation";
    /// <summary>The public repository without the scheme (the address the app's own menu opens).</summary>
    public const string RepositoryAddress = "github.com/dwagwd/coderation";

    /// <summary>Every string the renderer draws (the privacy test checks these).</summary>
    public IReadOnlyList<string> Strings => new[] { Headline, Pill, Wordmark, Address }.Where(s => s.Length > 0).ToList();

    /// <summary>Space-separated words of a headline, an agent's name counting as one ("Grok Build の週間使用枠…" is unspaced text like
    /// "Codex の週間使用枠…"; the Swift renderer does the same).</summary>
    public static int WordCount(string text)
    {
        foreach (var name in AgentCatalog.Names.Values.Where(n => n.Contains(' ')).OrderByDescending(n => n.Length))
            text = text.Replace(name, name.Replace(" ", ""), StringComparison.Ordinal);
        return text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length;
    }

    /// <summary>True for text in a script that separates words with spaces and has three or more of them: only such a headline may wrap before it has
    /// been shrunk to its smallest size. Chinese and Japanese (any kana or ideograph) never count, whatever spaces stand around a colon or a name.</summary>
    public static bool IsSpaced(string text) =>
        !text.Any(c => c is (>= '\u3040' and <= '\u30FF') or (>= '\u3400' and <= '\u4DBF') or (>= '\u4E00' and <= '\u9FFF')) && WordCount(text) >= 3;

    /// <summary>Fixed display names of the agents (never a window's own, free-text name); empty for an id of no known agent.</summary>
    public static string AgentName(string? windowId)
    {
        var id = windowId is null ? "" : CompanionAgents.AgentId(windowId);
        return AgentCatalog.Names.TryGetValue(id, out var name) ? name : "";
    }

    /// <summary>The content for <paramref name="state"/>; null when there is nothing to share (no fresh reading: <c>unknown</c>, or a model-only bucket or Grok's session usage).
    /// A celebrating state is a reset; every other mood is the on-demand status.</summary>
    public static CompanionShareContent? Make(CompanionState state, Loc loc)
    {
        if (state.Mood == CompanionMood.Unknown) return null;
        // Model-only Codex buckets (Spark and the like) and Grok's session usage are not the agent's main limit: a card that says "Codex" would overstate them,
        // and their own names are never used. Nothing is offered for them.
        if (state.WindowId is { } id && !CompanionAgents.DecidesHeadroom(id)) return null;
        var agent = AgentName(state.WindowId);
        var tag = Companion.WindowTag(state.WindowDurationMins, loc);
        string headline;
        CompanionShareKind kind;
        if (state.Mood == CompanionMood.Celebrating)
        {
            kind = CompanionShareKind.Reset;
            var window = QuotaResetWindowKind.From(state.WindowDurationMins);
            headline = window.Kind switch
            {
                "weekly" => loc["share.reset.weekly"],
                "hours" => loc["share.reset.hours"].Replace("{hours}", window.Hours.ToString(System.Globalization.CultureInfo.InvariantCulture)),
                _ => loc["share.reset.generic"],
            };
        }
        else
        {
            kind = CompanionShareKind.Status;
            var left = state.LeftPercent is { } l ? ((int)l).ToString(System.Globalization.CultureInfo.InvariantCulture) : "";
            headline = loc[state.Mood == CompanionMood.Grounded ? "share.limit" : "share.left"].Replace("{left}", left);
        }
        headline = headline.Replace("{agent}", agent).Replace("{window}", tag).Replace("  ", " ").Trim();
        return new CompanionShareContent(state.Mood, kind, headline, tag, kind == CompanionShareKind.Reset ? loc["share.pill.reset"] : "", WordmarkText, RepositoryAddress,
                                         loc["share.alt"].Replace("{headline}", headline));
    }
}

/// <summary>When the small share offer is shown next to Pilot: once per reset seen, only while Pilot is shown, only when the setting is on, not while asleep, only while the
/// mood is celebrating and there is something to share.</summary>
public static class CompanionShareOffer
{
    public static bool ShouldShow(bool pending, bool enabled, bool pilotShown, bool sleeping, CompanionState state, Loc loc) =>
        pending && enabled && pilotShown && !sleeping && state.Mood == CompanionMood.Celebrating && CompanionShareContent.Make(state, loc) is not null;

    /// <summary>The offer goes away when the celebration is over.</summary>
    public static bool ShouldHide(CompanionState state) => state.Mood != CompanionMood.Celebrating;
}

/// <summary>Whether to offer the companion: only to a new install, once. An install is new when nothing of an earlier run is stored (no saved settings, no version of a
/// previous run). Existing users keep it off until they turn it on. The tray has no first-run dialog, so <c>consentAsked</c> is only for the tests that mirror Swift.</summary>
public static class CompanionOffer
{
    public static bool IsNewInstall(bool hasSavedSettings, bool consentAsked, string? lastRunVersion) =>
        !hasSavedSettings && !consentAsked && string.IsNullOrEmpty(lastRunVersion);

    public static bool ShouldOffer(bool isNewInstall, bool alreadyOffered) => isNewInstall && !alreadyOffered;
}

public readonly record struct CompanionScreen(string Key, PixelArea Area);

/// <summary>Where the companion window goes: one remembered spot per screen (relative to that screen's working area, in pixels), the screen it was last on first, then any
/// screen with a remembered spot, else the lower-right corner of the first screen; always moved fully onto a visible screen. Mirrors <c>CompanionPlacement</c> of the
/// macOS app with the tray's y-down pixels.</summary>
public static class CompanionPlacement
{
    /// <summary>The gap to the screen edge, in device-independent points.</summary>
    public const double Margin = 24;

    /// <summary>The lower-right corner of the working area. <paramref name="reserveRight"/> keeps clear of the card, which also sits in that corner.</summary>
    public static (int X, int Y) DefaultSpot(PixelArea area, int size, int margin, int reserveRight = 0) =>
        (area.Right - size - margin - reserveRight, area.Bottom - size - margin);

    /// <summary>The screen that holds most of the window, and the window's origin relative to that screen's working area.</summary>
    public static (string Key, double X, double Y)? Record(int x, int y, int size, IReadOnlyList<CompanionScreen> screens)
    {
        if (screens.Count == 0) return null;
        var screen = screens[0];
        long best = -1;
        foreach (var s in screens)
        {
            var overlap = s.Area.IntersectionWith(x, y, size, size);
            if (overlap > best) { best = overlap; screen = s; }
        }
        return (screen.Key, x - screen.Area.X, y - screen.Area.Y);
    }

    static PixelArea? FirstArea(IReadOnlyList<CompanionScreen> screens) => screens.Count > 0 ? screens[0].Area : null;

    /// <summary>Where the window goes when it opens: the remembered spot of the last screen (or any screen with one), else the default; pulled fully onto a screen.</summary>
    public static (int X, int Y) Frame(int size, IReadOnlyDictionary<string, double[]> saved, string? lastScreen, IReadOnlyList<CompanionScreen> screens, int margin, int reserveRight = 0)
    {
        if (screens.Count == 0) return (0, 0);
        CompanionScreen? chosen = null;
        foreach (var candidate in screens)
            if (candidate.Key == lastScreen && Usable(saved, candidate.Key)) { chosen = candidate; break; }
        if (chosen is null)
            foreach (var candidate in screens)
                if (Usable(saved, candidate.Key)) { chosen = candidate; break; }
        int x, y;
        if (chosen is { } screen) { x = screen.Area.X + (int)Math.Round(saved[screen.Key][0]); y = screen.Area.Y + (int)Math.Round(saved[screen.Key][1]); }
        else (x, y) = DefaultSpot(screens[0].Area, size, margin, reserveRight);
        return CardPlacement.Clamp(x, y, size, size, screens.Select(s => s.Area).ToList(), FirstArea(screens));
    }

    static bool Usable(IReadOnlyDictionary<string, double[]> saved, string key) =>
        saved.TryGetValue(key, out var v) && v.Length >= 2 && double.IsFinite(v[0]) && double.IsFinite(v[1]) && Math.Abs(v[0]) < 100000 && Math.Abs(v[1]) < 100000;

    /// <summary>Where a dragged window settles when it is let go: fully on the visible screen it is mostly on.</summary>
    public static (int X, int Y) Dropped(int x, int y, int size, IReadOnlyList<CompanionScreen> screens) =>
        screens.Count == 0 ? (x, y) : CardPlacement.Clamp(x, y, size, size, screens.Select(s => s.Area).ToList(), FirstArea(screens));

    /// <summary>A size change keeps the window's centre, then keeps it on screen.</summary>
    public static (int X, int Y) Resized(int x, int y, int oldSize, int newSize, IReadOnlyList<CompanionScreen> screens)
    {
        var nx = x + (oldSize - newSize) / 2;
        var ny = y + (oldSize - newSize) / 2;
        return screens.Count == 0 ? (nx, ny) : CardPlacement.Clamp(nx, ny, newSize, newSize, screens.Select(s => s.Area).ToList(), FirstArea(screens));
    }

    /// <summary>Remembered spots as stored: screen key -> [x, y, last used]. A damaged entry (too short, not finite, absurd) is dropped, and the table keeps at most
    /// <paramref name="limit"/> screens (the least recently used are forgotten; an entry without a time reads as never used).</summary>
    public static Dictionary<string, double[]> Sanitize(IReadOnlyDictionary<string, double[]>? stored, int limit = 8)
    {
        var result = new Dictionary<string, double[]>();
        if (stored is null) return result;
        static double Used(double[] v) => v.Length > 2 && double.IsFinite(v[2]) ? v[2] : 0;
        foreach (var (key, value) in stored.Where(kv => !string.IsNullOrEmpty(kv.Key) && kv.Value is not null && Usable(stored, kv.Key))
                                           .OrderByDescending(kv => Used(kv.Value)).ThenBy(kv => kv.Key, StringComparer.Ordinal).Take(Math.Max(1, limit)))
            result[key] = [value[0], value[1], Used(value)];
        return result;
    }

    /// <summary>Stores the spot for <paramref name="key"/> with its last-used time; beyond <paramref name="limit"/> screens the least recently used other screen is forgotten.</summary>
    public static Dictionary<string, double[]> Remember(IReadOnlyDictionary<string, double[]> stored, string key, double x, double y, double now, int limit = 8)
    {
        var next = Sanitize(stored, int.MaxValue);
        next[key] = [x, y, now];
        while (next.Count > Math.Max(1, limit))
        {
            var oldest = next.Where(kv => kv.Key != key)
                             .OrderBy(kv => kv.Value.Length > 2 ? kv.Value[2] : 0).ThenBy(kv => kv.Key, StringComparer.Ordinal)
                             .Select(kv => kv.Key).FirstOrDefault();
            if (oldest is null) break;
            next.Remove(oldest);
        }
        return next;
    }

    /// <summary>Where the small share offer goes: above Pilot with the right edges aligned, below it when there is no room above, always inside the screen.</summary>
    public static (int X, int Y) OfferSpot(int width, int height, int pilotX, int pilotY, int pilotSize, PixelArea screen, int gap = 6, int edge = 4)
    {
        var y = pilotY - height - gap;
        if (y < screen.Y) y = pilotY + pilotSize + gap;
        var x = Math.Min(Math.Max(pilotX + pilotSize - width, screen.X + edge), screen.Right - width - edge);
        y = Math.Min(Math.Max(y, screen.Y + edge), screen.Bottom - height - edge);
        return (x, y);
    }

    /// <summary>Keys for the connected screens: size and scale, with a number when two screens look alike (the system gives no stable id).</summary>
    public static IReadOnlyList<string> ScreenKeys(IReadOnlyList<(int Width, int Height, double Scale)> screens)
    {
        var seen = new Dictionary<string, int>();
        var keys = new List<string>();
        foreach (var (width, height, scale) in screens)
        {
            var key = string.Create(System.Globalization.CultureInfo.InvariantCulture, $"{width}x{height}@{scale:0.##}");
            seen[key] = seen.TryGetValue(key, out var n) ? n + 1 : 1;
            keys.Add(seen[key] == 1 ? key : key + "#" + seen[key]);
        }
        return keys;
    }
}

/// <summary>The two shapes of the share image: a 1200 x 630 social card and a 1080 x 1080 square.</summary>
public enum CompanionShareFormat { Wide, Square }

public static class CompanionShareFormats
{
    public static int Width(CompanionShareFormat format) => format == CompanionShareFormat.Wide ? 1200 : 1080;
    public static int Height(CompanionShareFormat format) => format == CompanionShareFormat.Wide ? 630 : 1080;
}
