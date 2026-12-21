using System.Globalization;

namespace QuotaPilotTray.Core;

/// <summary>Pure data model for the Windows/Linux tray icon: bare integer text (or "!") and severity colour.</summary>
public sealed record TrayIconModel(string Text, Severity Severity)
{
    public static readonly TrayIconModel Error = new("!", Severity.Unknown);

    public static TrayIconModel? From(StatusSnapshot? snapshot, string pinned = "")
    {
        if (snapshot is null) return null;
        var (window, estimate) = Format.HeadlineWindow(snapshot, pinned);
        if (window is not null)
        {
            var used = window.LimitReached ? 100 : window.UsedPercent!.Value;
            return double.IsFinite(used) ? new TrayIconModel(FormatInt(snapshot.Display, used), Format.SeverityOf(window)) : null;
        }
        if (estimate is not null && double.IsFinite(estimate.UsedPercent))
            return new TrayIconModel(FormatInt(snapshot.Display, estimate.UsedPercent), Severity.Unknown);
        return null;
    }

    static string FormatInt(QuotaDisplay display, double used) =>
        Math.Round(QuotaDisplayFormat.Shown(display, used), MidpointRounding.AwayFromZero)
            .ToString("0", CultureInfo.InvariantCulture);
}
