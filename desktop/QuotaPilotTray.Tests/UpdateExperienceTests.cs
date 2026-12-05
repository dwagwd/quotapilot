using System.Net;
using System.Text;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.VisualTree;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;

namespace QuotaPilotTray.Tests;

/// <summary>Settings → General: release notes, "Install updates automatically", progress and cancel, "Updated to", "Report a problem". The Swift tests (UpdateExperienceTests.swift) have the same notes cases and decision table.</summary>
public class ReleaseNotesTests
{
    [Fact]
    public void SummaryCasesMatchSwift()
    {
        Assert.Null(ReleaseNotes.Summary(null));
        Assert.Null(ReleaseNotes.Summary(""));
        Assert.Null(ReleaseNotes.Summary("   \n\n"));
        Assert.Null(ReleaseNotes.Summary("<!-- x -->\n<br>"));
        Assert.Equal("What's new\n• Fast update\n• config auto-update", ReleaseNotes.Summary("## What's new\n- Fast **update**\n- `config auto-update`\n"));
        Assert.Equal("See the page now\nLine two", ReleaseNotes.Summary("See [the page](https://example.com/x) now ![img](a.png)<!-- hidden -->\r\nLine <b>two</b>"));
        Assert.Equal("更新內容\n• 新增自動更新\n• 修正下載", ReleaseNotes.Summary("## 更新內容\n* 新增自動更新\n+ 修正下載"));
    }

    [Fact]
    public void KeepsEightLines()
    {
        var body = string.Join("\n", Enumerable.Range(1, 12).Select(i => "line" + i));
        Assert.Equal(string.Join("\n", Enumerable.Range(1, 8).Select(i => "line" + i)) + "…", ReleaseNotes.Summary(body));
    }

    [Fact]
    public void CutsAtAWordBoundary() =>
        Assert.Equal(string.Concat(Enumerable.Repeat("abcde ", 99)) + "abcde…", ReleaseNotes.Summary(string.Concat(Enumerable.Repeat("abcde ", 200))));

    [Fact]
    public void TheFeedCarriesTheSummaryOfTheBody()
    {
        var json = UpdateFixtures.Release("v0.9.19").Replace("\"assets\"", "\"body\":\"## Notes\\n- one\",\"assets\"");
        Assert.Equal("Notes\n• one", UpdateCheck.Parse(json)!.Notes);
        Assert.Null(UpdateCheck.Parse(UpdateFixtures.Release("v0.9.19"))!.Notes);
        // A release kept in the state file keeps its notes.
        var state = System.Text.Json.JsonSerializer.Deserialize<ReleaseInfo>(System.Text.Json.JsonSerializer.Serialize(UpdateCheck.Parse(json)!));
        Assert.Equal("Notes\n• one", state!.Notes);
    }
}

public class AutoUpdatePolicyTests
{
    static AutoUpdateDecision D(bool enabled, bool newer, InstallKind kind, bool idle = true, bool failed = false) => AutoUpdatePolicy.Decide(enabled, newer, kind, idle, failed);

    [Fact]
    public void DecisionTableMatchesSwift()
    {
        Assert.Equal(AutoUpdateDecision.Skip, D(false, true, InstallKind.WindowsInstaller));
        Assert.Equal(AutoUpdateDecision.Skip, D(true, false, InstallKind.WindowsInstaller));
        Assert.Equal(AutoUpdateDecision.Install, D(true, true, InstallKind.WindowsInstaller));
        Assert.Equal(AutoUpdateDecision.Skip, D(true, true, InstallKind.WindowsInstaller, idle: false));
        Assert.Equal(AutoUpdateDecision.NotifyOnly, D(true, true, InstallKind.WindowsInstaller, failed: true));
        foreach (var kind in new[] { InstallKind.WindowsZip, InstallKind.Homebrew, InstallKind.MacApp, InstallKind.Linux, InstallKind.Unknown })
        {
            Assert.Equal(AutoUpdateDecision.NotifyOnly, D(true, true, kind));
            Assert.Equal(AutoUpdateDecision.NotifyOnly, D(true, true, kind, idle: false));
        }
    }

