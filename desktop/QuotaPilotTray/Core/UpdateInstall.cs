using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

public enum InstallKind { WindowsInstaller, WindowsZip, Homebrew, MacApp, Linux, Unknown }
public enum UpdateOs { Windows, MacOs, Linux }

/// <summary>What "Update now" does for one install and one release. Same table as <c>UpdateAction</c> in UsageCore (Swift).</summary>
public abstract record UpdateAction
{
    public sealed record UpToDate : UpdateAction;
    /// <summary>Download <c>QuotaPilot-Setup-x64.exe</c> and <c>SHA256SUMS.txt</c> from the same release, verify, run with /SILENT.</summary>
    public sealed record WindowsInstaller(ReleaseAsset Installer, ReleaseAsset Sums, string Page) : UpdateAction;
    public sealed record WindowsZip(string Page) : UpdateAction;
    public sealed record Brew(string Command, string Page) : UpdateAction;
    public sealed record ReleasePage(string Page, bool BrewNote) : UpdateAction;
    public sealed record LinuxDownload(string? Url, string Command, string Page) : UpdateAction;
}

public static class UpdatePlan
{
    public const string BrewCommand = "brew upgrade dwagwd/quotapilot/quotapilot";
    public const string InstallerName = "QuotaPilot-Setup-x64.exe";
    public const string SumsName = "SHA256SUMS.txt";
    public const string UninstallerName = "unins000.exe";

    public static string LinuxAssetName(string arch) => $"quotapilot-linux-{(arch is "arm64" or "aarch64" ? "arm64" : "x64")}.tar.gz";

    /// <summary>Where the install lives, from the path of the running program. The installer leaves <c>unins000.exe</c> beside <c>QuotaPilot.exe</c>; a zip has none.</summary>
    public static InstallKind Detect(UpdateOs os, string? executablePath, Func<string, bool> fileExists)
    {
        var path = executablePath ?? "";
        switch (os)
        {
            case UpdateOs.Windows:
                var normal = path.Replace('/', '\\');
                var cut = normal.LastIndexOf('\\');
                if (cut <= 0) return InstallKind.WindowsZip;
                var dir = normal[..cut];
                var folders = new List<string> { dir };
                if (dir.EndsWith("\\cli", StringComparison.OrdinalIgnoreCase) && dir.LastIndexOf('\\') is var up and > 0) folders.Add(dir[..up]);
                return folders.Any(f => fileExists(f + "\\" + UninstallerName)) ? InstallKind.WindowsInstaller : InstallKind.WindowsZip;
            case UpdateOs.MacOs:
                // Only a copy inside the Cellar of the quotapilot formula (or behind its opt link) is Homebrew's; any other file under
                // /opt/homebrew or /usr/local is somebody else's (same rule as Uninstaller.homebrewInstall in Swift).
                if (IsHomebrewQuotaPilot(path, fileExists)) return InstallKind.Homebrew;
                return path.Contains(".app/Contents/") ? InstallKind.MacApp : InstallKind.Unknown;
            default:
                return InstallKind.Linux;
        }
    }

    static readonly string[] BrewPrefixes = ["/opt/homebrew", "/usr/local", "/home/linuxbrew/.linuxbrew"];
    /// <summary>
    /// Inside <c>&lt;prefix&gt;/Cellar/quotapilot/&lt;version&gt;/</c> or behind <c>&lt;prefix&gt;/opt/quotapilot/</c> of a real Homebrew prefix (a known one, or
    /// one that has <c>bin/brew</c>). Same rule as <c>Uninstaller.homebrewInstall</c> in Swift.
    /// </summary>
    public static bool IsHomebrewQuotaPilot(string path, Func<string, bool> fileExists)
    {
        foreach (var marker in new[] { "/Cellar/quotapilot/", "/opt/quotapilot/" })
        {
            var at = path.IndexOf(marker, StringComparison.Ordinal);
            if (at <= 0) continue;
            var prefix = path[..at];
            if (marker == "/Cellar/quotapilot/" && !path[(at + marker.Length)..].Contains('/')) continue;
            if (BrewPrefixes.Contains(prefix) || fileExists(prefix + "/bin/brew")) return true;
        }
        return false;
    }

    public static InstallKind DetectHere()
    {
        var os = OperatingSystem.IsWindows() ? UpdateOs.Windows : OperatingSystem.IsMacOS() ? UpdateOs.MacOs : UpdateOs.Linux;
        return Detect(os, Environment.ProcessPath, File.Exists);
    }

