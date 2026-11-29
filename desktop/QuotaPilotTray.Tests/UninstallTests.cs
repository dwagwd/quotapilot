using QuotaPilotTray.Core;
using Xunit;

namespace QuotaPilotTray.Tests;

public class UninstallTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-uninstall-" + Guid.NewGuid().ToString("N"));
    public UninstallTests() => Directory.CreateDirectory(dir);
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    [Fact]
    public void FindsTheInstallersUninstallerOnlyOnWindowsAndOnlyBesideTheApp()
    {
        Assert.Null(TrayUninstall.FindInstallerUninstaller(dir));
        File.WriteAllText(Path.Combine(dir, TrayUninstall.InstallerUninstallerName), "x");
        if (OperatingSystem.IsWindows()) Assert.Equal(Path.Combine(dir, "unins000.exe"), TrayUninstall.FindInstallerUninstaller(dir));
        else Assert.Null(TrayUninstall.FindInstallerUninstaller(dir));
        Assert.Null(TrayUninstall.FindInstallerUninstaller(null));
    }

    [Fact]
    public void LocateFindsTheCliInTheCliFolderOfTheInstallLayout()
    {
        // Installer and zip layout: QuotaPilot.exe at the top, quotapilot.exe in cli\ (the two names collide on a case-insensitive file system).
        Directory.CreateDirectory(Path.Combine(dir, "cli"));
        var cli = Path.Combine(dir, "cli", CliRunner.ExecutableName);
        File.WriteAllText(cli, "x");
        var tray = Path.Combine(dir, OperatingSystem.IsWindows() ? "QuotaPilot.exe" : "QuotaPilot");
        File.WriteAllText(tray, "x");
        Assert.Equal(cli, CliRunner.Locate(null, dir, null, tray));
        // On Windows the top-level tray must never be taken for the CLI.
        if (OperatingSystem.IsWindows()) Assert.Equal(cli, CliRunner.Locate(null, dir, null, tray));
    }

    [Fact]
    public async Task RunsTheCliAndReportsItsOutput()
    {
        if (OperatingSystem.IsWindows()) return;
        var ok = Path.Combine(dir, "ok.sh");
        File.WriteAllText(ok, "#!/bin/sh\necho \"args: $*\"\nexit 0\n");
        File.SetUnixFileMode(ok, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        var result = await TrayUninstall.RunCliAsync(ok);
        Assert.True(result.Ok);
        Assert.Contains("args: uninstall --yes", result.Output);

        var bad = Path.Combine(dir, "bad.sh");
        File.WriteAllText(bad, "#!/bin/sh\necho FAILED step >&2\nexit 1\n");
        File.SetUnixFileMode(bad, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        var failed = await TrayUninstall.RunCliAsync(bad);
        Assert.False(failed.Ok);
        Assert.Contains("FAILED step", failed.Output);
    }

    [Fact]
    public void EveryUninstallStringExistsInBothLanguages()
    {
        foreach (var key in new[] { "menu.uninstall", "uninstall.title", "uninstall.note", "uninstall.note.installer", "uninstall.yes", "uninstall.no",
                                    "uninstall.done.title", "uninstall.done.note", "uninstall.failed.title", "uninstall.failed.note" })
        {
            Assert.True(Loc.Tables["en"].ContainsKey(key), key);
            Assert.True(Loc.Tables["zh-Hant"].ContainsKey(key), key);
        }
        Assert.Contains("{0}", Loc.Tables["en"]["uninstall.done.note"]);
        Assert.Contains("{0}", Loc.Tables["zh-Hant"]["uninstall.done.note"]);
    }
}
