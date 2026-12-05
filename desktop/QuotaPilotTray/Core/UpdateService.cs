namespace QuotaPilotTray.Core;

public enum UpdatePhase { Idle, Checking, Downloading, Verifying, Installing }

/// <summary>
/// The state behind the Updates section of Settings → General and behind the daily check: the latest release on the chosen channel, when it was
/// found, and what "Update now" does on this install. No UI code. The only network requests are the one release-list request of a check and,
/// for a Windows installer install after "Update now", two files from the same GitHub release (see <see cref="UpdateDownloader"/>).
/// </summary>
public sealed class UpdateService
{
    public const string TempPrefix = "QuotaPilot-update-";
    /// <summary>/SILENT shows progress and asks nothing; /RELAUNCH=1 makes the installer start QuotaPilot again when it is done (see quotapilot.iss).</summary>
    public static readonly string[] InstallerArguments = ["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CLOSEAPPLICATIONS", "/RELAUNCH=1"];
    /// <summary>An automatic run never closes other programs: files in use (a running quotapilot command) end the run and it is tried at the next daily check.</summary>
    public static readonly string[] AutomaticInstallerArguments = ["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/NOCLOSEAPPLICATIONS", "/RELAUNCH=1"];

    readonly AlertState state;
    readonly string? statePath;
    readonly Func<string> channel;
    readonly string currentVersion;
    readonly Func<InstallKind> kind;
    readonly Func<string, CancellationToken, Task<UpdateResult>> fetch;
    readonly UpdateDownloader downloader;
    readonly IInstallerLauncher launcher;
    readonly Func<double> clock;
    readonly string tempRoot;
    readonly Action<string> openUrl;
    readonly string arch;
    readonly string? resultPath;
    CancellationTokenSource? installCts;
    TaskCompletionSource? idle;
    /// <summary>Guards the moments that must not interleave: the end of a run (idle), waiting for it, and the decision to start the installer.</summary>
    readonly object gate = new();

    /// <summary>Written by quotapilot.iss when it stopped the tray for an update that did not happen (see its [Code] comment).</summary>
    public const string ResultFileName = "update-result.txt";

