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
    static readonly Dictionary<TrayIconModel, WindowIcon> iconCache = new();
    readonly WindowIcon logoIcon;
    TrayIconModel? currentIconModel;
    readonly CardWindow card;
    NativeMenuItem autostartItem = null!;
    NativeMenuItem onTopItem = null!;
    NativeMenuItem budgetItem = null!;
    NativeMenuItem companionItem = null!;
    NativeMenuItem shareItem = null!;
    readonly CompanionController companion;
    readonly string statePath;
    readonly AlertState alertState;
    readonly QuotaAlertService alerts;
    readonly QuotaResetService resets = new();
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
    bool refreshPending;
    readonly DispatcherTimer autoConnectTimer = new() { Interval = TimeSpan.FromMinutes(30) };

    /// <summary>The first-run "Show Pilot?" decision: only an install with no saved settings and no stored earlier version, and not a start that opens the card itself.</summary>
    internal static bool ShouldOfferCompanion(bool hadSettingsFile, bool showCardAfterFirstRead, string? lastRunVersion) =>
        !showCardAfterFirstRead && CompanionOffer.IsNewInstall(hadSettingsFile, false, lastRunVersion);

    public TrayController(IStatusSource source, IAutostart autostart, Loc loc, bool showCardAfterFirstRead = false,
                          ICliConfig? cliConfig = null, TraySettings? traySettings = null, string? settingsPath = null, bool hadSettingsFile = true)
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
        // The companion is offered once, to an install with nothing stored from an earlier run. This must be read before the settings model starts the update service, which records this run's version.
        var offerCompanion = ShouldOfferCompanion(traySettings is null ? File.Exists(settingsPath ?? TraySettings.DefaultPath) : hadSettingsFile, showCardAfterFirstRead, alertState.LastRunVersion);
        settingsModel = CreateSettingsModel(traySettings ?? TraySettings.Load(settingsPath));
        // Started again by the installer into a newer version: say so once (the version is remembered, so the next start is silent).
        if (settingsModel.Updates.UpdatedTo is { } updatedTo) { TrayLog.Info("update.done", ("version", updatedTo)); notifier.Show(loc.Format("upd.updatedTo", updatedTo), loc["upd.updatedBody"], () => Dispatcher.UIThread.Post(() => OpenSettings(0))); }
        card = new CardWindow(loc);
        card.RefreshRequested += () => _ = RefreshAsync();
        card.CollapseRequested += () => settingsModel.SetCollapsed(!settingsModel.Tray.Collapsed);
        card.Moved += p => settingsModel.SetCardPosition(p.X, p.Y);
        companion = new CompanionController(settingsModel, () => loc, () => card.Present());
        ApplyOverlay();
        card.SetModel(CardModel.Loading(loc).WithOptions(CardOptions.From(prefs)));

        var assembly = typeof(TrayController).Assembly.GetName().Name;
        using var logoStream = AssetLoader.Open(new Uri($"avares://{assembly}/Assets/tray.png"));
        logoIcon = new WindowIcon(logoStream);
        tray = new TrayIcon
        {
            Icon = logoIcon,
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
        // Pilot appears once the tray is up (when it is on); a new install is asked once whether to show it.
        Dispatcher.UIThread.Post(() =>
        {
            try { companion.SettingsChanged(); if (offerCompanion) companion.OfferFirstRun(); }
            catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("companion.start.failed", ("error", e.GetType().Name)); }
        });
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
        // The per-model budget estimate of the Codex windows; enabled while the last reading carries one.
        budgetItem = new NativeMenuItem(loc["menu.budget"]) { IsEnabled = BudgetSection.Build(last?.Budget, loc, DateTimeOffset.UtcNow.ToUnixTimeSeconds()) is not null };
        budgetItem.Click += (_, _) => OpenBudget();
        autostartItem = new NativeMenuItem(loc[OperatingSystem.IsWindows() ? "menu.autostart.win" : "menu.autostart.linux"])
        {
            ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = autostart.IsEnabled, IsEnabled = autostart.IsSupported,
        };
        autostartItem.Click += (_, _) => ToggleAutostart();
        onTopItem = new NativeMenuItem(loc["menu.alwaysOnTop"]) { ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = prefs.AlwaysOnTop };
        onTopItem.Click += (_, _) => settingsModel.SetAlwaysOnTop(!settingsModel.Tray.AlwaysOnTop);
        var settings = new NativeMenuItem(loc["menu.settings"]);
        settings.Click += (_, _) => OpenSettings();
        companionItem = new NativeMenuItem(loc["companion.show"]) { ToggleType = NativeMenuItemToggleType.CheckBox, IsChecked = prefs.CompanionEnabled };
        companionItem.Click += (_, _) => settingsModel.SetCompanionEnabled(!settingsModel.Tray.CompanionEnabled);
        // The keyboard route to the share image (Pilot's own window is mouse-only).
        shareItem = new NativeMenuItem(loc["share.menu"]) { IsEnabled = prefs.CompanionEnabled };
        shareItem.Click += (_, _) => { try { companion.ShareNow(); } catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("companion.share.failed", ("error", e.GetType().Name)); } };
        var about = new NativeMenuItem(loc["menu.about"]);
        about.Click += (_, _) => new AboutWindow(loc, TrayVersion, last?.Version).Show();
        var connectClaude = new NativeMenuItem(loc["menu.connectClaude"]);
        connectClaude.Click += (_, _) => _ = ConnectClaudeAsync();
        var uninstall = new NativeMenuItem(loc["menu.uninstall"]);
        uninstall.Click += (_, _) => AskUninstall();
        var quit = new NativeMenuItem(loc["menu.quit"]);
        quit.Click += (_, _) => Quit();
        foreach (var item in new NativeMenuItemBase[] { refresh, stats, budgetItem, onTopItem, companionItem, shareItem, autostartItem, new NativeMenuItemSeparator(), connectClaude, settings, about, uninstall, quit }) menu.Items.Add(item);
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
            // Every step is guarded on its own: one failing step must neither close the app nor skip the card below.
            Guard("tray.interval", () => timer.Interval = model.Tray.EffectiveInterval);
            Guard("tray.items", () =>
            {
                onTopItem.IsChecked = model.Tray.AlwaysOnTop;
                companionItem.IsChecked = model.Tray.CompanionEnabled;
                shareItem.IsEnabled = model.Tray.CompanionEnabled;
            });
            Guard("tray.text", RefreshTrayText);
            Guard("tray.companion", () => companion.SettingsChanged());
            var wasOverlay = card.Overlay;
            Guard("tray.overlay", ApplyOverlay);
            // Readings switched on again must not show what was read long ago: start clean and sample at once.
            Guard("tray.system", () =>
            {
                var systemOn = ActiveFields.Length > 0;
                if (systemOn && !systemWasOn) { lastReading = new SystemReading(null, null, null, null, null); _ = SampleSystemAsync(); }
                systemWasOn = systemOn;
            });
            // Switching it on shows the card (the person just asked for it to stay); the card re-renders at once with the new options.
            Guard("tray.render", Render);
            if (ShouldPresentAfterSettings(model.Tray.AlwaysOnTop, wasOverlay, card.IsVisible)) Guard("tray.present", card.Present);   // turning it on shows the card; a card already shown is put back on top; one hidden on purpose stays hidden
            Guard("tray.update", () => _ = CheckForUpdateAsync());
        });
        model.CardRefreshNeeded += () => Dispatcher.UIThread.Post(() =>
        {
            autostartItem.IsChecked = autostart.IsEnabled;
            _ = RefreshAsync();
        });
        return model;
    }

    internal TrayIcon TrayIconForTest => tray;
    internal WindowIcon LogoIconForTest => logoIcon;
    internal TrayIconModel? CurrentIconModelForTest => currentIconModel;
    internal SettingsModel SettingsModelForTest => settingsModel;
    internal bool FetchingForTest => fetching;
    internal static int IconCacheCountForTest { get { lock (iconCache) return iconCache.Count; } }

    /// <summary>A new language rebuilds the menu, the card and the open windows with the new strings.</summary>
    internal static bool ShouldPresentAfterSettings(bool alwaysOnTop, bool wasOverlay, bool visible) => alwaysOnTop && (!wasOverlay || visible);

    /// <summary>Tooltip and icon from the last reading, for the agent the person chose to show first.</summary>
    void RefreshTrayText()
    {
        if (lastReadFailed)
        {
            tray.ToolTipText = loc["tip.error"];
            SetIcon(TrayIconModel.Error);
        }
        else if (last is { } snapshot)
        {
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            tray.ToolTipText = Format.Tooltip(snapshot, now, loc, prefs.PinnedProvider);
            SetIcon(TrayIconModel.From(snapshot, prefs.PinnedProvider));
        }
        else
        {
            tray.ToolTipText = loc["tip.none"];
            SetIcon(null);
        }
    }

    internal void ApplyLanguage(Loc next)
    {
        loc = next;
        // Each step is guarded: a failure in one (a window, the menu, the icon) must not close the app or skip the rest.
        Guard("lang.menu", () => tray.Menu = BuildMenu());
        Guard("lang.card", () => card.SetLoc(next));
        // An open budget window is redrawn in the new language (and the menu item is rebuilt above).
        Guard("lang.budget", () => BudgetHost.Sync(BudgetSection.Build(last?.Budget, loc, DateTimeOffset.UtcNow.ToUnixTimeSeconds())));
        Guard("lang.companion", () => companion.LanguageChanged());
        // Show the new language at once from the last reading; a fetch may be in flight or far away.
        Guard("lang.icon", RefreshTrayText);
        Guard("lang.render", Render);
        Guard("lang.refresh", () => _ = RefreshAsync());
    }

    /// <summary>Runs one UI step; logs and swallows a failure (never an out-of-memory) so the tray app stays alive.</summary>
    internal static void Guard(string step, Action action)
    {
        try { action(); }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            TrayLog.Error("ui-step-failed", ("step", step), ("error", e.GetType().Name + ": " + e.Message));
        }
    }

    /// <summary>Updates the tray icon from <paramref name="model"/>, reusing the logo for null and skipping unchanged models.</summary>
    internal void SetIcon(TrayIconModel? model)
    {
        if (Equals(model, currentIconModel)) return;
        if (model is null)
        {
            tray.Icon = logoIcon;
            currentIconModel = null;
            return;
        }
        try
        {
            WindowIcon? icon;
            lock (iconCache) iconCache.TryGetValue(model, out icon);
            if (icon is null)
            {
                using var bitmap = TrayIconRenderer.Render(model, 32);
                using var stream = new MemoryStream();
                bitmap.Save(stream);
                stream.Position = 0;
                icon = new WindowIcon(stream);
                lock (iconCache) iconCache[model] = icon;
            }
            tray.Icon = icon;
            currentIconModel = model;
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            TrayLog.Warn("tray.icon.render.failed", ("error", e.GetType().Name));
            tray.Icon = logoIcon;
            currentIconModel = null;
        }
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

    BudgetWindowHost? budgetHost;
    BudgetWindowHost BudgetHost => budgetHost ??= new BudgetWindowHost(section => new BudgetWindow(loc, section));

    DispatcherTimer? budgetExpiry;
    /// <summary>The last read failed: the card shows the error, so the expiry timer must not draw the old reading over it.</summary>
    bool lastReadFailed;

    /// <summary>A failed read (an account that cannot be confirmed) drops the budget at once: the menu item, the open window and the expiry timer all stop showing the last account's figures.</summary>
    void InvalidateBudget()
    {
        if (last is { Budget: not null } kept) last = kept with { Budget = null };
        budgetItem.IsEnabled = false;
        BudgetHost.Sync(null);
        ScheduleBudgetExpiry();
    }

    /// <summary>One timer at the earliest reset of the last reading's budget windows: when it fires the expired windows leave the open window and the menu item,
    /// without waiting for a successful read (reads can keep failing).</summary>
    void ScheduleBudgetExpiry()
    {
        budgetExpiry?.Stop(); budgetExpiry = null;
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        if (BudgetWindowHost.NextReset(last?.Budget, now) is not { } next) return;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(Math.Max(1, next - now + 0.5)) };
        timer.Tick += (_, _) =>
        {
            timer.Stop();
            var at = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            var section = BudgetSection.Build(last?.Budget, loc, at);
            budgetItem.IsEnabled = section is not null;
            BudgetHost.Sync(section);
            // The card's tooltips carry the budget too: rebuild them from the same reading so an expired figure does not stay in a tooltip.
            if (!lastReadFailed && last is { } snapshot)
            {
                try { card.SetModel(WithSystem(CardModel.From(snapshot, at, loc, null, CardOpts))); }
                catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("budget.expiry.card.failed", ("error", e.GetType().Name)); }
            }
            ScheduleBudgetExpiry();
        };
        budgetExpiry = timer;
        timer.Start();
    }

    /// <summary>One Budget by model window, owned by <see cref="BudgetWindowHost"/>: a second click brings it forward, every good refresh redraws it or closes it.</summary>
    void OpenBudget()
    {
        if (BudgetSection.Build(last?.Budget, loc, DateTimeOffset.UtcNow.ToUnixTimeSeconds()) is { } section) BudgetHost.Open(section);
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
        if (fetching)
        {
            refreshPending = true;
            return;
        }
        fetching = true;
        try
        {
            do
            {
                refreshPending = false;
                StatusResult result;
                try { result = await Task.Run(() => source.FetchAsync(CancellationToken.None)); }
                catch (Exception e) when (e is not OutOfMemoryException) { result = new StatusResult(null, "err.cliFailed", e.Message); }
                lastFetch = DateTime.UtcNow;
                var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                if (result.Snapshot is { } read)
                {
                    var snapshot = read;
                    try
                    {
                        snapshot = ClaudeAdvice.Apply(read, now, null, ConnectClaude.LastOutcome("claude"), BridgeState.ChosenClaudeFolder(settingsModel.Cli?.ClaudeHome));
                        tray.ToolTipText = Format.Tooltip(snapshot, now, loc, prefs.PinnedProvider);
                        SetIcon(TrayIconModel.From(snapshot, prefs.PinnedProvider));
                        last = snapshot; lastReadFailed = false;
                        budgetItem.IsEnabled = BudgetSection.Build(snapshot.Budget, loc, now) is not null;
                        BudgetHost.Sync(BudgetSection.Build(snapshot.Budget, loc, now));
                        ScheduleBudgetExpiry();
                        // Pilot must never turn a good reading into a read error.
                        try { companion.Update(snapshot, now); } catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("companion.update.failed", ("error", e.GetType().Name)); }
                        card.SetModel(WithSystem(CardModel.From(snapshot, now, loc, null, CardOpts)));
                        // An alert or notifier problem must never turn a good reading into a read error.
                        try { CheckQuotaAlerts(snapshot, now); } catch (Exception e) when (e is not OutOfMemoryException) { }
                        try { await CheckQuotaResetsAsync(snapshot, now); } catch (Exception e) when (e is not OutOfMemoryException) { }
                        settingsModel.Status = snapshot; settingsModel.NotifyChanged();
                    }
                    catch (Exception e) when (e is not OutOfMemoryException)
                    {
                        tray.ToolTipText = loc["tip.error"];
                        SetIcon(TrayIconModel.Error);
                        lastReadFailed = true;
                        InvalidateBudget();
                        ForgetResetsAfterFailedRead(now);
                        card.SetModel(CardModel.Failed(loc.Format("err.cliFailed", e.Message), last, now, loc, CardOpts));
                    }
                }
                else
                {
                    TrayLog.Warn("status.read.failed", ("error", result.ErrorKey ?? "err.cliBadOutput"));
                    var message = loc[result.ErrorKey ?? "err.cliBadOutput"];
                    if (result.ErrorKey == "err.cliFailed") message = loc.Format("err.cliFailed", result.ErrorDetail ?? "");
                    tray.ToolTipText = loc["tip.error"];
                    SetIcon(TrayIconModel.Error);
                    lastReadFailed = true;
                    InvalidateBudget();
                    ForgetResetsAfterFailedRead(now);
                    card.SetModel(CardModel.Failed(message, last, now, loc, CardOpts));
                }
            }
            while (refreshPending);
        }
        finally { fetching = false; }
        _ = CheckForUpdateAsync();
    }

    /// <summary>A failed read has no fresh Codex account: Pilot's log forgets the Codex resets it holds (they cannot be tied to an account any more).</summary>
    void ForgetResetsAfterFailedRead(double now)
    {
        try { companion.NoteResets([], null, now); }
        catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("companion.resets.failed", ("error", e.GetType().Name)); }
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

    /// <summary>One local notification when a quota window resets, seen in the readings the tray already takes (no request is made). On unless <c>quotapilot config reset-notify off</c>.</summary>
    async Task CheckQuotaResetsAsync(StatusSnapshot snapshot, double now)
    {
        // The readings are compared all the time, so turning the switch on never reports an old reset.
        var found = resets.Evaluate(snapshot, now, loc);
        // Pilot celebrates every reset found, whatever the notification switch says; its log is reconciled against the account of the fresh readings on every refresh
        // (a switch of account or a failed poll forgets the old account's resets).
        try { companion.NoteResets(found.Select(n => (n.WindowId, n.Account)), QuotaResetService.FreshCodexAccount(snapshot, now), now); }
        catch (Exception e) when (e is not OutOfMemoryException) { TrayLog.Warn("companion.resets.failed", ("error", e.GetType().Name)); }
        if (found.Count == 0) return;
        // The switch lives in the CLI's settings (also changed by `quotapilot config reset-notify`): read it only when there is something to say.
        var read = await cliConfig.ReadAsync();
        if ((read ?? settingsModel.Cli)?.ResetNotify == false) return;
        foreach (var n in found)
            if (!notifier.Show(n.Title, n.Body, () => card.Present())) resets.Unmark(n);
    }

    /// <summary>The update driver (daily check, notification, automatic install): see <see cref="UpdateDriver"/>.</summary>
    UpdateDriver? updateDriver;

    async Task CheckForUpdateAsync()
    {
        updateDriver ??= new UpdateDriver(settingsModel.Updates, alertState, () => prefs, notifier, () => loc, () => settingsWindow is null && !fetching,
            new WindowsUserActivity(), new ProcessCliProbe(), () => Dispatcher.UIThread.Post(() => OpenSettings(0)));
        try { await updateDriver.TickAsync(); }
        catch (Exception e) when (e is not OutOfMemoryException) { }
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
        budgetExpiry?.Stop(); budgetExpiry = null;
        BudgetHost.Sync(null);   // closes an open budget window and drops the reference
        companion.Dispose();
        (probe as IDisposable)?.Dispose();
        (notifier as IDisposable)?.Dispose();
        tray.IsVisible = false;
        tray.Dispose();
    }
}
