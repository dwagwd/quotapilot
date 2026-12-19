using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// The card's content, drawn from a <see cref="CardModel"/> in the three macOS styles: Bars (one bar per limit), Compact
/// (one line per agent) and Detailed (one large window, optional extra lines). A small title line has refresh and
/// collapse buttons; collapsed, only the title row with the first window's percentage stays. Colors come from
/// <see cref="Theme"/> unless the model's options ask for custom ones.
/// </summary>
public sealed class CardView : UserControl
{
    public const double CardWidth = 320;
    // Tabular figures keep the percentages and countdowns aligned like the macOS monospaced-digit font, while the
    // system font still has the ↻ glyph (Consolas and Cascadia Mono do not).
    static readonly FontFeatureCollection Tabular = new() { FontFeature.Parse("tnum") };
    readonly Loc loc;
    public event Action? RefreshRequested;
    public event Action? CollapseRequested;
    readonly CardOptions options;
    readonly BudgetSection? budget;
    /// <summary>The system readings line, when shown: updated in place so the rest of the card is not rebuilt every few seconds.</summary>
    public TextBlock? SystemBlock { get; private set; }

    public CardView(CardModel model, Loc loc)
    {
        this.loc = loc;
        options = model.Options;
        budget = model.Budget;
        // The collapsed card is as wide as its text needs (never narrower than the old 230); the others keep their fixed width.
        if (options.Collapsed) MinWidth = options.Width; else Width = options.Width;
        if (options.CustomColors) ApplyCustomColors();
        Content = Build(model);
    }

    /// <summary>Custom text and background colors from Settings replace the theme's card colors (muted text, bar fill and track are derived from the text color).</summary>
    void ApplyCustomColors()
    {
        CardOptions.TryParseColor(options.TextColor, out var t);
        CardOptions.TryParseColor(options.BackgroundColor, out var b);
        var text = Color.FromRgb(t.R, t.G, t.B);
        Resources["QpText"] = new SolidColorBrush(text);
        Resources["QpMuted"] = new SolidColorBrush(text, 0.65);
        Resources["QpFill"] = new SolidColorBrush(text, 0.75);
        Resources["QpTrack"] = new SolidColorBrush(text, 0.25);
        Resources["QpBg"] = new SolidColorBrush(Color.FromRgb(b.R, b.G, b.B));
    }

    void Themed(AvaloniaObject target, AvaloniaProperty property, string key)
    {
        target.Bind(property, this.GetResourceObservable(key));
    }

    /// <summary>The tooltip of a window: its title and reset line, and for a Codex window the "Budget by model" estimate (as the macOS card's tooltip).</summary>
    string Tip(WindowRow r) => r.Title + " · " + r.ResetLine + (budget?.Text(r.Id) is { } text ? "\n\n" + budget.Title + "\n" + text : "");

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
    static string BarKey(WindowRow r) => r.Stale ? "QpMuted" : BarKey(r.Severity);
    static string TextKey(WindowRow r) => r.Stale ? "QpMuted" : TextKey(r.Severity);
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

        if (options.Collapsed)
        {
            // macOS collapsed card: just the title row (first window and its percentage) and the expand button.
            var row = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto") };
            // The first agent with its windows per "Windows per agent" ("Codex 5h 92% · wk 51%"); the color follows its tightest window.
            var t = Text(m.CollapsedText, m.Groups.Count == 0 ? "QpText" : TextKey(m.CollapsedSeverity), 14, FontWeight.SemiBold, wrap: false);
            ToolTip.SetTip(t, m.CollapsedTooltip);
            row.Children.Add(t);
            var expand = IconButton("⌄", loc["card.expand"], () => CollapseRequested?.Invoke());
            Grid.SetColumn(expand, 1);
            row.Children.Add(expand);
            stack.Children.Add(row);
            var small = new Border { Padding = new Thickness(14, 6, 8, 6), CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Child = stack };
            Themed(small, Border.CornerRadiusProperty, "QpCardRadius");
            Themed(small, Border.BackgroundProperty, "QpBg");
            Themed(small, Border.BorderBrushProperty, "QpBorder");
            return small;
        }

        var header = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,Auto"), Margin = new Thickness(0, 0, 0, 6) };
        var detailed = options.Style == "detailed" && m.Primary is not null;
        var title = Text(detailed ? m.Primary!.Title : (m.HeaderLine ?? m.Title), "QpText", 14, FontWeight.SemiBold, wrap: false);
        if (m.TokensLine is not null) ToolTip.SetTip(title, m.TokensLine);
        header.Children.Add(title);
        var refresh = IconButton("↻", loc["card.refresh"], () => RefreshRequested?.Invoke());
        Grid.SetColumn(refresh, 1);
        header.Children.Add(refresh);
        var fold = IconButton("–", loc["card.collapse"], () => CollapseRequested?.Invoke());
        Grid.SetColumn(fold, 2);
        header.Children.Add(fold);
        stack.Children.Add(header);

        if (detailed) AddDetailed(stack, m);
        else if (options.Style == "compact") AddCompact(stack, m);
        else AddBars(stack, m);