    public static string ArchHere => System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture == System.Runtime.InteropServices.Architecture.Arm64 ? "arm64" : "x64";

    public static UpdateAction Plan(ReleaseInfo release, string current, InstallKind kind, string arch = "x64")
    {
        if (!UpdateCheck.CanCompare(current) || !UpdateCheck.IsNewer(release.Version, current)) return new UpdateAction.UpToDate();
        switch (kind)
        {
            case InstallKind.WindowsInstaller:
                return release.Asset(InstallerName) is { } installer && release.Asset(SumsName) is { } sums
                    ? new UpdateAction.WindowsInstaller(installer, sums, release.PageUrl)
                    : new UpdateAction.ReleasePage(release.PageUrl, false);
            case InstallKind.WindowsZip:
                return new UpdateAction.WindowsZip(release.PageUrl);
            case InstallKind.Homebrew:
                // Homebrew's formula only follows stable releases.
                return release.Prerelease ? new UpdateAction.ReleasePage(release.PageUrl, false) : new UpdateAction.Brew(BrewCommand, release.PageUrl);
            case InstallKind.MacApp:
            case InstallKind.Unknown:
                return new UpdateAction.ReleasePage(release.PageUrl, !release.Prerelease);
            default:
                var name = LinuxAssetName(arch);
                var asset = release.Asset(name);
                var command = asset is null ? $"tar -xzf {name}" : $"curl -fLO {asset.Url} && tar -xzf {name}";
                return new UpdateAction.LinuxDownload(asset?.Url, command, release.PageUrl);
        }
    }
}

/// <summary><c>SHA256SUMS.txt</c> as the release workflow writes it (<c>&lt;64 hex&gt;  &lt;file name&gt;</c>, optional <c>*</c> before the name).</summary>
public static class Checksums
{
    public enum Verdict { Ok, Mismatch, Missing }
    static readonly Regex Hex64 = new("^[0-9a-f]{64}$", RegexOptions.Compiled);

    public static Dictionary<string, string> Parse(string text)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var raw in text.Split('\n'))
        {
            var line = raw.Trim();
            var space = line.IndexOfAny([' ', '\t']);
            if (space <= 0) continue;
            var hash = line[..space].ToLowerInvariant();
            var name = line[space..].Trim();
            if (name.StartsWith('*')) name = name[1..];
            if (Hex64.IsMatch(hash) && name.Length > 0) result.TryAdd(name, hash);
        }
        return result;
    }

    /// <summary>Missing when there is no sums file or it has no line for the file: nothing may be installed then.</summary>
    public static Verdict Verify(string? sums, string name, string actualHex)
    {
        if (sums is null || !Parse(sums).TryGetValue(name, out var expected)) return Verdict.Missing;
        return string.Equals(expected, actualHex, StringComparison.OrdinalIgnoreCase) ? Verdict.Ok : Verdict.Mismatch;
    }
}

public enum DownloadFailure { None, Host, Http, TooBig, Network }
public sealed record DownloadResult(DownloadFailure Failure, string? Sha256 = null, string? Text = null) { public bool Ok => Failure == DownloadFailure.None; }

/// <summary>
/// Downloads a release file over https from GitHub only. Redirects are followed by hand (at most 5 hops) and every hop must pass
/// <see cref="DownloadPolicy.IsAllowed"/>; the first link must be a github.com release link. The SHA-256 is computed while the bytes are written.
/// </summary>
public sealed class UpdateDownloader(Func<HttpMessageHandler>? handlerFactory = null, TimeSpan? idleTimeout = null, TimeSpan? totalTimeout = null)
{
    public const int MaxHops = 5;
    public const long MaxInstallerBytes = 300_000_000, MaxTextBytes = 64_000;
    /// <summary>
    /// HttpClient.Timeout only covers the wait for the response headers (we read the body ourselves), so the body has its own limits: no
    /// data for <see cref="IdleTimeout"/> ends the download, and a whole download may take at most <see cref="TotalTimeout"/>.
    /// </summary>
    public TimeSpan IdleTimeout { get; } = idleTimeout ?? TimeSpan.FromSeconds(30);
    public TimeSpan TotalTimeout { get; } = totalTimeout ?? TimeSpan.FromMinutes(15);

