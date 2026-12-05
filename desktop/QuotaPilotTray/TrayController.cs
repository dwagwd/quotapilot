using System.Reflection;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Platform;
using Avalonia.Threading;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;

namespace QuotaPilotTray;

/// <summary>
/// Owns the tray icon, menu and card. Data comes only from <see cref="IStatusSource"/> (the bundled CLI).
/// Later windows (statistics, settings, notifications) hang off this class and share its source and strings.
/// </summary>
public sealed class TrayController : IDisposable
{
    public static readonly TimeSpan Interval = TimeSpan.FromSeconds(60);
    readonly IStatusSource source;
    readonly IAutostart autostart;
    readonly ICliConfig cliConfig;
    readonly string? settingsPath;
    Loc loc;
    readonly TrayIcon tray;
    readonly CardWindow card;
    NativeMenuItem autostartItem = null!;
    NativeMenuItem onTopItem = null!;
    readonly string statePath;
    readonly AlertState alertState;
    readonly QuotaAlertService alerts;
    readonly PaceTracker pace;
    readonly INotifier notifier;
    readonly DispatcherTimer timer;
    readonly ISystemProbe probe = SystemProbes.Create();
    readonly DispatcherTimer systemTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    SystemReading lastReading = new(null, null, null, null, null);
    bool sampling;
    SettingsModel settingsModel;
    SettingsWindow? settingsWindow;
    StatusSnapshot? last;
    DateTime lastFetch = DateTime.MinValue;
    bool fetching;
    readonly DispatcherTimer autoConnectTimer = new() { Interval = TimeSpan.FromMinutes(30) };

    public TrayController(IStatusSource source, IAutostart autostart, Loc loc, bool showCardAfterFirstRead = false,
                          ICliConfig? cliConfig = null, TraySettings? traySettings = null, string? settingsPath = null)
    {
        this.source = source; this.autostart = autostart; this.loc = loc;
        this.cliConfig = cliConfig ?? new CliConfigClient();
        this.settingsPath = settingsPath;
        statePath = AlertState.PathNextTo(settingsPath);
        alertState = AlertState.Load(statePath);
        pace = new PaceTracker();
        alerts = new QuotaAlertService(alertState, pace);
        notifier = NotifierFactory.Create(a => Dispatcher.UIThread.Post(a));
        UpdateService.SweepTemp(Path.GetTempPath(), TimeSpan.FromMinutes(10));
        settingsModel = CreateSettingsModel(traySettings ?? TraySettings.Load(settingsPath));
        // Started again by the installer into a newer version: say so once (the version is remembered, so the next start is silent).
        if (settingsModel.Updates.UpdatedTo is { } updatedTo) { TrayLog.Info("update.done", ("version", updatedTo)); notifier.Show(loc.Format("upd.updatedTo", updatedTo), loc["upd.updatedBody"], () => Dispatcher.UIThread.Post(() => OpenSettings(0))); }
        card = new CardWindow(loc);
        card.RefreshRequested += () => _ = RefreshAsync();
        card.CollapseRequested += () => settingsModel.SetCollapsed(!settingsModel.Tray.Collapsed);
        card.Moved += p => settingsModel.SetCardPosition(p.X, p.Y);
        ApplyOverlay();
        card.SetModel(CardModel.Loading(loc).WithOptions(CardOptions.From(prefs)));

        var assembly = typeof(TrayController).Assembly.GetName().Name;
        tray = new TrayIcon
        {
            Icon = new WindowIcon(AssetLoader.Open(new Uri($"avares://{assembly}/Assets/tray.png"))),
            ToolTipText = loc["tip.none"],
            Menu = BuildMenu(),
            IsVisible = true,
        };
        tray.Clicked += (_, _) => OnTrayClicked();

        timer = new DispatcherTimer { Interval = prefs.EffectiveInterval };
        timer.Tick += (_, _) => _ = RefreshAsync();
        timer.Start();
        systemTimer.Tick += (_, _) => _ = SampleSystemAsync();
        systemTimer.Start();
        // "Connect detected agents automatically": at start and every 30 minutes, only after the person agreed in Settings.
        autoConnectTimer.Tick += (_, _) => _ = AutoConnectAsync();
        autoConnectTimer.Start();
        TrayLog.Info("tray.started", ("version", AppVersion.Current), ("os", OperatingSystem.IsWindows() ? "windows" : OperatingSystem.IsMacOS() ? "macos" : "linux"));
        SystemProbes.WarmUp();
        systemWasOn = ActiveFields.Length > 0;
        _ = FirstRefreshAsync(showCardAfterFirstRead);
        _ = AutoConnectAsync();
    }

