using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Threading;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// The companion window: Pilot alone on the desktop, no frame, no background. A click opens the card, a drag moves it (the controller keeps it on a screen and remembers the spot per screen),
/// the context menu has the rest. It does not take focus when shown (<c>ShowActivated = false</c>) and, on Windows, not when clicked either (WS_EX_NOACTIVATE); other desktops decide for themselves.
/// One short animation plays on a mood change, none when the system asks for less motion.
/// </summary>
public sealed class PilotWindow : Window
{
    readonly PilotView view = new();
    readonly Border surface;
    readonly DispatcherTimer animation = new() { Interval = TimeSpan.FromMilliseconds(16) };
    DateTime animationStart;
    double animationSeconds;
    bool celebrate;
    Loc loc;
    string sizeName = CompanionSizes.Default;
    bool onTop = true, canShare;
    CompanionMood mood = CompanionMood.Unknown;
    bool moodKnown;
    bool pressed, dragging, menuOpen, menuStale;
    IntPtr previousForeground;
    PixelPoint pressScreen, pressPosition;

    public event Action? OpenCardRequested;
    public event Action? ResetPositionRequested;
    public event Action? ShareRequested;
    public event Action? HideRequested;
    public event Action? OnTopToggled;
    public event Action<string>? SizeChosen;
    /// <summary>The person let go after a drag (the window's pixel position).</summary>
    public event Action<PixelPoint>? Dropped;

    public PilotWindow(Loc loc)
    {
        this.loc = loc;
        Title = loc["app.name"];
        SystemDecorations = SystemDecorations.None;
        Background = Brushes.Transparent;
        TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        CanResize = false;
        ShowInTaskbar = false;
        ShowActivated = false;
        WindowStartupLocation = WindowStartupLocation.Manual;
        SetPoints(CompanionSizes.Points(sizeName));
        // The transparent border gives the whole square a hit area (a window with no background is click-through on some platforms).
        surface = new Border { Background = Brushes.Transparent, Child = view };
        Content = surface;
        SyncTheme();
        ActualThemeVariantChanged += (_, _) => SyncTheme();
        Opened += (_, _) => NoActivate.Apply(this);

        surface.PointerPressed += (_, e) =>
        {
            if (!e.GetCurrentPoint(surface).Properties.IsLeftButtonPressed) return;
            pressed = true; dragging = false;
            pressScreen = this.PointToScreen(e.GetPosition(this));
            pressPosition = Position;
            e.Pointer.Capture(surface);
            e.Handled = true;
        };
        surface.PointerMoved += (_, e) =>
        {
            if (!pressed) return;
            var now = this.PointToScreen(e.GetPosition(this));
            var dx = now.X - pressScreen.X;
            var dy = now.Y - pressScreen.Y;
            if (!dragging && Math.Abs(dx) + Math.Abs(dy) < 4) return;
            dragging = true;
            Position = new PixelPoint(pressPosition.X + dx, pressPosition.Y + dy);
        };
        surface.PointerReleased += (_, e) =>
        {
            if (!pressed) return;
            // Avalonia raises PointerCaptureLost synchronously inside Capture(null), and that handler clears the drag state: what the release means is
            // taken before the capture is let go (QP-A-13).
            var wasDragging = dragging;
            var finalPosition = Position;
            pressed = false;
            e.Pointer.Capture(null);
            dragging = false;
            if (wasDragging) Dropped?.Invoke(finalPosition);
            else OpenCardRequested?.Invoke();
        };
        surface.PointerCaptureLost += (_, _) => { pressed = false; dragging = false; };
        animation.Tick += (_, _) => OnFrame();
        Closed += (_, _) => animation.Stop();
        BuildMenu();
    }

    /// <summary>The window's side in device-independent points.</summary>
    void SetPoints(double points) { Width = points; Height = points; MinWidth = points; MinHeight = points; MaxWidth = points; MaxHeight = points; }

    void SyncTheme() => view.Appearance = ActualThemeVariant == ThemeVariant.Dark ? CompanionAppearance.Dark : CompanionAppearance.Light;

    /// <summary>Applies the size, the on-top setting and the strings (call after any change of those).</summary>
    public void Configure(Loc next, string size, bool keepOnTop, bool shareAvailable)
    {
        loc = next;
        sizeName = CompanionSizes.Normalize(size);
        onTop = keepOnTop;
        canShare = shareAvailable;
        Topmost = onTop;
        SetPoints(CompanionSizes.Points(sizeName));
        // A menu that is open is left alone (a new reading must not swap it away while it is used); it is rebuilt when it closes.
        if (menuOpen) menuStale = true; else BuildMenu();
    }

    /// <summary>The mood and its tooltip line. A change of mood (not the first one shown) plays the short animation.</summary>
    public void SetMood(CompanionMood next, string tooltip)
    {
        var changed = moodKnown && next != mood;
        mood = next; moodKnown = true;
        view.Mood = next;
        ToolTip.SetTip(surface, tooltip);
        AutomationProperties.SetName(surface, tooltip);
        if (changed) StartAnimation(next);
    }

    void StartAnimation(CompanionMood next)
    {
        if (ReduceMotion.IsOn()) return;
        celebrate = next == CompanionMood.Celebrating;
        animationSeconds = celebrate ? 1.0 : 0.7;
        animationStart = DateTime.UtcNow;
        animation.Start();
    }

