using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless.XUnit;
using Avalonia.Threading;
using Avalonia.VisualTree;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>0.10.2: always on top stays on top, a language change never takes the app down, and the card's text fits its width.</summary>
public class WindowsFixesTests
{
    static readonly string[] Eight = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de"];

    [AvaloniaFact]
    public void AlwaysOnTopKeepsTheCardTopmostAcrossRepeatedPresents()
    {
        var w = new CardWindow(En);
        w.SetOverlay(true, new PixelPoint(100, 100));
        w.SetModel(CardModel.Loading(En));
        w.Present();
        Dispatcher.UIThread.RunJobs();
        Assert.True(w.IsVisible);
        Assert.True(w.Topmost);
        for (var i = 0; i < 3; i++) { w.Present(); Assert.True(w.Topmost); Assert.True(w.IsVisible); }
        w.Close();
    }

    [AvaloniaFact]
    public void ShowHideToggleKeepsTheOverlayCardTopmostEachTimeItReopens()
    {
        var w = new CardWindow(En);
        w.SetOverlay(true, new PixelPoint(100, 100));
        w.SetModel(CardModel.Loading(En));
        for (var i = 0; i < 3; i++)
        {
            w.Present();
            Dispatcher.UIThread.RunJobs();
            Assert.True(w.IsVisible);
            Assert.True(w.Topmost);
            w.Hide();
            w.Topmost = false; // what Windows does to a hidden window
            Assert.False(w.IsVisible);
        }
        w.Present();
        Assert.True(w.Topmost);
        w.Close();
    }

    [AvaloniaFact]
    public void SwitchingThroughEightLanguagesWithTheCardOpenNeverThrows()
    {
        var w = new CardWindow(En);
        w.SetOverlay(true, new PixelPoint(100, 100));
        w.SetModel(CardModel.From(Load("ok.json"), Now, En));
        w.Present();
        foreach (var lang in Eight.Concat(Eight.Reverse()))
        {
            var loc = new Loc(lang);
            w.SetLoc(loc);
            w.SetModel(CardModel.From(Load("ok.json"), Now, loc));
            w.Present();
            Dispatcher.UIThread.RunJobs();
            Assert.True(w.IsVisible, lang);
        }
        w.Close();
    }

    [Fact]
    public void GuardSwallowsAStepFailureSoTheNextStepStillRuns()
    {
        var ran = false;
        TrayController.Guard("test.fail", () => throw new InvalidOperationException("boom"));
        TrayController.Guard("test.next", () => ran = true);
        Assert.True(ran);
    }

    [AvaloniaFact]
    public void NoTextInTheCardOverflowsItsWidthInAnyLanguage()
    {
        foreach (var lang in Eight)
        {
            var loc = new Loc(lang);
            var view = new CardView(CardModel.From(Load("ok.json"), Now, loc, null, new CardOptions { Style = "detailed", Multiple = true }), loc);
            var host = new Window { Content = view, Width = CardView.CardWidth, SizeToContent = SizeToContent.Height };
            host.Show();
            Dispatcher.UIThread.RunJobs();
            host.UpdateLayout();
            foreach (var t in view.GetVisualDescendants().OfType<TextBlock>().Where(t => t.IsVisible && !string.IsNullOrEmpty(t.Text)))
            {
                var origin = t.TranslatePoint(new Point(0, 0), host);
                Assert.True(origin is { } p && p.X >= -0.5 && p.X + t.Bounds.Width <= CardView.CardWidth + 0.5,
                    $"{lang}: '{t.Text}' spans {origin?.X}..{origin?.X + t.Bounds.Width} of {CardView.CardWidth}");
            }
            host.Close();
        }
    }
}