    TraySettings prefs => settingsModel.Tray;

    /// <summary>The card model with the system readings line when any reading is selected (as on macOS).</summary>
    CardModel WithSystem(CardModel m) =>
        ActiveFields.Length == 0 ? m : m.WithSystem(SystemLine.Format(lastReading, ActiveFields, prefs.Fahrenheit));

    /// <summary>The selected readings this system can show (a temperature that cannot be read is never shown as "—").</summary>
    string[] ActiveFields => prefs.SystemFields.Where(f => f != "temperature" || settingsModel.TemperatureSupported).ToArray();
    bool systemWasOn;

    /// <summary>Reads the system numbers off the UI thread, only while the card shows any of them, and redraws the card.</summary>
    async Task SampleSystemAsync()
    {
        var fields = ActiveFields;
        if (sampling || fields.Length == 0) return;
        sampling = true;
        try
        {
            lastReading = await Task.Run(() => { try { return probe.Read(fields); } catch (Exception e) when (e is not OutOfMemoryException) { return new SystemReading(null, null, null, null, null); } });
            // A selection changed while the read was running: the next sample draws it.
            if (card.IsVisible && ActiveFields.SequenceEqual(fields)) card.UpdateSystemText(SystemLine.Format(lastReading, fields, prefs.Fahrenheit));
        }
        finally { sampling = false; }
    }
    CardOptions CardOpts => CardOptions.From(prefs);

    void ApplyOverlay() =>
        card.SetOverlay(prefs.AlwaysOnTop, prefs.CardX is { } x && prefs.CardY is { } y ? new PixelPoint(x, y) : null);

    NativeMenu BuildMenu()
    {
        var menu = new NativeMenu();
        var refresh = new NativeMenuItem(loc["menu.refresh"]);
        refresh.Click += (_, _) => _ = RefreshAsync();
        var stats = new NativeMenuItem(loc["menu.stats"]);
        stats.Click += (_, _) => OpenStats();
        autostartItem = new NativeMenuItem(loc[OperatingSystem.IsWindows() ? "menu.autostart.win" : "menu.autostart.linux"])
        {
            ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = autostart.IsEnabled, IsEnabled = autostart.IsSupported,
        };
        autostartItem.Click += (_, _) => ToggleAutostart();
        onTopItem = new NativeMenuItem(loc["menu.alwaysOnTop"]) { ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = prefs.AlwaysOnTop };
        onTopItem.Click += (_, _) => settingsModel.SetAlwaysOnTop(!settingsModel.Tray.AlwaysOnTop);
        var settings = new NativeMenuItem(loc["menu.settings"]);
        settings.Click += (_, _) => OpenSettings();
        var about = new NativeMenuItem(loc["menu.about"]);
        about.Click += (_, _) => new AboutWindow(loc, TrayVersion, last?.Version).Show();
        var connectClaude = new NativeMenuItem(loc["menu.connectClaude"]);
        connectClaude.Click += (_, _) => _ = ConnectClaudeAsync();
        var uninstall = new NativeMenuItem(loc["menu.uninstall"]);
        uninstall.Click += (_, _) => AskUninstall();
        var quit = new NativeMenuItem(loc["menu.quit"]);
        quit.Click += (_, _) => Quit();
        foreach (var item in new NativeMenuItemBase[] { refresh, stats, onTopItem, autostartItem, new NativeMenuItemSeparator(), connectClaude, settings, about, uninstall, quit }) menu.Items.Add(item);
        return menu;
    }

