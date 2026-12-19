using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.VisualTree;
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
    bool placing;
    readonly CardDragState drag = new();
    readonly DispatcherTimer dragWatch = new() { Interval = TimeSpan.FromMilliseconds(250) };
    // Win32 messages that bracket the native move loop (WM_ENTERSIZEMOVE, WM_EXITSIZEMOVE).
    const uint WmEnterSizeMove = 0x0231, WmExitSizeMove = 0x0232;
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
        // System material as the macOS card has (HUD material): Acrylic, else Mica, on Windows 11; the solid dark card on Windows 10 and Linux.
        TransparencyLevelHint = CardMaterial.Wanted
            ? [WindowTransparencyLevel.AcrylicBlur, WindowTransparencyLevel.Mica, WindowTransparencyLevel.Transparent]
            : [WindowTransparencyLevel.Transparent];
        PropertyChanged += (_, e) => { if (e.Property == ActualTransparencyLevelProperty) ApplyMaterial(); };
        Opened += (_, _) => ApplyMaterial();
        // The macOS card uses the HUD material, which is dark in light and dark mode alike.
        RequestedThemeVariant = Avalonia.Styling.ThemeVariant.Dark;
        ShowActivated = true;
        Title = loc["app.name"];
        Deactivated += (_, _) => { if (IsVisible && !KeepOpen && !Overlay) { hiddenAt = DateTime.UtcNow; Hide(); } };
        // A press anywhere on the card except a button starts a drag. The tunnel phase sees the press before a child
        // can mark it handled, so text, bars and the collapsed title row drag too; buttons keep their clicks.
        AddHandler(PointerPressedEvent, (_, e) =>
        {
            if (e.Handled || !e.Pointer.IsPrimary || !e.GetCurrentPoint(this).Properties.IsLeftButtonPressed || OnButton(e.Source)) return;
            BeginDrag(e);
        }, RoutingStrategies.Tunnel);
        // Windows reports the end of the native move loop itself; elsewhere the window manager owns the release and a later
        // pointer event over the card (after the drag's own moves have stopped) is the best hint that the drag is over.
        PointerReleased += (_, _) => { if (drag.OnPointerEvent(DateTime.UtcNow)) FinishDrag(alreadyEnded: true); };
        PointerMoved += (_, _) => { if (drag.OnPointerEvent(DateTime.UtcNow)) FinishDrag(alreadyEnded: true); };
        PointerEntered += (_, _) => { if (drag.OnPointerEvent(DateTime.UtcNow)) FinishDrag(alreadyEnded: true); };
        dragWatch.Tick += (_, _) => OnDragTick(DateTime.UtcNow);
        // Windows: BeginMoveDrag (Avalonia 11.3.6) posts the move loop and returns at once, so the loop's own messages say when it starts and ends.
        Win32Properties.AddWndProcHookCallback(this, WndProcHook);
        PositionChanged += (_, e) => OnPositionChanged(e.Point);
        // Hiding or closing ends any drag for good, so a stale drag can never hold placement on the next open.
        PropertyChanged += (_, e) => { if (e.Property == IsVisibleProperty && !IsVisible) AbandonDrag(); };
        Closed += (_, _) => { AbandonDrag(); Win32Properties.RemoveWndProcHookCallback(this, WndProcHook); };
        moveTimer.Tick += (_, _) =>
        {
            moveTimer.Stop();
            if (Overlay && remembered is { } p) Moved?.Invoke(p);
        };
    }

    /// <summary>A position change reported by the system (a test calls this directly).</summary>
    internal void OnPositionChanged(PixelPoint point)
    {
        if (!IsVisible || !drag.OnMoved(DateTime.UtcNow, placing)) return;
        // The window moved again after the drag went quiet: the button was still held, and this is the drop that counts.
        if (!dragWatch.IsEnabled) dragWatch.Start();
        // Popup mode: the card moves for as long as it is shown, but the spot is not remembered (the next open anchors to the tray).
        if (!Overlay) return;
        remembered = point;
        moveTimer.Stop(); moveTimer.Start();
    }

    internal void OnDragTick(DateTime now)
    {
        switch (drag.Tick(now))
        {
            // Quiet is only "probably over": keep the spot, but place nothing and keep watching for a move or a pointer event.
            case CardDragState.TickResult.WentQuiet: SaveSpot(); break;
            case CardDragState.TickResult.Ended: FinishDrag(alreadyEnded: true); break;
        }
    }

    internal CardDragState DragState => drag;
    internal void BeginDragForTest(bool nativeLoop) { drag.Begin(DateTime.UtcNow, nativeLoop); dragOrigin = Position; dragWatch.Start(); }
    internal void PointerEventForTest(DateTime now) { if (drag.OnPointerEvent(now)) FinishDrag(alreadyEnded: true); }
    internal IntPtr HandleWindowMessage(uint msg) { var handled = false; return WndProcHook(IntPtr.Zero, msg, IntPtr.Zero, IntPtr.Zero, ref handled); }

    IntPtr WndProcHook(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WmEnterSizeMove) { drag.LoopEntered(DateTime.UtcNow); dragOrigin ??= Position; dragWatch.Start(); }
        else if (msg == WmExitSizeMove) FinishDrag();
        return IntPtr.Zero;
    }

    internal static bool OnButton(object? source)
    {
        for (var v = source as Avalonia.Visual; v is not null; v = v.GetVisualParent())
            if (v is Button) return true;
        return false;
    }

    void BeginDrag(PointerPressedEventArgs e)
    {
        drag.Begin(DateTime.UtcNow, nativeLoop: OperatingSystem.IsWindows());
        dragOrigin = Position;
        dragWatch.Start();
        try { BeginMoveDrag(e); }
        catch (InvalidOperationException) { drag.End(); dragWatch.Stop(); dragOrigin = null; }
    }

    PixelPoint? dragOrigin;

    /// <summary>Saves the card's spot once, and only when the person really moved it (a click without a move changes nothing).</summary>
    void SaveSpot()
    {
        if (!Overlay || !IsVisible || dragOrigin is not { } origin || Position == origin) return;
        dragOrigin = Position;
        remembered = Position; moveTimer.Stop(); Moved?.Invoke(Position);
    }

    /// <summary>The drop is confirmed (loop exited, pointer event after the drag, long silence): the card stays exactly where it was dropped, that spot is saved once, and a placement held back meanwhile is applied.</summary>
    void FinishDrag(bool alreadyEnded = false)
    {
        var wasDragging = alreadyEnded || drag.End();
        dragWatch.Stop();
        if (!wasDragging) return;
        SaveSpot();
        dragOrigin = null;
        if (drag.TakeQueued() is { } q && IsVisible) Dispatcher.UIThread.Post(() => Place(q.KeepRight, q.OldWidthPx), DispatcherPriority.Background);
    }

    /// <summary>Hide or close during a drag: keep the last spot (overlay), forget what was held back (the next open places the card again).</summary>
    void AbandonDrag()
    {
        var wasDragging = drag.End();
        dragWatch.Stop();
        drag.ClearQueued();
        if (wasDragging) SaveSpot();
        dragOrigin = null;
    }

    CardModel? model;
    bool stale;
    bool material;
    /// <summary>True while the system gives the card a blurred material (Acrylic or Mica).</summary>
    public bool OnMaterial => material;

    /// <summary>
    /// Over a material the card keeps a dark tint and brighter text (4.5:1 or better on any backdrop), and its corners follow the
    /// Windows 11 window corners; without one the solid card and its own rounded corners stay.
    /// </summary>
    public static void ApplyPalette(Avalonia.Controls.IResourceDictionary resources, bool on)
    {
        if (!on)
        {
            foreach (var key in new[] { "QpBg", "QpText", "QpMuted", "QpDanger", "QpWarn", "QpOk", "QpCardRadius" }) resources.Remove(key);
            return;
        }
        static Avalonia.Media.SolidColorBrush B(string hex) => new(Avalonia.Media.Color.Parse(hex));
        resources["QpBg"] = B(CardMaterial.Tint); resources["QpText"] = B(CardMaterial.Text); resources["QpMuted"] = B(CardMaterial.Muted);
        resources["QpDanger"] = B(CardMaterial.Danger); resources["QpWarn"] = B(CardMaterial.Warn); resources["QpOk"] = B(CardMaterial.Ok);
        resources["QpCardRadius"] = new CornerRadius(CardMaterial.WindowCornerRadius);
    }

    void ApplyMaterial()
    {
        var on = ActualTransparencyLevel == WindowTransparencyLevel.AcrylicBlur || ActualTransparencyLevel == WindowTransparencyLevel.Mica;
        if (on) RoundWindowCorners(2);
        else if (material) RoundWindowCorners(0);   // the material went away: back to the system's default corners
        if (on == material) return;
        material = on;
        ApplyPalette(Resources, on);
    }

    [System.Runtime.InteropServices.DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);

    /// <summary>Windows 11: ask the window manager to round the borderless card (DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND); failures are ignored.</summary>
    void RoundWindowCorners(int preference)
    {
        if (!OperatingSystem.IsWindows()) return;
        try
        {
            if (TryGetPlatformHandle()?.Handle is { } handle && handle != IntPtr.Zero)
            {
                var value = preference;
                DwmSetWindowAttribute(handle, 33, ref value, sizeof(int));
            }
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException or InvalidOperationException) { }
    }

    /// <summary>Applies the Always on top choice. Overlay: the card stays; popup: it hides on focus loss.</summary>
    public void SetOverlay(bool on, PixelPoint? savedPosition)
    {
        var changed = Overlay != on;
        Overlay = on;
        ShowActivated = !on;
        if (Topmost) Topmost = false;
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
            var oldWidth = (int)(Bounds.Width * RenderScaling);
            Rebuild();
            // A different width keeps the right edge where it was (macOS keeps the corner in place); not before the window has a size.
            if (widthChanged && sized) Dispatcher.UIThread.Post(() => Place(keepRight: true, oldWidth), DispatcherPriority.Background);
        }
        else stale = true;
    }

    /// <summary>New system readings: when the line is already on the card only its text changes (no rebuild, tooltips stay).</summary>
    public void UpdateSystemText(string? text)
    {
        if (model is null) return;
        var had = model.SystemText is not null;
        model = model.WithSystem(text);
        if (!IsVisible) { stale = true; return; }
        if (had && model.SystemText is { } line && Content is CardView { SystemBlock: { } block }) { block.Text = line; return; }
        SetModel(model);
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
        if (IsVisible)
        {
            if (Overlay) { Topmost = false; Topmost = true; } // re-assert the z-order: a closing tray menu can leave the card behind
            else Activate();
            return;
        }
        // A saved position is applied before the window is shown so the OS's first position is never mistaken for it.
        if (Overlay && remembered is { } saved) { placing = true; Position = ClampedSaved(saved); placing = false; }
        Show();
        // Windows drops the top-most flag when a hidden window is shown again (the tray show/hide button): set it afresh.
        if (Overlay) { Topmost = false; Topmost = true; }
        else Activate();
        Dispatcher.UIThread.Post(() => Place(keepRight: false), DispatcherPriority.Background);
    }

    PixelPoint ClampedSaved(PixelPoint saved)
    {
        // Width and height are both converted with the scale of the screen the saved spot is on.
        var scale = (Screens.ScreenFromPoint(saved) ?? Screens.Primary)?.Scaling ?? 1;
        var (x, y) = CardPlacement.ClampSaved(saved.X, saved.Y, model?.Options.Width ?? CardView.CardWidth,
            Bounds.Height > 0 ? Bounds.Height : 160, scale, Areas(), PrimaryArea());
        return new PixelPoint(x, y);
    }

    List<PixelArea> Areas() => Screens.All.Select(s => new PixelArea(s.WorkingArea.X, s.WorkingArea.Y, s.WorkingArea.Width, s.WorkingArea.Height)).ToList();
    PixelArea? PrimaryArea() => Screens.Primary is { } p ? new PixelArea(p.WorkingArea.X, p.WorkingArea.Y, p.WorkingArea.Width, p.WorkingArea.Height) : null;

    /// <summary>Places the card. keepRight: keep the right edge of the card as it was <paramref name="oldWidthPx"/> pixels wide (a width change).</summary>
    void Place(bool keepRight, int oldWidthPx = 0)
    {
        // Never move the card under the person's hand. A full placement waits for the confirmed drop (overlay only: the popup anchors
        // to the tray on its next open); a keep-the-right-edge request is dropped, because after the drop the card is where the person
        // put it and the edge it belonged to is gone.
        if (drag.Active) { if (Overlay && !keepRight) drag.Queue(new PlacementRequest(false, 0)); return; }
        var areas = Areas();
        var primary = Screens.Primary ?? Screens.All.FirstOrDefault();
        if (primary is null || areas.Count == 0) return;
        var scale = RenderScaling;
        var w = (int)Math.Ceiling(Bounds.Width * scale);
        var h = (int)Math.Ceiling(Bounds.Height * scale);
        (int X, int Y) spot;
        if (keepRight) spot = CardPlacement.Clamp(Position.X + oldWidthPx - w, Position.Y, w, h, areas, PrimaryArea());
        else if (Overlay && remembered is { } saved)
        {
            // The card's size is converted with the scale of the screen the saved spot is on (it moves there when placed).
            var target = (Screens.ScreenFromPoint(saved) ?? primary).Scaling;
            spot = CardPlacement.ClampSaved(saved.X, saved.Y, Bounds.Width, Bounds.Height, target, areas, PrimaryArea());
        }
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
