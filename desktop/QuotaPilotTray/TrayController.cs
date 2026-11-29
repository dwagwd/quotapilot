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
    NativeMenuItem claudeItem = null!;
    readonly DispatcherTimer timer;
    SettingsModel? settingsModel;
    SettingsWindow? settingsWindow;
    StatusSnapshot? last;
    DateTime lastFetch = DateTime.MinValue;
    bool fetching;

    public TrayController(IStatusSource source, IAutostart autostart, Loc loc, bool showCardAfterFirstRead = false,
                          ICliConfig? cliConfig = null, TraySettings? traySettings = null, string? settingsPath = null)
    {
        this.source = source; this.autostart = autostart; this.loc = loc;
        this.cliConfig = cliConfig ?? new CliConfigClient();
        this.settingsPath = settingsPath;
        prefs = traySettings ?? TraySettings.Load(settingsPath);
        card = new CardWindow(loc);
        card.RefreshRequested += () => _ = RefreshAsync();
        card.SetModel(CardModel.Loading(loc));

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
        _ = FirstRefreshAsync(showCardAfterFirstRead);
    }

    TraySettings prefs;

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
        claudeItem = new NativeMenuItem(loc["menu.claudePlan"]) { ToggleType = NativeMenuItemToggleType.CheckBox };
        claudeItem.Click += (_, _) => _ = SetClaudePlanAsync(!claudeItem.IsChecked);
        var settings = new NativeMenuItem(loc["menu.settings"]);
        settings.Click += (_, _) => OpenSettings();
        var about = new NativeMenuItem(loc["menu.about"]);
        about.Click += (_, _) => new AboutWindow(loc, TrayVersion, last?.Version).Show();
        var uninstall = new NativeMenuItem(loc["menu.uninstall"]);
        uninstall.Click += (_, _) => AskUninstall();
        var quit = new NativeMenuItem(loc["menu.quit"]);
        quit.Click += (_, _) => Quit();
        foreach (var item in new NativeMenuItemBase[] { refresh, stats, claudeItem, autostartItem, new NativeMenuItemSeparator(), settings, about, uninstall, quit }) menu.Items.Add(item);
        claudeItem.IsChecked = claudeChecked; claudeItem.IsEnabled = claudeKnown;
        return menu;
    }

    bool claudeKnown, claudeChecked;

    /// <summary>Opens the Settings window (one at a time; a second request brings the open one forward).</summary>
    public void OpenSettings(int tab = 0)
    {
        if (settingsWindow is { } open) { open.Activate(); return; }
        settingsModel ??= CreateSettingsModel();
        _ = settingsModel.ReloadAsync();
        settingsModel.Status = last;
        settingsWindow = new SettingsWindow(settingsModel, tab);
        settingsWindow.Closed += (_, _) => settingsWindow = null;
        settingsWindow.Show();
        settingsWindow.Activate();
    }

    SettingsModel CreateSettingsModel()
    {
        var model = new SettingsModel(cliConfig, autostart, loc, prefs, settingsPath);
        model.LanguageChanged += () => Dispatcher.UIThread.Post(() => ApplyLanguage(model.Loc));
        model.TrayChanged += () => Dispatcher.UIThread.Post(() =>
        {
            prefs = model.Tray;
            timer.Interval = prefs.EffectiveInterval;
        });
        model.CardRefreshNeeded += () => Dispatcher.UIThread.Post(() =>
        {
            autostartItem.IsChecked = autostart.IsEnabled;
            if (model.Cli is { } cfg) { claudeItem.IsChecked = cfg.ClaudePlan; claudeKnown = true; claudeChecked = cfg.ClaudePlan; }
            _ = RefreshAsync();
        });
        return model;
    }

    /// <summary>A new language rebuilds the menu, the card and the open windows with the new strings.</summary>
    void ApplyLanguage(Loc next)
    {
        loc = next;
        prefs = settingsModel?.Tray ?? prefs;
        tray.Menu = BuildMenu();
        card.SetLoc(next);
        // Show the new language at once from the last reading; a fetch may be in flight or far away.
        if (last is { } snapshot)
        {
            var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            tray.ToolTipText = Format.Tooltip(snapshot, now, loc);
            card.SetModel(CardModel.From(snapshot, now, loc));
        }
        else
        {
            tray.ToolTipText = loc["tip.none"];
            card.SetModel(CardModel.Loading(loc));
        }
        _ = RefreshAsync();
    }

    async Task FirstRefreshAsync(bool showCard)
    {
        card.KeepOpen = showCard;
        await RefreshAsync();
        if (showCard && !card.IsVisible) card.Toggle();
        await AskClaudePlanOnceAsync();
    }

    /// <summary>As on macOS: ask once, when Claude Code is installed and the opt-in is off.</summary>
    async Task AskClaudePlanOnceAsync()
    {
        try
        {
            var enabled = await ClaudePlan.IsEnabledAsync(CliRunner.Locate());
            claudeItem.IsChecked = enabled == true;
            claudeItem.IsEnabled = enabled is not null;
            claudeChecked = enabled == true; claudeKnown = enabled is not null;
            if (enabled != false || !ClaudePlan.ClaudeInstalled || ClaudePlan.WasAsked()) return;
            new ConsentWindow(loc, yes =>
            {
                ClaudePlan.MarkAsked();
                if (yes) _ = SetClaudePlanAsync(true);
            }).Show();
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }

    async Task SetClaudePlanAsync(bool on)
    {
        try
        {
            if (await ClaudePlan.SetAsync(CliRunner.Locate(), on)) { claudeItem.IsChecked = on; claudeChecked = on; }
            if (settingsModel is not null) await settingsModel.ReloadAsync();
            await RefreshAsync();
        }
        catch (Exception e) when (e is not OutOfMemoryException) { }
    }

    public static string TrayVersion =>
        typeof(TrayController).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0";

    void OnTrayClicked()
    {
        card.Toggle();
        if (card.IsVisible && DateTime.UtcNow - lastFetch > TimeSpan.FromSeconds(15)) _ = RefreshAsync();
    }

    void OpenStats()
    {
        var problem = Shell.OpenStats(CliRunner.Locate());
        if (problem is null) return;
        card.SetModel(CardModel.Failed(loc[problem], last, DateTimeOffset.UtcNow.ToUnixTimeSeconds(), loc));
        if (!card.IsVisible) card.Toggle();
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
                    card.SetModel(CardModel.From(snapshot, now, loc));
                    last = snapshot;
                    if (settingsModel is not null) { settingsModel.Status = snapshot; settingsModel.NotifyChanged(); }
                }
                catch (Exception e) when (e is not OutOfMemoryException)
                {
                    tray.ToolTipText = loc["tip.error"];
                    card.SetModel(CardModel.Failed(loc.Format("err.cliFailed", e.Message), last, now, loc));
                }
            }
            else
            {
                var message = loc[result.ErrorKey ?? "err.cliBadOutput"];
                if (result.ErrorKey == "err.cliFailed") message = loc.Format("err.cliFailed", result.ErrorDetail ?? "");
                tray.ToolTipText = loc["tip.error"];
                card.SetModel(CardModel.Failed(message, last, now, loc));
            }
        }
        finally { fetching = false; }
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
        tray.IsVisible = false;
        tray.Dispose();
    }
}
