using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Threading;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// Borderless card window. Two modes, as chosen by the "Always on top" menu item (macOS "pin"):
/// overlay (the default on macOS) keeps the card visible above other windows, draggable, with its position remembered;
/// popup (off) appears near the tray and hides when it loses focus.
/// </summary>
public sealed class CardWindow : Window
{
    DateTime hiddenAt = DateTime.MinValue;
    Loc loc;
    PixelPoint? remembered;
    readonly DispatcherTimer moveTimer = new() { Interval = TimeSpan.FromMilliseconds(400) };
    bool placing, dragging;
    /// <summary>Do not hide when focus is lost (the --show-card screenshot mode).</summary>
    public bool KeepOpen { get; set; }
    /// <summary>Overlay mode: always visible, topmost, draggable.</summary>
    public bool Overlay { get; private set; }
    public event Action? RefreshRequested;
    public event Action? CollapseRequested;
    /// <summary>The person dragged the card to a new place (screen pixels).</summary>
    public event Action<PixelPoint>? Moved;

    public CardWindow(Loc loc)
    {
        this.loc = loc;
        SizeToContent = SizeToContent.WidthAndHeight;
        CanResize = false;
        ShowInTaskbar = false;
        Topmost = true;
        SystemDecorations = SystemDecorations.None;
        // Rounded, translucent card as on macOS: the window itself is transparent and the card draws its own background.
        Background = Avalonia.Media.Brushes.Transparent;
        TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        // The macOS card uses the HUD material, which is dark in light and dark mode alike.
        RequestedThemeVariant = Avalonia.Styling.ThemeVariant.Dark;
        ShowActivated = true;
        Title = loc["app.name"];
        Deactivated += (_, _) => { if (IsVisible && !KeepOpen && !Overlay) { hiddenAt = DateTime.UtcNow; Hide(); } };
        // A press on the card background starts a drag (buttons handle their own presses first).
        PointerPressed += (_, e) =>
        {
            if (Overlay && !e.Handled && e.GetCurrentPoint(this).Properties.IsLeftButtonPressed)
            {
                // Only moves during a real drag are the person's; the OS also reports moves caused by our own placement.
                dragging = true;
                try { BeginMoveDrag(e); } catch (InvalidOperationException) { dragging = false; }
            }
        };
        PointerReleased += (_, _) => dragging = false;
        PointerCaptureLost += (_, _) => dragging = false;
        PositionChanged += (_, e) =>
        {
            if (placing || !dragging || !IsVisible || !Overlay) return;
            remembered = e.Point;
            moveTimer.Stop(); moveTimer.Start();
        };
        moveTimer.Tick += (_, _) =>
        {
            moveTimer.Stop();
            if (Overlay && remembered is { } p) Moved?.Invoke(p);
        };
    }

    CardModel? model;
    bool stale;

    /// <summary>Applies the Always on top choice. Overlay: the card stays; popup: it hides on focus loss.</summary>
    public void SetOverlay(bool on, PixelPoint? savedPosition)
    {
        var changed = Overlay != on;
        Overlay = on;
        ShowActivated = !on;
        Topmost = true;
        remembered = savedPosition ?? remembered;
        // Only a real change of mode moves the card; other setting changes must not make it jump.
        if (changed && on && IsVisible) Dispatcher.UIThread.Post(() => Place(keepRight: false), DispatcherPriority.Background);
    }

    /// <summary>A new interface language: the title and the next view use the new strings.</summary>
    public void SetLoc(Loc next)
    {
        loc = next;
        Title = next["app.name"];
        stale = true;
    }

    /// <summary>The view is rebuilt only while the card is showing; a hidden card builds it when it is next opened.</summary>
    public void SetModel(CardModel next)
    {
        var widthChanged = model is not null && model.Options.Width != next.Options.Width;
        model = next;
        if (IsVisible)
        {
            var sized = Bounds.Width > 0;
            var right = Position.X + (int)(Bounds.Width * RenderScaling);
            Rebuild();
            // A different width keeps the right edge where it was (macOS keeps the corner in place); not before the window has a size.
            if (widthChanged && sized) Dispatcher.UIThread.Post(() => Place(keepRight: true, right), DispatcherPriority.Background);
        }
        else stale = true;
    }

    void Rebuild()
    {
        stale = false;
        if (model is null) return;
        var view = new CardView(model, loc);
        view.RefreshRequested += () => RefreshRequested?.Invoke();
        view.CollapseRequested += () => CollapseRequested?.Invoke();
        Content = view;
    }

    /// <summary>Tray click: shows the card or hides it. (The click that deactivated a popup also hides it, so a click right after a hide must not reopen it.)</summary>
    public void Toggle()
    {
        if (IsVisible) { Hide(); return; }
        if (DateTime.UtcNow - hiddenAt < TimeSpan.FromMilliseconds(350)) return;
        Present();
    }

    /// <summary>Shows the card (overlay without taking focus, popup with focus near the tray).</summary>
    public void Present()
    {
        if (stale || Content is null) Rebuild();
        if (IsVisible) { if (!Overlay) Activate(); return; }
        // A saved position is applied before the window is shown so the OS's first position is never mistaken for it.
        if (Overlay && remembered is { } saved) { placing = true; Position = ClampedSaved(saved); placing = false; }
        Show();
        if (!Overlay) Activate();
        Dispatcher.UIThread.Post(() => Place(keepRight: false), DispatcherPriority.Background);
    }

    PixelPoint ClampedSaved(PixelPoint saved)
    {
        var scale = Screens.Primary?.Scaling ?? 1;
        var w = (int)Math.Ceiling((model?.Options.Width ?? CardView.CardWidth) * scale);
        var h = Bounds.Height > 0 ? (int)Math.Ceiling(Bounds.Height * RenderScaling) : (int)(160 * scale);
        var (x, y) = CardPlacement.Clamp(saved.X, saved.Y, w, h, Areas(), PrimaryArea());
        return new PixelPoint(x, y);
    }

    List<PixelArea> Areas() => Screens.All.Select(s => new PixelArea(s.WorkingArea.X, s.WorkingArea.Y, s.WorkingArea.Width, s.WorkingArea.Height)).ToList();
    PixelArea? PrimaryArea() => Screens.Primary is { } p ? new PixelArea(p.WorkingArea.X, p.WorkingArea.Y, p.WorkingArea.Width, p.WorkingArea.Height) : null;

    void Place(bool keepRight, int right = 0)
    {
        dragging = false;
        var areas = Areas();
        var primary = Screens.Primary ?? Screens.All.FirstOrDefault();
        if (primary is null || areas.Count == 0) return;
        var scale = RenderScaling;
        var w = (int)Math.Ceiling(Bounds.Width * scale);
        var h = (int)Math.Ceiling(Bounds.Height * scale);
        (int X, int Y) spot;
        if (keepRight) spot = CardPlacement.Clamp(right - w, Position.Y, w, h, areas, PrimaryArea());
        else if (Overlay && remembered is { } saved) spot = CardPlacement.Clamp(saved.X, saved.Y, w, h, areas, PrimaryArea());
        else
        {
            var a = primary.WorkingArea;
            spot = CardPlacement.DefaultSpot(new PixelArea(a.X, a.Y, a.Width, a.Height), w, h, (int)(12 * primary.Scaling));
        }
        placing = true;
        Position = new PixelPoint(spot.X, spot.Y);
        placing = false;
        if (keepRight && Overlay) { remembered = new PixelPoint(spot.X, spot.Y); moveTimer.Stop(); moveTimer.Start(); }
    }
}
