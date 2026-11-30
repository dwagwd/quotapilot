using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Threading;
using Avalonia.VisualTree;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The drag as the window drives it: what is saved, how often, and what is never placed under the person's hand.</summary>
public class CardWindowDragTests
{
    const uint EnterSizeMove = 0x0231, ExitSizeMove = 0x0232;

    static (CardWindow Window, List<PixelPoint> Saved) Shown(bool overlay)
    {
        var w = new CardWindow(En);
        var saved = new List<PixelPoint>();
        w.Moved += saved.Add;
        w.SetOverlay(overlay, new PixelPoint(100, 100));
        w.SetModel(CardModel.Loading(En));
        w.Present();
        return (w, saved);
    }

    static void Move(CardWindow w, int x, int y) { w.Position = new PixelPoint(x, y); w.OnPositionChanged(w.Position); }

    [AvaloniaFact]
    public void APauseMidDragSavesTheSpotButNeverPlacesThenTheDropIsSaved()
    {
        var (w, saved) = Shown(overlay: true);
        w.BeginDragForTest(nativeLoop: false);
        Move(w, 300, 300);
        // More than 1.5 s without a move while the button is still held.
        w.OnDragTick(DateTime.UtcNow.AddSeconds(2));
        Assert.True(w.DragState.Quiet);
        Assert.Equal([new PixelPoint(300, 300)], saved);
        // A width change asked for meanwhile would keep the right edge: it is dropped, and the card does not move.
        w.SetModel(CardModel.Loading(En).WithOptions(new CardOptions { Style = "compact" }));
        Dispatcher.UIThread.RunJobs();
        Assert.Equal(new PixelPoint(300, 300), w.Position);
        // The person moves on: that move resumes the drag and the real drop is saved.
        Move(w, 450, 420);
        Assert.True(w.DragState.Moving);
        w.PointerEventForTest(DateTime.UtcNow.AddSeconds(1));
        Assert.False(w.DragState.Active);
        Assert.Equal([new PixelPoint(300, 300), new PixelPoint(450, 420)], saved);
        w.Close();
    }

    [AvaloniaFact]
    public void FinishingTheDragSavesExactlyOnceAndAClickWithoutAMoveSavesNothing()
    {
        var (w, saved) = Shown(overlay: true);
        w.BeginDragForTest(nativeLoop: true);
        Assert.Equal(IntPtr.Zero, w.HandleWindowMessage(EnterSizeMove));
        Move(w, 250, 260);
        w.HandleWindowMessage(ExitSizeMove);
        w.HandleWindowMessage(ExitSizeMove);               // a second exit message changes nothing
        Assert.Equal([new PixelPoint(250, 260)], saved);

        // A press and release without any move: no write to the settings file.
        w.BeginDragForTest(nativeLoop: true);
        w.HandleWindowMessage(EnterSizeMove);
        w.HandleWindowMessage(ExitSizeMove);
        Assert.Single(saved);
        w.Close();
    }

    [AvaloniaFact]
    public void PopupModeNeverSavesAPosition()
    {
        var (w, saved) = Shown(overlay: false);
        w.HandleWindowMessage(EnterSizeMove);
        Move(w, 500, 500);
        w.HandleWindowMessage(ExitSizeMove);
        Assert.Empty(saved);
        w.Close();
    }

    [AvaloniaFact]
    public void OnlyButtonsKeepTheirClicksInsteadOfDragging()
    {
        var button = new Button { Content = new TextBlock { Text = "x" } };
        var host = new Window { Content = button };
        host.Show();
        Dispatcher.UIThread.RunJobs();
        Assert.True(CardWindow.OnButton(button));
        var inner = button.GetVisualDescendants().OfType<TextBlock>().First();
        Assert.True(CardWindow.OnButton(inner));
        Assert.False(CardWindow.OnButton(new TextBlock()));
        Assert.False(CardWindow.OnButton(null));
        host.Close();
    }
}
