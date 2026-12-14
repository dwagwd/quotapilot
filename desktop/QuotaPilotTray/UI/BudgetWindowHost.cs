using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// Owns the one "Budget by model" window. Opening again brings the open one forward with the newest reading; <see cref="Sync"/> (after every good refresh) redraws it
/// or, when the reading has no budget (another account, unavailable, a window past its reset), closes it, so an open window never keeps showing old figures.
/// The reference is dropped when the window closes.
/// </summary>
public sealed class BudgetWindowHost
{
    readonly Func<BudgetSection, BudgetWindow> make;
    public BudgetWindowHost(Func<BudgetSection, BudgetWindow> make) => this.make = make;

    /// <summary>The open window, or null.</summary>
    public BudgetWindow? Current { get; private set; }

    public void Open(BudgetSection section)
    {
        if (Current is { } open) { open.Update(section); open.Activate(); return; }
        var window = make(section);
        window.Closed += (_, _) => { if (ReferenceEquals(Current, window)) Current = null; };
        Current = window;
        window.Show();
    }

    /// <summary>Earliest reset still ahead of <paramref name="now"/> among the windows of a reading; null when none (nothing to expire).</summary>
    public static double? NextReset(BudgetStatus? status, double now)
    {
        double? best = null;
        foreach (var w in status?.Windows ?? [])
            if (w.ResetsAt is { } r && r > now && (best is null || r < best)) best = r;
        return best;
    }

    public void Sync(BudgetSection? section)
    {
        if (Current is not { } open) return;
        if (section is not null) { open.Update(section); return; }
        Current = null;
        open.Close();
    }
}
