using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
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
    public const string ProvidersGuide = "https://github.com/dwagwd/quotapilot/blob/main/docs/providers.md";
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
    CheckBox loginBox = new(), ecoBox = new();
    // Agents
    CheckBox claudeBox = new(); ComboBox modeBox = new(); ComboBox orchestratorBox = new();
    readonly Dictionary<string, ComboBox> ruleBoxes = new();
    readonly List<string> modeValues = [];
    readonly Dictionary<string, List<string>> ruleValues = new();
    readonly List<string> orchestratorValues = [];
    TextBlock codexState = new(), claudeState = new();
    Control orchestratorNote = new TextBlock();
    // Privacy
    CheckBox logsBox = new();
    bool refreshCommitting, forceRefreshText;

    public SettingsWindow(SettingsModel model, int tab = 0, Func<string?>? locateCli = null)
    {
        this.model = model;
        this.locateCli = locateCli ?? CliRunner.Locate;
        selectedTab = Math.Clamp(tab, 0, TabKeys.Length - 1);
        Width = WindowWidth; Height = WindowHeight; CanResize = false;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        RequestedThemeVariant = ThemeVariant.Dark;
        this.Bind(BackgroundProperty, this.GetResourceObservable("QpBg"));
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

    Control Note(string text, double size = 11) { var t = Text(text, "QpMuted", size); t.Width = ContentWidth; t.HorizontalAlignment = HorizontalAlignment.Left; return t; }
    Control Heading(string text) { var t = Text(text, "QpText", 12, FontWeight.SemiBold); t.Margin = new Thickness(0, 6, 0, 0); return t; }

    CheckBox Check(string text, bool on, bool enabled = true)
    {
        var label = Text(text, "QpText", 13);
        label.MaxWidth = ContentWidth - 30;
        // The label has its own color, so a disabled box is dimmed as a whole.
        return new CheckBox { Content = label, IsChecked = on, IsEnabled = enabled, Opacity = enabled ? 1 : 0.5, MaxWidth = ContentWidth, VerticalAlignment = VerticalAlignment.Center };
    }

    ComboBox Combo(IEnumerable<string> items, int selected, double width, bool enabled = true)
    {
        var box = new ComboBox { ItemsSource = items.ToList(), SelectedIndex = Math.Max(0, selected), Width = width, IsEnabled = enabled, MinHeight = 28 };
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
            ruleBoxes.Clear(); modeValues.Clear(); ruleValues.Clear(); orchestratorValues.Clear();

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
        ecoBox = Check(loc["set.eco"], false);
        ecoBox.IsCheckedChanged += (_, _) => { if (!building) model.SetEnergySaver(ecoBox.IsChecked == true); };

        return Page([
            Row(loc["set.language"], languageBox),
            Row(loc["set.refresh"], refreshBox, refreshUnit),
            Note(loc["set.refreshHint"]),
            loginBox, Note(loc[help]),
            Check(loc["set.updates"], false, false),
            Check(loc["set.alerts"], false, false),
            Note(loc["set.alertsHelp"]),
            Note(loc["set.gap.general"]),
            ecoBox,
        ]);
    }

    void CommitRefresh()
    {
        if (building || refreshCommitting) return;
        refreshCommitting = true;
        forceRefreshText = true;
        try { model.TrySetRefresh(refreshBox.Text, TraySettings.Units[Math.Max(0, refreshUnit.SelectedIndex)]); }
        finally { refreshCommitting = false; }
    }

    Control CardPage()
    {
        var windows = model.Status?.Windows ?? [];
        var list = new StackPanel { Spacing = 2, Margin = new Thickness(6) };
        foreach (var w in windows)
        {
            var title = w.Name + (string.IsNullOrEmpty(w.PlanName) ? "" : " · " + w.PlanName) + (Format.DurationLabel(w.WindowDurationMins, loc) is { } d ? " · " + d : "");
            list.Children.Add(Check(title, true, false));
        }
        var listBox = new Border { Height = 96, Width = ContentWidth, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(4), Child = new ScrollViewer { Content = list }, HorizontalAlignment = HorizontalAlignment.Left };
        Themed(listBox, Border.BorderBrushProperty, "QpBorder");

        var fields = new UniformGrid { Columns = 4, Width = ContentWidth, HorizontalAlignment = HorizontalAlignment.Left };
        foreach (var f in new[] { "countdown", "quotaRate", "tokens", "outputSpeed", "model", "effort", "total" })
            fields.Children.Add(Check(loc["set.field." + f], f == "countdown", false));

        var system = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10 };
        foreach (var f in new[] { "cpu", "gpu", "temperature", "memory", "disk" }) system.Children.Add(Check(loc["set.system." + f], false, false));
        system.Children.Add(Combo(["°C", "°F"], 0, 64, false));

        return Page([
            Note(loc["set.gap.card"]),
            Row(loc["set.cardStyle"], Combo([loc["set.style.bars"]], 0, 270, false)),
            CardPreview(),
            Check(loc["set.multiple"], true, false),
            listBox,
            Note(loc["set.selectionHint"]),
            Row(loc["set.quotaSort"], Combo([loc["set.sort.detected"]], 0, 150, false), Combo([loc["set.pinNone"]], 0, 150, false)),
            Heading(loc["set.cardFields"]), fields,
            Heading(loc["set.systemFields"]), system,
            Row(loc["set.colorMode"], Combo([loc["set.colorSystem"]], 0, 130, false)),
        ]);
    }

    /// <summary>A small stand-in for the card (the Bars style), as the macOS preview draws one.</summary>
    Control CardPreview()
    {
        Control Bar(string tag, double fraction, string percent)
        {
            var grid = new Grid { ColumnDefinitions = new ColumnDefinitions("34,*,48"), Height = 20 };
            grid.Children.Add(Text(tag, "QpText", 12, wrap: false));
            var bar = new Grid { Height = 5, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 10, 0), ColumnDefinitions = new ColumnDefinitions { new(fraction, GridUnitType.Star), new(1 - fraction, GridUnitType.Star) } };
            var track = new Border { CornerRadius = new CornerRadius(2.5) };
            Themed(track, Border.BackgroundProperty, "QpTrack");
            Grid.SetColumnSpan(track, 2);
            bar.Children.Add(track);
            var fill = new Border { CornerRadius = new CornerRadius(2.5) };
            Themed(fill, Border.BackgroundProperty, "QpFill");
            bar.Children.Add(fill);
            Grid.SetColumn(bar, 1);
            grid.Children.Add(bar);
            var p = Text(percent, "QpText", 12, wrap: false);
            Grid.SetColumn(p, 2);
            grid.Children.Add(p);
            return grid;
        }
        var stack = new StackPanel { Spacing = 1 };
        stack.Children.Add(Text("Codex", "QpText", 13, FontWeight.Bold, wrap: false));
        stack.Children.Add(Bar("5h", 0.42, "42%"));
        stack.Children.Add(Text("Claude", "QpText", 13, FontWeight.Bold, wrap: false));
        stack.Children.Add(Bar("5h", 0.18, "18%"));
        var card = new Border { Width = ContentWidth, Padding = new Thickness(14, 8), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Child = stack, HorizontalAlignment = HorizontalAlignment.Left };
        Themed(card, Border.BackgroundProperty, "QpBg");
        Themed(card, Border.BorderBrushProperty, "QpBorder");
        ToolTip.SetTip(card, loc["set.preview"]);
        return card;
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
        claudeBox = Check(loc["set.claudePlan"], false);
        claudeBox.IsCheckedChanged += (_, _) =>
        {
            if (building) return;
            var on = claudeBox.IsChecked == true;
            if (!on) { _ = model.SetClaudePlanAsync(false); return; }
            Confirm("set.claudePlan", "consent.claude.note", yes => { if (yes) _ = model.SetClaudePlanAsync(true); else Sync(); });
        };

        modeBox = new ComboBox { Width = 200, MinHeight = 28 };
        foreach (var m in CliConfig.Modes) { modeValues.Add(m); }
        modeBox.ItemsSource = CliConfig.Modes.Select(m => loc["set.router." + m]).ToList();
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
            var values = new List<string>(CliConfig.Assignees);
            ruleValues[t] = values;
            var box = Combo(values.Select(AssigneeLabel), 0, 200);
            box.SelectionChanged += (_, _) =>
            {
                if (building || box.SelectedIndex < 0 || box.SelectedIndex >= values.Count) return;
                var who = values[box.SelectedIndex];
                if (model.Cli?.RuleFor(t) != who) _ = model.SetRuleAsync(t, who);
            };
            ruleBoxes[t] = box;
            rules.Add(Row(loc["set.task." + t], box));
        }

        orchestratorValues.AddRange(CliConfig.Orchestrators);
        orchestratorBox = Combo(orchestratorValues.Select(OrchestratorLabel), 0, 200);
        orchestratorBox.SelectionChanged += (_, _) =>
        {
            if (building || orchestratorBox.SelectedIndex < 0 || orchestratorBox.SelectedIndex >= orchestratorValues.Count) return;
            var agent = orchestratorValues[orchestratorBox.SelectedIndex];
            if (model.Cli?.Orchestrator != agent) _ = model.SetOrchestratorAsync(agent);
        };

        var antigravity = Detail(loc["set.gap"]);
        var deepSeek = Detail(loc["set.gap"] + " " + loc["set.deepSeekNote"]);
        var guide = SmallButton(loc["set.bridgeHelp"], () => Shell.OpenUrl(ProvidersGuide));

        var rows = new List<Control>
        {
            Heading(loc["set.agentsDetected"]),
            AgentRow("Codex", codexState),
            AgentRow("Claude Code", claudeState),
            AgentRow("Antigravity CLI", antigravity, SmallButton(loc["set.connectAntigravity"], () => { }, false)),
            AgentRow("DeepSeek", deepSeek, SmallButton(loc["set.deepSeekKey"], () => { }, false)),
            Note(loc["set.cursorNote"]),
            Check(loc["set.autoConnect"], false, false),
            claudeBox,
            Check(loc["set.autoContinue"], false, false),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, Children = { Check(loc["set.bridges"], false, false), guide } },
            Note(loc["set.gap.agents"]),
            Row(loc["set.routerMode"], modeBox),
            Heading(loc["set.taskRules"]),
        };
        rows.AddRange(rules);
        rows.Add(Row(loc["set.orchestrator"], orchestratorBox));
        orchestratorNote = Note(loc["set.gap.orchestrator"]);
        rows.Add(orchestratorNote);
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

        var kinds = new StackPanel { Spacing = 4, Margin = new Thickness(18, 0, 0, 0) };
        foreach (var k in new[] { "speed", "promptCache", "quota", "limitEvents" }) kinds.Children.Add(Check(loc["set.shareKind." + k], false, false));
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, Children = { SmallButton(loc["set.previewShare"], () => _ = PreviewShareAsync()), SmallButton(loc["set.forgetShared"], () => { }, false) } };

        return Page([
            Heading(loc["set.sectionThisComputer"]), logsBox, Note(loc["set.agentLogsHelp"]),
            Heading(loc["set.sectionSharing"]), Check(loc["set.autoShare"], false, false), Note(loc["set.shareNote"]),
            Note(loc["set.gap.share"]),
            Heading(loc["set.shareKinds"]), kinds, buttons,
        ]);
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
        return Page([
            Row(loc["set.rateWindow"], interval, Combo([loc["set.unit.hours"]], 0, 130, false)),
            Note(loc["set.rangeHint"]),
            Row(loc["set.speedUnit"], Combo(["tok/s"], 0, 130, false)),
            Note(loc["set.settingsNote"], 12),
            Note(loc["set.gap.advanced"]),
            SmallButton(loc["set.exportEvents"], () => { }, false),
            SmallButton(loc["set.localModels"], () => Shell.OpenTerminal(locateCli(), "local")),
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
        if (status.Errors.TryGetValue(agent, out var e) && e == "clientMissing") return loc["set.notInstalled"];
        return loc["set.notConnected"];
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

            claudeBox.IsEnabled = cliOk; claudeBox.IsChecked = cli?.ClaudePlan ?? false;
            logsBox.IsEnabled = cliOk; logsBox.IsChecked = cli?.AgentLogs ?? false;

            if (cli is not null && !modeValues.Contains(cli.Mode))
            {
                modeValues.Add(cli.Mode);
                modeBox.ItemsSource = modeValues.Select(m => CliConfig.Modes.Contains(m) ? loc["set.router." + m] : m).ToList();
            }
            modeBox.IsEnabled = cliOk;
            modeBox.SelectedIndex = cli is null ? 0 : modeValues.IndexOf(cli.Mode);
            foreach (var (task, box) in ruleBoxes)
            {
                box.IsEnabled = cliOk;
                var values = ruleValues[task];
                if (cli is not null && !values.Contains(cli.RuleFor(task)))
                {
                    values.Add(cli.RuleFor(task));
                    box.ItemsSource = values.Select(AssigneeLabel).ToList();
                }
                box.SelectedIndex = cli is null ? 0 : values.IndexOf(cli.RuleFor(task));
            }
            if (cli?.Orchestrator is { } stored && !orchestratorValues.Contains(stored))
            {
                orchestratorValues.Add(stored);
                orchestratorBox.ItemsSource = orchestratorValues.Select(OrchestratorLabel).ToList();
            }
            orchestratorBox.IsEnabled = cli?.OrchestratorSupported == true;
            orchestratorNote.IsVisible = cli?.OrchestratorSupported != true;
            orchestratorBox.SelectedIndex = cli?.Orchestrator is { } o ? orchestratorValues.IndexOf(o) : 0;

            var tokens = loc[cli?.AgentLogs == true ? "set.agentTokensAuto" : "set.agentLogsOff"];
            codexState.Text = JoinState(AgentState("codex"), tokens);
            var claudeQuota = AgentState("claude");
            claudeState.Text = ClaudeInstalledText(tokens, claudeQuota);

            errorLabel.Text = string.IsNullOrEmpty(model.VisibleError) && model.CliReadFailed
                ? loc[cli is null ? "err.cliMissing" : "set.readFailed"] : model.VisibleError;
        }
        finally { building = false; }
    }

    string AssigneeLabel(string a) => a == "auto" ? loc["set.assignee.auto"] : loc.Has("agent." + a) ? loc["agent." + a] : a;
    string OrchestratorLabel(string o) => o == "none" ? loc["set.orchestrator.none"] : loc.Has("agent." + o) ? loc["agent." + o] : o;

    static string JoinState(params string[] parts) => string.Join(" · ", parts.Where(p => p.Length > 0));

    string ClaudeInstalledText(string tokens, string quotaState)
    {
        if (!model.ClaudeInstalled) return loc["set.notInstalled"];
        return JoinState(tokens, quotaState.Length > 0 ? loc["set.agentQuota"] + ": " + quotaState : "");
    }
}
