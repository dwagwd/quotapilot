using Avalonia;
using Avalonia.Controls;
using Avalonia.Threading;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>Borderless card window near the tray. It hides when it loses focus.</summary>
public sealed class CardWindow : Window
{
    DateTime hiddenAt = DateTime.MinValue;
    Loc loc;
    /// <summary>Do not hide when focus is lost (the --show-card screenshot mode).</summary>
    public bool KeepOpen { get; set; }
    public event Action? RefreshRequested;

    public CardWindow(Loc loc)
    {
        this.loc = loc;
        Width = CardView.CardWidth;
        SizeToContent = SizeToContent.Height;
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
        Deactivated += (_, _) => { if (IsVisible && !KeepOpen) { hiddenAt = DateTime.UtcNow; Hide(); } };
    }

    CardModel? model;
    bool stale;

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
        model = next;
        if (IsVisible) Rebuild(); else stale = true;
    }

    void Rebuild()
    {
        stale = false;
        if (model is null) return;
        var view = new CardView(model, loc);
        view.RefreshRequested += () => RefreshRequested?.Invoke();
        view.HideRequested += () => { hiddenAt = DateTime.UtcNow; Hide(); };
        Content = view;
    }

    /// <summary>Tray click: the click that deactivated the card also hides it, so a click right after a hide must not reopen it.</summary>
    public void Toggle()
    {
        if (IsVisible) { Hide(); return; }
        if (DateTime.UtcNow - hiddenAt < TimeSpan.FromMilliseconds(350)) return;
        if (stale || Content is null) Rebuild();
        Show();
        Activate();
        Dispatcher.UIThread.Post(PlaceNearTray, DispatcherPriority.Background);
    }

    void PlaceNearTray()
    {
        var screen = Screens.Primary ?? Screens.All.FirstOrDefault();
        if (screen is null) return;
        var area = screen.WorkingArea;
        var scale = screen.Scaling;
        var margin = (int)(12 * scale);
        var w = (int)(Bounds.Width * scale);
        var h = (int)(Bounds.Height * scale);
        Position = new PixelPoint(area.Right - w - margin, area.Bottom - h - margin);
    }
}
