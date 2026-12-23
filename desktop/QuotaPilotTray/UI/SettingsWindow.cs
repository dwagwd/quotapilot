using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Threading;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>
/// The tray's Settings window, laid out like the macOS one: five tabs (General, Card, Agents, Privacy &amp; sharing, Advanced),
/// no Apply button (every change is applied at once through <see cref="SettingsModel"/>), Esc closes. Options that have
/// no backing yet in the tray or the CLI stay visible but disabled, with a one-line note, so both systems look the same.
/// </summary>
public sealed class SettingsWindow : Window
{
    public const double WindowWidth = 520, WindowHeight = 640, ContentWidth = 452;
    public const string ProvidersGuide = "https://github.com/dwagwd/coderation/blob/main/docs/providers.md";
    static readonly string[] TabKeys = ["tab.general", "tab.card", "tab.agents", "tab.privacy", "tab.advanced"];

    readonly SettingsModel model;
    Loc loc => model.Loc;
    string builtLanguage = "";
    bool building;
    int selectedTab;
    readonly Border pageHost = new();
    readonly StackPanel tabBar = new() { Orientation = Orientation.Horizontal, Spacing = 2, HorizontalAlignment = HorizontalAlignment.Center };
    readonly TextBlock errorLabel = new() { FontSize = 11, TextWrapping = TextWrapping.Wrap, MinHeight = 30 };
    readonly Func<string?> locateCli;

    // General
    ComboBox languageBox = new(); TextBox refreshBox = new(); ComboBox refreshUnit = new();
    CheckBox loginBox = new(), ecoBox = new(), updatesBox = new(), alertsBox = new(), resetNotifyBox = new();
    ComboBox channelBox = new();
    TextBlock updVersion = new(), updLatest = new(), updChecked = new(), updStatus = new(), updHow = new(), updCommand = new(), updError = new();
    Button checkButton = new(), updateNowButton = new(), copyCommandButton = new();
    Control updCommandRow = new StackPanel();
    // Agents
    ComboBox modeBox = new();
    readonly Dictionary<string, ComboBox> ruleBoxes = new();
    readonly List<string> modeValues = [];
    readonly Dictionary<string, List<string>> ruleValues = new();
    TextBlock codexState = new(), claudeState = new();
    TextBlock routerNote = new();
    TextBlock codexWhere = new(), claudeWhere = new();
    CheckBox apiBox = new(); TextBlock apiMessage = new();
    readonly Dictionary<string, (TextBlock Masked, Button Set, Button Delete, TextBox Entry, Button Save)> apiRows = new();
    readonly Dictionary<string, CheckBox> systemBoxes = new();
    ComboBox temperatureUnitBox = new();
    Button copyDiagnosticsButton = new(), autoDetectButton = new(), cancelButton = new(), retryButton = new(), reportButton = new();
    CheckBox autoUpdateBox = new();
    TextBlock updNotes = new(), reportNote = new();
    TextBlock antigravityState = new(), deepSeekState = new(), deepSeekMasked = new(), deepSeekMessage = new();
    Button antigravityButton = new(), deepSeekSet = new(), deepSeekDelete = new(), deepSeekSave = new(), logCopyButton = new();
    TextBox deepSeekEntry = new();
    CheckBox autoConnectBox = new(), bridgesBox = new();
    ComboBox logLevelBox = new();
    // Privacy
    CheckBox logsBox = new();
    CheckBox desktopBox = new();
    bool refreshCommitting, forceRefreshText;

    public SettingsWindow(SettingsModel model, int tab = 0, Func<string?>? locateCli = null)
    {
        this.model = model;
        this.locateCli = locateCli ?? CliRunner.Locate;
        selectedTab = Math.Clamp(tab, 0, TabKeys.Length - 1);
        Width = WindowWidth; Height = WindowHeight; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        RequestedThemeVariant = ThemeVariant.Dark;
        this.Bind(BackgroundProperty, this.GetResourceObservable("QpWinBg"));
        TransparencyLevelHint = [WindowTransparencyLevel.None];
        KeyDown += (_, e) => { if (e.Key == Key.Escape && !e.Handled) Close(); };
        errorLabel.Bind(TextBlock.ForegroundProperty, this.GetResourceObservable("QpDanger"));

        model.Changed += OnModelChanged;
        Closed += (_, _) => model.Changed -= OnModelChanged;
        Build();
    }

    void OnModelChanged() => Dispatcher.UIThread.Post(() =>
    {
        if (builtLanguage != loc.Language) Build(); else Sync();
    });

    // ---- helpers ----

    void Themed(AvaloniaObject target, AvaloniaProperty property, string key) => target.Bind(property, this.GetResourceObservable(key));

    TextBlock Text(string text, string colorKey = "QpText", double size = 13, FontWeight weight = FontWeight.Normal, bool wrap = true)
    {
        var t = new TextBlock { Text = text, FontSize = size, FontWeight = weight, TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap, VerticalAlignment = VerticalAlignment.Center };
        Themed(t, TextBlock.ForegroundProperty, colorKey);
        return t;
    }

    Control Note(string text, double size = 11) { var t = Text(text, "QpMuted", size); t.Width = ContentWidth; t.TextTrimming = TextTrimming.None; t.HorizontalAlignment = HorizontalAlignment.Left; return t; }
    Control Heading(string text) { var t = Text(text, "QpText", 12, FontWeight.SemiBold); t.Margin = new Thickness(0, 6, 0, 0); return t; }

    CheckBox Check(string text, bool on, bool enabled = true)
    {
        var label = Text(text, "QpText", 13);
        label.MaxWidth = ContentWidth - 30;
        // The label has its own color, so a disabled box is dimmed as a whole.
        return new CheckBox { Content = label, IsChecked = on, IsEnabled = enabled, Opacity = enabled ? 1 : 0.5, MaxWidth = ContentWidth, VerticalAlignment = VerticalAlignment.Center };
    }

    /// <summary>Opaque field colors: Fluent's own field fills are translucent and vanish on a light desktop.</summary>
    void Field(Control c)
    {
        Themed(c, TemplatedControl.BackgroundProperty, "QpField");
        Themed(c, TemplatedControl.BorderBrushProperty, "QpFieldBorder");
        Themed(c, TemplatedControl.ForegroundProperty, "QpText");
    }

    ComboBox Combo(IEnumerable<string> items, int selected, double width, bool enabled = true)
    {
        var box = new ComboBox { ItemsSource = items.ToList(), SelectedIndex = Math.Max(0, selected), Width = width, IsEnabled = enabled, MinHeight = 28 };
        Field(box);
        return box;
    }