    public UpdateService(AlertState state, string? statePath, Func<string> channel, string currentVersion, Func<InstallKind>? kind = null,
                         Func<string, CancellationToken, Task<UpdateResult>>? fetch = null, UpdateDownloader? downloader = null, IInstallerLauncher? launcher = null,
                         Func<double>? clock = null, string? tempRoot = null, Action<string>? openUrl = null, string? arch = null)
    {
        this.state = state; this.statePath = statePath; this.channel = channel; this.currentVersion = currentVersion;
        this.kind = kind ?? UpdatePlan.DetectHere;
        this.fetch = fetch ?? ((c, ct) => UpdateCheck.FetchAsync(c, ct: ct));
        this.downloader = downloader ?? new UpdateDownloader();
        this.launcher = launcher ?? new ProcessInstallerLauncher();
        this.clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeSeconds());
        this.tempRoot = tempRoot ?? Path.GetTempPath();
        this.openUrl = openUrl ?? Shell.OpenUrl;
        this.arch = arch ?? UpdatePlan.ArchHere;
        resultPath = statePath is null ? null : Path.Combine(Path.GetDirectoryName(statePath) ?? "", ResultFileName);
        ConsumeInstallerResult();
        // "Updated to X": this run is newer than the last one (the installer relaunched us, or Settings was updated another way).
        UpdatedTo = UpdatedNotice.Check(state.LastRunVersion, currentVersion);
        if (UpdatedTo is not null) state.AutoUpdateFailed = null;
        if (state.LastRunVersion != currentVersion) { state.LastRunVersion = currentVersion; Save(); }
    }

    /// <summary>The version this run was updated to (shown once in Settings until the next completed check), or null.</summary>
    public string? UpdatedTo { get; private set; }
    public InstallKind Kind => kind();
    /// <summary>The download percentage (0-100) while downloading; null when the size is not known or nothing is downloading.</summary>
    public int? Percent { get; private set; }
    bool cancelledByUser, launchedOk;

    /// <summary>True when an automatic install of the newest release failed or was interrupted: only "Try again" starts it then.</summary>
    public bool AutoInstallBlocked => state.AutoUpdateFailed is { } v && (v == "*" || v == Latest?.Version);

    /// <summary>Stops a download or verification the person started (the installer cannot be taken back once it runs).</summary>
    public void Cancel()
    {
        lock (gate) { if (Phase is UpdatePhase.Downloading or UpdatePhase.Verifying) { cancelledByUser = true; installCts?.Cancel(); } }
    }

    /// <summary>
    /// The installer stops the tray before it replaces files, so the tray that started it cannot report a failure afterwards. The installer
    /// leaves <c>failed:reason</c> in <see cref="ResultFileName"/> and starts the installed tray again; this reads it once, as the new tray
    /// starts, and shows it in Settings.
    /// </summary>
    void ConsumeInstallerResult()
    {
        if (resultPath is null) return;
        try
        {
            if (!File.Exists(resultPath)) return;
            var text = File.ReadAllText(resultPath).Trim();
            File.Delete(resultPath);
            if (text.StartsWith("failed", StringComparison.OrdinalIgnoreCase))
            {
                ErrorKey = "upd.err.interrupted";
                // Files in use (a program running from the install folder) is not a fault of the release: the next daily check tries again.
                // Anything else that did not finish is not repeated unasked.
                state.AutoUpdateFailed = text.Contains("files-in-use", StringComparison.OrdinalIgnoreCase) ? null : state.AutoUpdateFailed ?? state.LatestRelease?.Version ?? "*";
                Save();
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>Completes when no check or update is running (at once when none is).</summary>
    public Task WhenIdleAsync()
    {
        // Under the same lock as SetIdle: a run that ends right now either is seen as idle here or finds this waiter and wakes it.
        lock (gate) return Busy ? (idle ??= new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously)).Task : Task.CompletedTask;
    }

    void SetIdle()
    {
        TaskCompletionSource? waiting;
        lock (gate) { Phase = UpdatePhase.Idle; waiting = idle; idle = null; }
        waiting?.TrySetResult();
    }

    public UpdatePhase Phase { get; private set; }
    public bool Busy => Phase != UpdatePhase.Idle;
    /// <summary>The key of the last failure of "Update now" (upd.err.*), or null.</summary>
    public string? ErrorKey { get; private set; }
    public bool Failed { get; private set; }
    public double RetryAt { get; set; }
    public event Action? Changed;

    public string CurrentVersion => currentVersion;
    public string Channel => UpdateChannels.Normalize(channel());
    /// <summary>The newest release found on the current channel (kept between launches); null for a release found on the other channel.</summary>
    public ReleaseInfo? Latest => state.LatestChannel == Channel ? state.LatestRelease : null;

    public UpdateSummary Summary => UpdateSummary.Make(currentVersion, Channel, Latest, state.LastUpdateCheck, Failed, kind(), arch);

    /// <summary>Writes the state file (the driver records its automatic attempt before it starts).</summary>
    public void SaveState() => Save();
    void Save() { if (statePath is not null) state.Save(statePath); }
    void Raise() => Changed?.Invoke();

    /// <summary>One request. A manual check always asks; the daily one is gated by the caller with <see cref="UpdateCheck.Due"/>.</summary>
    public async Task<UpdateResult> CheckAsync(CancellationToken ct = default)
    {
        if (Busy) return new UpdateResult(false, null);
        Phase = UpdatePhase.Checking; ErrorKey = null; Raise();
        var wanted = Channel;
        try
        {
            var result = await fetch(wanted, ct).ConfigureAwait(false);
            // The channel may have changed while the request was out: that answer belongs to the other channel.
            if (wanted != Channel) return new UpdateResult(false, null);
            Failed = !result.Completed;
            if (result.Completed)
            {
                UpdatedTo = null;
                state.LastUpdateCheck = clock();
                state.LatestRelease = result.Release; state.LatestChannel = wanted;
                Save();
            }
            return result;
        }
        finally { SetIdle(); Raise(); }
    }

    /// <summary>The newest release when it is newer than this build (a development build never claims one); the daily notification asks this.</summary>
    public ReleaseInfo? NewerRelease => Latest is { } r && UpdateCheck.CanCompare(currentVersion) && UpdateCheck.IsNewer(r.Version, currentVersion) ? r : null;

    /// <summary>A version found on the other channel must not stay on the page: forget it and let the next check ask again.</summary>
    public void ChannelChanged()
    {
        // A download or verification of a release from the other channel stops here and its installer never starts; one that is already
        // running (Installing) cannot be taken back.
        lock (gate) { if (Phase is UpdatePhase.Downloading or UpdatePhase.Verifying) installCts?.Cancel(); }
        state.LatestRelease = null; state.LatestChannel = null; state.LastUpdateCheck = 0; state.UpdateNotified = null;
        Failed = false; ErrorKey = null; RetryAt = 0;
        Save(); Raise();
    }

    public bool NotifiedAbout(ReleaseInfo release) => state.UpdateNotified == release.Version;
    public void MarkNotified(ReleaseInfo release) { state.UpdateNotified = release.Version; Save(); }

    /// <summary>"Update now": the Windows installer is downloaded, verified and run; every other install opens the release page (the page shows the command).</summary>
    public async Task UpdateNowAsync(CancellationToken ct = default, bool automatic = false)
    {
        if (Busy) return;
        var summary = Summary;
        if (!summary.CanUpdateNow) return;
        ErrorKey = null; cancelledByUser = false; Percent = null;
        if (summary.Action is UpdateAction.WindowsInstaller plan && Latest is { } release)
        {
            launchedOk = false;
            await InstallAsync(plan, release, automatic, ct).ConfigureAwait(false);
            // Whatever ended the run (a failure, a bad checksum, or a cancel by the person) blocks automatic installs of this release until the
            // person starts it again; only an installer that really ran and returned 0 clears the block. A run dropped by a channel switch does neither.
            if (ErrorKey is not null) { state.AutoUpdateFailed = release.Version; Save(); }
            else if (launchedOk) { state.AutoUpdateFailed = null; Save(); }
            return;
        }
        if (summary.Page is { } page) openUrl(page);
    }

    async Task InstallAsync(UpdateAction.WindowsInstaller plan, ReleaseInfo release, bool automatic, CancellationToken ct)
    {
        var folder = Path.Combine(tempRoot, TempPrefix + Guid.NewGuid().ToString("N"));
        var wanted = Channel;
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        installCts = cts;
        // The person switched channels while this release was downloading: it is not the release they asked for any more.
        bool Abandoned() => cts.IsCancellationRequested || wanted != Channel;
        void Fail(string key)
        {
            if (cancelledByUser) { ErrorKey = "upd.cancelled"; return; }
            if (!Abandoned()) ErrorKey = key;
        }
        try
        {
            Phase = UpdatePhase.Downloading; Raise();
            Directory.CreateDirectory(folder);
            var sums = await downloader.DownloadTextAsync(plan.Sums.Url, release.Tag, cts.Token).ConfigureAwait(false);
            if (!sums.Ok) { Fail(sums.Failure == DownloadFailure.Host ? "upd.err.host" : "upd.err.download"); return; }
            if (Abandoned()) return;
            var file = Path.Combine(folder, UpdatePlan.InstallerName);
            var lastPercent = -1;
            var download = await downloader.DownloadFileAsync(plan.Installer.Url, release.Tag, file, UpdateDownloader.MaxInstallerBytes, cts.Token, (done, size) =>
            {
                // The size comes from the response, else from the release's own listing; unknown means no percentage, not a wrong one.
                var whole = size ?? (plan.Installer.Size > 0 ? plan.Installer.Size : null);
                if (whole is not > 0) return;
                var p = (int)Math.Min(100, done * 100 / whole.Value);
                if (p == lastPercent) return;
                lastPercent = p; Percent = p; Raise();
            }).ConfigureAwait(false);
            Percent = null;
            if (!download.Ok) { if (cancelledByUser) { ErrorKey = "upd.cancelled"; return; } Fail(download.Failure == DownloadFailure.Host ? "upd.err.host" : "upd.err.download"); return; }

            Phase = UpdatePhase.Verifying; Raise();
            switch (Checksums.Verify(sums.Text, UpdatePlan.InstallerName, download.Sha256!))
            {
                case Checksums.Verdict.Missing: Fail("upd.err.nosums"); return;
                case Checksums.Verdict.Mismatch: Fail("upd.err.verify"); return;
            }
            // GitHub reports its own digest of the asset: when it does, it must agree as well.
            if (plan.Installer.Sha256 is { } reported && !string.Equals(reported, download.Sha256, StringComparison.OrdinalIgnoreCase)) { Fail("upd.err.verify"); return; }
            // Decide and start in one step against a channel change: from here on the installer is going to run and cannot be taken back,
            // before it a change cancels it. (ChannelChanged takes the same lock.)
            lock (gate)
            {
                if (Abandoned()) return;
                Phase = UpdatePhase.Installing;
            }
            Raise();
            if (resultPath is not null) { try { File.Delete(resultPath); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { } }
            // The caller's token, not the channel's: once the installer runs, switching channels cannot take it back.
            // A marker first: the installer stops this tray, so a crash or power loss before it reports leaves only this. A marker with no
            // result counts as a failed attempt (cleared by "Updated to" at the next start, or when the installer returns 0).
            state.AutoUpdateFailed = release.Version; Save();
            var code = await launcher.RunAsync(file, automatic ? AutomaticInstallerArguments : InstallerArguments, ct).ConfigureAwait(false);
            if (code != 0) Fail("upd.err.start"); else launchedOk = true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { Fail("upd.err.download"); }
        finally
        {
            installCts = null;
            if (cancelledByUser && ErrorKey is null && Phase != UpdatePhase.Installing) ErrorKey = "upd.cancelled";
            SetIdle();
            TryDelete(folder);
            Raise();
        }
    }

    static void TryDelete(string folder)
    {
        try { if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    /// <summary>
    /// Removes update folders an earlier run left behind (the installer replaced the tray while its own file was still in use).
    /// Only folders made by <see cref="InstallAsync"/> and older than <paramref name="olderThan"/> are touched.
    /// </summary>
    public static int SweepTemp(string root, TimeSpan olderThan, DateTime? now = null)
    {
        var removed = 0;
        try
        {
            foreach (var dir in Directory.EnumerateDirectories(root, TempPrefix + "*"))
            {
                var name = Path.GetFileName(dir);
                if (name.Length != TempPrefix.Length + 32 || !name[TempPrefix.Length..].All(Uri.IsHexDigit)) continue;
                if ((now ?? DateTime.UtcNow) - Directory.GetCreationTimeUtc(dir) < olderThan) continue;
                TryDelete(dir);
                if (!Directory.Exists(dir)) removed++;
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return removed;
    }
}
