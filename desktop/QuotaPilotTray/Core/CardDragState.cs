namespace QuotaPilotTray.Core;

/// <summary>A placement the card could not do because a drag was running; applied after the drag ends.</summary>
public readonly record struct PlacementRequest(bool KeepRight, int OldWidthPx);

/// <summary>
/// The lifecycle of one card drag, free of UI types and of the clock so it can be tested.
/// Two kinds exist because the platforms differ:
/// Windows runs a native move loop (BeginMoveDrag only posts it to the dispatcher, so the drag is Pending until
/// WM_ENTERSIZEMOVE and over at WM_EXITSIZEMOVE); X11/Wayland hand the move to the window manager and tell us nothing
/// at its end, so that drag is Passive: it ends on a quiet period without moves, on a later pointer event, or on hide.
/// While a drag is active the card must not be re-placed; the latest such request is kept and applied afterwards.
/// </summary>
public sealed class CardDragState
{
    public static readonly TimeSpan PendingTimeout = TimeSpan.FromSeconds(3);
    public static readonly TimeSpan QuietTimeout = TimeSpan.FromMilliseconds(1500);
    /// <summary>Pointer events this soon after the last activity may still belong to the start of the drag and are ignored.</summary>
    public static readonly TimeSpan PointerGuard = TimeSpan.FromMilliseconds(250);

    enum Phase { Idle, Pending, Moving }
    Phase phase;
    bool nativeLoop;
    DateTime lastActivity;
    PlacementRequest? queued;

    /// <summary>A drag was requested or is running: automatic placement must wait.</summary>
    public bool Active => phase != Phase.Idle;

    /// <summary>The window is really being moved by the person, so position changes are theirs.</summary>
    public bool Moving => phase == Phase.Moving;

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

    /// <summary>The window moved. True when the move belongs to the person (and not to our own placement).</summary>
    public bool OnMoved(DateTime now, bool placing)
    {
        if (phase != Phase.Moving || placing) return false;
        lastActivity = now;
        return true;
    }

    /// <summary>A pointer event reached the card. Ends a passive drag, unless it is too close to the drag's start or last move.</summary>
    public bool OnPointerEvent(DateTime now) => phase == Phase.Moving && !nativeLoop && now - lastActivity >= PointerGuard && End();

    /// <summary>Periodic check. Ends a drag that can no longer be reported: a loop that never started, or a passive drag gone quiet.</summary>
    public bool Tick(DateTime now) => phase switch
    {
        Phase.Pending => now - lastActivity >= PendingTimeout && End(),
        Phase.Moving when !nativeLoop => now - lastActivity >= QuietTimeout && End(),
        _ => false,
    };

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
