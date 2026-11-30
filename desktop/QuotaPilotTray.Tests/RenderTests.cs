using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Styling;
using Avalonia.VisualTree;
using Avalonia.Media;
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

    [AvaloniaTheory]
    [InlineData("bars")]
    [InlineData("detailed")]
    public void RendersCardWithSystemReadings(string style)
    {
        var options = new CardOptions { Style = style, SystemFields = SystemLine.Fields, Multiple = style == "detailed" };
        var line = SystemLine.Format(new SystemReading(54, 8, null, 78, 96), options.SystemFields, false);
        var view = new CardView(CardModel.From(Load("ok.json"), Now, En, null, options).WithSystem(line), En);
        var window = new Window
        {
            Content = view, SizeToContent = SizeToContent.WidthAndHeight, RequestedThemeVariant = ThemeVariant.Dark,
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse("#2B3A55")),
        };
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var path = Path.Combine(OutDir(), $"card-system-{style}-en.png");
        frame!.Save(path);
        Assert.True(new FileInfo(path).Length > 3000);
        window.Close();
    }

    [AvaloniaTheory]
    [InlineData("empty.json", true)]
    [InlineData("ok.json", false)]
    public void MultipleQuotasListExplainsWhenThereAreNoWindows(string fixture, bool explained)
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { Language = "en", MultipleQuotas = true }, Path.Combine(dir, "tray-settings.json"))
            { Status = Load(fixture) };
            var window = new SettingsWindow(model, 1) { Height = 960 };
            window.Show();
            var texts = Avalonia.VisualTree.VisualExtensions.GetVisualDescendants(window).OfType<TextBlock>().Select(t => t.Text).ToList();
            Assert.Equal(explained, texts.Contains(En["set.noQuotaWindows"]));
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            if (explained) frame!.Save(Path.Combine(OutDir(), "settings-card-no-windows-en.png"));
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public void RendersApiUsageSectionWithMaskedKey()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cfg = new CliConfig(true, true, "auto", new Dictionary<string, string>(), null) { ApiUsage = true };
            var cli = new FakeCli { Config = cfg, ApiKeyJson = "{\"enabled\":true,\"storeAvailable\":true,\"providers\":[{\"id\":\"openai\",\"name\":\"OpenAI\",\"hasKey\":true,\"masked\":\"••••cdef\"},{\"id\":\"anthropic\",\"name\":\"Anthropic\",\"hasKey\":false,\"masked\":null}]}" };
            var model = new SettingsModel(cli, new FakeAutostart(), En, new TraySettings { Language = "en" }, Path.Combine(dir, "tray-settings.json")) { Status = Load("ok.json"), ClaudeInstalled = true };
            model.ReloadAsync().GetAwaiter().GetResult();
            var window = new SettingsWindow(model, 2) { Height = 1100 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            frame!.Save(Path.Combine(OutDir(), "settings-agents-api-usage-en.png"));
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public void RendersAgentsTabWithEveryDetectedAgent()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cfg = new CliConfig(true, true, "prefer:antigravity",
                new Dictionary<string, string> { ["web"] = "gemini", ["review"] = "antigravity", ["plan"] = "grok", ["implement"] = "auto" }, "claude");
            var model = new SettingsModel(new FakeCli { Config = cfg, DoctorJson = File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "doctor-windows.json")) }, new FakeAutostart(), En,
                new TraySettings { Language = "en" }, Path.Combine(dir, "tray-settings.json"))
            { Status = Load("multi-agent.json"), ClaudeInstalled = true };
            model.ReloadAsync().GetAwaiter().GetResult();
            var window = new SettingsWindow(model, 2) { Height = 960 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            var path = Path.Combine(OutDir(), "settings-3-agents-multi-en.png");
            frame!.Save(path);
            Assert.True(new FileInfo(path).Length > 8000, "PNG looks blank: " + path);
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaTheory]
    [InlineData("bars", false, false, "en")]
    [InlineData("compact", false, false, "en")]
    [InlineData("detailed", false, false, "en")]
    [InlineData("bars", false, false, "zh")]
    [InlineData("compact", false, false, "zh")]
    [InlineData("detailed", false, false, "zh")]
    [InlineData("detailed", true, false, "en")]
    [InlineData("bars", true, false, "zh")]
    [InlineData("compact", false, true, "en")]
    public void RendersEachCardStyleToPng(string style, bool collapsed, bool custom, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var options = new CardOptions { Style = style, Collapsed = collapsed, CustomColors = custom, TextColor = "#102030", BackgroundColor = "#E8D9A0", Multiple = style == "detailed", Sort = "mostUsed" };
        var view = new CardView(CardModel.From(Load("ok.json"), Now, loc, null, options), loc);
        var window = new Window
        {
            Content = view, SizeToContent = SizeToContent.WidthAndHeight, RequestedThemeVariant = ThemeVariant.Dark,
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse("#2B3A55")),
        };
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        var name = $"card-style-{style}{(collapsed ? "-collapsed" : "")}{(custom ? "-custom" : "")}-{lang}.png";
        frame!.Save(Path.Combine(OutDir(), name));
        Assert.Equal((int)options.Width, frame.PixelSize.Width);
        Assert.True(collapsed ? frame.PixelSize.Height < 60 : frame.PixelSize.Height > 90, $"{name} height {frame.PixelSize.Height}");
        // The collapsed card is just the title row, with the first window's percentage.
        var texts = view.GetVisualDescendants().OfType<TextBlock>().Select(t => t.Text).ToList();
        if (collapsed) { Assert.Contains(texts, t => t is not null && t.StartsWith("Codex 92%")); Assert.DoesNotContain(texts, t => t == "5h"); }
        window.Close();
    }

    [AvaloniaTheory]
    [InlineData("detailed", "en")]
    [InlineData("compact", "zh")]
    public void SettingsCardTabAppliesTheChosenOptions(string style, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var model = new SettingsModel(new FakeCli(), new FakeAutostart(), loc,
                new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en", CardStyle = style, CustomColors = true, QuotaSort = "mostUsed", PinnedProvider = "claude", WindowIds = ["codex:primary", "claude:five_hour:primary"] },
                Path.Combine(dir, "tray-settings.json")) { Status = Load("ok.json") };
            var window = new SettingsWindow(model, 1) { Height = 960 };
            window.Show();
            window.UpdateLayout();
            var combos = window.GetVisualDescendants().OfType<ComboBox>().ToList();
            Assert.All(combos.Take(3), c => Assert.True(c.IsEnabled));
            Assert.Equal(Array.IndexOf(CardOptions.Styles, style), combos[0].SelectedIndex);
            // Display-only options are live, so their "not available" note must not claim otherwise.
            Assert.DoesNotContain(window.GetVisualDescendants().OfType<TextBlock>(), t => t.Text is { } x && x.Contains("Bars style and shows every"));
            var frame = window.CaptureRenderedFrame();
            frame!.Save(Path.Combine(OutDir(), $"settings-card-{style}-{lang}.png"));
            // Changing the style in the window reaches the model at once.
            combos[0].SelectedIndex = 2;
            Assert.Equal("bars", model.Tray.CardStyle);
            window.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public void SavedCardPositionSurvivesShow()
    {
        var card = new CardWindow(En);
        card.SetModel(CardModel.From(Load("ok.json"), Now, En));
        card.SetOverlay(true, new PixelPoint(40, 60));
        card.Present();
        Avalonia.Threading.Dispatcher.UIThread.RunJobs();
        Assert.Equal(new PixelPoint(40, 60), card.Position);
        // A setting change that does not switch the mode does not move it.
        card.Position = new PixelPoint(300, 300);
        card.SetOverlay(true, new PixelPoint(40, 60));
        Avalonia.Threading.Dispatcher.UIThread.RunJobs();
        Assert.Equal(new PixelPoint(300, 300), card.Position);
        card.Close();
    }

    [AvaloniaTheory]
    [InlineData("ja")]
    [InlineData("de")]
    [InlineData("zh-Hans")]
    [InlineData("ko")]
    [InlineData("pt-BR")]
    public void RendersCardAndSettingsGeneralInOtherLanguages(string lang)
    {
        var loc = new Loc(lang);
        var model = CardModel.From(Load("ok.json"), Now, loc, null, new CardOptions { Style = "detailed", Multiple = true });
        var window = new Window { Content = new CardView(model, loc), Width = CardView.CardWidth, SizeToContent = SizeToContent.Height, RequestedThemeVariant = ThemeVariant.Dark,
            Background = new Avalonia.Media.SolidColorBrush(Avalonia.Media.Color.Parse("#2B3A55")) };
        window.Show();
        window.CaptureRenderedFrame()!.Save(Path.Combine(OutDir(), $"card-lang-{lang}.png"));
        window.Close();

        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var sm = new SettingsModel(new FakeCli(), new FakeAutostart(), loc, new TraySettings { Language = lang }, Path.Combine(dir, "tray-settings.json")) { Status = Load("ok.json") };
            var sw = new SettingsWindow(sm, 0) { Height = 640 };
            sw.Show();
            sw.UpdateLayout();
            var combo = sw.GetVisualDescendants().OfType<ComboBox>().First();
            Assert.Equal(11, combo.ItemCount); // follow system + the ten languages
            Assert.Equal(Array.IndexOf(TraySettings.Languages, lang), combo.SelectedIndex);
            sw.CaptureRenderedFrame()!.Save(Path.Combine(OutDir(), $"settings-1-general-{lang}.png"));
            sw.Close();
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaTheory]
    [InlineData(1.25, "en")]
    [InlineData(1.5, "en")]
    [InlineData(1.25, "zh")]
    [InlineData(1.5, "zh")]
    public void SettingsTabsStayReadableAtWindowsLikeTextScale(double scale, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var dir = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        try
        {
            var cfg = new CliConfig(true, true, "preferCodex", new Dictionary<string, string> { ["web"] = "codex", ["review"] = "codex", ["plan"] = "claude", ["implement"] = "auto" }, "claude");
            var model = new SettingsModel(new FakeCli { Config = cfg }, new FakeAutostart(), loc,
                new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en" }, Path.Combine(dir, "tray-settings.json")) { Status = Load("ok.json"), ClaudeInstalled = true };
            model.ReloadAsync().GetAwaiter().GetResult();
            for (var tab = 0; tab < 5; tab++)
            {
                var window = new SettingsWindow(model, tab) { Height = 1200 };
                window.Show();
                window.FontSize = 13 * scale;
                window.UpdateLayout();
                foreach (var t in window.GetVisualDescendants().OfType<TextBlock>().Where(t => t.IsVisible && t.TextWrapping == Avalonia.Media.TextWrapping.Wrap && !string.IsNullOrEmpty(t.Text)))
                    Assert.True(t.Bounds.Width <= SettingsWindow.ContentWidth + 1 && t.DesiredSize.Height >= t.FontSize, $"clipped: {t.Text}");
                if (tab == 0)
                    foreach (var f in window.GetVisualDescendants().OfType<TextBox>().Cast<Control>().Concat(window.GetVisualDescendants().OfType<ComboBox>()))
                        Assert.True(f.Bounds.Width > 40 && f.Bounds.Height > 16, "field not laid out");
                Assert.DoesNotContain(window.GetVisualDescendants().OfType<TextBlock>(), t => t.Text is { } x && (x.Contains("HKCU") || x == loc["set.orchestrator"]));
                var frame = window.CaptureRenderedFrame();
                frame!.Save(Path.Combine(OutDir(), $"settings-{tab + 1}-{lang}-scale{scale.ToString(System.Globalization.CultureInfo.InvariantCulture)}.png"));
                window.Close();
            }
        }
        finally { try { Directory.Delete(dir, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public void SettingsWindowBackgroundIsOpaque()
    {
        var model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-" + Guid.NewGuid().ToString("N"), "t.json"));
        var window = new SettingsWindow(model, 0);
        window.Show();
        Assert.Equal(255, ((Avalonia.Media.ISolidColorBrush)window.Background!).Color.A);
        Assert.Equal([Avalonia.Controls.WindowTransparencyLevel.None], window.TransparencyLevelHint);
        window.Close();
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
