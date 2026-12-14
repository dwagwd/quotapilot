using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>Renders Pilot and the share image headless (PNG files next to the other screenshots) and checks size and content.</summary>
public class CompanionRenderTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    static readonly byte[] PngMagic = [0x89, 0x50, 0x4E, 0x47];

    static CompanionShareContent Reset(string id = "codex:primary", int? mins = 10080)
    {
        var window = new CompanionWindow(id, "Codex", 1, false, false, false, 1_003_600, mins, null);
        var state = Companion.State([window], 1_000_000, null, null, "all", [new CompanionReset(id, 999_990)]);
        return CompanionShareContent.Make(state, En)!;
    }

    static CompanionShareContent Status()
    {
        var window = new CompanionWindow("codex:primary", "Codex", 28, false, false, false, 1_003_600, 300, null);
        return CompanionShareContent.Make(Companion.State([window], 1_000_000), En)!;
    }

    [AvaloniaTheory]
    [InlineData(CompanionShareFormat.Wide, 1200, 630)]
    [InlineData(CompanionShareFormat.Square, 1080, 1080)]
    public void TheShareImageHasTheSocialSizesAndContent(CompanionShareFormat format, int width, int height)
    {
        foreach (var (name, content) in new[] { ("reset", Reset()), ("status", Status()) })
        {
            byte[]? light = null;
            foreach (var appearance in new[] { CompanionAppearance.Light, CompanionAppearance.Dark })
            {
                using (var bitmap = ShareImageRenderer.Render(content, appearance, format))
                    Assert.Equal(new PixelSize(width, height), bitmap.PixelSize);
                var png = ShareImageRenderer.Png(content, appearance, format);
                Assert.True(png.Length > 4_000, $"{name} {appearance} looks blank ({png.Length} bytes)");
                Assert.Equal(PngMagic, png.Take(4).ToArray());
                File.WriteAllBytes(Path.Combine(OutDir(), $"share-{name}-{format.ToString().ToLowerInvariant()}-{appearance.ToString().ToLowerInvariant()}.png"), png);
                if (light is null) light = png; else Assert.NotEqual(light, png);   // light and dark differ
            }
        }
        // A reset and the on-demand image differ too.
        Assert.NotEqual(ShareImageRenderer.Png(Reset(), CompanionAppearance.Light, format), ShareImageRenderer.Png(Status(), CompanionAppearance.Light, format));
    }

    [AvaloniaTheory]
    [InlineData(CompanionMood.Cruising)]
    [InlineData(CompanionMood.Alert)]
    [InlineData(CompanionMood.Worried)]
    [InlineData(CompanionMood.Grounded)]
    [InlineData(CompanionMood.Celebrating)]
    [InlineData(CompanionMood.Unknown)]
    public void PilotRendersAtItsSizeForEveryMood(CompanionMood mood)
    {
        var window = new PilotWindow(En);
        window.Configure(En, "large", true, true);
        window.SetMood(mood, Companion.Line(new CompanionState(mood, "codex:primary", null, "Codex", 300, 40), En));
        window.Show();
        var frame = window.CaptureRenderedFrame();
        Assert.NotNull(frame);
        Assert.Equal(96, frame!.PixelSize.Width);
        Assert.Equal(96, frame.PixelSize.Height);
        var path = Path.Combine(OutDir(), $"pilot-{mood.ToString().ToLowerInvariant()}.png");
        frame.Save(path);
        Assert.True(new FileInfo(path).Length > 400, "Pilot looks blank: " + path);
        Assert.Equal(mood, window.ShownMood);
        window.Close();
    }

    [AvaloniaFact]
    public void PilotDiffersBetweenMoods()
    {
        byte[] Capture(CompanionMood mood)
        {
            var window = new PilotWindow(En);
            window.Configure(En, "medium", true, false);
            window.SetMood(mood, "x");
            window.Show();
            var frame = window.CaptureRenderedFrame()!;
            using var stream = new MemoryStream();
            frame.Save(stream);
            window.Close();
            return stream.ToArray();
        }
        Assert.NotEqual(Capture(CompanionMood.Cruising), Capture(CompanionMood.Grounded));
    }

    [AvaloniaFact]
    public void TheContextMenuHasTheDocumentedItems()
    {
        var window = new PilotWindow(En);
        window.Configure(En, "small", false, true);
        var items = window.Menu!.Items.OfType<MenuItem>().ToList();
        Assert.Equal(new[] { En["companion.open"], En["companion.size"], En["companion.onTop"], En["companion.resetPosition"], En["share.menu"], En["companion.hide"] },
                     items.Select(i => i.Header as string).ToArray());
        var size = items.First(i => i.Header as string == En["companion.size"]);
        Assert.Equal(3, size.Items.Count);
        Assert.True(((MenuItem)size.Items[0]!).IsChecked);   // small is the chosen size
        Assert.False(items.First(i => i.Header as string == En["companion.onTop"]).IsChecked);
        window.Configure(En, "small", false, false);
        Assert.False(window.Menu!.Items.OfType<MenuItem>().First(i => i.Header as string == En["share.menu"]).IsEnabled);
    }

    [AvaloniaFact]
    public void ThePilotWindowRaisesItsMenuEvents()
    {
        var window = new PilotWindow(En);
        window.Configure(En, "medium", true, true);
        var seen = new List<string>();
        window.OpenCardRequested += () => seen.Add("open");
        window.ShareRequested += () => seen.Add("share");
        window.HideRequested += () => seen.Add("hide");
        window.ResetPositionRequested += () => seen.Add("reset");
        window.OnTopToggled += () => seen.Add("top");
        window.SizeChosen += s => seen.Add("size:" + s);
        foreach (var item in window.Menu!.Items.OfType<MenuItem>().ToList())
        {
            if (item.Header as string == En["companion.size"])
                foreach (var entry in item.Items.OfType<MenuItem>()) entry.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(MenuItem.ClickEvent));
            else item.RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(MenuItem.ClickEvent));
        }
        Assert.Equal(new[] { "open", "size:small", "size:medium", "size:large", "top", "reset", "share", "hide" }, seen);
    }

    [AvaloniaFact]
    public void ReleasingADragDropsPilotOnceAndNeverOpensTheCard_AndARealClickOpensItOnce()
    {
        var window = new PilotWindow(En);
        window.Configure(En, "large", true, true);
        window.SetMood(CompanionMood.Cruising, "x");
        window.Show();
        var opened = 0; var dropped = new List<Avalonia.PixelPoint>();
        window.OpenCardRequested += () => opened++;
        window.Dropped += p => dropped.Add(p);
        // Press, move well past the drag threshold, release: Avalonia raises PointerCaptureLost inside Capture(null), which must not turn this into a click.
        var start = window.Position;
        window.MouseDown(new Avalonia.Point(20, 20), Avalonia.Input.MouseButton.Left);
        window.MouseMove(new Avalonia.Point(60, 50));
        window.MouseUp(new Avalonia.Point(60, 50), Avalonia.Input.MouseButton.Left);
        Assert.Equal(0, opened);
        var moved = Assert.Single(dropped);
        Assert.Equal(window.Position, moved);
        Assert.NotEqual(start, moved);
        // A press and release in place is a click: the card opens once and nothing is dropped.
        window.MouseDown(new Avalonia.Point(30, 30), Avalonia.Input.MouseButton.Left);
        window.MouseUp(new Avalonia.Point(30, 30), Avalonia.Input.MouseButton.Left);
        Assert.Equal(1, opened);
        Assert.Single(dropped);
        window.Close();
    }
}
