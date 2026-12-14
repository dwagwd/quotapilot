using Avalonia.Headless.XUnit;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>QP-A-14: Pilot's expiry timers with an injected, fractional clock. A celebration lasts through its fifth minute and ends once, without another poll.</summary>
public class CompanionControllerTests
{
    const double T = 1_800_000_000.0;

    static StatusSnapshot Snapshot(double used, double resetsAt) =>
        StatusParser.Parse("{\"windows\":[{\"id\":\"codex:primary\",\"name\":\"Codex\",\"usedPercent\":" + used + ",\"windowDurationMins\":300,\"resetsAt\":" + resetsAt.ToString("0") + ",\"limitReached\":false}],\"errors\":{},\"codexAccount\":\"A\"}");

    [AvaloniaFact]
    public void ACelebrationEndsOnceJustAfterItsFifthMinuteWithNoFurtherPoll()
    {
        var now = T;
        var settings = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { CompanionEnabled = true, RefreshValue = 2, RefreshUnit = "hours" });
        var controller = new CompanionController(settings, () => En, () => { }, () => now);
        try
        {
            controller.Update(Snapshot(5, T + 18000), now);
            controller.NoteResets([("codex:primary", "A")], "A", now);
            Assert.Equal(CompanionMood.Celebrating, controller.Pilot!.ShownMood);
            Assert.True(controller.ChangeTimerRunning);
            // The timer is set past the boundary, not on it.
            Assert.InRange(controller.ChangeTimerInterval.TotalSeconds, 300.0, 300.5);
            foreach (var (elapsed, expected) in new[] { (299.9, CompanionMood.Celebrating), (300.0, CompanionMood.Celebrating), (300.5, CompanionMood.Cruising), (301.0, CompanionMood.Cruising) })
            {
                now = T + elapsed;
                controller.OnChangeTimer();
                Assert.Equal(expected, controller.Pilot!.ShownMood);
            }
            // After the transition the only timer left is the reading's own staleness deadline, far away: no idle loop.
            Assert.True(controller.ChangeTimerRunning);
            Assert.True(controller.ChangeTimerInterval.TotalSeconds > 30);
        }
        finally { controller.Dispose(); }
    }

    [AvaloniaFact]
    public void ARefreshAtTheExactBoundaryStillSchedulesTheEnd()
    {
        var now = T;
        var settings = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { CompanionEnabled = true, RefreshValue = 2, RefreshUnit = "hours" });
        var controller = new CompanionController(settings, () => En, () => { }, () => now);
        try
        {
            controller.Update(Snapshot(5, T + 18000), now);
            controller.NoteResets([("codex:primary", "A")], "A", now);
            now = T + 300.0;   // the clock reads exactly the boundary: still celebrating, and a timer must still be waiting
            controller.OnChangeTimer();
            Assert.Equal(CompanionMood.Celebrating, controller.Pilot!.ShownMood);
            Assert.True(controller.ChangeTimerRunning);
            Assert.InRange(controller.ChangeTimerInterval.TotalSeconds, 0.25, 1.0);
            now = T + 300.25;
            controller.OnChangeTimer();
            Assert.Equal(CompanionMood.Cruising, controller.Pilot!.ShownMood);
        }
        finally { controller.Dispose(); }
    }
}

/// <summary>QP-A-22: the decisions behind the Win32 calls (testable on every platform).</summary>
public class PilotSystemTests
{
    [Fact]
    public void AZeroStyleWithoutAnErrorIsValidAndWithAnErrorIsAFailure()
    {
        Assert.False(NoActivate.StyleReadFailed(0, 0));
        Assert.True(NoActivate.StyleReadFailed(0, 1400));
        Assert.False(NoActivate.StyleReadFailed(0x80, 1400));
    }

    [Fact]
    public void FocusGoesBackOnlyWhilePilotOrItsMenuStillOwnsIt()
    {
        IntPtr previous = 10, own = 20, third = 30, menu = 40;
        Assert.True(NoActivate.ShouldRestoreFocus(previous, own, own, IntPtr.Zero));       // Esc on the menu: Pilot has the focus
        Assert.True(NoActivate.ShouldRestoreFocus(previous, own, menu, own));              // the menu popup is owned by Pilot
        Assert.False(NoActivate.ShouldRestoreFocus(previous, own, third, third));          // the person clicked another application
        Assert.False(NoActivate.ShouldRestoreFocus(IntPtr.Zero, own, own, own));           // nothing to go back to
        Assert.False(NoActivate.ShouldRestoreFocus(own, own, own, own));                   // never to itself
    }
}
