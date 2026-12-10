namespace QuotaPilotTray.Core;

/// <summary>
/// State and actions behind the Settings window, with no UI code. Every change is applied at once: tray-local values go to
/// <see cref="TraySettings"/>, shared values go through <see cref="ICliConfig"/> and are then read back, so the window shows
/// what is really stored. Invalid input is put back and an error stays visible until the next valid edit.
/// </summary>
public sealed class SettingsModel
{
    readonly ICliConfig cli;
    readonly IAutostart autostart;
    readonly string? settingsPath;
    readonly SemaphoreSlim gate = new(1, 1);
    string? intervalError;
    string? actionError;

    public SettingsModel(ICliConfig cli, IAutostart autostart, Loc loc, TraySettings? tray = null, string? settingsPath = null, UpdateService? updates = null)
    {
        this.cli = cli; this.autostart = autostart; this.settingsPath = settingsPath;
        Loc = loc;
        Tray = tray ?? TraySettings.Load(settingsPath);
        var statePath = AlertState.PathNextTo(settingsPath);
        Updates = updates ?? new UpdateService(AlertState.Load(statePath), statePath, () => Tray.UpdateChannel, AppVersion.Current);
        Updates.Changed += () => Changed?.Invoke();
    }

    /// <summary>The Updates section of General: latest release on the channel, last check, and what "Update now" does here.</summary>
    public UpdateService Updates { get; }

    /// <summary>Switches the channel (stable or latest), forgets what the other channel found and checks again at once.</summary>
    public async Task SetUpdateChannelAsync(string channel)
    {
        channel = UpdateChannels.Normalize(channel);
        if (channel == Tray.UpdateChannel) { Changed?.Invoke(); return; }
        Tray = Tray with { UpdateChannel = channel };
        Persist();
        Updates.ChannelChanged();
        TrayChanged?.Invoke();
        Changed?.Invoke();
        // A check or download of the old channel may still be running: let it end (it drops its own answer), then ask the new channel.
        await Updates.WhenIdleAsync().ConfigureAwait(false);
        if (UpdateChannels.Normalize(Tray.UpdateChannel) == channel) await Updates.CheckAsync().ConfigureAwait(false);
    }

    public Task CheckForUpdatesAsync() => Updates.CheckAsync();
    public Task UpdateNowAsync() => Updates.UpdateNowAsync();

    public Loc Loc { get; set; }
    public TraySettings Tray { get; private set; }
    /// <summary>Null until read, or when the CLI cannot be run.</summary>
    public CliConfig? Cli { get; private set; }
    public bool CliReadFailed { get; private set; }
    public bool AutostartSupported => autostart.IsSupported;
    public bool AutostartEnabled => autostart.IsEnabled;
    /// <summary>The newest status read (for the list of detected agents and quota windows).</summary>
    public StatusSnapshot? Status { get; set; }
    /// <summary>Where Codex and Claude Code were found (<c>quotapilot doctor --json</c>); null until read or when the CLI has no doctor.</summary>
    public DoctorInfo? Doctor { get; private set; }
    public bool ClaudeInstalled { get; set; } = ClaudeCode.Installed;

    /// <summary>The line under the tabs: the interval error first, then the last failed action. Empty when all is well.</summary>
    public string VisibleError => string.Join("\n", new[] { intervalError, actionError }.Where(e => !string.IsNullOrEmpty(e)));

    /// <summary>Something changed; controls should show the current values.</summary>
    public event Action? Changed;
    /// <summary>The interface language changed; windows and menus must be rebuilt with <see cref="Loc"/>.</summary>
    public event Action? LanguageChanged;
    /// <summary>A value the card or menu depends on changed (CLI settings, refresh interval, login item); the card should refresh.</summary>
    public event Action? CardRefreshNeeded;
    public event Action? TrayChanged;

    /// <summary>Tells the window that data it shows (the status snapshot) changed.</summary>
    public void NotifyChanged() => Changed?.Invoke();

    /// <summary>The person is editing the interval again: the old error no longer applies.</summary>
    public void ClearIntervalError()
    {
        if (intervalError is null) return;
        intervalError = null;
        Changed?.Invoke();
    }

