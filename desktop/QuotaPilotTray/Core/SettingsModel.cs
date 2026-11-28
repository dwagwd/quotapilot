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

    public SettingsModel(ICliConfig cli, IAutostart autostart, Loc loc, TraySettings? tray = null, string? settingsPath = null)
    {
        this.cli = cli; this.autostart = autostart; this.settingsPath = settingsPath;
        Loc = loc;
        Tray = tray ?? TraySettings.Load(settingsPath);
    }

    public Loc Loc { get; set; }
    public TraySettings Tray { get; private set; }
    /// <summary>Null until read, or when the CLI cannot be run.</summary>
    public CliConfig? Cli { get; private set; }
    public bool CliReadFailed { get; private set; }
    public bool AutostartSupported => autostart.IsSupported;
    public bool AutostartEnabled => autostart.IsEnabled;
    /// <summary>The newest status read (for the list of detected agents and quota windows).</summary>
    public StatusSnapshot? Status { get; set; }
    public bool ClaudeInstalled { get; set; } = ClaudePlan.ClaudeInstalled;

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
        try { await ReadCliAsync().ConfigureAwait(false); }
        finally { gate.Release(); }
        Changed?.Invoke();
    }

    async Task ReadCliAsync()
    {
        // A failed read keeps the last good settings, so a transient failure does not look like a missing CLI.
        var read = await cli.ReadAsync().ConfigureAwait(false);
        CliReadFailed = read is null;
        if (read is not null) Cli = read;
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

    /// <summary>Claude plan usage. Turning it on or off also counts as an answer to the first-launch question.</summary>
    public async Task<bool> SetClaudePlanAsync(bool on)
    {
        var ok = await WriteCliAsync("claude-plan", on ? "on" : "off").ConfigureAwait(false);
        if (ok) ClaudePlan.MarkAsked();
        return ok;
    }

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
