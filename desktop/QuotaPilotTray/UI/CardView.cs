using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// The card's content, drawn from a <see cref="CardModel"/> in the same layout as the macOS card (Bars style):
/// a small title line with refresh and hide buttons, then one block per agent with a bold name and one row per
/// quota window: short tag ("5h", "wk"), a thin bar, and "7% ↻4h42m". Colors come from <see cref="Theme"/>.
/// </summary>
public sealed class CardView : UserControl
{
    public const double CardWidth = 320;
    // Tabular figures keep the percentages and countdowns aligned like the macOS monospaced-digit font, while the
    // system font still has the ↻ glyph (Consolas and Cascadia Mono do not).
    static readonly FontFeatureCollection Tabular = new() { FontFeature.Parse("tnum") };
    readonly Loc loc;
    public event Action? RefreshRequested;
    public event Action? HideRequested;

    public CardView(CardModel model, Loc loc)
    {
        this.loc = loc;
        Width = CardWidth;
        Content = Build(model);
    }

    void Themed(AvaloniaObject target, AvaloniaProperty property, string key)
    {
        target.Bind(property, this.GetResourceObservable(key));
    }

    TextBlock Text(string text, string colorKey, double size = 13, FontWeight weight = FontWeight.Normal, bool mono = false, bool wrap = true)
    {
        var t = new TextBlock
        {
            Text = text, FontSize = size, FontWeight = weight, VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap, TextTrimming = wrap ? TextTrimming.None : TextTrimming.CharacterEllipsis,
        };
        if (mono) t.FontFeatures = Tabular;
        Themed(t, TextBlock.ForegroundProperty, colorKey);
        return t;
    }

    /// <summary>Normal use draws the bar in the neutral fill, like the macOS bar; only warning and critical windows get a color.</summary>
    static string BarKey(Severity s) => s switch { Severity.Critical => "QpDanger", Severity.Warning => "QpWarn", _ => "QpFill" };
    static string TextKey(Severity s) => s switch { Severity.Critical => "QpDanger", Severity.Warning => "QpWarn", _ => "QpText" };

    Button IconButton(string glyph, string tip, Action onClick)
    {
        var b = new Button
        {
            Content = glyph, FontSize = 15, Padding = new Thickness(4, 0), MinHeight = 22, MinWidth = 22,
            Background = Brushes.Transparent, BorderThickness = new Thickness(0), VerticalAlignment = VerticalAlignment.Center,
            HorizontalContentAlignment = HorizontalAlignment.Center,
        };
        Themed(b, Button.ForegroundProperty, "QpText");
        ToolTip.SetTip(b, tip);
        b.Click += (_, _) => onClick();
        return b;
    }

    Control Build(CardModel m)
    {
        var stack = new StackPanel { Spacing = 2 };

        var header = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,Auto"), Margin = new Thickness(0, 0, 0, 6) };
        var title = Text(m.HeaderLine ?? m.Title, "QpText", 14, FontWeight.SemiBold, wrap: false);
        if (m.TokensLine is not null) ToolTip.SetTip(title, m.TokensLine);
        header.Children.Add(title);
        var refresh = IconButton("↻", loc["card.refresh"], () => RefreshRequested?.Invoke());
        Grid.SetColumn(refresh, 1);
        header.Children.Add(refresh);
        var hide = IconButton("–", loc["card.hide"], () => HideRequested?.Invoke());
        Grid.SetColumn(hide, 2);
        header.Children.Add(hide);
        stack.Children.Add(header);

        // One block per agent, in the order the CLI lists the windows.
        foreach (var group in m.Rows.GroupBy(r => r.Agent))
        {
            var first = group.First();
            var name = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 6, 0, 2) };
            name.Children.Add(Text(string.IsNullOrEmpty(group.Key) ? first.Title : group.Key, "QpText", 13, FontWeight.Bold, wrap: false));
            if (!string.IsNullOrEmpty(first.Plan)) name.Children.Add(Text(first.Plan!, "QpMuted", 12, wrap: false));
            stack.Children.Add(name);
            foreach (var row in group) stack.Children.Add(Row(row));
        }

        if (m.RouterLine is not null || m.Rows.Count == 0)
        {
            var footer = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), Margin = new Thickness(0, 8, 0, 0) };
            footer.Children.Add(Text(m.RouterLine ?? "", "QpMuted", 12));
            var status = Text(m.StatusLine, "QpMuted", 11, wrap: false);
            status.Margin = new Thickness(8, 0, 0, 0);
            Grid.SetColumn(status, 1);
            footer.Children.Add(status);
            stack.Children.Add(footer);
        }
        else
        {
            var status = Text(m.StatusLine, "QpMuted", 11, wrap: false);
            status.HorizontalAlignment = HorizontalAlignment.Right;
            status.Margin = new Thickness(0, 8, 0, 0);
            stack.Children.Add(status);
        }

        foreach (var error in m.Errors)
        {
            var e = Text(error, "QpDanger", 12);
            e.Margin = new Thickness(0, 4, 0, 0);
            stack.Children.Add(e);
        }

        var card = new Border { Padding = new Thickness(16, 12, 12, 14), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Child = stack };
        Themed(card, Border.BackgroundProperty, "QpBg");
        Themed(card, Border.BorderBrushProperty, "QpBorder");
        return card;
    }

    Control Row(WindowRow row)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("34,*,Auto"), Height = 20, Background = Brushes.Transparent };
        ToolTip.SetTip(grid, row.Title + " · " + row.ResetLine);
        grid.Children.Add(Text(row.Tag, "QpText", 12, mono: true, wrap: false));

        // The fill is a star-sized column, so no measuring is needed.
        var f = Math.Clamp(row.Fraction, 0, 1);
        var bar = new Grid
        {
            Height = 5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0),
            ColumnDefinitions = new ColumnDefinitions { new(f, GridUnitType.Star), new(1 - f, GridUnitType.Star) },
        };
        var track = new Border { CornerRadius = new CornerRadius(2.5) };
        Themed(track, Border.BackgroundProperty, "QpTrack");
        Grid.SetColumnSpan(track, 2);
        bar.Children.Add(track);
        if (f > 0)
        {
            var fill = new Border { CornerRadius = new CornerRadius(2.5), MinWidth = 5 };
            Themed(fill, Border.BackgroundProperty, BarKey(row.Severity));
            bar.Children.Add(fill);
        }
        Grid.SetColumn(bar, 1);
        grid.Children.Add(bar);

        var right = Text(string.IsNullOrEmpty(row.Compact) ? row.Percent : row.Compact, TextKey(row.Severity), 12, mono: true, wrap: false);
        right.MinWidth = 104;
        Grid.SetColumn(right, 2);
        grid.Children.Add(right);
        return grid;
    }
}