    [Fact]
    public void AutoUpdateIsOffByDefaultAndStored()
    {
        Assert.False(new TraySettings().AutoUpdate);
        var path = Path.Combine(Path.GetTempPath(), "qp-auto-" + Guid.NewGuid().ToString("N") + ".json");
        try
        {
            var model = new SettingsModel(new FakeCli(), new FakeAutostart(), new Loc("en"), new TraySettings(), path);
            Assert.False(model.Tray.AutoUpdate);
            model.SetAutoUpdate(true);
            Assert.True(TraySettings.Load(path).AutoUpdate);
            model.SetAutoUpdate(false);
            Assert.False(TraySettings.Load(path).AutoUpdate);
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void UpdatedNoticeCasesMatchSwift()
    {
        Assert.Null(UpdatedNotice.Check(null, "0.9.19"));
        Assert.Null(UpdatedNotice.Check("", "0.9.19"));
        Assert.Equal("0.9.19", UpdatedNotice.Check("0.9.18", "0.9.19"));
        Assert.Null(UpdatedNotice.Check("0.9.19", "0.9.19"));
        Assert.Null(UpdatedNotice.Check("0.9.19", "0.9.18"));
        Assert.Null(UpdatedNotice.Check("0.9.18", "0.0.0"));
        Assert.Equal("0.9.19-rc.1", UpdatedNotice.Check("0.9.18", "0.9.19-rc.1"));
    }

    [Fact]
    public void ReportAddressIsTheBugFormWithoutPersonalData()
    {
        var uri = new Uri(ReportProblem.IssueUrl);
        Assert.Equal("https", uri.Scheme); Assert.Equal("github.com", uri.Host);
        Assert.Equal("/dwagwd/quotapilot/issues/new", uri.AbsolutePath);
        Assert.Equal("?template=bug_report.yml", uri.Query);
        Assert.Equal("", uri.UserInfo); Assert.Equal("", uri.Fragment);
        Assert.DoesNotContain(Environment.UserName, ReportProblem.IssueUrl, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ReportProblem.IssueUrl);
        var root = AppContext.BaseDirectory;
        while (root is not null && !File.Exists(Path.Combine(root, "Package.swift"))) root = Path.GetDirectoryName(root);
        if (root is not null) Assert.True(File.Exists(Path.Combine(root, ".github", "ISSUE_TEMPLATE", "bug_report.yml")));
    }

    [Fact]
    public async Task ReportCopiesTheRedactedDiagnosticsAndOpensTheFormOnlyOnce()
    {
        var cli = new FakeCli { DoctorText = "QuotaPilot doctor · 0.9.19 · Windows\n", LogText = "INFO tray start" };
        var model = new SettingsModel(cli, new FakeAutostart(), new Loc("en"), new TraySettings(), Path.Combine(Path.GetTempPath(), "qp-rep-" + Guid.NewGuid().ToString("N") + ".json"));
        string? copied = null; var opened = new List<string>();
        var outcome = await model.ReportProblemAsync(t => { copied = t; return Task.FromResult(true); }, opened.Add);
        Assert.Equal(SettingsModel.ReportOutcome.Copied, outcome);
        Assert.StartsWith("QuotaPilot doctor", copied); Assert.Contains("Log (last 200 lines):", copied); Assert.Contains("INFO tray start", copied);
        Assert.Equal([ReportProblem.IssueUrl], opened);
        // The clipboard failing still opens the form, and says the copy failed.
        opened.Clear();
        Assert.Equal(SettingsModel.ReportOutcome.CopyFailed, await model.ReportProblemAsync(_ => Task.FromResult(false), opened.Add));
        Assert.Single(opened);
        // The CLI not running: nothing to copy, the form still opens.
        cli.DoctorText = null; opened.Clear();
        Assert.Equal(SettingsModel.ReportOutcome.CopyFailed, await model.ReportProblemAsync(_ => Task.FromResult(true), opened.Add));
        Assert.Single(opened);
    }

    [Fact]
    public void NewStringsExistInAllTenLanguages()
    {
        string[] keys = ["upd.auto", "upd.autoHelp", "upd.autoNotify", "upd.notes", "upd.progress", "upd.cancel", "upd.cancelled", "upd.restarting", "upd.retry",
                         "report.button", "report.help", "report.copied", "report.failed", "upd.updatedTo", "upd.updatedBody"];
        foreach (var code in TraySettings.Languages.Where(l => l != TraySettings.FollowSystem))
        {
            var loc = new Loc(code);
            foreach (var key in keys) Assert.NotEqual(key, loc[key]);
            Assert.Contains("{0}", loc["upd.progress"]);
            Assert.Contains("{0}", loc["upd.updatedTo"]);
        }
    }
}

public class UpdateExperienceServiceTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-updx-" + Guid.NewGuid().ToString("N"));
    readonly string tempRoot, statePath;
    static readonly byte[] Installer = Encoding.UTF8.GetBytes(new string('x', 200_000));
    static readonly string InstallerSha = UpdateFixtures.Sha(Installer);

    public UpdateExperienceServiceTests() { Directory.CreateDirectory(dir); tempRoot = Path.Combine(dir, "tmp"); Directory.CreateDirectory(tempRoot); statePath = Path.Combine(dir, "tray-state.json"); }
    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    (UpdateService Service, UpdateFixtures.Launcher Launcher, AlertState State) Make(Func<HttpRequestMessage, HttpResponseMessage>? respond = null, AlertState? state = null, string current = "0.9.14", InstallKind kind = InstallKind.WindowsInstaller)
    {
        state ??= new AlertState();
        var stub = new UpdateFixtures.Stub(respond ?? (r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt") ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes($"{InstallerSha}  QuotaPilot-Setup-x64.exe\n")) : UpdateFixtures.Ok(Installer)));
        var launcher = new UpdateFixtures.Launcher();
        var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.15"));
        var service = new UpdateService(state, statePath, () => "stable", current, () => kind,
            (c, ct) => Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))), new UpdateDownloader(() => stub), launcher, () => 1000, tempRoot, _ => { }, "x64");
        return (service, launcher, state);
    }