    Control Row(string label, params Control[] controls)
    {
        var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("176,*"), Width = ContentWidth, HorizontalAlignment = HorizontalAlignment.Left };
        var l = Text(label, "QpText", 13);
        l.Margin = new Thickness(0, 0, 8, 0);
        grid.Children.Add(l);
        var right = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        foreach (var c in controls) { c.VerticalAlignment = VerticalAlignment.Center; right.Children.Add(c); }
        Grid.SetColumn(right, 1);
        grid.Children.Add(right);
        return grid;
    }

    Button SmallButton(string text, Action onClick, bool enabled = true)
    {
        var b = new Button { Content = text, IsEnabled = enabled, Padding = new Thickness(12, 4), FontSize = 12 };
        b.Click += (_, _) => onClick();
        return b;
    }

    static StackPanel Page(IEnumerable<Control> rows)
    {
        var stack = new StackPanel { Spacing = 8, Width = ContentWidth, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(14, 12, 14, 12) };
        foreach (var r in rows) stack.Children.Add(r);
        return stack;
    }

    // ---- building ----

    void Build()
    {
        building = true;
        try
        {
            builtLanguage = loc.Language;
            Title = loc["set.title"];
            ruleBoxes.Clear(); modeValues.Clear(); ruleValues.Clear();

            tabBar.Children.Clear();
            for (var i = 0; i < TabKeys.Length; i++)
            {
                var index = i;
                var b = new Button { Content = loc[TabKeys[i]], Padding = new Thickness(12, 4), FontSize = 12, CornerRadius = new CornerRadius(6), BorderThickness = new Thickness(0) };
                b.Click += (_, _) => SelectTab(index);
                tabBar.Children.Add(b);
            }
            var tabs = new Border { Padding = new Thickness(0, 10, 0, 6), Child = tabBar };

            var pages = new Control[] { GeneralPage(), CardPage(), AgentsPage(), PrivacyPage(), AdvancedPage() };
            pageHost.Tag = pages;
            var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = pageHost };

            var grid = new Grid { RowDefinitions = new RowDefinitions("Auto,*,Auto") };
            grid.Children.Add(tabs);
            Grid.SetRow(scroll, 1);
            grid.Children.Add(scroll);
            var errorBox = new Border { Padding = new Thickness(20, 4, 20, 8), Child = errorLabel };
            Grid.SetRow(errorBox, 2);
            grid.Children.Add(errorBox);
            Content = grid;
            ShowTab();
        }
        finally { building = false; }
        Sync();
    }

    /// <summary>Shows one tab (also used by the screenshot tests).</summary>
    public void SelectTab(int index)
    {
        selectedTab = Math.Clamp(index, 0, TabKeys.Length - 1);
        ShowTab();
    }

    void ShowTab()
    {
        if (pageHost.Tag is Control[] pages) pageHost.Child = pages[selectedTab];
        for (var i = 0; i < tabBar.Children.Count; i++)
            if (tabBar.Children[i] is Button b) b.Background = new SolidColorBrush(Color.Parse(i == selectedTab ? "#4DFFFFFF" : "#00000000"));
    }

    Control GeneralPage()
    {
        languageBox = Combo(TraySettings.Languages.Select(l => loc["set.lang." + (l == TraySettings.FollowSystem ? "system" : l)]), 0, 240);
        languageBox.SelectionChanged += (_, _) =>
        {
            if (building || languageBox.SelectedIndex < 0) return;
            model.SetLanguage(TraySettings.Languages[languageBox.SelectedIndex]);
        };

        refreshBox = new TextBox { Width = 70, TextAlignment = TextAlignment.Right, MinHeight = 28 };
        Field(refreshBox);
        // Only the person's own editing clears the error (TextChanged is also raised when the revert puts the stored value back).
        refreshBox.GotFocus += (_, _) => model.ClearIntervalError();
        refreshBox.TextInput += (_, _) => model.ClearIntervalError();
        refreshBox.KeyDown += (_, e) =>
        {
            if (e.Key == Key.Enter) CommitRefresh();
            else if (e.Key is Key.Back or Key.Delete) model.ClearIntervalError();
        };
        refreshBox.LostFocus += (_, _) => CommitRefresh();
        refreshUnit = Combo(TraySettings.Units.Select(u => loc["set.unit." + u]), 1, 130);
        refreshUnit.SelectionChanged += (_, _) => { if (!building) CommitRefresh(); };

        var help = OperatingSystem.IsWindows() ? "set.openAtLoginHelp.win" : model.AutostartSupported ? "set.openAtLoginHelp.linux" : "set.openAtLoginHelp.none";
        loginBox = Check(loc["set.openAtLogin"], false, model.AutostartSupported);
        loginBox.IsCheckedChanged += (_, _) => { if (!building) model.SetAutostart(loginBox.IsChecked == true); };
        updatesBox = Check(loc["set.updates"], false);
        updatesBox.IsCheckedChanged += (_, _) => { if (!building) model.SetUpdateChecks(updatesBox.IsChecked == true); };
        var canInstall = model.Updates.Kind == InstallKind.WindowsInstaller;
        autoUpdateBox = Check(loc[canInstall ? "upd.auto" : "upd.autoLabelNotify"], false);
        autoUpdateBox.IsCheckedChanged += (_, _) => { if (!building) model.SetAutoUpdate(autoUpdateBox.IsChecked == true); };
        reportButton = SmallButton(loc["report.button"], () => _ = ReportProblemAsync());
        reportNote = Text("", "QpMuted", 11); reportNote.Width = ContentWidth;
        alertsBox = Check(loc["set.alerts"], false);
        alertsBox.IsCheckedChanged += (_, _) => { if (!building) model.SetQuotaAlerts(alertsBox.IsChecked == true); };
        resetNotifyBox = Check(loc["set.resetNotify"], true);
        resetNotifyBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            // A failed write puts the box back to the stored value and shows the error (the card refreshes itself after a good one).
            _ = WriteSettingAsync(model.SetResetNotifyAsync(resetNotifyBox.IsChecked == true), () => resetNotifyBox.IsChecked = model.Cli?.ResetNotify ?? true);
        };
        ecoBox = Check(loc["set.eco"], false);
        ecoBox.IsCheckedChanged += (_, _) => { if (!building) model.SetEnergySaver(ecoBox.IsChecked == true); };

        return Page([
            Row(loc["set.language"], languageBox),
            Row(loc["set.refresh"], refreshBox, refreshUnit),
            Note(loc["set.refreshHint"]),
            loginBox, Note(loc[help]),
            alertsBox,
            Note(loc["set.alertsHelp"]),
            resetNotifyBox,
            Note(loc["set.resetNotifyHelp"]),
            ecoBox,
            .. UpdatesSection(),
            updatesBox,
            autoUpdateBox, Note(loc[canInstall ? "upd.autoHelp" : "upd.autoHelpNotifyOnly"]),
            reportButton, Note(loc["report.help"]), reportNote,
        ]);
    }

    /// <summary>Version, latest version on the channel, last check, channel and the two buttons: the same section and words as macOS Settings → General.</summary>
    Control[] UpdatesSection()
    {
        updVersion = Text("", "QpText", 13); updLatest = Text("", "QpText", 13); updChecked = Text("", "QpText", 13);
        updStatus = Text("", "QpText", 12, FontWeight.SemiBold); updStatus.Width = ContentWidth;
        updHow = Text("", "QpMuted", 11); updHow.Width = ContentWidth;
        updError = Text("", "QpDanger", 11); updError.Width = ContentWidth;
        updCommand = Text("", "QpText", 11); updCommand.FontFamily = new FontFamily("Consolas, Menlo, monospace"); updCommand.MaxWidth = ContentWidth - 110;
        channelBox = Combo(UpdateChannels.All.Select(c => loc["upd.channel." + c]), 0, 270);
        channelBox.SelectionChanged += (_, _) =>
        {
            if (building || channelBox.SelectedIndex < 0) return;
            _ = model.SetUpdateChannelAsync(UpdateChannels.All[channelBox.SelectedIndex]);
        };
        checkButton = SmallButton(loc["upd.check"], () => _ = model.CheckForUpdatesAsync());
        updateNowButton = SmallButton(loc["upd.now"], () => _ = model.UpdateNowAsync());
        copyCommandButton = SmallButton(loc["upd.copy"], () => _ = CopyUpdateCommandAsync());
        cancelButton = SmallButton(loc["upd.cancel"], () => model.Updates.Cancel());
        retryButton = SmallButton(loc["upd.retry"], () => _ = model.Updates.Summary.Failed ? model.CheckForUpdatesAsync() : model.UpdateNowAsync());
        updNotes = Text("", "QpMuted", 11); updNotes.Width = ContentWidth;
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { checkButton, updateNowButton, cancelButton, retryButton } };
        var commandRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { updCommand, copyCommandButton } };
        updCommand.VerticalAlignment = VerticalAlignment.Center;
        updCommandRow = commandRow;
        return [Heading(loc["upd.section"]), Row(loc["upd.version"], updVersion), Row(loc["upd.latest"], updLatest), Row(loc["upd.lastChecked"], updChecked),
                Row(loc["upd.channel"], channelBox), Note(loc["upd.channelHelp"]), buttons, updStatus, updNotes, updHow, updCommandRow, updError];
    }

    async Task ReportProblemAsync()
    {
        reportButton.IsEnabled = false;
        try
        {
            var outcome = await model.ReportProblemAsync(async text =>
                await Dispatcher.UIThread.InvokeAsync(async () => { if (Clipboard is null) return false; await Clipboard.SetTextAsync(text); return true; }));
            reportNote.Text = loc[outcome == SettingsModel.ReportOutcome.Copied ? "report.copied" : "report.failed"];
        }
        finally { reportButton.IsEnabled = true; }
    }

    async Task CopyUpdateCommandAsync()
    {
        if (model.Updates.Summary.Command is not { } command || Clipboard is null) return;
        await Clipboard.SetTextAsync(command);
        copyCommandButton.Content = loc["upd.copied"];
        await Task.Delay(1500);
        copyCommandButton.Content = loc["upd.copy"];
    }

    /// <summary>Puts the Updates section to the service's state (also while a check or an update is running).</summary>
    void SyncUpdates()
    {
        var updates = model.Updates;
        var summary = updates.Summary;
        updVersion.Text = summary.Current;
        updLatest.Text = summary.LatestText;
        updChecked.Text = updates.Summary.LastChecked > 0 ? FormatTime(updates.Summary.LastChecked) : loc["upd.never"];
        channelBox.SelectedIndex = Math.Max(0, Array.IndexOf(UpdateChannels.All, updates.Channel));
        var busy = updates.Busy;
        checkButton.Content = updates.Phase == UpdatePhase.Checking ? loc["upd.checking"] : loc["upd.check"];
        checkButton.IsEnabled = !busy;
        updateNowButton.IsVisible = summary.CanUpdateNow;
        updateNowButton.IsEnabled = !busy;
        updStatus.Text = updates.Phase switch
        {
            UpdatePhase.Checking => loc["upd.checking"],
            UpdatePhase.Downloading => updates.Percent is { } p ? loc.Format("upd.progress", p + "%") : loc.Format("upd.downloading", updates.Latest?.Version ?? ""),
            UpdatePhase.Verifying => loc["upd.verifying"],
            UpdatePhase.Installing => loc["upd.restarting"],
            // Right after the restart into a newer version: say so once, in place of "You are up to date."
            _ => updates.UpdatedTo is { } version && !summary.CanUpdateNow && !summary.Failed ? loc.Format("upd.updatedTo", version) : summary.Status(loc),
        };
        cancelButton.IsVisible = updates.Phase is UpdatePhase.Downloading or UpdatePhase.Verifying;
        retryButton.IsVisible = updates.Phase == UpdatePhase.Idle && (summary.Failed || (updates.ErrorKey is { } err && err != "upd.cancelled" && summary.CanUpdateNow));
        updNotes.Text = summary.CanUpdateNow && updates.Latest?.Notes is { } notes ? loc["upd.notes"] + "\n" + notes : "";
        updNotes.IsVisible = updNotes.Text.Length > 0;
        updHow.Text = summary.How(loc) ?? "";
        updHow.IsVisible = updHow.Text.Length > 0;
        var command = summary.Command;
        updCommand.Text = command ?? "";
        updCommandRow.IsVisible = command is not null;
        updError.Text = updates.ErrorKey is { } key ? loc[key] : "";
        updError.IsVisible = updError.Text.Length > 0;
    }

    string FormatTime(double unix)
    {
        System.Globalization.CultureInfo culture;
        try { culture = new System.Globalization.CultureInfo(loc.Language); } catch (System.Globalization.CultureNotFoundException) { culture = System.Globalization.CultureInfo.InvariantCulture; }
        return DateTimeOffset.FromUnixTimeSeconds((long)unix).ToLocalTime().ToString("g", culture);
    }

    void CommitRefresh()
    {
        if (building || refreshCommitting) return;
        refreshCommitting = true;
        forceRefreshText = true;
        try { model.TrySetRefresh(refreshBox.Text, TraySettings.Units[Math.Max(0, refreshUnit.SelectedIndex)]); }
        finally { refreshCommitting = false; }
    }

    ComboBox styleBox = new(), sortBox = new(), pinBox = new(), colorModeBox = new(), quotaDisplayBox = new(), windowsPerAgentBox = new(), companionSizeBox = new();
    CheckBox multipleBox = new(), companionBox = new(), companionOnTopBox = new(), companionShareBox = new();
    StackPanel windowList = new() { Spacing = 2, Margin = new Thickness(6) };
    readonly ContentControl previewHost = new();
    TextBox textHex = new(), backgroundHex = new();
    Border textSwatch = new(), backgroundSwatch = new();
    Control colorRow = new StackPanel();
    string windowListKey = "";

    static readonly string[] PinOptions = CardOptions.Pins;
    static readonly Dictionary<string, string> ProviderNames = new() { ["codex"] = "Codex", ["claude"] = "Claude", ["antigravity"] = "Antigravity", ["cursor"] = "Grok Build" };

    Control CardPage()
    {
        styleBox = Combo(CardOptions.Styles.Select(x => loc["set.style." + x]), 0, 270);
        styleBox.SelectionChanged += (_, _) => { if (!building && styleBox.SelectedIndex >= 0) model.SetCardStyle(CardOptions.Styles[styleBox.SelectedIndex]); };

        multipleBox = Check(loc["set.multiple"], false);
        multipleBox.IsCheckedChanged += (_, _) => { if (!building) model.SetMultipleQuotas(multipleBox.IsChecked == true); };

        windowList = new StackPanel { Spacing = 2, Margin = new Thickness(6) };
        windowListKey = "";
        var listBox = new Border { Height = 96, Width = ContentWidth, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(4), Child = new ScrollViewer { Content = windowList }, HorizontalAlignment = HorizontalAlignment.Left };
        Themed(listBox, Border.BorderBrushProperty, "QpBorder");

        sortBox = Combo(CardOptions.Sorts.Select(x => loc["set.sort." + x]), 0, 150);
        sortBox.SelectionChanged += (_, _) => { if (!building && sortBox.SelectedIndex >= 0) model.SetQuotaSort(CardOptions.Sorts[sortBox.SelectedIndex]); };
        windowsPerAgentBox = Combo([loc["set.windowsPerAgentAll"], loc["set.windowsPerAgentTightest"]], 0, 200);
        windowsPerAgentBox.SelectionChanged += (_, _) =>
        {
            if (!building && windowsPerAgentBox.SelectedIndex >= 0) model.SetWindowsPerAgent(WindowsPerAgentMode.Modes[windowsPerAgentBox.SelectedIndex]);
        };
        companionBox = Check(loc["companion.show"], false);
        companionBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            companionSizeBox.IsEnabled = companionOnTopBox.IsEnabled = companionShareBox.IsEnabled = companionBox.IsChecked == true;
            model.SetCompanionEnabled(companionBox.IsChecked == true);
        };
        companionSizeBox = Combo(CompanionSizes.Names.Select(x => loc["companion.size." + x]), 1, 150);
        companionSizeBox.SelectionChanged += (_, _) => { if (!building && companionSizeBox.SelectedIndex >= 0) model.SetCompanionSize(CompanionSizes.Names[companionSizeBox.SelectedIndex]); };
        companionOnTopBox = Check(loc["companion.onTop"], true);
        companionOnTopBox.IsCheckedChanged += (_, _) => { if (!building) model.SetCompanionOnTop(companionOnTopBox.IsChecked == true); };
        companionShareBox = Check(loc["share.offerSetting"], true);
        companionShareBox.IsCheckedChanged += (_, _) => { if (!building) model.SetCompanionShareOnReset(companionShareBox.IsChecked == true); };
        quotaDisplayBox = Combo([loc["set.quotaDisplayUsed"], loc["set.quotaDisplayRemaining"]], 0, 150);
        quotaDisplayBox.SelectionChanged += (_, _) =>
        {
            if (building || quotaDisplayBox.SelectedIndex < 0) return;
            var chosen = quotaDisplayBox.SelectedIndex == 1 ? QuotaDisplay.Remaining : QuotaDisplay.Used;
            if (model.Cli?.QuotaDisplay != chosen) _ = WriteSettingAsync(model.SetQuotaDisplayAsync(chosen), () => quotaDisplayBox.SelectedIndex = model.Cli?.QuotaDisplay == QuotaDisplay.Remaining ? 1 : 0);
        };
        pinBox = Combo(PinOptions.Select(x => x.Length == 0 ? loc["set.pinNone"] : loc["set.pinFirst"] + " " + ProviderNames[x]), 0, 150);
        pinBox.SelectionChanged += (_, _) => { if (!building && pinBox.SelectedIndex >= 0) model.SetPinnedProvider(PinOptions[pinBox.SelectedIndex]); };

        var fields = new UniformGrid { Columns = 4, Width = ContentWidth, HorizontalAlignment = HorizontalAlignment.Left };
        foreach (var f in new[] { "countdown", "quotaRate", "tokens", "outputSpeed", "model", "effort", "total" })
            fields.Children.Add(Check(loc["set.field." + f], f == "countdown", false));

        var system = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        systemBoxes.Clear();
        foreach (var f in SystemLine.Fields)
        {
            // Temperature is offered only where an ordinary user can read it (not on Windows): the option is hidden, with a note.
            if (f == "temperature" && !model.TemperatureSupported) continue;
            var field = f;
            var box = Check(loc["set.system." + f], false);
            box.IsCheckedChanged += (_, _) => { if (!building) model.SetSystemField(field, box.IsChecked == true); };
            systemBoxes[f] = box;
            system.Children.Add(box);
        }
        temperatureUnitBox = Combo(["°C", "°F"], 0, 64, model.TemperatureSupported);
        temperatureUnitBox.SelectionChanged += (_, _) => { if (!building && temperatureUnitBox.SelectedIndex >= 0) model.SetFahrenheit(temperatureUnitBox.SelectedIndex == 1); };
        if (model.TemperatureSupported) system.Children.Add(temperatureUnitBox);

        colorModeBox = Combo([loc["set.colorSystem"], loc["set.colorCustom"]], 0, 130);
        colorModeBox.SelectionChanged += (_, _) => { if (!building && colorModeBox.SelectedIndex >= 0) model.SetCustomColors(colorModeBox.SelectedIndex == 1); };
        // A swatch plus a #RRGGBB field (Avalonia's color picker is a separate package; a hex field keeps the tray small).
        Control ColorField(TextBox box, Border swatch, string labelKey)
        {
            box.Width = 96; box.MinHeight = 28; box.MaxLength = 7; Field(box);
            swatch.Width = 24; swatch.Height = 24; swatch.CornerRadius = new CornerRadius(4); swatch.BorderThickness = new Thickness(1);
            Themed(swatch, Border.BorderBrushProperty, "QpBorder");
            ToolTip.SetTip(box, loc[labelKey]);
            void Commit()
            {
                if (building) return;
                var text = box.Text?.Trim() ?? "";
                if (text.Length > 0 && text[0] != '#') text = "#" + text;
                if (CardOptions.TryParseColor(text, out _)) model.SetColors(ReferenceEquals(box, textHex) ? text : null, ReferenceEquals(box, backgroundHex) ? text : null);
                else box.Text = ReferenceEquals(box, textHex) ? model.Tray.TextColor : model.Tray.BackgroundColor;
            }
            box.LostFocus += (_, _) => Commit();
            box.KeyDown += (_, e) => { if (e.Key == Key.Enter) Commit(); };
            return new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { Text(loc[labelKey], "QpText", 13, wrap: false), swatch, box } };
        }
        colorRow = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 18,
            Children = { ColorField(textHex, textSwatch, "set.textColor"), ColorField(backgroundHex, backgroundSwatch, "set.backgroundColor") },
        };

        return Page([
            Note(loc["set.gap.card"]),
            Row(loc["set.cardStyle"], styleBox),
            previewHost,
            multipleBox,
            listBox,
            Note(loc["set.selectionHint"]),
            Row(loc["set.quotaSort"], sortBox, pinBox),
            Row(loc["set.quotaDisplay"], quotaDisplayBox),
            Note(loc["set.quotaDisplayHelp"]),
            Row(loc["set.windowsPerAgent"], windowsPerAgentBox),
            Note(loc["set.windowsPerAgentHelp"]),
            Heading(loc["set.cardFields"]), fields,
            Heading(loc["set.systemFields"]), system,
            model.TemperatureSupported ? new StackPanel() : Note(loc["set.system.noTemperature"]),
            Row(loc["set.colorMode"], colorModeBox),
            colorRow,
            Heading(loc["companion.menu"]), companionBox,
            Row(loc["companion.size"], companionSizeBox),
            companionOnTopBox, companionShareBox,
            Note(loc["companion.help"]),
            Note(loc["companion.motion"]),
        ]);
    }

    /// <summary>Syncs the display-only card options from the model (called inside Sync, so handlers are muted).</summary>
    void SyncCard()
    {
        var t = model.Tray;
        styleBox.SelectedIndex = Math.Max(0, Array.IndexOf(CardOptions.Styles, t.CardStyle));
        multipleBox.IsChecked = t.MultipleQuotas;
        foreach (var (field, box) in systemBoxes) box.IsChecked = t.SystemFields.Contains(field);
        temperatureUnitBox.SelectedIndex = t.Fahrenheit ? 1 : 0;
        sortBox.SelectedIndex = Math.Max(0, Array.IndexOf(CardOptions.Sorts, t.QuotaSort));
        pinBox.SelectedIndex = Math.Max(0, Array.IndexOf(PinOptions, t.PinnedProvider));
        windowsPerAgentBox.SelectedIndex = Math.Max(0, Array.IndexOf(WindowsPerAgentMode.Modes, WindowsPerAgentMode.Normalize(t.WindowsPerAgent)));
        companionBox.IsChecked = t.CompanionEnabled;
        companionSizeBox.SelectedIndex = Math.Max(0, Array.IndexOf(CompanionSizes.Names, CompanionSizes.Normalize(t.CompanionSize)));
        companionOnTopBox.IsChecked = t.CompanionOnTop;
        companionShareBox.IsChecked = t.CompanionShareOnReset;
        // Options that only matter while Pilot is shown are greyed out otherwise.
        companionSizeBox.IsEnabled = companionOnTopBox.IsEnabled = companionShareBox.IsEnabled = t.CompanionEnabled;
        quotaDisplayBox.IsEnabled = model.Cli is not null;
        quotaDisplayBox.SelectedIndex = model.Cli?.QuotaDisplay == QuotaDisplay.Remaining ? 1 : 0;
        colorModeBox.SelectedIndex = t.CustomColors ? 1 : 0;
        colorRow.IsVisible = t.CustomColors;
        if (!textHex.IsFocused) textHex.Text = t.TextColor;
        if (!backgroundHex.IsFocused) backgroundHex.Text = t.BackgroundColor;
        CardOptions.TryParseColor(t.TextColor, out var tc);
        CardOptions.TryParseColor(t.BackgroundColor, out var bc);
        textSwatch.Background = new SolidColorBrush(Color.FromRgb(tc.R, tc.G, tc.B));
        backgroundSwatch.Background = new SolidColorBrush(Color.FromRgb(bc.R, bc.G, bc.B));

        // The list of windows follows the latest reading; nothing ticked means every window shows (all boxes ticked).
        var windows = model.Status?.Windows ?? [];
        var key = string.Join("|", windows.Select(w => w.Id)) + "#" + string.Join("|", t.WindowIds) + "#" + loc.Language;
        if (key != windowListKey)
        {
            windowListKey = key;
            windowList.Children.Clear();
            // Nothing detected yet: say why the list is empty instead of showing an empty box.
            if (windows.Count == 0) windowList.Children.Add(Text(loc["set.noQuotaWindows"], "QpMuted", 12));
            foreach (var w in windows)
            {
                var title = w.Name + (string.IsNullOrEmpty(w.PlanName) ? "" : " · " + w.PlanName) + (Format.DurationLabel(w.WindowDurationMins, loc) is { } d ? " · " + d : "");
                var box = Check(title, t.WindowIds.Length == 0 || t.WindowIds.Contains(w.Id), true);
                var id = w.Id;
                box.IsCheckedChanged += (_, _) => { if (!building) model.SetWindowTicked(id, box.IsChecked == true); };
                windowList.Children.Add(box);
            }
        }
        previewHost.Content = CardPreview(t);
    }

    /// <summary>A small stand-in for the card in the chosen style and colors, as the macOS preview draws one.</summary>
    Control CardPreview(TraySettings t)
    {
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        QuotaWindow W(string id, string name, double used, int mins, double reset) => new(id, name, null, used, now + reset, mins, false);
        var sample = new StatusSnapshot("", now,
            [W("codex:primary", "Codex", 42, 300, 9000), W("codex:weekly", "Codex", 18, 10080, 300000), W("claude:primary", "Claude", 24, 300, 5000), W("claude:weekly", "Claude", 95, 10080, 150000)],
            null, null, new Dictionary<string, string>());
        // Collapsed is a state of the real card, not a style: the preview always shows the expanded card.
        var options = CardOptions.From(t) with { Collapsed = false, WindowIds = [] };
        var view = new CardView(CardModel.From(sample, now, loc, null, options), loc) { HorizontalAlignment = HorizontalAlignment.Left, IsHitTestVisible = false };
        ToolTip.SetTip(previewHost, loc["set.preview"]);
        return view;
    }

    Control AgentRow(string name, TextBlock detail, Control? button = null)
    {
        var head = new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto"), Width = ContentWidth };
        head.Children.Add(Text(name, "QpText", 13, FontWeight.Medium, wrap: false));
        if (button is not null) { Grid.SetColumn(button, 1); head.Children.Add(button); }
        detail.Width = ContentWidth;
        return new StackPanel { Spacing = 1, Children = { head, detail } };
    }

    TextBlock Detail(string text) => Text(text, "QpMuted", 12);

    Control AgentsPage()
    {
        codexState = Detail(""); claudeState = Detail("");
        routerNote = (TextBlock)Note("");
        codexWhere = Text("", "QpMuted", 11); codexWhere.Width = ContentWidth;
        claudeWhere = Text("", "QpMuted", 11); claudeWhere.Width = ContentWidth;
        autoDetectButton = SmallButton(loc["set.agent.useAuto"], () => _ = ClearAgentPathsAsync());
        copyDiagnosticsButton = SmallButton(loc["set.agent.copyDiagnostics"], () => _ = CopyDiagnosticsAsync());

        modeBox = new ComboBox { Width = 200, MinHeight = 28 };
        Field(modeBox);
        // The entries are filled in Sync from the agents the CLI reports (router.routable).
        modeBox.SelectionChanged += (_, _) =>
        {
            if (building || modeBox.SelectedIndex < 0 || modeBox.SelectedIndex >= modeValues.Count) return;
            var mode = modeValues[modeBox.SelectedIndex];
            if (model.Cli?.Mode != mode) _ = model.SetModeAsync(mode);
        };

        var rules = new List<Control>();
        foreach (var task in CliConfig.Tasks)
        {
            var t = task;
            var values = new List<string>();
            ruleValues[t] = values;
            var box = Combo([], 0, 200);
            box.SelectionChanged += (_, _) =>
            {
                if (building || box.SelectedIndex < 0 || box.SelectedIndex >= values.Count) return;
                var who = values[box.SelectedIndex];
                if (model.Cli?.RuleFor(t) != who) _ = model.SetRuleAsync(t, who);
            };
            ruleBoxes[t] = box;
            rules.Add(Row(loc["set.task." + t], box));
        }

        antigravityState = Detail("");
        antigravityButton = SmallButton(loc["set.connectAntigravity"], () => _ = ConnectAntigravityAsync());
        var guide = SmallButton(loc["set.bridgeHelp"], () => Shell.OpenUrl(ProvidersGuide));

        // DeepSeek: the key goes to the system secret store through the CLI (standard input), is never kept in this window, and shows as ••••abcd.
        deepSeekState = Detail(""); deepSeekMasked = Text("", "QpMuted", 12, wrap: false);
        deepSeekMessage = Text("", "QpDanger", 11); deepSeekMessage.Width = ContentWidth;
        deepSeekEntry = new TextBox { PasswordChar = '•', Width = 230, MinHeight = 28, IsVisible = false, Watermark = loc["set.deepSeekKey"].TrimEnd('…', '.') };
        ToolTip.SetTip(deepSeekEntry, loc["set.deepSeekKeyPrompt"]);   // a DeepSeek API key, not an admin key
        Field(deepSeekEntry);
        deepSeekSave = SmallButton(loc["set.api.save"], () => { }); deepSeekSave.IsVisible = false;
        deepSeekSet = SmallButton(loc["set.deepSeekKey"], () => { deepSeekEntry.IsVisible = true; deepSeekSave.IsVisible = true; deepSeekEntry.Focus(); });
        deepSeekDelete = SmallButton(loc["set.api.deleteKey"], () => _ = model.DeleteDeepSeekKeyAsync());
        async Task SubmitDeepSeek()
        {
            var key = deepSeekEntry.Text ?? "";
            deepSeekEntry.Text = ""; deepSeekEntry.IsVisible = false; deepSeekSave.IsVisible = false;
            if (key.Length > 0) await model.SetDeepSeekKeyAsync(key);
        }
        deepSeekSave.Click += (_, _) => _ = SubmitDeepSeek();
        deepSeekEntry.KeyDown += (_, e) => { if (e.Key == Key.Enter) _ = SubmitDeepSeek(); };

        autoConnectBox = Check(loc["set.autoConnect"], false);
        autoConnectBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            if (autoConnectBox.IsChecked != true) { _ = model.SetAutoConnectAsync(false); return; }
            // It changes other tools' settings files (a status line is added, the old one kept): the person has to agree first.
            Confirm("set.autoConnect", "set.autoConnectHelp", yes => { if (yes) _ = model.SetAutoConnectAsync(true); else Sync(); });
        };
        bridgesBox = Check(loc["set.bridges"], false);
        bridgesBox.IsCheckedChanged += (_, _) => { if (!building) _ = model.SetBridgesAsync(bridgesBox.IsChecked == true); };

        var apiSection = ApiSection();
        var rows = new List<Control>
        {
            Heading(loc["set.agentsDetected"]),
            AgentRow("Codex", codexState),
            codexWhere,
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = {
                SmallButton(loc["set.agent.chooseFolder"], () => _ = ChooseFolderAsync("codex-home")),
                SmallButton(loc.Format("set.agent.chooseProgram", OperatingSystem.IsWindows() ? "codex.exe" : "codex"), () => _ = ChooseProgramAsync()) } },
            AgentRow("Claude Code", claudeState),
            claudeWhere,
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = {
                SmallButton(loc["set.agent.chooseFolder"], () => _ = ChooseFolderAsync("claude-home")) } },
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { autoDetectButton, copyDiagnosticsButton } },
            AgentRow("Antigravity CLI", antigravityState, antigravityButton),
            AgentRow("DeepSeek", deepSeekState, new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6, Children = { deepSeekMasked, deepSeekSet, deepSeekDelete } }),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { deepSeekEntry, deepSeekSave } },
            deepSeekMessage,
            Note(loc["set.cursorNote"]),
            autoConnectBox,
            Note(loc["set.autoConnectHelp"]),
            Check(loc["set.autoContinue"], false, false),
            Note(loc["set.autoContinueNote"]),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Children = { bridgesBox, guide } },
            Note(loc["set.bridgesHelp"]),
            Row(loc["set.routerMode"], modeBox),
            Heading(loc["set.taskRules"]),
        };
        rows.AddRange(rules);
        rows.Add(routerNote);
        rows.AddRange(apiSection);
        return Page(rows);
    }

    Control PrivacyPage()
    {
        logsBox = Check(loc["set.agentLogs"], false);
        logsBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            if (logsBox.IsChecked != true) { _ = model.SetAgentLogsAsync(false); return; }
            Confirm("set.agentLogs", "set.agentLogsHelp", yes => { if (yes) _ = model.SetAgentLogsAsync(true); else Sync(); });
        };

        desktopBox = Check(loc["set.claudeDesktop"], false);
        desktopBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            _ = model.SetClaudeDesktopAsync(desktopBox.IsChecked == true);
        };

        var kinds = new StackPanel { Spacing = 4, Margin = new Thickness(18, 0, 0, 0) };
        foreach (var k in new[] { "speed", "promptCache", "quota", "limitEvents" }) kinds.Children.Add(Check(loc["set.shareKind." + k], false, false));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Children = { SmallButton(loc["set.previewShare"], () => _ = PreviewShareAsync()), SmallButton(loc["set.forgetShared"], () => { }, false) } };

        return Page([
            Heading(loc["set.sectionThisComputer"]), logsBox, Note(loc["set.agentLogsHelp"]), desktopBox, Note(loc["set.claudeDesktopHelp"]),
            Heading(loc["set.sectionSharing"]), Check(loc["set.autoShare"], false, false), Note(loc["set.shareNote"]),
            Note(loc["set.gap.share"]),
            Heading(loc["set.shareKinds"]), kinds, buttons,
        ]);
    }

    /// <summary>API usage and cost with admin keys: off by default, a consent step before it is turned on, masked keys and a one-click delete.</summary>
    List<Control> ApiSection()
    {
        apiRows.Clear();
        apiBox = Check(loc["set.api.enable"], false);
        apiBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            if (apiBox.IsChecked != true) { _ = model.SetApiUsageAsync(false); return; }
            // High-privilege keys: the person has to read the warning and agree before anything is switched on.
            Confirm("set.api.title", "set.api.warning", yes => { if (yes) _ = model.SetApiUsageAsync(true); else Sync(); });
        };
        apiMessage = Text("", "QpDanger", 11);
        apiMessage.Width = ContentWidth;
        var list = new List<Control> { Heading(loc["set.api.title"]), apiBox, Note(loc["set.api.warning"]) };
        foreach (var (id, name) in new[] { ("openai", "OpenAI"), ("anthropic", "Anthropic") })
        {
            var provider = id;
            var masked = Text("", "QpMuted", 12, wrap: false);
            var entry = new TextBox { PasswordChar = '•', Width = 230, MinHeight = 28, IsVisible = false, Watermark = loc.Format("set.api.keyPrompt", name) };
            Field(entry);
            var save = SmallButton(loc["set.api.save"], () => { });
            save.IsVisible = false;
            var set = SmallButton(loc["set.api.setKey"], () => { entry.IsVisible = true; save.IsVisible = true; entry.Focus(); });
            var delete = SmallButton(loc["set.api.deleteKey"], () => _ = model.DeleteApiKeyAsync(provider));
            async Task Submit()
            {
                var key = entry.Text ?? "";
                entry.Text = "";          // the typed key is not kept anywhere in the window
                entry.IsVisible = false; save.IsVisible = false;
                if (key.Length > 0) await model.SetApiKeyAsync(provider, key);
            }
            save.Click += (_, _) => _ = Submit();
            entry.KeyDown += (_, e) => { if (e.Key == Key.Enter) _ = Submit(); };
            apiRows[id] = (masked, set, delete, entry, save);
            list.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { Text(name, "QpText", 13, FontWeight.Medium, wrap: false), masked, set, delete } });
            list.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { entry, save } });
        }
        list.Add(apiMessage);
        return list;
    }

    /// <summary>Connects the Antigravity status line with the bundled script and any installed Python, and says what happened (as the tray menu does for Claude Code).</summary>
    async Task ConnectAntigravityAsync()
    {
        var result = await model.ConnectBridgeAsync("antigravity", TrayUninstall.AppDirectory, OperatingSystem.IsWindows());
        var title = loc["set.connectAntigravity"];
        await Dispatcher.UIThread.InvokeAsync(() =>
        {
            var window = result.Outcome switch
            {
                ConnectClaude.Outcome.Connected => new TextWindow(loc, title, loc["connectAntigravity.ok"], result.Output),
                ConnectClaude.Outcome.NoPython => new TextWindow(loc, title, loc["connectClaude.nopython"], ""),
                ConnectClaude.Outcome.NoScript => new TextWindow(loc, title, loc["connectClaude.failed"], loc["err.cliMissing"] + " (setup-provider.py, docs/providers.md)"),
                _ => new TextWindow(loc, title, loc["connectClaude.failed"], result.Output),
            };
            window.Show(this);
        });
    }

    async Task ChooseFolderAsync(string key)
    {
        var folders = await StorageProvider.OpenFolderPickerAsync(new Avalonia.Platform.Storage.FolderPickerOpenOptions { AllowMultiple = false, Title = loc["set.agent.chooseFolder"] });
        if (folders.Count > 0 && folders[0].TryGetLocalPath() is { } path) await model.SetAgentPathAsync(key, path);
    }

    async Task ChooseProgramAsync()
    {
        var name = OperatingSystem.IsWindows() ? "codex.exe" : "codex";
        var files = await StorageProvider.OpenFilePickerAsync(new Avalonia.Platform.Storage.FilePickerOpenOptions { AllowMultiple = false, Title = loc.Format("set.agent.chooseProgram", name) });
        if (files.Count > 0 && files[0].TryGetLocalPath() is { } path) await model.SetAgentPathAsync("codex-path", path);
    }

    async Task ClearAgentPathsAsync()
    {
        await model.SetAgentPathsAsync([("codex-home", null), ("codex-path", null), ("claude-home", null)]);
    }

    async Task CopyDiagnosticsAsync(Button? button = null, string labelKey = "set.agent.copyDiagnostics")
    {
        button ??= copyDiagnosticsButton;
        var text = await model.GetDiagnosticsAsync();
        await Dispatcher.UIThread.InvokeAsync(async () =>
        {
            if (text is null || Clipboard is null) { button.Content = loc["set.agent.diagnosticsFailed"]; return; }
            await Clipboard.SetTextAsync(text);
            button.Content = loc["set.agent.copied"];
            await Task.Delay(1500);
            button.Content = loc[labelKey];
        });
    }

    /// <summary>"Program: path" / "Data: path (chosen by you)" under an agent, or the plain "not found" line.</summary>
    string WhereText(FoundPlace? program, FoundPlace? data, bool withProgram)
    {
        var lines = new List<string>();
        if (withProgram) lines.Add(program is null ? loc["set.agent.notFound"] : loc.Format("set.agent.programFound", program.Path));
        if (data is null) { if (!withProgram) lines.Add(loc["set.agent.notFound"]); }
        else lines.Add(loc.Format("set.agent.dataFound", data.Path) + (data.Source == "chosen" ? " (" + loc["set.agent.chosenByYou"] + ")" : "") + (data.Files == 0 ? " — " + loc["set.agent.noSessions"] : ""));
        return string.Join("\n", lines);
    }

    async Task PreviewShareAsync()
    {
        var text = await model.PreviewShareAsync();
        await Dispatcher.UIThread.InvokeAsync(() =>
            new TextWindow(loc, loc["set.sharePreviewTitle"], loc["set.sharePreviewBody"], text ?? loc["set.sharePreviewFailed"]).Show(this));
    }

    Control AdvancedPage()
    {
        var interval = new TextBox { Text = "1", Width = 70, TextAlignment = TextAlignment.Right, IsEnabled = false, MinHeight = 28 };
        logLevelBox = Combo([loc["set.log.normal"], loc["set.log.debug"]], 0, 200);
        logLevelBox.SelectionChanged += (_, _) =>
        {
            if (building || logLevelBox.SelectedIndex < 0) return;
            var level = logLevelBox.SelectedIndex == 1 ? "debug" : "normal";
            if (model.Cli?.LogLevel != level) _ = model.SetLogLevelAsync(level);
        };
        logCopyButton = SmallButton(loc["set.log.copy"], () => _ = CopyDiagnosticsAsync(logCopyButton, "set.log.copy"));
        return Page([
            Row(loc["set.rateWindow"], interval, Combo([loc["set.unit.hours"]], 0, 130, false)),
            Note(loc["set.rangeHint"]),
            Row(loc["set.speedUnit"], Combo(["tok/s"], 0, 130, false)),
            Note(loc["set.settingsNote"], 12),
            Note(loc["set.gap.advanced"]),
            SmallButton(loc["set.exportEvents"], () => { }, false),
            SmallButton(loc["set.localModels"], () => Shell.OpenTerminal(locateCli(), "local")),
            Heading(loc["set.log.title"]),
            Row(loc["set.log.level"], logLevelBox),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = {
                SmallButton(loc["set.log.open"], () => Shell.OpenFolder(model.LogFolder)), logCopyButton } },
            Note(loc["set.log.help"]),
        ]);
    }

    // ---- state ----

    /// <summary>Asks before something that reads credentials or other tools' files is switched on; the window waits for the answer.</summary>
    void Confirm(string titleKey, string noteKey, Action<bool> done)
    {
        IsEnabled = false;
        new ConsentWindow(loc, titleKey, noteKey, "set.confirm.continue", "set.confirm.cancel", yes => { IsEnabled = true; if (IsVisible) Activate(); done(yes); }).Show(this);
    }

    string AgentState(string agent)
    {
        var status = model.Status;
        if (status is null) return "";
        if (status.Windows.Any(w => w.Id.StartsWith(agent + ":", StringComparison.Ordinal))) return loc["set.connected"];
        if (agent == "claude" && status.Claude?.State is { } state)
        {
            // "Not connected" only when connecting would work: a connected bridge that waits for its first reading, a computer that does not run
            // Claude Code and a status line used by another tool each say so.
            if (state == "waiting") return loc["set.claudeWaiting"];
            if (state == "remote") return loc["set.claudeRemote"];
            if (state == "occupied") return loc["set.claudeOccupied"];
        }
        if (status.Errors.TryGetValue(agent, out var e) && e == "clientMissing") return loc["set.notInstalled"];
        if (status.Errors.TryGetValue(agent, out e) && e == "clientUnusable") return loc["err.clientUnusable"];
        return loc["set.notConnected"];
    }

    /// <summary>Waits for a settings write; when it failed, puts the control back to the stored value (without raising its change event) and shows the error text.</summary>
    async Task WriteSettingAsync(Task<bool> write, Action revert)
    {
        bool ok;
        try { ok = await write; }
        catch (Exception e) when (e is not OutOfMemoryException) { ok = false; }
        if (ok) return;
        await Avalonia.Threading.Dispatcher.UIThread.InvokeAsync(() =>
        {
            building = true;
            try { revert(); errorLabel.Text = model.VisibleError; }
            finally { building = false; }
        });
    }

    /// <summary>Puts every control to the stored value. Called after each change, so the window shows what is really stored.</summary>
    void Sync()
    {
        building = true;
        try
        {
            var cli = model.Cli;
            var cliOk = cli is not null;
            languageBox.SelectedIndex = Math.Max(0, Array.IndexOf(TraySettings.Languages, model.Tray.Language));
            // While the person is typing, other changes must not overwrite the text; a commit always shows the stored value (a rejected edit is put back).
            if (!refreshBox.IsFocused || forceRefreshText)
            {
                refreshBox.Text = model.Tray.RefreshValue.ToString(System.Globalization.CultureInfo.InvariantCulture);
                forceRefreshText = false;
            }
            refreshUnit.SelectedIndex = Math.Max(0, Array.IndexOf(TraySettings.Units, model.Tray.RefreshUnit));
            loginBox.IsChecked = model.AutostartEnabled;
            ecoBox.IsChecked = model.Tray.EnergySaver;
            updatesBox.IsChecked = model.Tray.UpdateChecks;
            autoUpdateBox.IsChecked = model.Tray.AutoUpdate;
            alertsBox.IsChecked = model.Tray.QuotaAlerts;
            SyncUpdates();
            SyncCard();

            logsBox.IsEnabled = cliOk; logsBox.IsChecked = cli?.AgentLogs ?? false;
            desktopBox.IsEnabled = cliOk; desktopBox.IsChecked = cli?.ClaudeDesktop ?? true;
            resetNotifyBox.IsEnabled = cliOk; resetNotifyBox.IsChecked = cli?.ResetNotify ?? true;

            var modeChoices = RouterOptions.ModeChoices(loc, model.Status, cli?.Mode);
            modeValues.Clear(); modeValues.AddRange(modeChoices.Select(c => c.Value));
            var modeLabels = modeChoices.Select(c => c.Label).ToList();
            if (!modeLabels.SequenceEqual(modeBox.ItemsSource?.Cast<string>() ?? [])) modeBox.ItemsSource = modeLabels;
            modeBox.IsEnabled = cliOk;
            modeBox.SelectedIndex = cli is null ? 0 : Math.Max(0, modeValues.IndexOf(cli.Mode));
            foreach (var (task, box) in ruleBoxes)
            {
                box.IsEnabled = cliOk;
                var choices = RouterOptions.RuleChoices(loc, model.Status, cli?.RuleFor(task));
                var values = ruleValues[task];
                values.Clear(); values.AddRange(choices.Select(c => c.Value));
                var labels = choices.Select(c => c.Label).ToList();
                if (!labels.SequenceEqual(box.ItemsSource?.Cast<string>() ?? [])) box.ItemsSource = labels;
                box.SelectedIndex = cli is null ? 0 : Math.Max(0, values.IndexOf(cli.RuleFor(task)));
            }
            routerNote.Text = RouterOptions.HasAgentWithoutQuota(model.Status) ? loc["set.router.noQuotaNote"] : "";
            var apiKeys = model.ApiKeys;
            apiBox.IsEnabled = cliOk; apiBox.IsChecked = cli?.ApiUsage ?? false;
            foreach (var (id, row) in apiRows)
            {
                var info = apiKeys?.Providers.FirstOrDefault(p => p.Id == id);
                row.Masked.Text = info?.Masked ?? loc["set.api.noKey"];
                row.Set.IsEnabled = cliOk && cli!.ApiUsage && apiKeys?.StoreAvailable != false;
                row.Delete.IsEnabled = info?.HasKey == true;
            }
            apiMessage.Text = apiKeys is { StoreAvailable: false } ? loc["set.api.storeUnavailable"] : model.ApiMessage ?? "";
            var doctor = model.Doctor;
            codexWhere.Text = doctor is null && model.CliReadFailed ? "" : WhereText(doctor?.CodexProgram, doctor?.CodexData, true);
            claudeWhere.Text = doctor is null && model.CliReadFailed ? "" : WhereText(null, doctor?.ClaudeData, false);
            autoDetectButton.IsVisible = cli is not null && (cli.CodexHome is not null || cli.CodexPath is not null || cli.ClaudeHome is not null);
            var tokens = loc[cli?.AgentLogs == true ? "set.agentTokensAuto" : "set.agentLogsOff"];
            codexState.Text = JoinState(AgentState("codex"), tokens);
            var claudeQuota = AgentState("claude");
            claudeState.Text = ClaudeInstalledText(tokens, claudeQuota);

            var installedAnti = BridgeState.Installed("antigravity");
            var connectedAnti = BridgeState.Connected("antigravity");
            antigravityState.Text = !installedAnti ? loc["set.notInstalled"] : loc["set.agentQuota"] + ": " + loc[connectedAnti ? "set.connected" : "set.notConnected"];
            // An older bridge (its snapshots have no verified quota schema) gets a Reconnect button: it re-installs the current normalizer
            // and keeps the original status line command.
            var oldBridge = installedAnti && connectedAnti && model.Doctor?.BridgeNeedsUpdate("antigravity") == true;
            antigravityButton.Content = loc[oldBridge ? "set.reconnectAntigravity" : "set.connectAntigravity"];
            if (oldBridge) antigravityState.Text += " · " + loc["set.bridgeOutdated"];
            antigravityButton.IsVisible = installedAnti && (!connectedAnti || oldBridge);
            var ds = model.DeepSeekKey;
            deepSeekState.Text = JoinState(loc[ds?.HasKey == true ? "set.connected" : "set.notConnected"], loc["set.deepSeekNote"]);
            deepSeekMasked.Text = ds?.Masked ?? loc["set.api.noKey"];
            deepSeekSet.IsEnabled = cliOk && ds?.StoreAvailable != false;
            deepSeekDelete.IsEnabled = ds?.HasKey == true;
            deepSeekMessage.Text = ds is { StoreAvailable: false } ? loc["set.api.storeUnavailable"] : model.DeepSeekMessage ?? "";
            autoConnectBox.IsEnabled = cliOk; autoConnectBox.IsChecked = model.AutoConnectOn;
            bridgesBox.IsEnabled = cliOk; bridgesBox.IsChecked = cli?.Bridges ?? false;
            logLevelBox.IsEnabled = cliOk; logLevelBox.SelectedIndex = cli?.LogLevel == "debug" ? 1 : 0;

            errorLabel.Text = string.IsNullOrEmpty(model.VisibleError) && model.CliReadFailed
                ? loc[cli is null ? "err.cliMissing" : "set.readFailed"] : model.VisibleError;
        }
        finally { building = false; }
    }

    static string JoinState(params string[] parts) => string.Join(" · ", parts.Where(p => p.Length > 0));

    string ClaudeInstalledText(string tokens, string quotaState)
    {
        if (!model.ClaudeInstalled) return loc["set.notInstalled"];
        return JoinState(tokens, quotaState.Length > 0 ? loc["set.agentQuota"] + ": " + quotaState : "");
    }
}