    HttpClient NewClient()
    {
        // No automatic redirects (each hop is checked here), no cookies, no credentials.
        var http = handlerFactory is null
            ? new HttpClient(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false, UseProxy = true }, disposeHandler: true)
            : new HttpClient(handlerFactory(), disposeHandler: true);
        http.Timeout = TimeSpan.FromMinutes(10);
        http.DefaultRequestHeaders.UserAgent.ParseAdd("QuotaPilot-tray");
        return http;
    }

    async Task<(HttpResponseMessage? Response, DownloadFailure Failure)> OpenAsync(HttpClient http, string url, string tag, CancellationToken ct)
    {
        if (!DownloadPolicy.IsReleaseLink(url, tag)) return (null, DownloadFailure.Host);
        var current = new Uri(url);
        for (var hop = 0; hop <= MaxHops; hop++)
        {
            if (!DownloadPolicy.IsAllowed(current)) return (null, DownloadFailure.Host);
            HttpResponseMessage response;
            try { response = await http.GetAsync(current, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false); }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException or OperationCanceledException) { return (null, DownloadFailure.Network); }
            var code = (int)response.StatusCode;
            if (code is 301 or 302 or 303 or 307 or 308)
            {
                var location = response.Headers.Location;
                response.Dispose();
                if (location is null) return (null, DownloadFailure.Http);
                current = location.IsAbsoluteUri ? location : new Uri(current, location);
                continue;
            }
            if (code != 200) { response.Dispose(); return (null, DownloadFailure.Http); }
            return (response, DownloadFailure.None);
        }
        return (null, DownloadFailure.Host);  // too many redirects
    }

    /// <summary>Saves the file at <paramref name="destination"/> (a new file in a folder made for this update) and returns its SHA-256 in lower-case hex.</summary>
    public async Task<DownloadResult> DownloadFileAsync(string url, string tag, string destination, long maxBytes, CancellationToken ct = default, Action<long, long?>? progress = null)
    {
        using var total = CancellationTokenSource.CreateLinkedTokenSource(ct);
        total.CancelAfter(TotalTimeout);
        using var http = NewClient();
        var (response, failure) = await OpenAsync(http, url, tag, total.Token).ConfigureAwait(false);
        if (response is null) return new DownloadResult(failure);
        using (response)
        {
            if (response.Content.Headers.ContentLength > maxBytes) return new DownloadResult(DownloadFailure.TooBig);
            try
            {
                using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                long count = 0;
                await using (var source = await response.Content.ReadAsStreamAsync(total.Token).ConfigureAwait(false))
                await using (var target = new FileStream(destination, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    var buffer = new byte[81920];
                    while (true)
                    {
                        using var idle = CancellationTokenSource.CreateLinkedTokenSource(total.Token);
                        idle.CancelAfter(IdleTimeout);
                        var n = await source.ReadAsync(buffer, idle.Token).ConfigureAwait(false);
                        if (n == 0) break;
                        count += n;
                        if (count > maxBytes) return new DownloadResult(DownloadFailure.TooBig);
                        hash.AppendData(buffer, 0, n);
                        await target.WriteAsync(buffer.AsMemory(0, n), total.Token).ConfigureAwait(false);
                        progress?.Invoke(count, response.Content.Headers.ContentLength);
                    }
                }
                return new DownloadResult(DownloadFailure.None, Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant());
            }
            catch (Exception e) when (e is HttpRequestException or IOException or TaskCanceledException or OperationCanceledException) { return new DownloadResult(DownloadFailure.Network); }
        }
    }

    /// <summary>A small text file (the checksum list): read in pieces, at most <see cref="MaxTextBytes"/> of it ever held, with the same time limits.</summary>
    public async Task<DownloadResult> DownloadTextAsync(string url, string tag, CancellationToken ct = default)
    {
        using var total = CancellationTokenSource.CreateLinkedTokenSource(ct);
        total.CancelAfter(TotalTimeout);
        using var http = NewClient();
        var (response, failure) = await OpenAsync(http, url, tag, total.Token).ConfigureAwait(false);
        if (response is null) return new DownloadResult(failure);
        using (response)
        {
            if (response.Content.Headers.ContentLength > MaxTextBytes) return new DownloadResult(DownloadFailure.TooBig);
            try
            {
                using var memory = new MemoryStream();
                await using var source = await response.Content.ReadAsStreamAsync(total.Token).ConfigureAwait(false);
                var buffer = new byte[8192];
                while (true)
                {
                    using var idle = CancellationTokenSource.CreateLinkedTokenSource(total.Token);
                    idle.CancelAfter(IdleTimeout);
                    var n = await source.ReadAsync(buffer, idle.Token).ConfigureAwait(false);
                    if (n == 0) break;
                    if (memory.Length + n > MaxTextBytes) return new DownloadResult(DownloadFailure.TooBig);
                    memory.Write(buffer, 0, n);
                }
                return new DownloadResult(DownloadFailure.None, Text: System.Text.Encoding.UTF8.GetString(memory.GetBuffer(), 0, (int)memory.Length));
            }
            catch (Exception e) when (e is HttpRequestException or IOException or TaskCanceledException or OperationCanceledException) { return new DownloadResult(DownloadFailure.Network); }
        }
    }
}

