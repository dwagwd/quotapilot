using System.Diagnostics;
using System.Text;

namespace QuotaPilotTray.Core;

/// <summary>What the tray's "Uninstall QuotaPilot…" does. The removal itself is <c>quotapilot uninstall --yes</c> (or the installer's uninstaller).</summary>
public static class TrayUninstall
{
    public const string InstallerUninstallerName = "unins000.exe";

    /// <summary>The Inno Setup uninstaller beside the app (Windows installer installs only), else null.</summary>
    public static string? FindInstallerUninstaller(string? appDirectory)
    {
        if (!OperatingSystem.IsWindows() || string.IsNullOrEmpty(appDirectory)) return null;
        var path = Path.Combine(appDirectory, InstallerUninstallerName);
        return File.Exists(path) ? path : null;
    }

    public static string? AppDirectory => Environment.ProcessPath is { Length: > 0 } p ? Path.GetDirectoryName(p) : null;

    /// <summary>Starts the installer's uninstaller (silently: it shows progress but asks nothing, the tray already asked). False when it could not start.</summary>
    public static bool StartInstallerUninstaller(string uninstaller)
    {
        try
        {
            Process.Start(new ProcessStartInfo(uninstaller, "/SILENT") { UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
            return true;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException) { return false; }
    }

    public sealed record Result(bool Ok, string Output);

    /// <summary>Runs <c>quotapilot uninstall --yes</c> and returns its output (the list of what was removed).</summary>
    public static async Task<Result> RunCliAsync(string cli, CancellationToken ct = default)
    {
        var (code, stdout, stderr, timedOut) = await CliRunner.RunAsync(cli, ["uninstall", "--yes"], TimeSpan.FromSeconds(120), ct).ConfigureAwait(false);
        var text = new StringBuilder(stdout.Trim());
        if (!string.IsNullOrWhiteSpace(stderr)) text.Append(text.Length > 0 ? "\n" : "").Append(stderr.Trim());
        if (timedOut) text.Append("\nquotapilot did not finish in time.");
        return new Result(code == 0 && !timedOut, text.ToString());
    }
}
