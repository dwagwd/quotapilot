namespace QuotaPilotTray.Core;

/// <summary>A placement the card could not do because a drag was running; applied after the drag ends.</summary>
public readonly record struct PlacementRequest(bool KeepRight, int OldWidthPx);

/// <summary>
/// The lifecycle of one card drag, free of UI types and of the clock so it can be tested.
/// Two kinds exist because the platforms differ:
/// Windows runs a native move loop (BeginMoveDrag only posts it to the dispatcher, so the drag is Pending until
/// WM_ENTERSIZEMOVE and over at WM_EXITSIZEMOVE); X11/Wayland hand the move to the window manager and tell us nothing
/// at its end, so that drag is Passive: it ends on a quiet period without moves, on a later pointer event, or on hide.
/// A passive drag that goes quiet is only "probably over" (the person may be holding the button still): it becomes Quiet,
/// the spot is saved, but nothing is placed; a later move of the window resumes the drag, and only a pointer event over the
/// card (or a long silence) confirms the drop. While a drag is active the card must not be re-placed; the latest such request
/// is kept and applied after the drop is confirmed.
/// </summary>
public sealed class CardDragState
{
    public static readonly TimeSpan PendingTimeout = TimeSpan.FromSeconds(3);
    public static readonly TimeSpan QuietTimeout = TimeSpan.FromMilliseconds(1500);
    /// <summary>Pointer events this soon after the last activity may still belong to the start of the drag and are ignored.</summary>
    public static readonly TimeSpan PointerGuard = TimeSpan.FromMilliseconds(250);
    /// <summary>A Quiet drag that nothing confirmed or resumed for this long is over for good (held placements are then applied).</summary>
    public static readonly TimeSpan SettleTimeout = TimeSpan.FromSeconds(30);

    enum Phase { Idle, Pending, Moving, Quiet }

    /// <summary>What a periodic check found.</summary>
    public enum TickResult { None, WentQuiet, Ended }
    Phase phase;
    bool nativeLoop;
    DateTime lastActivity;
    PlacementRequest? queued;

    /// <summary>A drag was requested or is running (or only went quiet): automatic placement must wait.</summary>
    public bool Active => phase != Phase.Idle;

    /// <summary>The window is really being moved by the person, so position changes are theirs.</summary>
    public bool Moving => phase == Phase.Moving;

    /// <summary>A passive drag went quiet: the spot is saved, but the button may still be held.</summary>
    public bool Quiet => phase == Phase.Quiet;

    /// <summary>A press asked for a window move. <paramref name="nativeLoop"/>: Windows (modal loop reports its own start and end).</summary>
    public void Begin(DateTime now, bool nativeLoop)
    {
        this.nativeLoop = nativeLoop;
        phase = nativeLoop ? Phase.Pending : Phase.Moving;
        lastActivity = now;
    }

    /// <summary>WM_ENTERSIZEMOVE. Also covers a move the person started without us (Alt+Space).</summary>
    public void LoopEntered(DateTime now)
    {
        nativeLoop = true;
        phase = Phase.Moving;
        lastActivity = now;
    }

    /// <summary>
    /// The window moved. True when the move belongs to the person (and not to our own placement). A move after the drag went
    /// quiet means the button was still held: the drag resumes.
    /// </summary>
    public bool OnMoved(DateTime now, bool placing)
    {
        if (placing) return false;
        if (phase == Phase.Quiet) phase = Phase.Moving;
        if (phase != Phase.Moving) return false;
        lastActivity = now;
        return true;
    }

    /// <summary>A pointer event reached the card. Confirms the drop of a passive drag, unless it is too close to the drag's start or last move.</summary>
    public bool OnPointerEvent(DateTime now) => (phase == Phase.Moving || phase == Phase.Quiet) && !nativeLoop && now - lastActivity >= PointerGuard && End();

    /// <summary>
    /// Periodic check. A loop that never started and a Quiet drag nothing resumed end (<see cref="TickResult.Ended"/>); a passive drag
    /// without moves only goes Quiet, which saves the spot but never places the card.
    /// </summary>
    public TickResult Tick(DateTime now)
    {
        switch (phase)
        {
            case Phase.Pending when now - lastActivity >= PendingTimeout: End(); return TickResult.Ended;
            case Phase.Moving when !nativeLoop && now - lastActivity >= QuietTimeout: phase = Phase.Quiet; return TickResult.WentQuiet;
            case Phase.Quiet when now - lastActivity >= SettleTimeout: End(); return TickResult.Ended;
            default: return TickResult.None;
        }
    }

    /// <summary>The drag is over (loop exited, hide, close, ...). False when none was running.</summary>
    public bool End()
    {
        if (phase == Phase.Idle) return false;
        phase = Phase.Idle;
        return true;
    }

    /// <summary>
    /// Keeps a placement for after the drag; the latest request wins. A keep-the-right-edge request keeps the width the card
    /// had when the first such request came in, because that is the width the right edge belongs to.
    /// </summary>
    public void Queue(PlacementRequest next)
    {
        if (next.KeepRight && queued is { KeepRight: true } first) next = first;
        queued = next;
    }

    public PlacementRequest? TakeQueued()
    {
        var q = queued;
        queued = null;
        return q;
    }

    public void ClearQueued() => queued = null;
}
