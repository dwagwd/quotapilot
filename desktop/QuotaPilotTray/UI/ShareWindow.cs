using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>The share image: a preview of what would be saved (the same picture, light or dark as the desktop is), the format (wide or square) and Save. Nothing leaves the computer: the
/// picture is made here from <see cref="CompanionShareContent"/> and goes to the file the person picks. (Avalonia 11.3 has no image clipboard, so there is no Copy button in the tray.)</summary>
public sealed class ShareWindow : Window
{
    readonly Loc loc;
    readonly CompanionShareContent content;
    CompanionAppearance appearance;
    readonly Viewbox preview = new() { Width = 520 };
    readonly TextBlock status;
    CompanionShareFormat format = CompanionShareFormat.Wide;

    public ShareWindow(Loc loc, CompanionShareContent content)
    {
        this.loc = loc; this.content = content;
        appearance = Application.Current?.ActualThemeVariant == ThemeVariant.Dark ? CompanionAppearance.Dark : CompanionAppearance.Light;
        AutomationProperties.SetName(preview, content.AccessibilityLabel);
        // The preview follows a change of the desktop theme while the window is open.
        ActualThemeVariantChanged += (_, _) =>
        {
            appearance = ActualThemeVariant == ThemeVariant.Dark ? CompanionAppearance.Dark : CompanionAppearance.Light;
            ShowPreview();
        };
        Title = loc["share.title"];
        Width = 560; SizeToContent = SizeToContent.Height; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        this.Bind(BackgroundProperty, this.GetResourceObservable("QpWinBg"));

        TextBlock Text(string text, string key, double size, FontWeight weight = FontWeight.Normal)
        {
            var t = new TextBlock { Text = text, FontSize = size, FontWeight = weight, TextWrapping = TextWrapping.Wrap };
            t.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable(key));
            return t;
        }

        var formatBox = new ComboBox { ItemsSource = new[] { loc["share.wide"], loc["share.square"] }, SelectedIndex = 0, Width = 160 };
        formatBox.SelectionChanged += (_, _) =>
        {
            format = formatBox.SelectedIndex == 1 ? CompanionShareFormat.Square : CompanionShareFormat.Wide;
            ShowPreview();
        };
        var save = new Button { Content = loc["share.save"], IsDefault = true, Padding = new Thickness(14, 5) };
        save.Click += (_, _) => _ = SaveAsync();
        var close = new Button { Content = loc["share.close"], IsCancel = true, Padding = new Thickness(14, 5) };
        close.Click += (_, _) => Close();
        status = Text("", "QpMuted", 12);

        var formatRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        formatRow.Children.Add(new TextBlock { Text = loc["share.format"], VerticalAlignment = VerticalAlignment.Center });
        formatRow.Children.Add(formatBox);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Right };
        buttons.Children.Add(close);
        buttons.Children.Add(save);
        var stack = new StackPanel { Spacing = 10, Margin = new Thickness(20, 18) };
        stack.Children.Add(preview);
        stack.Children.Add(formatRow);
        stack.Children.Add(Text(loc["share.note"], "QpMuted", 12));
        stack.Children.Add(status);
        stack.Children.Add(buttons);
        Content = stack;
        ShowPreview();
    }

    void ShowPreview()
    {
        preview.Height = 520.0 * CompanionShareFormats.Height(format) / CompanionShareFormats.Width(format);
        preview.Child = new ShareImageControl(content, appearance, format);
    }

    async Task SaveAsync()
    {
        try
        {
            var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
            {
                Title = loc["share.title"],
                SuggestedFileName = "quotapilot-share.png",
                DefaultExtension = "png",
                ShowOverwritePrompt = true,
                FileTypeChoices = new[] { new FilePickerFileType("PNG") { Patterns = new[] { "*.png" }, MimeTypes = new[] { "image/png" } } },
            });
            if (file is null) return;
            var png = ShareImageRenderer.Png(content, appearance, format);
            if (file.TryGetLocalPath() is { } localPath) PrivateFile.WriteAtomic(localPath, png);   // owner-only temporary file in the same folder, then replace
            else
            {
                // No local path (a provider that hands out a stream only): one write, with the old image truncated only when the new bytes are ready.
                await using var stream = await file.OpenWriteAsync();
                if (stream.CanSeek) stream.SetLength(0);
                await stream.WriteAsync(png);
            }
            status.Text = loc["share.saved"];
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            TrayLog.Warn("share.save.failed", ("error", e.GetType().Name));
            status.Text = loc["share.failed"];
        }
    }
}
