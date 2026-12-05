using System.Diagnostics;
using System.Runtime.InteropServices;

namespace QuotaPilotTray.Core;

/// <summary>How long the person has not touched keyboard or mouse; null when this system cannot say.</summary>
public interface IUserActivity { TimeSpan? IdleFor(); }

/// <summary>Windows: <c>GetLastInputInfo</c>. Every other system answers null (an automatic install is a Windows installer thing only).</summary>
public sealed class WindowsUserActivity : IUserActivity
{
    [StructLayout(LayoutKind.Sequential)] struct LastInputInfo { public uint Size; public uint Time; }
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInputInfo info);

    public TimeSpan? IdleFor()
    {
        if (!OperatingSystem.IsWindows()) return null;
        try
        {
            var info = new LastInputInfo { Size = (uint)Marshal.SizeOf<LastInputInfo>() };
            return GetLastInputInfo(ref info) ? TimeSpan.FromMilliseconds(unchecked((uint)Environment.TickCount - info.Time)) : null;
        }
        catch (Exception e) when (e is DllNotFoundException or EntryPointNotFoundException) { return null; }
    }
}

/// <summary>Is a QuotaPilot command-line process (<c>cli\quotapilot.exe</c>) running? The installer must not replace files under it.</summary>
public interface ICliProbe { bool IsRunning(); }

public sealed class ProcessCliProbe : ICliProbe
{
    public bool IsRunning()
    {
        try
        {
            foreach (var p in Process.GetProcessesByName("quotapilot"))
            {
                if (p.Id == Environment.ProcessId) continue;
                try
                {
                    // The tray itself is QuotaPilot.exe, which has the same name without its extension case; only the tool in cli\ counts.
                    if (p.MainModule?.FileName is { } file && !file.EndsWith(Path.Combine("cli", "quotapilot.exe"), StringComparison.OrdinalIgnoreCase)) continue;
                    return true;
                }
                catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or NotSupportedException) { return true; }
            }
        }
        catch (Exception e) when (e is InvalidOperationException or PlatformNotSupportedException) { }
        return false;
    }
}

/// <summary>
/// What the tray does about updates on each refresh: the daily check, the notification, and, with "Install updates automatically" on, the
/// install itself. No UI: the controller supplies the notifier and the "is the tray idle" answer, tests supply fakes.
/// </summary>
public sealed class UpdateDriver(UpdateService updates, AlertState state, Func<TraySettings> prefs, INotifier notifier, Func<Loc> loc, Func<bool> trayIdle,
                                 IUserActivity activity, ICliProbe cli, Action openSettings, Func<double>? clock = null)
{
    /// <summary>How long the person must have been away before an unattended install starts.</summary>
    public static readonly TimeSpan UserIdleNeeded = TimeSpan.FromMinutes(10);
    readonly Func<double> clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeSeconds());

    /// <summary>Settings closed (or whatever the controller says), nobody at the keyboard for ten minutes, no QuotaPilot command running, nothing else updating.</summary>
    public bool Idle() => !updates.Busy && trayIdle() && activity.IdleFor() is { } away && away >= UserIdleNeeded && !cli.IsRunning();

    AutoUpdateDecision Decide(ReleaseInfo release, bool idle) =>
        AutoUpdatePolicy.Decide(prefs().AutoUpdate, prefs().UpdateChecks, true, updates.Kind, idle, updates.AutoInstallBlocked, release.Prerelease);

    public async Task TickAsync()
    {
        if (updates.Busy) return;
        var now = clock();
        if (now >= updates.RetryAt && UpdateCheck.Due(prefs().UpdateChecks, state.LastUpdateCheck, now))
        {
            var result = await updates.CheckAsync().ConfigureAwait(true);
            // The daily slot is used up only by an answer; a failed request (offline) is retried in an hour.
            TrayLog.Info("update.check", ("completed", result.Completed.ToString()));
            if (!result.Completed) { updates.RetryAt = now + UpdateCheck.RetryAfterFailure; return; }
            if (updates.NewerRelease is { } release && !updates.NotifiedAbout(release)) Announce(release);
        }
        await AutoInstallAsync().ConfigureAwait(true);
    }

    void Announce(ReleaseInfo release)
    {
        var l = loc();
        var decision = Decide(release, idle: true);
        // An install that is going to start by itself needs no notification.
        if (decision == AutoUpdateDecision.Install) return;
        var key = "update.body";
        if (decision == AutoUpdateDecision.NotifyOnly)
            key = updates.Kind == InstallKind.WindowsInstaller && updates.AutoInstallBlocked ? "upd.autoFailedNotify" : updates.Kind != InstallKind.WindowsInstaller ? "upd.autoNotify" : "update.body";
        if (notifier.Show(l.Format("update.title", release.Version), l[key], () => openSettings())) updates.MarkNotified(release);
    }

    /// <summary>At most one automatic try per daily check, and only when everything about the moment says nobody is using the computer.</summary>
    async Task AutoInstallAsync()
    {
        if (updates.NewerRelease is not { } release) return;
        if (state.LastUpdateCheck > 0 && state.AutoAttemptStamp == state.LastUpdateCheck) return;
        if (Decide(release, Idle()) != AutoUpdateDecision.Install) return;
        state.AutoAttemptStamp = state.LastUpdateCheck;
        updates.SaveState();
        TrayLog.Info("update.auto.start", ("version", release.Version));
        await updates.UpdateNowAsync(automatic: true).ConfigureAwait(true);
        TrayLog.Info("update.auto.end", ("error", updates.ErrorKey ?? "none"));
        // A failure is told right away; a cancel is the person's own doing.
        if (updates.ErrorKey is { } key && key != "upd.cancelled")
            notifier.Show(loc().Format("update.title", release.Version), loc()["upd.autoFailedNotify"], () => openSettings());
    }
}
