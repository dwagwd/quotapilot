using System.Globalization;

namespace QuotaPilotTray.Core;

/// <summary>"Show quota as: Used / Remaining". One setting, stored in the CLI's shared settings (<c>quotapilot config quota-display used|remaining</c>), applied the
/// same way to every agent and window. Only what is shown changes: the readings, the router, the history and the alerts (which fire on the used percentage and say
/// "used") keep their own meaning. The Swift core (<c>QuotaDisplay</c>) holds the same rules and the same test cases.</summary>
public enum QuotaDisplay { Used, Remaining }

public static class QuotaDisplayFormat
{
    /// <summary>What every version before this setting showed.</summary>
    public const QuotaDisplay Default = QuotaDisplay.Used;

    public static string Code(QuotaDisplay d) => d == QuotaDisplay.Remaining ? "remaining" : "used";

    /// <summary>"remaining" (any case) is remaining; anything else, including nothing, is the default.</summary>
    public static QuotaDisplay Parse(string? text) =>
        string.Equals(text?.Trim(), "remaining", StringComparison.OrdinalIgnoreCase) ? QuotaDisplay.Remaining : Default;

    /// <summary>The percentage to show for a window that is <paramref name="used"/> percent used: the used share, or what is left of 100. Clamped to 0..100.</summary>
    public static double Shown(QuotaDisplay d, double used)
    {
        var clamped = Math.Clamp(used, 0, 100);
        return d == QuotaDisplay.Used ? clamped : 100 - clamped;
    }

    /// <summary>A bar's fill (0..1) from the used fraction: the same share as the text, so a bar and its number always agree. An unknown reading (<paramref name="known"/> false) stays empty in both modes.</summary>
    public static double Fill(QuotaDisplay d, double usedFraction, bool known = true) =>
        !known ? 0 : d == QuotaDisplay.Used ? usedFraction : 1 - Math.Clamp(usedFraction, 0, 1);

    /// <summary>"61%" or "39%"; "—" for no number. <paramref name="estimate"/> puts "≈" in front (the Claude desktop estimate is approximate in either mode).
    /// <paramref name="isLong"/> adds the word ("39% left") in remaining mode, for places with no second number beside it; used mode never gets a word.</summary>
    public static string PercentText(QuotaDisplay d, double? used, Loc loc, bool estimate = false, bool isLong = false)
    {
        if (used is not { } u || double.IsNaN(u) || double.IsInfinity(u)) return "—";
        var number = (estimate ? "≈" : "") + Math.Round(Shown(d, u), MidpointRounding.AwayFromZero).ToString("0", CultureInfo.InvariantCulture) + "%";
        return d == QuotaDisplay.Remaining && isLong ? number + " " + loc["card.remaining"] : number;
    }
}