    public async Task ReloadAsync()
    {
        await gate.WaitAsync().ConfigureAwait(false);
        try { await ReadCliAsync().ConfigureAwait(false); await ReadDoctorAsync().ConfigureAwait(false); await ReadApiKeysAsync().ConfigureAwait(false); await ReadDeepSeekAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
    }

    /// <summary>The system secret store and the masked keys (<c>api-usage key status --json</c>); null until read or when the CLI has no such command.</summary>
    public ApiKeyStatus? ApiKeys { get; private set; }
    /// <summary>Set after a key action: a short, key-free message for the user (the window shows it under the section).</summary>
    public string? ApiMessage { get; private set; }

    async Task ReadApiKeysAsync()
    {
        var found = ApiKeyStatus.Parse(await cli.RunAsync(["api-usage", "key", "status", "--json"]).ConfigureAwait(false));
        if (found is not null) ApiKeys = found;
    }

    /// <summary>The API usage switch. Off by default; the window asks for confirmation before it is turned on.</summary>
    public Task<bool> SetApiUsageAsync(bool on) => WriteCliAsync("api-usage", on ? "on" : "off");

    /// <summary>
    /// Stores an admin key through <c>quotapilot api-usage key set … --stdin</c>: the key travels on standard input, is never put on a command line,
    /// is not kept by the tray, and no message shown afterwards can contain it.
    /// </summary>
    public async Task<bool> SetApiKeyAsync(string provider, string key)
    {
        var result = await cli.RunWithInputAsync(["api-usage", "key", "set", provider, "--stdin"], key).ConfigureAwait(false);
        ApiMessage = result.Ok ? null : Loc[result.Detail is { } d && d.Contains("secret store", StringComparison.OrdinalIgnoreCase) ? "set.api.storeUnavailable"
                                              : result.ErrorKey == "err.cliFailed" ? "set.api.invalidKey" : (result.ErrorKey ?? "err.cliFailed")];
        await gate.WaitAsync().ConfigureAwait(false);
        try { await ReadApiKeysAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
        CardRefreshNeeded?.Invoke();
        return result.Ok;
    }

    public async Task<bool> DeleteApiKeyAsync(string provider)
    {
        var result = await cli.RunWithInputAsync(["api-usage", "key", "delete", provider], "").ConfigureAwait(false);
        ApiMessage = null;
        await gate.WaitAsync().ConfigureAwait(false);
        try { await ReadApiKeysAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
        CardRefreshNeeded?.Invoke();
        return result.Ok;
    }

    /// <summary>The DeepSeek key state (<c>deepseek key status --json</c>); null until read or when the CLI has no such command.</summary>
    public DeepSeekKeyStatus? DeepSeekKey { get; private set; }
    /// <summary>A short, key-free message after a DeepSeek key action.</summary>
    public string? DeepSeekMessage { get; private set; }

    async Task ReadDeepSeekAsync()
    {
        var found = DeepSeekKeyStatus.Parse(await cli.RunAsync(["deepseek", "key", "status", "--json"]).ConfigureAwait(false));
        if (found is not null) DeepSeekKey = found;
    }

    /// <summary>Stores a DeepSeek key through <c>quotapilot deepseek key set --stdin</c>: on standard input only, never on a command line, never kept by the tray.</summary>
    public async Task<bool> SetDeepSeekKeyAsync(string key)
    {
        var result = await cli.RunWithInputAsync(["deepseek", "key", "set", "--stdin"], key).ConfigureAwait(false);
        DeepSeekMessage = result.Ok ? null : Loc[result.Detail is { } d && d.Contains("secret store", StringComparison.OrdinalIgnoreCase) ? "set.api.storeUnavailable"
                                                 : result.ErrorKey == "err.cliFailed" ? "set.api.invalidKey" : (result.ErrorKey ?? "err.cliFailed")];
        TrayLog.Info("deepseek.key.set", ("ok", result.Ok.ToString()));
        await AfterDeepSeekAsync().ConfigureAwait(false);
        return result.Ok;
    }

    public async Task<bool> DeleteDeepSeekKeyAsync()
    {
        var result = await cli.RunWithInputAsync(["deepseek", "key", "delete"], "").ConfigureAwait(false);
        DeepSeekMessage = result.Ok ? null : Loc["set.api.deleteFailed"];
        TrayLog.Info("deepseek.key.deleted", ("ok", result.Ok.ToString()));
        await AfterDeepSeekAsync().ConfigureAwait(false);
        return result.Ok;
    }

    async Task AfterDeepSeekAsync()
    {
        await gate.WaitAsync().ConfigureAwait(false);
        try { await ReadDeepSeekAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
        CardRefreshNeeded?.Invoke();
    }

    async Task ReadDoctorAsync()
    {
        var found = DoctorInfo.Parse(await cli.RunAsync(["doctor", "--json"]).ConfigureAwait(false));
        if (found is not null) Doctor = found;
    }

    /// <summary>
    /// Stores where Codex / Claude Code live when automatic detection missed them: <paramref name="key"/> is <c>codex-home</c>,
    /// <c>codex-path</c> or <c>claude-home</c>; null clears the choice (automatic). Goes through <c>quotapilot config</c> and then re-detects.
    /// </summary>
    public Task<bool> SetAgentPathAsync(string key, string? path) => SetAgentPathsAsync([(key, path)]);

    /// <summary>Several choices at once ("Use automatic" clears all three): every value is written, then detection runs once.</summary>
    public async Task<bool> SetAgentPathsAsync(IReadOnlyList<(string Key, string? Path)> choices)
    {
        var ok = true;
        foreach (var (key, path) in choices) ok &= await WriteCliAsync(key, string.IsNullOrWhiteSpace(path) ? "auto" : path.Trim()).ConfigureAwait(false);
        await gate.WaitAsync().ConfigureAwait(false);
        try { await ReadDoctorAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
        return ok;
    }

    /// <summary>The text of <c>quotapilot doctor</c> for the "Copy diagnostics" button; null when the CLI cannot be run.</summary>
    public async Task<string?> GetDiagnosticsAsync()
    {
        // --diagnostics: the CLI redacts the whole report, as the macOS Copy diagnostics does; it is redacted once more here, whole.
        var text = await cli.RunAsync(["doctor", "--diagnostics"]).ConfigureAwait(false);
        if (string.IsNullOrWhiteSpace(text)) return null;
        // The last 200 log lines (the CLI redacts them again on the way out, and shows the home folder as ~).
        var log = await cli.RunAsync(["logs", "--tail", "200"]).ConfigureAwait(false);
        return TrayLog.Redact(text.Trim() + "\n\nLog (last 200 lines):\n" + (string.IsNullOrWhiteSpace(log) ? "(no log lines yet)" : log.Trim()),
                              Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
    }

    public enum ReportOutcome { Copied, CopyFailed }

    /// <summary>
    /// "Report a problem": the redacted diagnostics (as Copy diagnostics) go to the clipboard and the bug form of the repository opens in the browser.
    /// Nothing is sent by QuotaPilot; the address carries no personal data. The form opens even when the copy failed, with that said.
    /// </summary>
    public async Task<ReportOutcome> ReportProblemAsync(Func<string, Task<bool>> copy, Action<string>? openUrl = null)
    {
        var text = await GetDiagnosticsAsync().ConfigureAwait(false);
        var copied = false;
        if (text is not null) { try { copied = await copy(text).ConfigureAwait(false); } catch (Exception e) when (e is InvalidOperationException or System.Runtime.InteropServices.ExternalException) { } }
        (openUrl ?? Shell.OpenUrl)(ReportProblem.IssueUrl);
        return copied ? ReportOutcome.Copied : ReportOutcome.CopyFailed;
    }

    /// <summary>The log folder the "Open log folder" button shows (the same place for the CLI, the tray and the macOS app).</summary>
    public string LogFolder => TrayLog.Directory;
    public Task<bool> SetLogLevelAsync(string level) => WriteCliAsync("log-level", level == "debug" ? "debug" : "normal");
    public Task<bool> SetBridgesAsync(bool on) => WriteCliAsync("bridges", on ? "on" : "off");

    /// <summary>"Connect detected agents automatically" as shown: the person agreed here and the CLI switch is on.</summary>
    public bool AutoConnectOn => Tray.AutoConnectConsent && Cli?.AutoConnect == true;

    public async Task<bool> SetAutoConnectAsync(bool on)
    {
        Update(t => t with { AutoConnectConsent = on });
        return await WriteCliAsync("auto-connect", on ? "on" : "off").ConfigureAwait(false);
    }

    /// <summary>Connects one agent's status line with the bundled script, then turns on importing other agents' usage so its quota shows.</summary>
    public async Task<ConnectClaude.Result> ConnectBridgeAsync(string provider, string? appDirectory, bool windows,
        Func<string, IEnumerable<string>, Task<(int Code, string Stdout, string Stderr, bool TimedOut)>>? run = null)
    {
        var result = await ConnectClaude.RunAsync(appDirectory, windows, default, run, provider).ConfigureAwait(false);
        if (result.Outcome == ConnectClaude.Outcome.Connected && provider != "claude") await SetBridgesAsync(true).ConfigureAwait(false);
        // The state that said "reconnect" is stale now: ask `doctor` again.
        if (result.Outcome == ConnectClaude.Outcome.Connected)
        {
            await gate.WaitAsync().ConfigureAwait(false);
            try { await ReadDoctorAsync().ConfigureAwait(false); }
            finally { gate.Release(); }
        }
        Changed?.Invoke();
        return result;
    }

    /// <summary>The 30-minute auto-connect step: every installed agent whose status line is free is connected; true when something was connected.</summary>
    public async Task<bool> AutoConnectOnceAsync(string? appDirectory, bool windows, string? home = null,
        Func<string, IEnumerable<string>, Task<(int Code, string Stdout, string Stderr, bool TimedOut)>>? run = null)
    {
        // The consent and the CLI switch are read afresh for every pass and again before every installation: `quotapilot config
        // auto-connect off` (or the macOS app) may have revoked it since the last timer tick. A failed read skips the pass.
        if (!await StillAllowedAsync().ConfigureAwait(false)) { LogSkip("all", CliReadFailed ? "cliReadFailed" : "consentOff"); return false; }
        // Say why an agent is left alone (a fixed code per agent, never a path), once per change so the log does not repeat it every 30 minutes.
        foreach (var provider in BridgeState.Providers)
            LogSkip(provider, ClaudeAdvice.SkipReason(BridgeState.Installed(provider, home), BridgeState.SlotOf(provider, home)));
        var any = false;
        foreach (var provider in BridgeState.PendingProviders(home))
        {
            if (!await StillAllowedAsync().ConfigureAwait(false)) break;
            var result = await ConnectBridgeAsync(provider, appDirectory, windows, run).ConfigureAwait(false);
            TrayLog.Info("autoconnect.step", ("provider", provider), ("outcome", result.Outcome.ToString()));
            any |= result.Outcome == ConnectClaude.Outcome.Connected;
        }
        return any;
    }

    readonly Dictionary<string, string?> lastSkip = [];

    void LogSkip(string provider, string? reason)
    {
        lock (lastSkip)
        {
            if (lastSkip.TryGetValue(provider, out var before) && before == reason) return;
            lastSkip[provider] = reason;
        }
        if (reason is not null) TrayLog.Info("autoconnect.skip", ("provider", provider), ("reason", reason));
    }

    async Task<bool> StillAllowedAsync()
    {
        await ReadCliAsync().ConfigureAwait(false);
        return !CliReadFailed && AutoConnectOn;
    }

    async Task ReadCliAsync()
    {
        // A failed read keeps the last good settings, so a transient failure does not look like a missing CLI.
        var read = await cli.ReadAsync().ConfigureAwait(false);
        CliReadFailed = read is null;
        if (read is not null) { Cli = read; TrayLog.StoredLevel = read.LogLevel; }
        else TrayLog.Warn("config.read.failed");
    }

    // ---- tray-local ----

    public void SetLanguage(string language)
    {
        if (!TraySettings.Languages.Contains(language) || language == Tray.Language) { Changed?.Invoke(); return; }
        Tray = Tray with { Language = language };
        Persist();
        Loc = Tray.ToLoc();
        LanguageChanged?.Invoke();
        Changed?.Invoke();
    }

    /// <summary>Applies a typed refresh interval. Invalid text leaves the stored value, shows the error and returns false.</summary>
    public bool TrySetRefresh(string? text, string unit)
    {
        if (text?.Trim() == Tray.RefreshValue.ToString(System.Globalization.CultureInfo.InvariantCulture) && unit == Tray.RefreshUnit)
        {
            // Nothing new (also right after an invalid edit was put back): keep any message showing.
            Changed?.Invoke();
            return intervalError is null;
        }
        if (!TraySettings.TryParseInterval(text, unit, out var value))
        {
            intervalError = Loc["set.invalidInterval"];
            Changed?.Invoke();
            return false;
        }
        intervalError = null;
        Tray = Tray with { RefreshValue = value, RefreshUnit = unit };
        Persist();
        TrayChanged?.Invoke();
        Changed?.Invoke();
        return true;
    }

    public void SetEnergySaver(bool on)
    {
        if (on != Tray.EnergySaver)
        {
            Tray = Tray with { EnergySaver = on };
            Persist();
            TrayChanged?.Invoke();
        }
        Changed?.Invoke();
    }

    /// <summary>Changes one or more tray values, saves them and tells the tray (TrayChanged) unless <paramref name="quiet"/> (a moved card needs no redraw).</summary>
    public void Update(Func<TraySettings, TraySettings> change, bool quiet = false)
    {
        var next = change(Tray);
        if (next == Tray) { Changed?.Invoke(); return; }
        Tray = next;
        Persist();
        if (!quiet) TrayChanged?.Invoke();
        Changed?.Invoke();
    }

    public void SetQuotaAlerts(bool on) => Update(t => t with { QuotaAlerts = on });
    public void SetUpdateChecks(bool on) => Update(t => t with { UpdateChecks = on });
    public void SetAutoUpdate(bool on) => Update(t => t with { AutoUpdate = on });
    public void SetAlwaysOnTop(bool on) => Update(t => t with { AlwaysOnTop = on });
    public void SetCollapsed(bool on) => Update(t => t with { Collapsed = on });
    public void SetCardPosition(int x, int y) => Update(t => t with { CardX = x, CardY = y }, quiet: true);
    public void SetCardStyle(string style) => Update(t => t with { CardStyle = CardOptions.Styles.Contains(style) ? style : t.CardStyle });
    public void SetMultipleQuotas(bool on) => Update(t => t with { MultipleQuotas = on });
    public void SetQuotaSort(string sort) => Update(t => t with { QuotaSort = CardOptions.Sorts.Contains(sort) ? sort : t.QuotaSort });
    public void SetWindowsPerAgent(string mode) => Update(t => t with { WindowsPerAgent = WindowsPerAgentMode.Normalize(mode) });
    public void SetCompanionEnabled(bool on) => Update(t => t with { CompanionEnabled = on });
    public void SetCompanionSize(string size) => Update(t => t with { CompanionSize = CompanionSizes.Normalize(size) });
    public void SetCompanionOnTop(bool on) => Update(t => t with { CompanionOnTop = on });
    public void SetCompanionShareOnReset(bool on) => Update(t => t with { CompanionShareOnReset = on });
    /// <summary>Marks the first-run offer as made; nothing needs a redraw.</summary>
    public void SetCompanionOffered() => Update(t => t with { CompanionOffered = true }, quiet: true);
    /// <summary>Remembers where Pilot is on <paramref name="screen"/> (pixels relative to its working area) and that it was the last screen used; no redraw is needed.</summary>
    public void RememberCompanionSpot(string screen, double x, double y, double now) =>
        Update(t => t with { CompanionPositions = CompanionPlacement.Remember(t.CompanionPositions, screen, x, y, now), CompanionLastScreen = screen }, quiet: true);
    /// <summary>Forgets the spot on <paramref name="screen"/> (Reset position).</summary>
    public void ForgetCompanionSpot(string screen) => Update(t =>
    {
        var next = new Dictionary<string, double[]>(t.CompanionPositions);
        next.Remove(screen);
        return t with { CompanionPositions = next };
    }, quiet: true);
    public void SetPinnedProvider(string provider) => Update(t => t with { PinnedProvider = CardOptions.Pins.Contains(provider) ? provider : t.PinnedProvider });
    /// <summary>Whether this system has a temperature an ordinary user can read; when not, the option is hidden.</summary>
    bool? temperatureSupported;
    public bool TemperatureSupported { get => temperatureSupported ?? SystemProbes.TemperatureSupportedOnThisSystem; set => temperatureSupported = value; }
    public void SetSystemField(string field, bool on) => Update(t =>
    {
        if (Array.IndexOf(SystemLine.Fields, field) < 0) return t;
        var set = t.SystemFields.Where(f => f != field).ToList();
        if (on) set.Add(field);
        return t with { SystemFields = SystemLine.Fields.Where(set.Contains).ToArray() };
    });
    public void SetFahrenheit(bool on) => Update(t => t with { Fahrenheit = on });
    public void SetCustomColors(bool on) => Update(t => t with { CustomColors = on });
    public void SetColors(string? text, string? background) => Update(t => t with
    {
        TextColor = CardOptions.TryParseColor(text, out _) ? text!.ToUpperInvariant() : t.TextColor,
        BackgroundColor = CardOptions.TryParseColor(background, out _) ? background!.ToUpperInvariant() : t.BackgroundColor,
    });

    /// <summary>Ticks or unticks one quota window. Nothing ticked means every window shows, so the first untick starts from "all ticked", and ticking everything goes back to "nothing ticked".</summary>
    public void SetWindowTicked(string id, bool on)
    {
        var all = Status?.Windows.Select(w => w.Id).ToList() ?? [];
        Update(t =>
        {
            var set = (t.WindowIds.Length == 0 ? all : t.WindowIds.ToList()).ToList();
            if (on && !set.Contains(id)) set.Add(id);
            if (!on) set.Remove(id);
            if (set.Count == all.Count && all.All(set.Contains)) set.Clear();
            return t with { WindowIds = set.ToArray() };
        });
    }

    void Persist()
    {
        if (!Tray.Save(settingsPath)) actionError = Loc["set.saveFailed"];
        else if (actionError == Loc["set.saveFailed"]) actionError = null;
    }

    public void SetAutostart(bool on)
    {
        try
        {
            autostart.Set(on);
            if (actionError == Loc["set.loginFailed"]) actionError = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            actionError = Loc["set.loginFailed"];
        }
        Changed?.Invoke();
        CardRefreshNeeded?.Invoke();
    }

    // ---- shared with the CLI ----

    /// <summary>Runs <c>quotapilot config &lt;args&gt;</c>, reads the settings back and tells the card to refresh. False when the CLI refused.</summary>
    public async Task<bool> WriteCliAsync(params string[] args)
    {
        CliWriteResult result;
        await gate.WaitAsync().ConfigureAwait(false);
        try
        {
            result = await cli.WriteAsync(args).ConfigureAwait(false);
            await ReadCliAsync().ConfigureAwait(false);
        }
        finally { gate.Release(); }
        if (result.Ok) actionError = null;
        else
        {
            var message = Loc[result.ErrorKey ?? "err.cliFailed"];
            actionError = result.ErrorKey == "err.cliFailed" ? Loc.Format("err.cliFailed", result.Detail ?? "") : message;
        }
        Changed?.Invoke();
        CardRefreshNeeded?.Invoke();
        return result.Ok;
    }

    /// <summary>"Show quota as", applied to every agent and window (<c>quotapilot config quota-display used|remaining</c>; the CLI, the macOS app and the tray share it).</summary>
    public Task<bool> SetQuotaDisplayAsync(QuotaDisplay display) => WriteCliAsync("quota-display", QuotaDisplayFormat.Code(display));
    public Task<bool> SetResetNotifyAsync(bool on) => WriteCliAsync("reset-notify", on ? "on" : "off");
    public Task<bool> SetClaudeDesktopAsync(bool on) => WriteCliAsync("claude-desktop", on ? "on" : "off");
    public Task<bool> SetAgentLogsAsync(bool on) => WriteCliAsync("agent-logs", on ? "on" : "off");
    public Task<bool> SetModeAsync(string mode) => WriteCliAsync("mode", mode);
    public Task<bool> SetRuleAsync(string task, string assignee) => WriteCliAsync("rule", task, assignee);
    public Task<bool> SetOrchestratorAsync(string agent) => WriteCliAsync("orchestrator", agent);

    /// <summary>What a daily share would send (<c>quotapilot share --json</c>; it only previews and sends nothing). Null when the CLI cannot be run.</summary>
    public async Task<string?> PreviewShareAsync()
    {
        var text = await cli.RunAsync(["share", "--json"]).ConfigureAwait(false);
        if (text is null) return null;
        text = text.Trim();
        if (text.Length == 0) return Loc["set.sharePreviewNothing"];
        try
        {
            using var doc = System.Text.Json.JsonDocument.Parse(text);
            if (doc.RootElement.ValueKind == System.Text.Json.JsonValueKind.Array && doc.RootElement.GetArrayLength() == 0)
                return Loc["set.sharePreviewNothing"];
        }
        catch (System.Text.Json.JsonException) { }
        return text;
    }
}