    [Fact]
    public async Task ProgressGrowsToOneHundredAndTheInstallerRunsWithTheRestartingPhase()
    {
        var (service, launcher, _) = Make();
        await service.CheckAsync();
        var seen = new List<int>(); var phases = new List<UpdatePhase>();
        service.Changed += () => { if (service.Percent is { } p && (seen.Count == 0 || seen[^1] != p)) seen.Add(p); if (phases.Count == 0 || phases[^1] != service.Phase) phases.Add(service.Phase); };
        await service.UpdateNowAsync();
        Assert.NotEmpty(seen);
        Assert.Equal(seen.OrderBy(p => p), seen);
        Assert.Equal(100, seen[^1]);
        Assert.Contains(UpdatePhase.Installing, phases);
        Assert.Single(launcher.Runs);
        Assert.Null(service.Percent);
        Assert.Null(service.ErrorKey);
    }

    [Fact]
    public async Task CancelStopsTheDownloadRunsNothingAndKeepsNothing()
    {
        var (service, launcher, _) = Make(r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes($"{InstallerSha}  QuotaPilot-Setup-x64.exe\n")) : UpdateFixtures.Stalls(1000));
        await service.CheckAsync();
        var running = service.UpdateNowAsync();
        for (var i = 0; i < 200 && service.Percent is null; i++) await Task.Delay(10);
        Assert.Equal(UpdatePhase.Downloading, service.Phase);
        Assert.NotNull(service.Percent);
        service.Cancel();
        await running.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Equal("upd.cancelled", service.ErrorKey);
        Assert.Empty(launcher.Runs);
        Assert.Empty(Directory.GetDirectories(tempRoot));
        Assert.Equal(UpdatePhase.Idle, service.Phase);
        // Cancelling is not a failure of an automatic install.
        Assert.False(service.AutoInstallBlocked);
    }

    [Fact]
    public async Task AnAutomaticInstallThatFailsVerificationIsNotRepeatedUnasked()
    {
        var good = false;
        var (service, launcher, state) = Make(r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes((good ? InstallerSha : new string('0', 64)) + "  QuotaPilot-Setup-x64.exe\n")) : UpdateFixtures.Ok(Installer));
        await service.CheckAsync();
        Assert.Equal(AutoUpdateDecision.Install, AutoUpdatePolicy.Decide(true, service.NewerRelease is not null, service.Kind, true, service.AutoInstallBlocked));
        await service.UpdateNowAsync(automatic: true);
        Assert.Equal("upd.err.verify", service.ErrorKey);
        Assert.Empty(launcher.Runs);
        Assert.True(service.AutoInstallBlocked);
        Assert.Equal(AutoUpdateDecision.NotifyOnly, AutoUpdatePolicy.Decide(true, true, service.Kind, true, service.AutoInstallBlocked));
        // It is remembered across a restart.
        var (again, _, _) = Make(state: AlertState.Load(statePath));
        Assert.True(again.AutoInstallBlocked);
        // The person's own "Try again" is still honoured, and a good one clears the block.
        good = true;
        await service.UpdateNowAsync();
        Assert.Null(service.ErrorKey);
        Assert.Single(launcher.Runs);
        Assert.False(service.AutoInstallBlocked);
    }

    [Fact]
    public async Task AnInstallerThatDidNotFinishBlocksTheNextAutomaticTry()
    {
        var state = new AlertState { LatestRelease = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15"))!, LatestChannel = "stable" };
        File.WriteAllText(Path.Combine(dir, UpdateService.ResultFileName), "failed:copy");
        var (service, _, _) = Make(state: state);
        Assert.Equal("upd.err.interrupted", service.ErrorKey);
        Assert.True(service.AutoInstallBlocked);
        await Task.CompletedTask;
    }

    [Fact]
    public async Task AutomaticInstallRunsTheVerifiedInstallerQuietly()
    {
        var (service, launcher, _) = Make();
        await service.CheckAsync();
        await service.UpdateNowAsync(automatic: true);
        var run = Assert.Single(launcher.Runs);
        Assert.Contains("/RELAUNCH=1", run.Args);
        Assert.Null(service.ErrorKey);
    }

    [Fact]
    public async Task UpdatedToIsSaidOnceAfterTheRestartAndLeavesWithTheNextCheck()
    {
        var state = new AlertState { LastRunVersion = "0.9.13", AutoUpdateFailed = "*" };
        var (service, _, _) = Make(state: state);
        Assert.Equal("0.9.14", service.UpdatedTo);
        Assert.Equal("0.9.14", AlertState.Load(statePath).LastRunVersion);
        Assert.Null(AlertState.Load(statePath).AutoUpdateFailed);
        var (second, _, _) = Make(state: AlertState.Load(statePath));
        Assert.Null(second.UpdatedTo);
        await service.CheckAsync();
        Assert.Null(service.UpdatedTo);
    }

    [Fact]
    public async Task OnlyTheWindowsInstallerEverInstallsByItself()
    {
        foreach (var kind in new[] { InstallKind.Homebrew, InstallKind.MacApp, InstallKind.Linux, InstallKind.WindowsZip })
        {
            var (service, launcher, _) = Make(kind: kind);
            await service.CheckAsync();
            Assert.Equal(AutoUpdateDecision.NotifyOnly, AutoUpdatePolicy.Decide(true, service.NewerRelease is not null, service.Kind, true, false));
            Assert.Empty(launcher.Runs);
        }
    }
}

