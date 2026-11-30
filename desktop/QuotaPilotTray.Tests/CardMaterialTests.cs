using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Styling;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;

namespace QuotaPilotTray.Tests;

public class CardMaterialTests
{
    [Theory]
    [InlineData(true, 22000, true)]
    [InlineData(true, 26100, true)]
    [InlineData(true, 19045, false)]   // Windows 10: solid card
    [InlineData(false, 26100, false)]  // Linux and macOS builds: solid card
    public void MaterialIsOnlyForWindows11(bool windows, int build, bool expected) => Assert.Equal(expected, CardMaterial.Supported(windows, build));

    [Theory]
    [InlineData(CardMaterial.Text)]
    [InlineData(CardMaterial.Muted)]
    [InlineData(CardMaterial.Danger)]
    [InlineData(CardMaterial.Warn)]
    [InlineData(CardMaterial.Ok)]
    public void TextKeepsAtLeast4Point5ToOneOverAnyBackdrop(string color)
    {
        // White, black, grey and tinted desktops behind the blurred material, light and dark.
        Assert.True(CardMaterial.WorstContrast(color) >= 4.5, $"{color} worst contrast {CardMaterial.WorstContrast(color):0.00}");
    }

    [Fact]
    public void ContrastMathMatchesTheWcagReference()
    {
        Assert.Equal(21.0, CardMaterial.Ratio((255, 255, 255), (0, 0, 0)), 1);
        Assert.Equal(1.0, CardMaterial.Ratio((10, 20, 30), (10, 20, 30)), 3);
        Assert.Equal(CardMaterial.TintAlpha, Convert.ToInt32(CardMaterial.Tint.TrimStart('#')[..2], 16));
    }

    [Fact]
    public void WithoutTheTintTheOldMutedColorWouldFailOverWhite()
    {
        // The reason for the brighter palette: the solid card's muted grey is too dim on a light backdrop.
        Assert.True(CardMaterial.WorstContrast("#9B9BA4") < 4.5);
    }

    [AvaloniaFact]
    public void ApplyPaletteSetsAndClearsTheMaterialColors()
    {
        var resources = new ResourceDictionary();
        CardWindow.ApplyPalette(resources, true);
        foreach (var key in new[] { "QpBg", "QpText", "QpMuted", "QpDanger", "QpWarn", "QpOk", "QpCardRadius" }) Assert.True(resources.ContainsKey(key), key);
        Assert.Equal(new Avalonia.CornerRadius(8), resources["QpCardRadius"]);
        CardWindow.ApplyPalette(resources, false);
        Assert.Empty(resources);
    }

    [AvaloniaFact]
    public void ARealCardWindowStartsOnTheSolidCardWhereNoMaterialIsGiven()
    {
        var window = new CardWindow(new Loc("en"));
        window.Show();
        Assert.False(window.OnMaterial);   // headless: no Acrylic or Mica, so the solid fallback
        window.Close();
    }

    [AvaloniaTheory]
    [InlineData("white", "#FFFFFF")]
    [InlineData("black", "#000000")]
    [InlineData("blue", "#3A6EA5")]
    public void RendersTheCardOverMaterialBackdrops(string name, string backdrop)
    {
        var loc = new Loc("en");
        var status = StatusParser.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "ok.json")));
        var now = status.GeneratedAt;
        var view = new CardView(CardModel.From(status, now, loc, null, new CardOptions { Style = "bars" }).WithSystem("CPU 54% · GPU 8% · RAM 78% · Disk 96%"), loc);
        var window = new Window
        {
            Content = view, SizeToContent = SizeToContent.WidthAndHeight, RequestedThemeVariant = ThemeVariant.Dark,
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse(backdrop)),
            Padding = new Avalonia.Thickness(16),
        };
        CardWindow.ApplyPalette(window.Resources, true);
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        frame!.Save(Path.Combine(dir, $"card-material-over-{name}.png"));
        window.Close();
    }
}