/// <summary>Runs the installer. The real one never uses a shell: the file is started directly with an argument list.</summary>
public interface IInstallerLauncher
{
    /// <summary>Starts <paramref name="installerPath"/> with <paramref name="arguments"/> and waits. Returns its exit code, or null when it could not be started.</summary>
    Task<int?> RunAsync(string installerPath, IReadOnlyList<string> arguments, CancellationToken ct);
}

public sealed class ProcessInstallerLauncher : IInstallerLauncher
{
    public async Task<int?> RunAsync(string installerPath, IReadOnlyList<string> arguments, CancellationToken ct)
    {
        try
        {
            var info = new ProcessStartInfo(installerPath) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(installerPath) ?? Path.GetTempPath() };
            foreach (var a in arguments) info.ArgumentList.Add(a);
            using var process = Process.Start(info);
            if (process is null) return null;
            await process.WaitForExitAsync(ct).ConfigureAwait(false);
            return process.ExitCode;
        }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or IOException) { return null; }
    }
}

/// <summary>What the Settings page shows for one check result (same rules and keys as <c>UpdateSummary</c> in Swift).</summary>
public sealed record UpdateSummary(string Current, string Channel, ReleaseInfo? Latest, double LastChecked, bool Failed, InstallKind Kind, UpdateAction Action)
{
    public static UpdateSummary Make(string current, string channel, ReleaseInfo? latest, double lastChecked, bool failed, InstallKind kind, string arch = "x64") =>
        new(current, channel, latest, lastChecked, failed, kind, latest is null ? new UpdateAction.UpToDate() : UpdatePlan.Plan(latest, current, kind, arch));

    public bool CanUpdateNow => Action is not UpdateAction.UpToDate;
    public string LatestText => Latest?.Version ?? "—";

    public string Status(Loc loc)
    {
        if (Failed) return loc["upd.failed"];
        if (LastChecked <= 0 && Latest is null) return loc["upd.never"];
        if (Latest is null) return loc["upd.noRelease"];
        if (!UpdateCheck.CanCompare(Current)) return loc["upd.devBuild"];
        return CanUpdateNow ? loc.Format("upd.newer", Latest.Version) : loc["upd.upToDate"];
    }

    /// <summary>What Update now will do on this install (null when there is nothing to update).</summary>
    public string? How(Loc loc) => Action switch
    {
        UpdateAction.WindowsInstaller => loc["upd.how.installer"],
        UpdateAction.WindowsZip => loc["upd.how.zip"],
        UpdateAction.Brew => loc["upd.how.brew"],
        UpdateAction.ReleasePage p => loc[p.BrewNote ? "upd.how.macApp" : "upd.how.prerelease"],
        UpdateAction.LinuxDownload => loc["upd.how.linux"],
        _ => null,
    };

    public string? Command => Action switch
    {
        UpdateAction.Brew b => b.Command,
        UpdateAction.ReleasePage { BrewNote: true } => UpdatePlan.BrewCommand,
        UpdateAction.LinuxDownload l => l.Command,
        _ => null,
    };

    public string? Page => Action switch
    {
        UpdateAction.WindowsInstaller w => w.Page,
        UpdateAction.WindowsZip z => z.Page,
        UpdateAction.Brew b => b.Page,
        UpdateAction.ReleasePage p => p.Page,
        UpdateAction.LinuxDownload l => l.Page,
        _ => Latest?.PageUrl,
    };
}
