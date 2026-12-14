using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// "Budget by model" for the Codex 5-hour and weekly windows (the tray's counterpart of the macOS Stats section): used by model as bars, what the local logs cannot
/// explain, what is left, turns and tokens per recent model, the calibration and the rates source. Every window carries the estimate label; a window without enough
/// data shows one line and no numbers. System font, an 8 px grid, the theme's colors, no animation. Bars carry an automation name (name and value) for screen readers.
/// </summary>
public sealed class BudgetWindow : Window
{
    readonly Loc loc;

    public BudgetWindow(Loc loc, BudgetSection section)
    {
        this.loc = loc;
        Title = loc["app.name"] + " · " + section.Title;
        Width = 512; Height = 640; CanResize = true; MinWidth = 400; MinHeight = 320;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        this.Bind(BackgroundProperty, this.GetResourceObservable("QpWinBg"));
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        Update(section);
    }

    /// <summary>Draws a new reading in place (the controller calls this after every good refresh, so the window never keeps an older account's or cycle's figures).</summary>
    public void Update(BudgetSection section)
    {
        var stack = new StackPanel { Spacing = 16, Margin = new Thickness(24, 16, 24, 16) };
        stack.Children.Add(Label(section.Title, "QpText", 16, FontWeight.SemiBold));
        foreach (var window in section.Windows) stack.Children.Add(Draw(window, section.UsedByModel));
        stack.Children.Add(Label(section.Rates, "QpMuted", 11));
        // At least 44 x 44 logical pixels.
        var close = new Button { Content = loc["set.close"], IsDefault = true, IsCancel = true, HorizontalAlignment = HorizontalAlignment.Right, Padding = new Thickness(16, 8), MinWidth = 44, MinHeight = 44, HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center };
        close.Click += (_, _) => Close();
        stack.Children.Add(close);
        var scroll = new ScrollViewer { Content = stack, VerticalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = Avalonia.Controls.Primitives.ScrollBarVisibility.Disabled };
        // The estimate line stays outside the ScrollViewer: it is in view wherever the list is scrolled to.
        var pinned = new Border { Padding = new Thickness(24, 8), Child = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { Pill(section.Windows[0].EstimateLabel), Label(section.Title, "QpMuted", 12) } } };
        pinned.Name = "PinnedEstimate";
        var root = new DockPanel();
        DockPanel.SetDock(pinned, Dock.Top);
        root.Children.Add(pinned);
        root.Children.Add(scroll);
        Content = root;
    }

    /// <summary>The "Estimate" tag, repeated beside every group of converted figures so it is in view wherever the window is scrolled to.</summary>
    Control Pill(string label)
    {
        var pill = new Border { CornerRadius = new CornerRadius(10), Padding = new Thickness(8, 2), HorizontalAlignment = HorizontalAlignment.Right, Child = Label("± " + label, "QpText", 11, FontWeight.SemiBold) };
        pill.Bind(Border.BackgroundProperty, this.GetResourceObservable("QpTrack"));
        AutomationProperties.SetName(pill, label);
        return pill;
    }

    Control WithPill(Control left, string label)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), ColumnSpacing = 8 };
        grid.Children.Add(left);
        var pill = Pill(label);
        Grid.SetColumn(pill, 1);
        grid.Children.Add(pill);
        return grid;
    }

    TextBlock Label(string text, string colorKey, double size, FontWeight weight = FontWeight.Normal)
    {
        var b = new TextBlock { Text = text, FontSize = size, FontWeight = weight, TextWrapping = TextWrapping.Wrap };
        b.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable(colorKey));
        return b;
    }

    Control Draw(BudgetWindowView w, string usedByModel)
    {
        var stack = new StackPanel { Spacing = 8 };
        var header = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        header.Children.Add(Label(w.Title, "QpText", 14, FontWeight.SemiBold));
        header.Children.Add(Pill(w.EstimateLabel));
        stack.Children.Add(header);
        if (w.NotEnough is { } notEnough) { stack.Children.Add(Label(notEnough, "QpMuted", 12)); return stack; }
        stack.Children.Add(WithPill(Label(usedByModel, "QpMuted", 12), w.EstimateLabel));
        foreach (var row in w.Used) stack.Children.Add(Bar(row, "QpFill"));
        if (w.Unexplained is { } unexplained) stack.Children.Add(Bar(unexplained, "QpUnknown"));
        if (w.Left is { } left)
        {
            var l = WithPill(Label(left, "QpText", 13, FontWeight.SemiBold), w.EstimateLabel);
            l.Margin = new Thickness(0, 8, 0, 0);
            stack.Children.Add(l);
        }
        foreach (var row in w.Outlook)
        {
            // Name above detail: a long model id and a long translation each get the full width and wrap, instead of squeezing one another.
            var pair = new StackPanel { Spacing = 0 };
            pair.Children.Add(Label(row.Name, "QpText", 12));
            pair.Children.Add(Label(row.Detail, "QpMuted", 12));
            AutomationProperties.SetName(pair, row.Name + ": " + row.Detail);
            stack.Children.Add(pair);
        }
        stack.Children.Add(Label(w.Calibration, "QpMuted", 11));
        foreach (var note in w.Notes) stack.Children.Add(Label("ⓘ " + note, "QpMuted", 11));
        return stack;
    }

    /// <summary>Name and value on one line, an 8 px bar under it (a star-sized fill column, as the card's bars).</summary>
    Control Bar(BudgetRow row, string fillKey)
    {
        var stack = new StackPanel { Spacing = 4 };
        var line = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), ColumnSpacing = 8 };
        line.Children.Add(Label(row.Name, "QpText", 12));
        var value = Label(row.Detail, "QpMuted", 12);
        value.FontFeatures = new FontFeatureCollection { FontFeature.Parse("tnum") };
        Grid.SetColumn(value, 1);
        line.Children.Add(value);
        stack.Children.Add(line);
        var f = Math.Clamp((row.Percent ?? 0) / 100, 0, 1);
        var bar = new Grid { Height = 8, ColumnDefinitions = new ColumnDefinitions { new(f, GridUnitType.Star), new(1 - f, GridUnitType.Star) } };
        var track = new Border { CornerRadius = new CornerRadius(4) };
        track.Bind(Border.BackgroundProperty, this.GetResourceObservable("QpTrack"));
        Grid.SetColumnSpan(track, 2);
        bar.Children.Add(track);
        if (f > 0)
        {
            var fill = new Border { CornerRadius = new CornerRadius(4), MinWidth = 8 };
            fill.Bind(Border.BackgroundProperty, this.GetResourceObservable(fillKey));
            bar.Children.Add(fill);
        }
        stack.Children.Add(bar);
        AutomationProperties.SetName(stack, row.Name + ": " + row.Detail);
        return stack;
    }
}