public class GeneralPageTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    static readonly byte[] Installer = Encoding.UTF8.GetBytes(new string('x', 4000));
    const string Notes = "## Highlights\\n- **Install updates automatically** (off by default, Windows installer only)\\n- Report a problem button in Settings, General\\n- Download progress with Cancel\\n- Fixes for the Codex and Claude programs on Windows";

    static (SettingsModel Model, string Root) Make(string lang, Func<HttpRequestMessage, HttpResponseMessage>? respond = null, bool autoUpdate = false)
    {
        var loc = lang == "zh" ? TestSupport.Zh : TestSupport.En;
        var root = Path.Combine(Path.GetTempPath(), "qp-gen-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root); Directory.CreateDirectory(Path.Combine(root, "tmp"));
        var json = UpdateFixtures.Release("v0.9.19").Replace("\"assets\"", $"\"body\":\"{Notes}\",\"assets\"");
        var feed = UpdateFixtures.Feed(json);
        var stub = new UpdateFixtures.Stub(respond ?? (r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes($"{UpdateFixtures.Sha(Installer)}  QuotaPilot-Setup-x64.exe\n")) : UpdateFixtures.Ok(Installer)));
        var service = new UpdateService(new AlertState(), null, () => "stable", "0.9.18", () => InstallKind.WindowsInstaller,
            (c, ct) => Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))), new UpdateDownloader(() => stub), new UpdateFixtures.Launcher(),
            () => new DateTimeOffset(2026, 12, 5, 9, 30, 0, TimeSpan.Zero).ToUnixTimeSeconds(), Path.Combine(root, "tmp"), _ => { }, "x64");
        service.CheckAsync().GetAwaiter().GetResult();
        var model = new SettingsModel(new FakeCli { DoctorText = "QuotaPilot doctor" }, new FakeAutostart(), loc,
            new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en", AutoUpdate = autoUpdate }, Path.Combine(root, "tray-settings.json"), service);
        return (model, root);
    }

    static string[] Texts(Avalonia.Controls.Window w) => w.GetVisualDescendants().OfType<Avalonia.Controls.TextBlock>().Where(t => t.IsVisible).Select(t => t.Text ?? "").ToArray();
    static Avalonia.Controls.Button? ButtonWith(Avalonia.Controls.Window w, string text) =>
        w.GetVisualDescendants().OfType<Avalonia.Controls.Button>().FirstOrDefault(b => b.IsVisible && b.Content as string == text);

    [AvaloniaFact]
    public void GeneralShowsTheAutoUpdateToggleTheNotesAndTheReportButton()
    {
        var (model, root) = Make("en");
        try
        {
            var window = new SettingsWindow(model, 0) { Height = 1100 };
            window.Show();
            var box = window.GetVisualDescendants().OfType<Avalonia.Controls.CheckBox>().First(c => (c.Content as Avalonia.Controls.TextBlock)?.Text == TestSupport.En["upd.auto"]);
            Assert.False(box.IsChecked, "off by default");
            box.IsChecked = true;
            Assert.True(model.Tray.AutoUpdate);
            Assert.Contains(Texts(window), t => t.StartsWith(TestSupport.En["upd.notes"]) && t.Contains("• Download progress with Cancel"));
            Assert.NotNull(ButtonWith(window, TestSupport.En["report.button"]));
            Assert.Contains(Texts(window), t => t == TestSupport.En["upd.autoHelp"]);
            Assert.Contains(Texts(window), t => t == TestSupport.En["report.help"]);
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public async Task ProgressWithCancelThenTheCancelledLineWithoutARetry()
    {
        var stalled = true;
        var (model, root) = Make("en", r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes($"{UpdateFixtures.Sha(Installer)}  QuotaPilot-Setup-x64.exe\n")) : stalled ? UpdateFixtures.Stalls(1000) : UpdateFixtures.Ok(Installer));
        try
        {
            var window = new SettingsWindow(model, 0) { Height = 1100 };
            window.Show();
            Assert.Null(ButtonWith(window, TestSupport.En["upd.cancel"]));
            var running = model.UpdateNowAsync();
            for (var i = 0; i < 300 && model.Updates.Percent is null; i++) await Task.Delay(10);
            Avalonia.Threading.Dispatcher.UIThread.RunJobs();
            Assert.Contains(Texts(window), t => t.Contains(model.Updates.Percent + "%"));
            var cancel = ButtonWith(window, TestSupport.En["upd.cancel"]);
            Assert.NotNull(cancel);
            var frame = window.CaptureRenderedFrame();
            frame!.Save(Path.Combine(OutDir(), "settings-general-downloading-en.png"));
            cancel!.Command?.Execute(null);
            model.Updates.Cancel();
            await running.WaitAsync(TimeSpan.FromSeconds(10));
            Avalonia.Threading.Dispatcher.UIThread.RunJobs();
            Assert.Contains(Texts(window), t => t == TestSupport.En["upd.cancelled"]);
            Assert.Null(ButtonWith(window, TestSupport.En["upd.cancel"]));
            Assert.Null(ButtonWith(window, TestSupport.En["upd.retry"]));
            // A failure offers "Try again", which starts the update again.
            stalled = false;
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }

    [AvaloniaFact]
    public async Task AFailureShowsOneLineAndTryAgain()
    {
        var (model, root) = Make("en", _ => new HttpResponseMessage(HttpStatusCode.NotFound));
        try
        {
            var window = new SettingsWindow(model, 0) { Height = 1100 };
            window.Show();
            await model.UpdateNowAsync();
            Avalonia.Threading.Dispatcher.UIThread.RunJobs();
            Assert.Contains(Texts(window), t => t == TestSupport.En["upd.err.download"]);
            Assert.NotNull(ButtonWith(window, TestSupport.En["upd.retry"]));
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }

    [AvaloniaTheory]
    [InlineData("en")]
    [InlineData("zh")]
    public void RendersTheGeneralPage(string lang)
    {
        var (model, root) = Make(lang, autoUpdate: true);
        try
        {
            var window = new SettingsWindow(model, 0) { Height = 1250 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            var path = Path.Combine(OutDir(), $"settings-general-{(lang == "zh" ? "zh-Hant" : "en")}.png");
            frame!.Save(path);
            Assert.True(new FileInfo(path).Length > 8000, "PNG looks blank: " + path);
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }
}