    async Task AutoConnectAsync()
    {
        try
        {
            if (settingsModel.Cli is null) await settingsModel.ReloadAsync();
            if (await settingsModel.AutoConnectOnceAsync(TrayUninstall.AppDirectory, OperatingSystem.IsWindows())) await RefreshAsync();
        }
        catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("autoconnect.failed", ("error", e.GetType().Name)); }
    }

    /// <summary>Opens the Settings window (one at a time; a second request brings the open one forward).</summary>
    public void OpenSettings(int tab = 0)
    {
        if (settingsWindow is { } open) { open.Activate(); return; }
        _ = settingsModel.ReloadAsync();
        settingsModel.Status = last;
        settingsWindow = new SettingsWindow(settingsModel, tab);
        settingsWindow.Closed += (_, _) => settingsWindow = null;
        settingsWindow.Show();
        settingsWindow.Activate();
    }

    SettingsModel CreateSettingsModel(TraySettings initial)
    {
        SettingsModel? created = null;
        var model = new SettingsModel(cliConfig, autostart, loc, initial, settingsPath,
            new UpdateService(alertState, statePath, () => created!.Tray.UpdateChannel, AppVersion.Current));
        created = model;
        model.LanguageChanged += () => Dispatcher.UIThread.Post(() => ApplyLanguage(model.Loc));
        model.TrayChanged += () => Dispatcher.UIThread.Post(() =>
        {
            timer.Interval = model.Tray.EffectiveInterval;
            onTopItem.IsChecked = model.Tray.AlwaysOnTop;
            var wasOverlay = card.Overlay;
            ApplyOverlay();
            // Readings switched on again must not show what was read long ago: start clean and sample at once.
            var systemOn = ActiveFields.Length > 0;
            if (systemOn && !systemWasOn) { lastReading = new SystemReading(null, null, null, null, null); _ = SampleSystemAsync(); }
            systemWasOn = systemOn;
            // Switching it on shows the card (the person just asked for it to stay); the card re-renders at once with the new options.
            Render();
            if (model.Tray.AlwaysOnTop && !wasOverlay) card.Present();
            _ = CheckForUpdateAsync();
        });
        model.CardRefreshNeeded += () => Dispatcher.UIThread.Post(() =>
        {
            autostartItem.IsChecked = autostart.IsEnabled;
            _ = RefreshAsync();
        });
        return model;
    }

    /// <summary>A new language rebuilds the menu, the card and the open windows with the new strings.</summary>
    void ApplyLanguage(Loc next)
    {
        loc = next;
        tray.Menu = BuildMenu();
        card.SetLoc(next);
        // Show the new language at once from the last reading; a fetch may be in flight or far away.
        if (last is { } snapshot)
        {
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            tray.ToolTipText = Format.Tooltip(snapshot, now, loc);
        }
        else tray.ToolTipText = loc["tip.none"];
        Render();
        _ = RefreshAsync();
    }

    /// <summary>Draws the card from the last reading with the current card options (also used when only an option changed).</summary>
    void Render()
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        card.SetModel(WithSystem(last is { } snapshot ? CardModel.From(snapshot, now, loc, null, CardOpts) : CardModel.Loading(loc).WithOptions(CardOpts)));
    }

    async Task FirstRefreshAsync(bool showCard)
    {
        card.KeepOpen = showCard;
        // As on macOS the card is there from the start when "Always on top" is on (it is on by default), so first-time users see it.
        if (showCard || prefs.AlwaysOnTop) card.Present();
        await RefreshAsync();
        if (showCard && !card.IsVisible) card.Toggle();
    }

    public static string TrayVersion => AppVersion.Current;

    void OnTrayClicked()
    {
        card.Toggle();
        if (card.IsVisible && DateTime.UtcNow - lastFetch > TimeSpan.FromSeconds(15)) _ = RefreshAsync();
    }

    void OpenStats()
    {
        var problem = Shell.OpenStats(CliRunner.Locate());
        if (problem is null) return;
        card.SetModel(CardModel.Failed(loc[problem], last, DateTimeOffset.UtcNow.ToUnixTimeSeconds(), loc, CardOpts));
        if (!card.IsVisible) card.Present();
    }

    void ToggleAutostart()
    {
        try { autostart.Set(!autostart.IsEnabled); } catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { }
        autostartItem.IsChecked = autostart.IsEnabled;
    }

    public async Task RefreshAsync()
    {
        if (fetching) return;
        fetching = true;
        try
        {
            StatusResult result;
            try { result = await Task.Run(() => source.FetchAsync(CancellationToken.None)); }
            catch (Exception e) when (e is not OutOfMemoryException) { result = new StatusResult(null, "err.cliFailed", e.Message); }
            lastFetch = DateTime.UtcNow;
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            if (result.Snapshot is { } snapshot)
            {
                try
                {
                    tray.ToolTipText = Format.Tooltip(snapshot, now, loc);
                    last = snapshot;
                    card.SetModel(WithSystem(CardModel.From(snapshot, now, loc, null, CardOpts)));
                    // An alert or notifier problem must never turn a good reading into a read error.
                    try { CheckQuotaAlerts(snapshot, now); } catch (Exception e) when (e is not OutOfMemoryException) { }
                    settingsModel.Status = snapshot; settingsModel.NotifyChanged();
                }
                catch (Exception e) when (e is not OutOfMemoryException)
                {
                    tray.ToolTipText = loc["tip.error"];
                    card.SetModel(CardModel.Failed(loc.Format("err.cliFailed", e.Message), last, now, loc, CardOpts));
                }
            }
            else
            {
                TrayLog.Warn("status.read.failed", ("error", result.ErrorKey ?? "err.cliBadOutput"));
                var message = loc[result.ErrorKey ?? "err.cliBadOutput"];
                if (result.ErrorKey == "err.cliFailed") message = loc.Format("err.cliFailed", result.ErrorDetail ?? "");
                tray.ToolTipText = loc["tip.error"];
                card.SetModel(CardModel.Failed(message, last, now, loc, CardOpts));
            }
        }
        finally { fetching = false; }
        _ = CheckForUpdateAsync();
    }

    /// <summary>Quota alerts (same rules as macOS): one notification per window and reset cycle at 90% used or when the pace would use it up before the reset. A click shows the card.</summary>
    void CheckQuotaAlerts(StatusSnapshot snapshot, double now)
    {
        if (!prefs.QuotaAlerts) return;
        pace.MaxGap = Math.Max(900, prefs.Interval.TotalSeconds * 2.5);
        var found = alerts.Evaluate(snapshot, now, loc);
        if (found.Count == 0) return;
        // Only an alert that was handed to the system counts as sent; otherwise a later reading tries again.
        foreach (var a in found)
            if (!notifier.Show(a.Title, QuotaAlertService.Body(a, now, loc), () => card.Present())) alerts.Unmark(a);
        alertState.Save(statePath);
    }

    /// <summary>
    /// The daily update check: one request to the GitHub releases list, only while the setting is on, on the chosen channel. Notifies once per new
    /// version; a click opens Settings → General. With "Install updates automatically" on, a Windows installer copy then installs a newer release
    /// by itself when it is idle (see <see cref="AutoUpdatePolicy"/>); every other install only notifies.
    /// </summary>
    async Task CheckForUpdateAsync()
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var updates = settingsModel.Updates;
        if (updates.Busy) return;
        try
        {
            if (now >= updates.RetryAt && UpdateCheck.Due(prefs.UpdateChecks, alertState.LastUpdateCheck, now))
            {
                var result = await updates.CheckAsync();
                // The daily slot is used up only by an answer; a failed request (offline) is retried in an hour.
                TrayLog.Info("update.check", ("completed", result.Completed.ToString()));
                if (!result.Completed) { updates.RetryAt = now + UpdateCheck.RetryAfterFailure; return; }
                if (updates.NewerRelease is { } release && !updates.NotifiedAbout(release))
                {
                    var decision = DecideAutoUpdate();
                    // An install that is about to start needs no notification; a notification-only install is told why nothing happens by itself.
                    if (decision != Core.AutoUpdateDecision.Install)
                    {
                        var body = loc[decision == Core.AutoUpdateDecision.NotifyOnly ? "upd.autoNotify" : "update.body"];
                        if (notifier.Show(loc.Format("update.title", release.Version), body, () => Dispatcher.UIThread.Post(() => OpenSettings(0)))) updates.MarkNotified(release);
                    }
                }
            }
            await AutoInstallAsync();
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }

    /// <summary>Idle: no Settings window, no status read running, no check or update in progress.</summary>
    bool TrayIdle => settingsWindow is null && !fetching && !settingsModel.Updates.Busy;

    AutoUpdateDecision DecideAutoUpdate()
    {
        var updates = settingsModel.Updates;
        return AutoUpdatePolicy.Decide(prefs.AutoUpdate, updates.NewerRelease is not null, updates.Kind, TrayIdle, updates.AutoInstallBlocked);
    }

    async Task AutoInstallAsync()
    {
        var updates = settingsModel.Updates;
        if (DecideAutoUpdate() != Core.AutoUpdateDecision.Install || updates.NewerRelease is not { } release) return;
        TrayLog.Info("update.auto.start", ("version", release.Version));
        await updates.UpdateNowAsync(automatic: true);
        TrayLog.Info("update.auto.end", ("error", updates.ErrorKey ?? "none"));
    }

    /// <summary>Connects Claude Code's status line with the bundled setup script and any installed Python, and says what happened.</summary>
    async Task ConnectClaudeAsync()
    {
        var result = await ConnectClaude.RunAsync(TrayUninstall.AppDirectory, OperatingSystem.IsWindows()).ConfigureAwait(true);
        var title = loc["menu.connectClaude"].TrimEnd('…');
        var window = result.Outcome switch
        {
            ConnectClaude.Outcome.Connected => new TextWindow(loc, title, loc["connectClaude.ok"], result.Output),
            ConnectClaude.Outcome.NoPython => new TextWindow(loc, title, loc["connectClaude.nopython"], ""),
            ConnectClaude.Outcome.NoScript => new TextWindow(loc, title, loc["connectClaude.failed"], loc["err.cliMissing"] + " (setup-provider.py, docs/providers.md)"),
            _ => new TextWindow(loc, title, loc["connectClaude.failed"], result.Output),
        };
        window.Show();
        if (result.Outcome == ConnectClaude.Outcome.Connected) _ = RefreshAsync();
    }

    /// <summary>Asks, then removes everything QuotaPilot created: through the installer's uninstaller when installed with it, else with <c>quotapilot uninstall --yes</c>.</summary>
    void AskUninstall()
    {
        var uninstaller = TrayUninstall.FindInstallerUninstaller(TrayUninstall.AppDirectory);
        new ConsentWindow(loc, "uninstall.title", uninstaller is null ? "uninstall.note" : "uninstall.note.installer", "uninstall.yes", "uninstall.no",
            yes => { if (yes) _ = UninstallAsync(uninstaller); }).Show();
    }

    async Task UninstallAsync(string? uninstaller)
    {
        // Nothing may write the settings folder again while it is removed.
        timer.Stop();
        for (var i = 0; fetching && i < 100; i++) await Task.Delay(100);
        if (uninstaller is not null)
        {
            if (TrayUninstall.StartInstallerUninstaller(uninstaller)) { Quit(); return; }
            timer.Start();
            ShowUninstallResult(false, loc.Format("err.cliFailed", uninstaller));
            return;
        }
        var cli = CliRunner.Locate();
        if (cli is null) { timer.Start(); ShowUninstallResult(false, loc["err.cliMissing"]); return; }
        var result = await TrayUninstall.RunCliAsync(cli);
        ShowUninstallResult(result.Ok, result.Output);
        if (!result.Ok) timer.Start();
    }

    void ShowUninstallResult(bool ok, string output)
    {
        var folder = TrayUninstall.AppDirectory ?? "";
        var window = new TextWindow(loc, loc[ok ? "uninstall.done.title" : "uninstall.failed.title"],
            ok ? loc.Format("uninstall.done.note", folder) : loc["uninstall.failed.note"], output);
        if (ok) window.Closed += (_, _) => Quit();
        window.Show();
    }

    void Quit()
    {
        Dispose();
        (Application.Current?.ApplicationLifetime as IClassicDesktopStyleApplicationLifetime)?.Shutdown();
    }

    public void Dispose()
    {
        timer.Stop();
        systemTimer.Stop();
        autoConnectTimer.Stop();
        (probe as IDisposable)?.Dispose();
        (notifier as IDisposable)?.Dispose();
        tray.IsVisible = false;
        tray.Dispose();
    }
}
