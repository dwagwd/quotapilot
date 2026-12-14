using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

/// <summary>Pilot's drawing data: a direct port of the Swift numbers, compared with the file the Swift side generates.</summary>
public class CompanionDrawingTests
{
    [Fact]
    public void DrawingMatchesTheSwiftGoldenFile()
    {
        // The file is linked into the test output by the test project (Tests/Fixtures/companion-drawing.txt of the repository); a Windows checkout may have CRLF line ends.
        var expected = TestSupport.Fixture("companion-drawing.txt").Replace("\r\n", "\n");
        var actual = CompanionDrawing.GoldenText();
        var expectedLines = expected.Split('\n');
        var actualLines = actual.Split('\n');
        for (var i = 0; i < Math.Min(expectedLines.Length, actualLines.Length); i++)
            Assert.True(expectedLines[i] == actualLines[i], $"line {i + 1}:\nexpected {expectedLines[i]}\nactual   {actualLines[i]}");
        Assert.Equal(expectedLines.Length, actualLines.Length);
        Assert.Equal(expected, actual);
    }

    [Fact]
    public void EveryMoodHasShapesAndAPalette()
    {
        foreach (var mood in CompanionMoods.All)
        {
            var drawing = CompanionDrawing.Make(mood);
            Assert.Equal(mood, drawing.Mood);
            Assert.True(drawing.Shapes.Count >= 4, mood.ToString());
            Assert.All(drawing.Shapes, shape => Assert.True(shape.Fill is not null || shape.Stroke is not null));
            foreach (var ink in CompanionPalette.AllInks)
                foreach (var appearance in new[] { CompanionAppearance.Light, CompanionAppearance.Dark })
                {
                    var c = CompanionPalette.Color(ink, mood, appearance);
                    Assert.InRange(c.Red, 0, 1); Assert.InRange(c.Green, 0, 1); Assert.InRange(c.Blue, 0, 1); Assert.InRange(c.Alpha, 0, 1);
                }
        }
    }

    [Fact]
    public void ThePlaneKeepsInsideTheCanvas()
    {
        foreach (var mood in CompanionMoods.All)
            foreach (var shape in CompanionDrawing.Make(mood).Shapes)
                foreach (var op in shape.Ops)
                    foreach (var p in new[] { op.A, op.B, op.C })
                    {
                        Assert.InRange(p.X, -5, 105);
                        Assert.InRange(p.Y, -5, 105);
                    }
    }

    [Fact]
    public void HaloIsDarkUnderLightMarksAndLightUnderDarkOnes()
    {
        // Rec. 709 luma of the light-appearance colour against 0.58.
        Assert.Equal(CompanionInk.HaloDark, CompanionDrawing.HaloInk(CompanionInk.SparkleA, CompanionMood.Celebrating));   // yellow is bright
        Assert.Equal(CompanionInk.HaloLight, CompanionDrawing.HaloInk(CompanionInk.Accent, CompanionMood.Grounded));   // indigo is dark
        Assert.Equal(CompanionInk.HaloLight, CompanionDrawing.HaloInk(CompanionInk.Sweat, CompanionMood.Worried));   // blue is dark
        Assert.Equal(0.58, CompanionDrawing.HaloThreshold);
        // Every coloured mark is preceded by its halo shape.
        var shapes = CompanionDrawing.Make(CompanionMood.Celebrating).Shapes;
        var sparkle = shapes.Select((s, i) => (s, i)).First(x => x.s.Fill == CompanionInk.SparkleA);
        Assert.Equal(CompanionInk.HaloDark, shapes[sparkle.i - 1].Stroke);
        Assert.Equal(2.4, shapes[sparkle.i - 1].LineWidth, 6);
    }

    [Fact]
    public void PosesAndSizes()
    {
        Assert.Equal((-14.0, 0.0, -2.0), CompanionDrawing.Pose(CompanionMood.Celebrating));
        Assert.Equal((0.0, 0.0, 10.0), CompanionDrawing.Pose(CompanionMood.Grounded));
        Assert.Equal(40, CompanionSizes.Points("small"));
        Assert.Equal(64, CompanionSizes.Points("medium"));
        Assert.Equal(96, CompanionSizes.Points("large"));
        Assert.Equal(64, CompanionSizes.Points("nonsense"));
        Assert.Equal("large", CompanionSizes.Normalize(" L "));
        Assert.Equal("medium", CompanionSizes.Normalize(null));
    }

    [Fact]
    public void ColoursAreTheDocumentedSystemColours()
    {
        var accent = CompanionPalette.Color(CompanionInk.Accent, CompanionMood.Cruising, CompanionAppearance.Light);
        Assert.Equal(0x34 / 255.0, accent.Red, 6);
        Assert.Equal(0xC7 / 255.0, accent.Green, 6);
        Assert.Equal(0x59 / 255.0, accent.Blue, 6);
        var unknownBody = CompanionPalette.Color(CompanionInk.Body, CompanionMood.Unknown, CompanionAppearance.Dark);
        Assert.Equal(0x3A / 255.0, unknownBody.Red, 6);
        Assert.Equal(0.7, CompanionPalette.Color(CompanionInk.HaloLight, CompanionMood.Alert, CompanionAppearance.Dark).Alpha, 6);
    }
}