    void OnFrame()
    {
        var t = (DateTime.UtcNow - animationStart).TotalSeconds;
        if (t >= animationSeconds) { animation.Stop(); view.SetMotion(0, 0); return; }
        var k = t / animationSeconds;
        var fade = 1 - k;
        // A short wobble; Celebrating adds a hop. Nothing loops, nothing runs after the last frame.
        if (celebrate) view.SetMotion(Math.Sin(k * Math.PI * 4) * 0.10 * fade, Math.Abs(Math.Sin(k * Math.PI * 3)) * 0.12 * fade);
        else view.SetMotion(Math.Sin(k * Math.PI * 6) * 0.14 * fade, 0);
    }

    /// <summary>The mood the window shows (tests).</summary>
    internal CompanionMood ShownMood => view.Mood;
    internal ContextMenu? Menu => surface.ContextMenu;

    void BuildMenu()
    {
        MenuItem Item(string key, Action action, bool enabled = true)
        {
            var item = new MenuItem { Header = loc[key], IsEnabled = enabled };
            item.Click += (_, _) => action();
            return item;
        }
        var menu = new ContextMenu();
        menu.Items.Add(Item("companion.open", () => OpenCardRequested?.Invoke()));
        var size = new MenuItem { Header = loc["companion.size"] };
        foreach (var name in CompanionSizes.Names)
        {
            var chosen = name;
            var entry = new MenuItem { Header = loc["companion.size." + name], ToggleType = MenuItemToggleType.Radio, GroupName = "pilot-size", IsChecked = name == sizeName };
            entry.Click += (_, _) => SizeChosen?.Invoke(chosen);
            size.Items.Add(entry);
        }
        menu.Items.Add(size);
        var keep = new MenuItem { Header = loc["companion.onTop"], ToggleType = MenuItemToggleType.CheckBox, IsChecked = onTop };
        keep.Click += (_, _) => OnTopToggled?.Invoke();
        menu.Items.Add(keep);
        menu.Items.Add(Item("companion.resetPosition", () => ResetPositionRequested?.Invoke()));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("share.menu", () => ShareRequested?.Invoke(), canShare));
        menu.Items.Add(new Separator());
        menu.Items.Add(Item("companion.hide", () => HideRequested?.Invoke()));
        // While the menu is open the window may take focus: a window that never activates would not see a click elsewhere or Esc, and the menu would stay.
        menu.Opened += (_, _) => { menuOpen = true; previousForeground = NoActivate.Foreground(); NoActivate.Set(this, false); Activate(); };
        menu.Closed += (_, _) =>
        {
            menuOpen = false;
            NoActivate.Set(this, true);
            // Pilot must not stay the focused window: the window the person was typing in gets the focus back.
            NoActivate.HandBack(this, previousForeground);
            previousForeground = IntPtr.Zero;
            if (menuStale) { menuStale = false; Dispatcher.UIThread.Post(BuildMenu); }
        };
        surface.ContextMenu = menu;
    }
}

/// <summary>The small "Share this reset…" offer next to Pilot after a reset: a card with two buttons that goes away by itself after 45 seconds and never takes focus (on Windows).</summary>
public sealed class PilotOfferWindow : Window
{
    public const int Seconds = 45;
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromSeconds(Seconds) };
    bool done;

    /// <summary>The person asked to share.</summary>
    public event Action? Accepted;
    /// <summary>The offer went away without being taken (dismissed or timed out).</summary>
    public event Action? Dismissed;

    public PilotOfferWindow(Loc loc)
    {
        Title = loc["app.name"];
        SizeToContent = SizeToContent.WidthAndHeight;
        CanResize = false;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        SystemDecorations = SystemDecorations.None;
        Background = Brushes.Transparent;
        TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        WindowStartupLocation = WindowStartupLocation.Manual;
        RequestedThemeVariant = ThemeVariant.Dark;

        var share = new Button { Content = loc["share.offer"], Padding = new Thickness(12, 5) };
        share.Click += (_, _) => Finish(true);
        var dismiss = new Button { Content = loc["share.offerDismiss"], Padding = new Thickness(12, 5) };
        dismiss.Click += (_, _) => Finish(false);
        var row = new StackPanel { Orientation = Avalonia.Layout.Orientation.Horizontal, Spacing = 8, Children = { share, dismiss } };
        var card = new Border { Padding = new Thickness(10), CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1), Child = row };
        card.Bind(Border.BackgroundProperty, this.GetResourceObservable("QpBg"));
        card.Bind(Border.BorderBrushProperty, this.GetResourceObservable("QpBorder"));
        Content = card;
        Opened += (_, _) => { NoActivate.Apply(this); timer.Start(); };
        timer.Tick += (_, _) => Finish(false);
        Closed += (_, _) => { timer.Stop(); if (!done) { done = true; Dismissed?.Invoke(); } };
    }

    void Finish(bool accepted)
    {
        if (done) return;
        done = true;
        timer.Stop();
        Close();
        if (accepted) Accepted?.Invoke(); else Dismissed?.Invoke();
    }

    /// <summary>The window's size in pixels once it is laid out (zero before).</summary>
    public PixelSize PixelExtent => new((int)Math.Ceiling(Bounds.Width * RenderScaling), (int)Math.Ceiling(Bounds.Height * RenderScaling));
}
