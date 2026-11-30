using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class CardDragTests
{
    static readonly DateTime T0 = new(2026, 11, 30, 12, 0, 0, DateTimeKind.Utc);
    static DateTime At(double ms) => T0.AddMilliseconds(ms);

    [Fact]
    public void WindowsDragIsPendingUntilTheLoopStartsAndEndsOnlyWhenItExits()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: true);
        Assert.True(d.Active);
        Assert.False(d.Moving);
        Assert.False(d.OnMoved(At(10), placing: false));      // before the loop: not the person's move
        d.LoopEntered(At(50));
        Assert.True(d.OnMoved(At(60), placing: false));
        Assert.False(d.OnMoved(At(70), placing: true));       // our own placement is never the person's
        // A long drag with no pointer events and no timeout: only the loop's exit ends it.
        Assert.Equal(CardDragState.TickResult.None, d.Tick(At(60_000)));
        Assert.False(d.OnPointerEvent(At(60_000)));
        Assert.True(d.Active);
        Assert.True(d.End());
        Assert.False(d.Active);
        Assert.False(d.OnMoved(At(60_100), placing: false));
    }

    [Fact]
    public void WindowsLoopThatNeverStartsIsGivenUp()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: true);
        Assert.Equal(CardDragState.TickResult.None, d.Tick(At(2_000)));
        Assert.Equal(CardDragState.TickResult.Ended, d.Tick(At(3_000)));
        Assert.False(d.Active);
    }

    [Fact]
    public void AMoveLoopTheCardDidNotStartIsStillADrag()
    {
        var d = new CardDragState();
        d.LoopEntered(At(0));                                  // Alt+Space, Move
        Assert.True(d.OnMoved(At(5), placing: false));
        Assert.True(d.End());
    }

    [Fact]
    public void PassiveDragGoesQuietAfterQuietPeriodAndMovesKeepItAlive()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        Assert.True(d.Moving);
        Assert.True(d.OnMoved(At(1_000), placing: false));
        Assert.Equal(CardDragState.TickResult.None, d.Tick(At(2_400)));   // 1.4 s since the last move
        Assert.True(d.OnMoved(At(2_400), placing: false));
        Assert.Equal(CardDragState.TickResult.None, d.Tick(At(3_800)));
        Assert.Equal(CardDragState.TickResult.WentQuiet, d.Tick(At(3_900)));   // 1.5 s quiet: only "probably over"
        Assert.True(d.Active); Assert.True(d.Quiet);            // placements stay held
        Assert.Equal(CardDragState.TickResult.None, d.Tick(At(10_000)));
        Assert.Equal(CardDragState.TickResult.Ended, d.Tick(At(3_900 + 30_000)));   // long silence: over for good
        Assert.False(d.Active);
    }

    [Fact]
    public void ADragThatPausedKeepsGoingWhenTheWindowMovesAgain()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        d.OnMoved(At(500), placing: false);
        Assert.Equal(CardDragState.TickResult.WentQuiet, d.Tick(At(2_100)));   // a 1.6 s pause with the button held
        d.Queue(new PlacementRequest(false, 0));                                // held, not applied
        Assert.True(d.OnMoved(At(5_000), placing: false));                      // the person moves on: that move counts
        Assert.True(d.Moving); Assert.False(d.Quiet);
        Assert.False(d.OnMoved(At(5_100), placing: true));                      // our own placement still never counts
        Assert.True(d.OnPointerEvent(At(6_000)));                               // the drop is confirmed by the pointer
        Assert.False(d.Active);
        Assert.Equal(new PlacementRequest(false, 0), d.TakeQueued());
    }

    [Fact]
    public void AQuietDragIsConfirmedByAPointerEvent()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        d.OnMoved(At(500), placing: false);
        Assert.Equal(CardDragState.TickResult.WentQuiet, d.Tick(At(2_100)));
        Assert.True(d.OnPointerEvent(At(2_200)));
        Assert.False(d.Active);
    }

    [Fact]
    public void PassiveDragNeverStaysSetForever()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);                      // the window manager never moves it
        Assert.Equal(CardDragState.TickResult.WentQuiet, d.Tick(At(1_500)));
        Assert.Equal(CardDragState.TickResult.Ended, d.Tick(At(1_500 + 30_000)));
        Assert.False(d.Active);
    }

    [Fact]
    public void PointerEventEndsPassiveDragOnlyOutsideTheGuardTime()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        Assert.False(d.OnPointerEvent(At(100)));                // stray event while the manager takes over
        Assert.True(d.Active);
        d.OnMoved(At(500), placing: false);
        Assert.False(d.OnPointerEvent(At(600)));
        Assert.True(d.OnPointerEvent(At(800)));                 // the release/enter after the drop
        Assert.False(d.Active);
    }

    [Fact]
    public void HideEndsTheDragAndForgetsHeldBackPlacement()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        d.Queue(new PlacementRequest(false, 0));
        Assert.True(d.End());
        d.ClearQueued();
        Assert.Null(d.TakeQueued());
        Assert.False(d.End());                                  // already over
    }

    [Fact]
    public void LatestPlacementIsKeptAndAppliedOnceAfterTheDrag()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: true);
        d.LoopEntered(At(10));
        d.Queue(new PlacementRequest(false, 0));
        d.Queue(new PlacementRequest(true, 300));
        Assert.Equal(new PlacementRequest(true, 300), d.TakeQueued());
        Assert.Null(d.TakeQueued());                            // taken exactly once
    }

    [Fact]
    public void TwoWidthChangesKeepTheFirstWidthForTheRightEdge()
    {
        var d = new CardDragState();
        d.Begin(At(0), nativeLoop: false);
        d.Queue(new PlacementRequest(true, 300));
        d.Queue(new PlacementRequest(true, 360));
        Assert.Equal(new PlacementRequest(true, 300), d.TakeQueued());
    }

    [Fact]
    public void FullPlacementAfterWidthChangeReplacesIt()
    {
        var d = new CardDragState();
        d.Queue(new PlacementRequest(true, 300));
        d.Queue(new PlacementRequest(false, 0));
        Assert.Equal(new PlacementRequest(false, 0), d.TakeQueued());
    }

    [Fact]
    public void SavedPositionIsClampedWithOneScaleForWidthAndHeight()
    {
        // A card of 300 x 100 DIPs saved on a 2x screen (pixels 0..2000 x 0..1000): 600 x 200 px.
        var areas = new List<PixelArea> { new(0, 0, 2000, 1000), new(2000, 0, 1000, 600) };
        // Bottom edge: y + 200 must fit in 1000, so y is pulled to 800. A mix of 1x height (100) would leave 900 and push the bottom off-screen.
        var (x, y) = CardPlacement.ClampSaved(1000, 950, 300, 100, targetScale: 2, areas);
        Assert.Equal((1000, 800), (x, y));
        // Right edge: x + 600 <= 2000 -> 1400 (a 1x width of 300 would leave it at 1500).
        (x, y) = CardPlacement.ClampSaved(1500, 100, 300, 100, targetScale: 2, areas);
        Assert.Equal((1400, 100), (x, y));
        // The same spot on the 1x second screen uses 1x for both: 300 x 100 px.
        (x, y) = CardPlacement.ClampSaved(2900, 590, 300, 100, targetScale: 1, areas);
        Assert.Equal((2700, 500), (x, y));
    }
}
