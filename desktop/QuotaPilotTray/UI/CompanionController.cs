using Avalonia;
using Avalonia.Controls;
using Avalonia.Threading;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// Owns Pilot on the desktop: the window, its position per screen, the mood from the tray's own readings (the same rule as the macOS app, see <see cref="Companion"/>), the one-time first-run
/// offer, the small "share this reset" offer and the share window. Everything runs on the UI thread. Nothing here reads anything new: the tray hands it each good reading and each reset it finds.
/// </summary>
public sealed class CompanionController : IDisposable
{
    readonly SettingsModel settings;
    readonly Func<Loc> currentLoc;
    readonly Action openCard;
    readonly CompanionResetLog log = new();
    readonly DispatcherTimer changeTimer = new();
    PilotWindow? pilot;
    PilotOfferWindow? offer;
    ShareWindow? share;
    StatusSnapshot? snapshot;
    double readAt;
    bool offerPending;
    bool disposed;
    int sizePixels = 64;

    readonly Func<double> clock;

    /// <param name="clock">Unix time in fractional seconds (tests inject one); the default is the system clock with millisecond resolution.</param>
    public CompanionController(SettingsModel settings, Func<Loc> currentLoc, Action openCard, Func<double>? clock = null)
    {
        this.settings = settings; this.currentLoc = currentLoc; this.openCard = openCard;
        this.clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);
        changeTimer.Tick += (_, _) => OnChangeTimer();
        ReduceMotion.WarmUp();
    }

    Loc Loc => currentLoc();
    TraySettings Prefs => settings.Tray;
    // The clock is fractional: a whole-second clock could read exactly a boundary (a celebration's fifth minute, a reading's last fresh second) at the moment the timer fires
    // and leave the transition without another timer (QP-A-14).
    double Now() => clock();

    /// <summary>The timer that carries the mood to its next change (tests).</summary>
    internal bool ChangeTimerRunning => changeTimer.IsEnabled;
    internal TimeSpan ChangeTimerInterval => changeTimer.Interval;
    internal void OnChangeTimer() { changeTimer.Stop(); Refresh(); }

    /// <summary>The companion window while it exists (tests).</summary>
    internal PilotWindow? Pilot => pilot;

    // MARK: Inputs from the tray

    /// <summary>A good reading arrived.</summary>
    public void Update(StatusSnapshot next, double now)
    {
        snapshot = next; readAt = Now();
        Refresh();
    }

    /// <summary>Windows that reset were found in the last reading (whether or not a notification is sent): Pilot celebrates and, when the setting is on, offers to share.</summary>
    public void NoteResets(IEnumerable<(string WindowId, string? Account)> found, string? currentCodexAccount, double now)
    {
        if (log.Observe(found, currentCodexAccount, Now())) offerPending = true;
        Refresh();
    }

    /// <summary>A setting changed (show, size, on top, share offer).</summary>
    public void SettingsChanged() => Refresh();

    /// <summary>The interface language changed.</summary>
    public void LanguageChanged()
    {
        CloseOffer();
        Refresh();
    }

    // MARK: Rule

    Func<CompanionWindow, bool> StaleRule(double now)
    {
        // A reading older than one refresh interval plus a minute is as good as none (the macOS app's rule for the Codex reading).
        var deadline = readAt + Prefs.EffectiveInterval.TotalSeconds + 60;
        return w => w.Stale || w.IsBridgeStale(now) || now > deadline;
    }

    IReadOnlyList<string> Ticked(StatusSnapshot from) => Companion.EffectiveTicked(CompanionWindows.From(from), Prefs.WindowIds);

    CompanionState CurrentState(double now) =>
        snapshot is null ? new CompanionState(CompanionMood.Unknown)
                         : Companion.State(CompanionWindows.From(snapshot), now, Ticked(snapshot), null, WindowsPerAgentMode.Normalize(Prefs.WindowsPerAgent), log.Resets, StaleRule(now));

    CompanionState? ShareStateNow(double now) =>
        snapshot is null ? null
                         : Companion.ShareState(CompanionWindows.From(snapshot), now, Ticked(snapshot), null, WindowsPerAgentMode.Normalize(Prefs.WindowsPerAgent), log.Resets, StaleRule(now));

    // MARK: Refresh

    void Refresh()
    {
        if (disposed) return;
        var t = Prefs;
        if (!t.CompanionEnabled) { changeTimer.Stop(); CloseOffer(); ClosePilot(); return; }
        var now = Now();
        log.Prune(now);
        var loc = Loc;
        var state = CurrentState(now);
        var shareState = ShareStateNow(now);
        var created = pilot is null;
        pilot ??= CreatePilot();
        var size = CompanionSizes.Normalize(t.CompanionSize);
        var oldPixels = sizePixels;
        pilot.Configure(loc, size, t.CompanionOnTop, shareState is not null && CompanionShareContent.Make(shareState, loc) is not null);
        sizePixels = PixelsFor(size);
        pilot.SetMood(state.Mood, Companion.Line(state, loc, now));
        if (created) { Place(); pilot.Show(); }
        else if (oldPixels != sizePixels) Resize(oldPixels);

        // The share offer: once per reset seen, while Pilot is shown and celebrating, and only when the person left the setting on.
        if (CompanionShareOffer.ShouldHide(state)) { offerPending = false; CloseOffer(); }
        else if (offer is null && CompanionShareOffer.ShouldShow(offerPending, t.CompanionShareOnReset, true, false, state, loc)) { offerPending = false; ShowOffer(); }

        ScheduleNextChange(now);
    }

    void ScheduleNextChange(double now)
    {
        changeTimer.Stop();
        if (snapshot is null) return;
        var deadlines = new[] { readAt + Prefs.EffectiveInterval.TotalSeconds + 60 };
        if (Companion.NextChange(CompanionWindows.From(snapshot), log.Resets, now, deadlines) is { } at)
        {
            // A boundary is crossed only when the clock is past it (a celebration lasts through its fifth minute, a reading is fresh through its last second),
            // so the timer is set a little beyond it; and never below a quarter of a second, so a boundary reached early cannot spin the timer.
            changeTimer.Interval = TimeSpan.FromSeconds(Math.Clamp(at - now + 0.25, 0.25, 3600));
            changeTimer.Start();
        }
    }

    PilotWindow CreatePilot()
    {
        var window = new PilotWindow(Loc);
        window.OpenCardRequested += () => openCard();
        window.SizeChosen += s => settings.SetCompanionSize(s);
        window.OnTopToggled += () => settings.SetCompanionOnTop(!settings.Tray.CompanionOnTop);
        window.ResetPositionRequested += ResetPosition;
        window.ShareRequested += ShareNow;
        window.HideRequested += () => settings.SetCompanionEnabled(false);
        window.Dropped += OnDropped;
        window.Closed += (_, _) => { if (ReferenceEquals(pilot, window)) pilot = null; };
        return window;
    }

    void ClosePilot()
    {
        var window = pilot;
        pilot = null;
        window?.Close();
    }

    // MARK: Position

    int PixelsFor(string size, double scale = 0)
    {
        if (scale <= 0) scale = pilot?.RenderScaling ?? 1;
        return Math.Max(1, (int)Math.Round(CompanionSizes.Points(size) * scale));
    }

    IReadOnlyList<CompanionScreen> ScreensNow()
    {
        if (pilot is null) return [];
        var all = pilot.Screens.All;
        var keys = CompanionPlacement.ScreenKeys(all.Select(s => (Width: s.WorkingArea.Width, Height: s.WorkingArea.Height, Scale: s.Scaling)).ToList());
        return all.Select((s, i) => new CompanionScreen(keys[i], new PixelArea(s.WorkingArea.X, s.WorkingArea.Y, s.WorkingArea.Width, s.WorkingArea.Height))).ToList();
    }

    double ScaleAt(int x, int y) => pilot?.Screens.ScreenFromPoint(new PixelPoint(x, y))?.Scaling ?? pilot?.RenderScaling ?? 1;

    int MarginPixels(double scale) => (int)Math.Round(CompanionPlacement.Margin * scale);
    /// <summary>The card sits in the same corner: keep clear of it by its width plus a gap.</summary>
    int ReservePixels(double scale) => (int)Math.Round((CardView.CardWidth + 12) * scale);

    void Place()
    {
        if (pilot is null) return;
        var screens = ScreensNow();
        if (screens.Count == 0) return;
        var size = CompanionSizes.Normalize(Prefs.CompanionSize);
        var scale = screens[0].Area.Width > 0 ? ScaleAt(screens[0].Area.X, screens[0].Area.Y) : 1;
        var px = PixelsFor(size, scale);
        var spot = CompanionPlacement.Frame(px, Prefs.CompanionPositions, Prefs.CompanionLastScreen, screens, MarginPixels(scale), ReservePixels(scale));
        // The spot may be on a screen with another scale: size the window for that one and settle it again.
        var target = ScaleAt(spot.X, spot.Y);
        if (Math.Abs(target - scale) > 0.001)
        {
            px = PixelsFor(size, target);
            spot = CompanionPlacement.Frame(px, Prefs.CompanionPositions, Prefs.CompanionLastScreen, screens, MarginPixels(target), ReservePixels(target));
        }
        sizePixels = px;
        pilot.Position = new PixelPoint(spot.X, spot.Y);
    }

    void Resize(int oldPixels)
    {
        if (pilot is null) return;
        var screens = ScreensNow();
        var at = CompanionPlacement.Resized(pilot.Position.X, pilot.Position.Y, oldPixels, sizePixels, screens);
        pilot.Position = new PixelPoint(at.X, at.Y);
        MoveOffer();
    }

    void OnDropped(PixelPoint position)
    {
        if (pilot is null) return;
        var screens = ScreensNow();
        var settled = CompanionPlacement.Dropped(position.X, position.Y, sizePixels, screens);
        pilot.Position = new PixelPoint(settled.X, settled.Y);
        if (CompanionPlacement.Record(settled.X, settled.Y, sizePixels, screens) is { } spot)
            settings.RememberCompanionSpot(spot.Key, spot.X, spot.Y, Now());
        MoveOffer();
    }

    void ResetPosition()
    {
        if (pilot is null) return;
        var screens = ScreensNow();
        if (CompanionPlacement.Record(pilot.Position.X, pilot.Position.Y, sizePixels, screens) is not { } here) return;
        settings.ForgetCompanionSpot(here.Key);
        var area = screens.First(s => s.Key == here.Key).Area;
        var scale = ScaleAt(area.X, area.Y);
        var spot = CompanionPlacement.DefaultSpot(area, sizePixels, MarginPixels(scale), ReservePixels(scale));
        var settled = CompanionPlacement.Dropped(spot.X, spot.Y, sizePixels, screens);
        pilot.Position = new PixelPoint(settled.X, settled.Y);
        MoveOffer();
    }

    // MARK: Share

    void ShowOffer()
    {
        if (pilot is null || offer is not null) return;
        var window = new PilotOfferWindow(Loc);
        offer = window;
        window.Accepted += () => { if (ReferenceEquals(offer, window)) offer = null; ShareNow(); };
        window.Dismissed += () => { if (ReferenceEquals(offer, window)) offer = null; };
        // Hidden (fully transparent) until it has been moved next to Pilot, so it never flashes in the top-left corner.
        window.Opacity = 0;
        window.Opened += (_, _) => { MoveOffer(); window.Opacity = 1; };
        window.SizeChanged += (_, _) => { MoveOffer(); window.Opacity = 1; };
        window.Show();
    }

    void MoveOffer()
    {
        if (offer is not { } window || pilot is null) return;
        var extent = window.PixelExtent;
        if (extent.Width <= 0 || extent.Height <= 0) return;
        var screens = ScreensNow();
        if (screens.Count == 0) return;
        var here = CompanionPlacement.Record(pilot.Position.X, pilot.Position.Y, sizePixels, screens);
        var area = screens.FirstOrDefault(s => here is { } h && s.Key == h.Key).Area;
        if (area.Width <= 0) area = screens[0].Area;
        var spot = CompanionPlacement.OfferSpot(extent.Width, extent.Height, pilot.Position.X, pilot.Position.Y, sizePixels, area);
        window.Position = new PixelPoint(spot.X, spot.Y);
    }

    void CloseOffer()
    {
        var window = offer;
        offer = null;
        window?.Close();
    }

    /// <summary>Opens the share window for the current state, or says there is nothing to share.</summary>
    public void ShareNow()
    {
        var loc = Loc;
        var now = Now();
        var state = ShareStateNow(now);
        var content = state is null ? null : CompanionShareContent.Make(state, loc);
        if (content is null)
        {
            // No fresh reading at all is not the same as a limit with no headroom to show (a model-only window).
            var key = CurrentState(now).Mood == CompanionMood.Unknown ? "companion.unknown" : "share.nothingModel";
            new TextWindow(loc, loc["share.title"], loc[key], "").Show();
            return;
        }
        if (share is { } open) { open.Close(); }
        var window = new ShareWindow(loc, content);
        share = window;
        window.Closed += (_, _) => { if (ReferenceEquals(share, window)) share = null; };
        window.Show();
    }

    // MARK: First run

    /// <summary>Offers Pilot once to a new install: a small question; nothing is shown before the answer. "Show" turns it on, anything else leaves it off and the question is not asked again.</summary>
    public void OfferFirstRun()
    {
        if (Prefs.CompanionOffered || Prefs.CompanionEnabled) return;
        var loc = Loc;
        settings.SetCompanionOffered();
        new ConsentWindow(loc, "companion.menu", "companion.offer", "companion.show", "share.offerDismiss",
            yes => { if (yes) settings.SetCompanionEnabled(true); }, "companion.offerNote").Show();
    }

    public void Dispose()
    {
        disposed = true;
        changeTimer.Stop();
        CloseOffer();
        share?.Close();
        ClosePilot();
    }
}