        foreach (var apiLine in m.ApiLines)
        {
            var api = Text(apiLine, "QpMuted", 11, wrap: false);
            api.Margin = new Thickness(0, 6, 0, 0);
            stack.Children.Add(api);
        }

        if (m.SystemText is not null)
        {
            // As on macOS: one muted line of readings under the quotas.
            var system = Text(m.SystemText, "QpMuted", 11, mono: true);
            system.Margin = new Thickness(0, 6, 0, 0);
            stack.Children.Add(system);
            SystemBlock = system;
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

        if (m.ClaudeNote is { } claudeNote)
        {
            var note = Text(claudeNote, "QpMuted", 11);
            note.Margin = new Thickness(0, 6, 0, 0);
            stack.Children.Add(note);
        }

        foreach (var error in m.Errors)
        {
            var e = Text(error, "QpDanger", 12);
            e.Margin = new Thickness(0, 4, 0, 0);
            stack.Children.Add(e);
        }

        var card = new Border { Padding = new Thickness(14, 12, 14, 14), ClipToBounds = true, CornerRadius = new CornerRadius(14), BorderThickness = new Thickness(1), Child = stack };
        Themed(card, Border.CornerRadiusProperty, "QpCardRadius");
        Themed(card, Border.BackgroundProperty, "QpBg");
        Themed(card, Border.BorderBrushProperty, "QpBorder");
        return card;
    }

    void AddBars(StackPanel stack, CardModel m)
    {
        // One block per agent, in the chosen order.
        foreach (var group in m.Groups)
        {
            var name = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Margin = new Thickness(0, 6, 0, 2) };
            name.Children.Add(Text(string.IsNullOrEmpty(group.Name) ? group.Rows[0].Title : group.Name, "QpText", 13, FontWeight.Bold, wrap: false));
            if (!string.IsNullOrEmpty(group.Plan)) name.Children.Add(Text(group.Plan!, "QpMuted", 12, wrap: false));
            stack.Children.Add(name);
            foreach (var row in group.Rows) stack.Children.Add(Row(row));
        }
    }

    void AddCompact(StackPanel stack, CardModel m)
    {
        foreach (var group in m.Groups)
        {
            var worst = group.Rows.Max(r => r.Severity);
            var line = Text(group.Line, TextKey(worst), 12, mono: true, wrap: false);
            line.Height = 18;
            ToolTip.SetTip(line, string.Join("\n", group.Rows.Select(Tip)));
            stack.Children.Add(line);
        }
    }

    void AddDetailed(StackPanel stack, CardModel m)
    {
        var p = m.Primary!;
        var line = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), Height = 30, Margin = new Thickness(0, 2, 0, 0) };
        var bar = Bar(p, 8);
        bar.Margin = new Thickness(0, 0, 14, 0);
        line.Children.Add(bar);
        var big = Text(p.Percent, TextKey(p), 22, FontWeight.SemiBold, mono: true, wrap: false);
        Grid.SetColumn(big, 1);
        line.Children.Add(big);
        stack.Children.Add(line);
        stack.Children.Add(Text(p.ResetLine, "QpMuted", 12));
        foreach (var extra in m.ExtraLines)
        {
            var t = Text(extra, "QpText", 11, mono: true, wrap: false);
            t.Margin = new Thickness(0, 4, 0, 0);
            stack.Children.Add(t);
        }
    }

    Grid Bar(WindowRow row, double height)
    {
        // The fill is a star-sized column, so no measuring is needed.
        var f = Math.Clamp(row.Fraction, 0, 1);
        var bar = new Grid
        {
            Height = height, VerticalAlignment = VerticalAlignment.Center,
            ColumnDefinitions = new ColumnDefinitions { new(f, GridUnitType.Star), new(1 - f, GridUnitType.Star) },
        };
        var radius = new CornerRadius(height / 2);
        var track = new Border { CornerRadius = radius };
        // At the limit in remaining mode the fill is empty; the track turns to the severity colour so a depleted quota still looks red.
        Themed(track, Border.BackgroundProperty, row.EmptyButCritical ? BarKey(row) : "QpTrack");
        Grid.SetColumnSpan(track, 2);
        bar.Children.Add(track);
        if (f > 0)
        {
            var fill = new Border { CornerRadius = radius, MinWidth = height };
            Themed(fill, Border.BackgroundProperty, BarKey(row));
            bar.Children.Add(fill);
        }
        return bar;
    }

    Control Row(WindowRow row)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("34,*,Auto"), Height = 20, Background = Brushes.Transparent };
        ToolTip.SetTip(grid, Tip(row));
        grid.Children.Add(Text(row.Tag, "QpText", 12, mono: true, wrap: false));

        var bar = Bar(row, 5);
        bar.Margin = new Thickness(0, 0, 10, 0);
        Grid.SetColumn(bar, 1);
        grid.Children.Add(bar);

        var right = Text(string.IsNullOrEmpty(row.Compact) ? row.Percent : row.Compact, TextKey(row), 12, mono: true, wrap: false);
        right.MinWidth = 104;
        Grid.SetColumn(right, 2);
        grid.Children.Add(right);
        return grid;
    }
}
