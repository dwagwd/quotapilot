using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Styling;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>A small dark window with a title, one explanation line and read-only text (the share preview).</summary>
public sealed class TextWindow : Window
{
    public TextWindow(Loc loc, string title, string body, string text)
    {
        Title = loc["app.name"];
        Width = 480; Height = 400; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        RequestedThemeVariant = ThemeVariant.Dark;
        this.Bind(BackgroundProperty, this.GetResourceObservable("QpBg"));
        KeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };

        TextBlock Label(string t, string key, double size, FontWeight weight = FontWeight.Normal)
        {
            var b = new TextBlock { Text = t, FontSize = size, FontWeight = weight, TextWrapping = TextWrapping.Wrap };
            b.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable(key));
            return b;
        }
        var box = new TextBox { Text = text, IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, FontFamily = new FontFamily("Cascadia Mono,Consolas,Menlo,monospace"), FontSize = 11 };
        var close = new Button { Content = loc["set.close"], IsDefault = true, IsCancel = true, HorizontalAlignment = HorizontalAlignment.Right, Padding = new Thickness(14, 5) };
        close.Click += (_, _) => Close();
        var grid = new Grid { RowDefinitions = new RowDefinitions("Auto,Auto,*,Auto"), Margin = new Thickness(18, 14, 18, 14), RowSpacing = 8 };
        grid.Children.Add(Label(title, "QpText", 15, FontWeight.SemiBold));
        var note = Label(body, "QpMuted", 12);
        Grid.SetRow(note, 1);
        grid.Children.Add(note);
        Grid.SetRow(box, 2);
        grid.Children.Add(box);
        Grid.SetRow(close, 3);
        grid.Children.Add(close);
        Content = grid;
    }
}
