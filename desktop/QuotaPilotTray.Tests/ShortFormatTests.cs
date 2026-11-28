using QuotaPilotTray.Core;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>The macOS card's short tags and countdowns ("5h", "wk", " ↻4h42m").</summary>
public class ShortFormatTests
{
    [Theory]
    [InlineData(300, "5h")]
    [InlineData(10080, "wk")]
    [InlineData(1440, "1d")]
    [InlineData(43200, "30d")]
    [InlineData(90, "90m")]
    [InlineData(0, "?")]
    public void ShortWindow(int minutes, string expected) => Assert.Equal(expected, Format.ShortWindow(minutes, En));

    [Fact]
    public void ShortWindowNullAndChinese()
    {
        Assert.Equal("?", Format.ShortWindow(null, En));
        Assert.Equal("週", Format.ShortWindow(10080, Zh));
    }

    [Theory]
    [InlineData(86400, " ↻1d0h")]
    [InlineData(86399, " ↻23h59m")]
    [InlineData(3600, " ↻1h0m")]
    [InlineData(3599, " ↻59m")]
    [InlineData(30, " ↻1m")]
    [InlineData(450000, " ↻5d5h")]
    public void ShortCountdown(double seconds, string expected) => Assert.Equal(expected, Format.ShortCountdown(Now + seconds, Now));

    [Fact]
    public void ShortCountdownPastOrUnknownIsEmpty()
    {
        Assert.Equal("", Format.ShortCountdown(Now - 5, Now));
        Assert.Equal("", Format.ShortCountdown(Now, Now));
        Assert.Equal("", Format.ShortCountdown(null, Now));
    }

    [Fact]
    public void CardRowsCarryAgentTagAndCompactText()
    {
        var m = CardModel.From(Load("ok.json"), Now, En);
        Assert.Equal("All agents 766.6M", m.HeaderLine);
        Assert.Equal(["Codex", "Claude"], m.Rows.Select(r => r.Agent).Distinct());
        Assert.Equal("5h", m.Rows[0].Tag);
        Assert.Equal("wk", m.Rows[1].Tag);
        Assert.Equal("92% ↻1h20m", m.Rows[0].Compact);
        Assert.Equal("Plus", m.Rows[0].Plan);
    }

    [Theory]
    [InlineData("claude-plan: on\nagent-logs: on", true)]
    [InlineData("mode: auto\r\nclaude-plan: off\r\n", false)]
    [InlineData("nothing here", null)]
    public void ClaudePlanParsesConfigOutput(string output, bool? expected) => Assert.Equal(expected, ClaudePlan.Parse(output));

    [Fact]
    public void ClaudePlanRemembersThatItAsked()
    {
        var dir = Path.Combine(Path.GetTempPath(), "qp-tray-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            Assert.False(ClaudePlan.WasAsked(dir));
            ClaudePlan.MarkAsked(dir);
            Assert.True(ClaudePlan.WasAsked(dir));
        }
        finally { if (Directory.Exists(dir)) Directory.Delete(dir, true); }
    }
}
