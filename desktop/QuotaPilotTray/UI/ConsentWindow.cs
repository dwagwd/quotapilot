using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>The first-launch question the macOS app asks before reading Claude Code's saved login, in the card's look.</summary>
public sealed class ConsentWindow : Window
{
    public ConsentWindow(Loc loc, Action<bool> answer)
        : this(loc, "consent.claude", "consent.claude.note", "consent.allow", "consent.later", answer) { }

    /// <summary>The same dialog for any question that needs a yes before something is switched on (Settings uses Continue and Cancel, as macOS does).</summary>
    public ConsentWindow(Loc loc, string titleKey, string noteKey, string yesKey, string noKey, Action<bool> answer)
    {
        Title = loc["app.name"];
        Width = 400; SizeToContent = SizeToContent.Height; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        SystemDecorations = SystemDecorations.None;
        Background = Brushes.Transparent;
        TransparencyLevelHint = [WindowTransparencyLevel.Transparent];
        RequestedThemeVariant = ThemeVariant.Dark;
        Topmost = true;

        TextBlock Text(string text, string key, double size, FontWeight weight = FontWeight.Normal)
        {
            var t = new TextBlock { Text = text, FontSize = size, FontWeight = weight, TextWrapping = TextWrapping.Wrap };
            t.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable(key));
            return t;
        }

        var answered = false;
        void Answer(bool yes) { if (answered) return; answered = true; Close(); answer(yes); }
        Closed += (_, _) => { if (!answered) { answered = true; answer(false); } };

        var allow = new Button { Content = loc[yesKey], IsDefault = true, Padding = new Thickness(14, 5) };
        allow.Click += (_, _) => Answer(true);
        var later = new Button { Content = loc[noKey], IsCancel = true, Padding = new Thickness(14, 5) };
        later.Click += (_, _) => Answer(false);

        var stack = new StackPanel { Spacing = 10 };
        stack.Children.Add(Text(loc["app.name"], "QpMuted", 12));
        stack.Children.Add(Text(loc[titleKey], "QpText", 15, FontWeight.SemiBold));
        stack.Children.Add(Text(loc[noteKey], "QpMuted", 12));
        stack.Children.Add(new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 6, 0, 0),
            Children = { later, allow },
        });

        var card = new Border { Padding = new Thickness(18, 14, 18, 16), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Child = stack };
        card.Bind(Border.BackgroundProperty, this.GetResourceObservable("QpBg"));
        card.Bind(Border.BorderBrushProperty, this.GetResourceObservable("QpBorder"));
        card.PointerPressed += (_, e) => { if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) BeginMoveDrag(e); };
        Content = card;
    }
}
