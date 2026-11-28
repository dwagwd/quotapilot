using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Styling;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

[assembly: AvaloniaTestApplication(typeof(QuotaPilotTray.Tests.TestAppBuilder))]

namespace QuotaPilotTray.Tests;

public class TestApp : Application
{
    public override void Initialize() => Theme.Apply(this);
}

public static class TestAppBuilder
{
    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<TestApp>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false });
}

/// <summary>Renders the card to PNG files (screenshots/ next to the test binary, or QUOTAPILOT_SCREENSHOT_DIR) as evidence for reviewers.</summary>
public class RenderTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    [AvaloniaTheory]
    [InlineData("ok.json", "light", "en")]
    [InlineData("ok.json", "dark", "en")]
    [InlineData("ok.json", "dark", "zh")]
    [InlineData("limit-reached.json", "light", "en")]
    [InlineData("client-missing.json", "dark", "en")]
    public void RendersCardToPng(string fixture, string theme, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var model = CardModel.From(Load(fixture), Now, loc);
        var window = new Window
        {
            Content = new CardView(model, loc), Width = CardView.CardWidth, SizeToContent = SizeToContent.Height,
            RequestedThemeVariant = theme == "dark" ? ThemeVariant.Dark : ThemeVariant.Light,
            // A desktop-like color behind the translucent card.
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse(theme == "dark" ? "#2B3A55" : "#C9D6E3")),
        };
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var path = Path.Combine(OutDir(), $"card-{Path.GetFileNameWithoutExtension(fixture)}-{theme}-{lang}.png");
        frame!.Save(path);
        var info = new FileInfo(path);
        Assert.True(info.Length > 3000, "PNG looks blank: " + path);
        Assert.Equal((int)CardView.CardWidth, frame.PixelSize.Width);
        Assert.True(frame.PixelSize.Height > 100);
    }

    [AvaloniaTheory]
    [InlineData("en")]
    [InlineData("zh")]
    public void RendersClaudeConsentToPng(string lang)
    {
        var window = new ConsentWindow(lang == "zh" ? Zh : En, _ => { })
        {
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse("#2B3A55")),
        };
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var path = Path.Combine(OutDir(), $"consent-claude-{lang}.png");
        frame!.Save(path);
        Assert.True(new FileInfo(path).Length > 3000, "PNG looks blank: " + path);
    }

    [AvaloniaTheory]
    [InlineData(0, "general", "en")]
    [InlineData(1, "card", "en")]
    [InlineData(2, "agents", "en")]
    [InlineData(3, "privacy", "en")]
    [InlineData(4, "advanced", "en")]
    [InlineData(0, "general", "zh")]
    [InlineData(1, "card", "zh")]
    [InlineData(2, "agents", "zh")]
    [InlineData(3, "privacy", "zh")]
    [InlineData(4, "advanced", "zh")]
    public void RendersSettingsTabsToPng(int tab, string name, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cfg = new CliConfig(true, true, "preferCodex",
                new Dictionary<string, string> { ["web"] = "codex", ["review"] = "codex", ["plan"] = "claude", ["implement"] = "auto" }, "claude");
            var model = new SettingsModel(new FakeCli { Config = cfg }, new FakeAutostart(), loc,
                new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en" }, Path.Combine(dir, "tray-settings.json"))
            { Status = Load("ok.json"), ClaudeInstalled = true };
            model.ReloadAsync().GetAwaiter().GetResult();
            // Taller than the real window (which scrolls) so the picture shows the whole tab.
            var window = new SettingsWindow(model, tab) { Height = 960 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            var path = Path.Combine(OutDir(), $"settings-{tab + 1}-{name}-{lang}.png");
            frame!.Save(path);
            Assert.True(new FileInfo(path).Length > 8000, "PNG looks blank: " + path);
            Assert.Equal((int)SettingsWindow.WindowWidth, frame.PixelSize.Width);
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public void SettingsWindowShowsInvalidIntervalErrorAndRevertsTheField()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings(), Path.Combine(dir, "tray-settings.json"));
            var window = new SettingsWindow(model, 0);
            window.Show();
            Assert.False(model.TrySetRefresh("zzz", "minutes"));
            Avalonia.Threading.Dispatcher.UIThread.RunJobs();
            var frame = window.CaptureRenderedFrame();
            frame!.Save(Path.Combine(OutDir(), "settings-1-general-invalid-interval-en.png"));
            Assert.Equal(En["set.invalidInterval"], model.VisibleError);
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }
}
