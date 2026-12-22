using System.Net;
using System.Security.Cryptography;
using System.Text;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using QuotaPilotTray.Core;
using QuotaPilotTray.UI;
using Xunit;
using static QuotaPilotTray.Tests.TestSupport;

namespace QuotaPilotTray.Tests;

/// <summary>Fixtures shared by the update tests: a releases list like the API's, a stub for the network and fakes for the installer.</summary>
static class UpdateFixtures
{
    public static readonly string[] AllAssets = ["QuotaPilot-Setup-x64.exe", "SHA256SUMS.txt", "quotapilot-linux-x64.tar.gz", "quotapilot-linux-arm64.tar.gz", "quotapilot-windows-x64.zip"];

    public static string Release(string tag, bool prerelease = false, bool draft = false, string[]? assets = null, string? page = null, string? installerDigest = null)
    {
        var list = (assets ?? AllAssets).Select(n =>
            $$"""{"name":"{{n}}","size":10,"digest":{{(n == "QuotaPilot-Setup-x64.exe" && installerDigest is not null ? $"\"sha256:{installerDigest}\"" : "null")}},"browser_download_url":"https://github.com/dwagwd/quotapilot/releases/download/{{tag}}/{{n}}"}""");
        return $$"""{"tag_name":"{{tag}}","prerelease":{{(prerelease ? "true" : "false")}},"draft":{{(draft ? "true" : "false")}},"html_url":"{{page ?? $"https://github.com/dwagwd/quotapilot/releases/tag/{tag}"}}","assets":[{{string.Join(",", list)}}]}""";
    }

    public static string Feed(params string[] releases) => "[" + string.Join(",", releases) + "]";
    public static string Sha(byte[] bytes) => Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    public static string Sha(string text) => Sha(Encoding.UTF8.GetBytes(text));

    public sealed class Stub(Func<HttpRequestMessage, HttpResponseMessage> respond) : HttpMessageHandler
    {
        public List<string> Requests { get; } = [];
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Requests.Add(request.RequestUri!.ToString());
            return Task.FromResult(respond(request));
        }
    }

    /// <summary>A body that delivers <paramref name="first"/> bytes and then sends nothing more, as a connection that went quiet after the headers.</summary>
    sealed class StallingStream(int first) : Stream
    {
        int sent;
        public override bool CanRead => true; public override bool CanSeek => false; public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            if (sent < first) { var n = Math.Min(first - sent, buffer.Length); buffer.Span[..n].Fill(1); sent += n; return n; }
            await Task.Delay(Timeout.Infinite, cancellationToken);
            return 0;
        }
    }

    /// <summary>An endless body without Content-Length that counts how much of it was pulled.</summary>
    public sealed class EndlessStream : Stream
    {
        public long Pulled;
        public override bool CanRead => true; public override bool CanSeek => false; public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();
        public override long Position { get => throw new NotSupportedException(); set => throw new NotSupportedException(); }
        public override void Flush() { }
        public override int Read(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
        public override ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            buffer.Span.Fill((byte)'a'); Pulled += buffer.Length;
            return ValueTask.FromResult(buffer.Length);
        }
    }

    public static HttpResponseMessage Stalls(int firstBytes) => new(HttpStatusCode.OK) { Content = new StreamContent(new StallingStream(firstBytes)) };
    public static HttpResponseMessage Endless(EndlessStream stream) => new(HttpStatusCode.OK) { Content = new StreamContent(stream) };

    public static HttpResponseMessage Redirect(string to, HttpStatusCode code = HttpStatusCode.Found) => new(code) { Headers = { Location = new Uri(to) } };
    public static HttpResponseMessage Ok(byte[] body) => new(HttpStatusCode.OK) { Content = new ByteArrayContent(body) };

    public sealed class Launcher : IInstallerLauncher
    {
        public List<(string Path, string[] Args, bool Existed)> Runs { get; } = [];
        public int? Code { get; set; } = 0;
        public Task<int?> RunAsync(string installerPath, IReadOnlyList<string> arguments, CancellationToken ct)
        {
            Runs.Add((installerPath, arguments.ToArray(), File.Exists(installerPath)));
            return Task.FromResult(Code);
        }
    }
}

public class UpdateVersionTests
{
    [Theory]
    [InlineData("0.10.0", "0.9.2", 1)]
    [InlineData("0.9.15", "0.9.14", 1)]
    [InlineData("0.9.14", "0.9.14", 0)]
    [InlineData("0.5.0", "0.5.0+12", 0)]
    [InlineData("0.9.15-rc.1", "0.9.14", 1)]
    [InlineData("0.9.15-rc.1", "0.9.15", -1)]
    [InlineData("0.9.15", "0.9.15-rc.1", 1)]
    [InlineData("0.9.15-rc.2", "0.9.15-rc.1", 1)]
    [InlineData("0.9.15-rc.10", "0.9.15-rc.9", 1)]
    [InlineData("0.9.15-rc.1", "0.9.15-beta.7", 1)]
    [InlineData("0.9.15-rc.1.1", "0.9.15-rc.1", 1)]
    [InlineData("0.9.15-beta", "0.9.15-1", 1)]
    [InlineData("0.4.9", "0.5", -1)]
    [InlineData("1.0", "1.0.0", 0)]
    public void ComparesLikeSemVer(string a, string b, int expected) => Assert.Equal(expected, UpdateCheck.Compare(a, b));

    [Fact]
    public void DevelopmentBuildsNeverClaimAnUpdate()
    {
        Assert.False(UpdateCheck.CanCompare("0.0.0"));
        Assert.False(UpdateCheck.CanCompare("dev"));
        Assert.True(UpdateCheck.CanCompare("0.9.14"));
        var release = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15"))!;
        Assert.IsType<UpdateAction.UpToDate>(UpdatePlan.Plan(release, "0.0.0", InstallKind.WindowsInstaller));
    }
}

public class UpdateChannelFilterTests
{
    static string Feed(params string[] r) => UpdateFixtures.Feed(r);

    [Fact]
    public void StableSkipsPrereleasesAndDrafts()
    {
        var json = Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15", draft: true), UpdateFixtures.Release("v0.9.14"), UpdateFixtures.Release("v0.9.13"));
        Assert.Equal("0.9.14", UpdateCheck.Parse(json, "stable")!.Version);
        Assert.Equal("0.9.16-rc.1", UpdateCheck.Parse(json, "latest")!.Version);
        Assert.True(UpdateCheck.Parse(json, "latest")!.Prerelease);
        Assert.Equal("0.9.14", UpdateCheck.Parse(json)!.Version);
    }

    [Fact]
    public void NewestByVersionNotByListOrder()
    {
        Assert.Equal("0.10.0", UpdateCheck.Parse(Feed(UpdateFixtures.Release("v0.9.2"), UpdateFixtures.Release("v0.10.0"), UpdateFixtures.Release("v0.9.9")))!.Version);
        Assert.Equal("1.0.0", UpdateCheck.Parse(Feed(UpdateFixtures.Release("v1.0.0-rc.1", prerelease: true), UpdateFixtures.Release("v1.0.0")), "latest")!.Version);
    }

    [Fact]
    public void NothingOnTheChannelIsNull()
    {
        Assert.Null(UpdateCheck.Parse(Feed(UpdateFixtures.Release("v1.0.0-rc.1", prerelease: true)), "stable"));
        Assert.Null(UpdateCheck.Parse("[]", "latest"));
        Assert.Null(UpdateCheck.Parse("not json", "latest"));
        Assert.Null(UpdateCheck.Parse("""{"message":"rate limited"}""", "latest"));
    }

    [Fact]
    public void UnsafeTagsPagesAndAssetsAreDropped()
    {
        Assert.Empty(UpdateCheck.ParseAll(Feed(UpdateFixtures.Release("v99.0.0/../../x"))));
        Assert.Empty(UpdateCheck.ParseAll(Feed(UpdateFixtures.Release("nightly"))));
        Assert.Empty(UpdateCheck.ParseAll(Feed(UpdateFixtures.Release("v0.9.15", page: "https://evil.example/dwagwd/quotapilot/releases/tag/v0.9.15"))));
        Assert.Empty(UpdateCheck.ParseAll(Feed(UpdateFixtures.Release("v0.9.15", page: "http://github.com/dwagwd/quotapilot/releases/tag/v0.9.15"))));
        Assert.Empty(UpdateCheck.ParseAll(Feed(UpdateFixtures.Release("v0.9.15", page: "https://github.com/someone-else/quotapilot/releases/tag/v0.9.15"))));
        var json = """
        [{"tag_name":"v0.9.15","html_url":"https://github.com/dwagwd/quotapilot/releases/tag/v0.9.15","assets":[
          {"name":"QuotaPilot-Setup-x64.exe","browser_download_url":"https://evil.example/dwagwd/quotapilot/releases/download/v0.9.15/QuotaPilot-Setup-x64.exe"},
          {"name":"../x.exe","browser_download_url":"https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/../x.exe"},
          {"name":"other.zip","browser_download_url":"https://github.com/dwagwd/quotapilot/releases/download/v0.9.14/other.zip"},
          {"name":"SHA256SUMS.txt","browser_download_url":"https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/SHA256SUMS.txt"}]}]
        """;
        Assert.Equal(["SHA256SUMS.txt"], UpdateCheck.ParseAll(json)[0].Assets.Select(a => a.Name));
    }

    [Fact]
    public async Task OneRequestToTheReleasesListIsMade()
    {
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Ok(Encoding.UTF8.GetBytes(Feed(UpdateFixtures.Release("v0.9.14")))));
        var result = await UpdateCheck.FetchAsync("stable", stub);
        Assert.True(result.Completed);
        Assert.Equal("0.9.14", result.Release!.Version);
        Assert.Equal(["https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30"], stub.Requests);
        var failed = await UpdateCheck.FetchAsync("stable", new UpdateFixtures.Stub(_ => new HttpResponseMessage(HttpStatusCode.Forbidden)));
        Assert.False(failed.Completed);
        var html = await UpdateCheck.FetchAsync("stable", new UpdateFixtures.Stub(_ => UpdateFixtures.Ok(Encoding.UTF8.GetBytes("<html>proxy</html>"))));
        Assert.False(html.Completed);
    }

    [Fact]
    public void ChannelNames()
    {
        Assert.Equal("stable", UpdateChannels.Normalize(null));
        Assert.Equal("latest", UpdateChannels.Normalize(" Latest "));
        Assert.Equal("stable", UpdateChannels.Normalize("beta"));
        Assert.False(UpdateChannels.IsValid("beta"));
        Assert.Equal("stable", new TraySettings().UpdateChannel);
        var path = Path.Combine(Path.GetTempPath(), "qp-chan-" + Guid.NewGuid().ToString("N"), "tray-settings.json");
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            File.WriteAllText(path, """{"UpdateChannel":"latest"}""");
            Assert.Equal("latest", TraySettings.Load(path).UpdateChannel);
            File.WriteAllText(path, """{"UpdateChannel":"nightly"}""");
            Assert.Equal("stable", TraySettings.Load(path).UpdateChannel);
            File.WriteAllText(path, """{"UpdateChannel":null}""");
            Assert.Equal("stable", TraySettings.Load(path).UpdateChannel);
        }
        finally { try { Directory.Delete(Path.GetDirectoryName(path)!, true); } catch (IOException) { } }
    }
}

public class DownloadPolicyTests
{
    [Theory]
    [InlineData("https://github.com/dwagwd/quotapilot/releases/download/v1/x.exe", true)]
    [InlineData("https://objects.githubusercontent.com/github-production-release-asset/1", true)]
    [InlineData("https://release-assets.githubusercontent.com/github-production-release-asset/1", true)]
    [InlineData("http://github.com/x", false)]
    [InlineData("https://githubusercontent.com/x", false)]
    [InlineData("https://evilgithubusercontent.com/x", false)]
    [InlineData("https://github.com.evil.example/x", false)]
    [InlineData("https://objects.githubusercontent.com.evil.example/x", false)]
    [InlineData("https://user:pw@github.com/x", false)]
    [InlineData("https://github.com:8443/x", false)]
    [InlineData("https://example.com/x", false)]
    public void RedirectHostPolicy(string url, bool allowed) => Assert.Equal(allowed, DownloadPolicy.IsAllowed(new Uri(url)));

    [Fact]
    public void FirstLinkMustBeAReleaseLinkOfTheSameTag()
    {
        Assert.True(DownloadPolicy.IsReleaseLink("https://github.com/dwagwd/quotapilot/releases/download/v1.0.0/a.exe", "v1.0.0"));
        Assert.False(DownloadPolicy.IsReleaseLink("https://github.com/dwagwd/quotapilot/releases/download/v1.0.1/a.exe", "v1.0.0"));
        Assert.False(DownloadPolicy.IsReleaseLink("https://objects.githubusercontent.com/dwagwd/quotapilot/releases/download/v1.0.0/a.exe", "v1.0.0"));
    }

    [Theory]
    [InlineData("https://github.com/dwagwd/coderation/releases/download/v1.0.0/a.exe", true)]
    [InlineData("https://github.com/dwagwd/coderation-fake/releases/download/v1.0.0/a.exe", false)]
    [InlineData("https://github.com/dwagwd/quotapilot2/releases/download/v1.0.0/a.exe", false)]
    [InlineData("https://github.com/dwagwd/other/releases/download/v1.0.0/a.exe", false)]
    [InlineData("https://github.com/x/dwagwd/coderation/releases/download/v1.0.0/a.exe", false)]
    [InlineData("https://github.com/dwagwd/coderation/releases/download/v1.0.1/a.exe", false)]
    [InlineData("https://objects.githubusercontent.com/dwagwd/coderation/releases/download/v1.0.0/a.exe", false)]
    public void ReleaseLinksUnderTheNewRepositoryName(string url, bool accepted) => Assert.Equal(accepted, DownloadPolicy.IsReleaseLink(url, "v1.0.0"));

    [Theory]
    [InlineData("dwagwd/quotapilot")]
    [InlineData("dwagwd/coderation")]
    public void ReleasesAreStillFoundAfterTheRepositoryIsRenamed(string repo)
    {
        var json = UpdateFixtures.Feed(UpdateFixtures.Release("v0.12.0").Replace("dwagwd/quotapilot", repo));
        var found = UpdateCheck.Parse(json);
        Assert.Equal("0.12.0", found?.Version);
        Assert.Equal($"https://github.com/{repo}/releases/tag/v0.12.0", found!.PageUrl);
        Assert.Equal(UpdateFixtures.AllAssets, found.Assets.Select(a => a.Name));
    }

    [Theory]
    [InlineData("https://github.com/dwagwd/coderation-fake/releases/tag/v0.12.0")]
    [InlineData("https://github.com/dwagwd/quotapilot2/releases/tag/v0.12.0")]
    [InlineData("https://github.com/x/dwagwd/coderation/releases/tag/v0.12.0")]
    [InlineData("https://evil.example/dwagwd/coderation/releases/tag/v0.12.0")]
    [InlineData("http://github.com/dwagwd/coderation/releases/tag/v0.12.0")]
    public void ReleasesOfOtherRepositoriesAreIgnored(string page) =>
        Assert.Empty(UpdateCheck.ParseAll(UpdateFixtures.Feed(UpdateFixtures.Release("v0.12.0", page: page))));

    const string Tag = "v0.9.15";
    const string First = "https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/QuotaPilot-Setup-x64.exe";

    [Fact]
    public async Task FollowsGitHubRedirectsAndHashesTheBytes()
    {
        var bytes = Encoding.UTF8.GetBytes("pretend installer");
        var stub = new UpdateFixtures.Stub(r => r.RequestUri!.Host switch
        {
            "github.com" => UpdateFixtures.Redirect("https://objects.githubusercontent.com/asset/1"),
            _ => UpdateFixtures.Ok(bytes),
        });
        var dir = Path.Combine(Path.GetTempPath(), "qp-dl-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var result = await new UpdateDownloader(() => stub).DownloadFileAsync(First, Tag, Path.Combine(dir, "a.exe"), 1000);
            Assert.True(result.Ok);
            Assert.Equal(UpdateFixtures.Sha(bytes), result.Sha256);
            Assert.Equal(bytes, File.ReadAllBytes(Path.Combine(dir, "a.exe")));
            Assert.Equal([First, "https://objects.githubusercontent.com/asset/1"], stub.Requests);
        }
        finally { Directory.Delete(dir, true); }
    }

    [Theory]
    [InlineData("https://evil.example/x.exe")]
    [InlineData("http://objects.githubusercontent.com/x.exe")]
    [InlineData("https://github.com.evil.example/x.exe")]
    [InlineData("https://user@objects.githubusercontent.com/x.exe")]
    public async Task RefusesARedirectOutsideGitHub(string target)
    {
        var stub = new UpdateFixtures.Stub(r => r.RequestUri!.Host == "github.com" ? UpdateFixtures.Redirect(target) : UpdateFixtures.Ok([1, 2, 3]));
        var result = await new UpdateDownloader(() => stub).DownloadTextAsync(First, Tag);
        Assert.Equal(DownloadFailure.Host, result.Failure);
        Assert.Single(stub.Requests);
    }

    [Fact]
    public async Task RefusesAFirstLinkThatIsNotAReleaseLinkWithoutAnyRequest()
    {
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Ok([1]));
        var d = new UpdateDownloader(() => stub);
        Assert.Equal(DownloadFailure.Host, (await d.DownloadTextAsync("https://evil.example/x", Tag)).Failure);
        Assert.Equal(DownloadFailure.Host, (await d.DownloadTextAsync("http://github.com/dwagwd/quotapilot/releases/download/v0.9.15/a", Tag)).Failure);
        Assert.Equal(DownloadFailure.Host, (await d.DownloadTextAsync("https://objects.githubusercontent.com/x", Tag)).Failure);
        Assert.Empty(stub.Requests);
    }

    [Fact]
    public async Task StopsAfterTooManyRedirectsOnABadStatusAndOnABigFile()
    {
        var loop = new UpdateFixtures.Stub(_ => UpdateFixtures.Redirect("https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/a"));
        Assert.Equal(DownloadFailure.Host, (await new UpdateDownloader(() => loop).DownloadTextAsync(First, Tag)).Failure);
        Assert.Equal(UpdateDownloader.MaxHops + 1, loop.Requests.Count);
        var notFound = new UpdateFixtures.Stub(_ => new HttpResponseMessage(HttpStatusCode.NotFound));
        Assert.Equal(DownloadFailure.Http, (await new UpdateDownloader(() => notFound).DownloadTextAsync(First, Tag)).Failure);
        var dir = Path.Combine(Path.GetTempPath(), "qp-dl-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var big = new UpdateFixtures.Stub(_ => UpdateFixtures.Ok(new byte[5000]));
            Assert.Equal(DownloadFailure.TooBig, (await new UpdateDownloader(() => big).DownloadFileAsync(First, Tag, Path.Combine(dir, "b.exe"), 1000)).Failure);
        }
        finally { Directory.Delete(dir, true); }
    }
}

public class DownloadBodyLimitTests
{
    const string Url = "https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/QuotaPilot-Setup-x64.exe";
    const string Tag = "v0.9.15";

    [Fact]
    public async Task ABodyThatStopsAfterTheHeadersEndsWithinTheIdleLimit()
    {
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Stalls(1000));
        var dir = Path.Combine(Path.GetTempPath(), "qp-dl-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var downloader = new UpdateDownloader(() => stub, idleTimeout: TimeSpan.FromMilliseconds(300), totalTimeout: TimeSpan.FromSeconds(30));
            var started = DateTime.UtcNow;
            var result = await downloader.DownloadFileAsync(Url, Tag, Path.Combine(dir, "a.exe"), 10_000);
            Assert.Equal(DownloadFailure.Network, result.Failure);
            Assert.True(DateTime.UtcNow - started < TimeSpan.FromSeconds(10), "ended by the idle limit, not by the 30 s total");
            var text = await downloader.DownloadTextAsync(Url, Tag);
            Assert.Equal(DownloadFailure.Network, text.Failure);
        }
        finally { Directory.Delete(dir, true); }
    }

    [Fact]
    public async Task TheWholeDownloadHasAnUpperLimitToo()
    {
        // Bytes keep coming, slowly enough to never be idle, but the total is over.
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Stalls(1));
        var downloader = new UpdateDownloader(() => stub, idleTimeout: TimeSpan.FromSeconds(30), totalTimeout: TimeSpan.FromMilliseconds(300));
        var dir = Path.Combine(Path.GetTempPath(), "qp-dl-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        try
        {
            var started = DateTime.UtcNow;
            Assert.Equal(DownloadFailure.Network, (await downloader.DownloadFileAsync(Url, Tag, Path.Combine(dir, "a.exe"), 10_000)).Failure);
            Assert.True(DateTime.UtcNow - started < TimeSpan.FromSeconds(10));
        }
        finally { Directory.Delete(dir, true); }
    }

    [Fact]
    public async Task AChecksumListWithoutLengthIsCutOffAtTheLimitWithoutBeingHeldWhole()
    {
        var endless = new UpdateFixtures.EndlessStream();
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Endless(endless));
        var result = await new UpdateDownloader(() => stub).DownloadTextAsync(Url, Tag);
        Assert.Equal(DownloadFailure.TooBig, result.Failure);
        Assert.InRange(endless.Pulled, 1, UpdateDownloader.MaxTextBytes + 2 * 8192);
    }

    [Fact]
    public async Task ACancelledDownloadStopsAtOnce()
    {
        var stub = new UpdateFixtures.Stub(_ => UpdateFixtures.Stalls(10));
        using var cts = new CancellationTokenSource(TimeSpan.FromMilliseconds(200));
        var downloader = new UpdateDownloader(() => stub, idleTimeout: TimeSpan.FromSeconds(60), totalTimeout: TimeSpan.FromSeconds(60));
        var started = DateTime.UtcNow;
        Assert.Equal(DownloadFailure.Network, (await downloader.DownloadTextAsync(Url, Tag, cts.Token)).Failure);
        Assert.True(DateTime.UtcNow - started < TimeSpan.FromSeconds(10));
    }
}

public class ChecksumTests
{
    [Fact]
    public void ParsesAndVerifies()
    {
        var good = new string('a', 64); var other = new string('b', 64);
        var sums = $"{good}  QuotaPilot-0.9.15-source.zip\r\n{other.ToUpperInvariant()} *QuotaPilot-Setup-x64.exe\n\nnot a line\n{new string('c', 10)}  short.bin\n";
        var parsed = Checksums.Parse(sums);
        Assert.Equal(good, parsed["QuotaPilot-0.9.15-source.zip"]);
        Assert.Equal(other, parsed["QuotaPilot-Setup-x64.exe"]);
        Assert.DoesNotContain("short.bin", parsed.Keys);
        Assert.Equal(Checksums.Verdict.Ok, Checksums.Verify(sums, "QuotaPilot-Setup-x64.exe", other));
        Assert.Equal(Checksums.Verdict.Mismatch, Checksums.Verify(sums, "QuotaPilot-Setup-x64.exe", good));
        Assert.Equal(Checksums.Verdict.Missing, Checksums.Verify(sums, "quotapilot-windows-x64.zip", good));
        Assert.Equal(Checksums.Verdict.Missing, Checksums.Verify(null, "QuotaPilot-Setup-x64.exe", good));
        Assert.Equal(Checksums.Verdict.Missing, Checksums.Verify("", "QuotaPilot-Setup-x64.exe", good));
    }
}

public class InstallKindTests
{
    static readonly string AppDir = @"C:\Apps\QuotaPilot";

    [Fact]
    public void WindowsInstallerHasAnUninstallerBesideTheExeAndZipDoesNot()
    {
        Func<string, bool> has = p => p == AppDir + @"\unins000.exe";
        Assert.Equal(InstallKind.WindowsInstaller, UpdatePlan.Detect(UpdateOs.Windows, AppDir + @"\QuotaPilot.exe", has));
        Assert.Equal(InstallKind.WindowsInstaller, UpdatePlan.Detect(UpdateOs.Windows, AppDir + @"\cli\quotapilot.exe", has));
        Assert.Equal(InstallKind.WindowsInstaller, UpdatePlan.Detect(UpdateOs.Windows, AppDir.Replace('\\', '/') + "/QuotaPilot.exe", has));
        Assert.Equal(InstallKind.WindowsZip, UpdatePlan.Detect(UpdateOs.Windows, @"C:\Tools\qp\QuotaPilot.exe", has));
        Assert.Equal(InstallKind.WindowsZip, UpdatePlan.Detect(UpdateOs.Windows, @"C:\Tools\qp\cli\quotapilot.exe", _ => false));
        Assert.Equal(InstallKind.WindowsZip, UpdatePlan.Detect(UpdateOs.Windows, null, has));
    }

    [Theory]
    [InlineData("/opt/homebrew/Cellar/quotapilot/0.9.14/QuotaPilot.app/Contents/MacOS/QuotaPilot", InstallKind.Homebrew)]
    [InlineData("/usr/local/Cellar/quotapilot/0.9.14/bin/quotapilot", InstallKind.Homebrew)]
    [InlineData("/Applications/QuotaPilot.app/Contents/MacOS/QuotaPilot", InstallKind.MacApp)]
    [InlineData("/tmp/build/.build/debug/quotapilot", InstallKind.Unknown)]
    [InlineData("/Volumes/tools/brew/Cellar/quotapilot/0.9.15/bin/quotapilot", InstallKind.Homebrew)]
    [InlineData("/usr/local/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot", InstallKind.Homebrew)]
    [InlineData("/opt/homebrew/Cellar/wget/1.24/bin/wget", InstallKind.Unknown)]
    [InlineData("/opt/homebrew/bin/quotapilot-copy", InstallKind.Unknown)]
    [InlineData("/opt/homebrew/QuotaPilot.app/Contents/MacOS/QuotaPilot", InstallKind.MacApp)]
    [InlineData("/usr/local/Homebrew/Library/quotapilot", InstallKind.Unknown)]
    [InlineData("/srv/me/Downloads/Cellar/quotapilot/0.9.15/bin/quotapilot", InstallKind.Unknown)]
    [InlineData("/srv/me/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot", InstallKind.MacApp)]
    public void MacKinds(string path, InstallKind kind) => Assert.Equal(kind, UpdatePlan.Detect(UpdateOs.MacOs, path, p => p == "/Volumes/tools/brew/bin/brew"));

    [Fact]
    public void LinuxIsLinux() => Assert.Equal(InstallKind.Linux, UpdatePlan.Detect(UpdateOs.Linux, "/opt/qp/QuotaPilot", _ => false));

    [Fact]
    public void PlansPerInstallKind()
    {
        var stable = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15"))!;
        var pre = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15-rc.1", prerelease: true), "latest")!;
        var noInstaller = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15", assets: ["quotapilot-windows-x64.zip"]))!;
        var win = Assert.IsType<UpdateAction.WindowsInstaller>(UpdatePlan.Plan(stable, "0.9.14", InstallKind.WindowsInstaller));
        Assert.Equal("QuotaPilot-Setup-x64.exe", win.Installer.Name); Assert.Equal("SHA256SUMS.txt", win.Sums.Name);
        Assert.IsType<UpdateAction.ReleasePage>(UpdatePlan.Plan(noInstaller, "0.9.14", InstallKind.WindowsInstaller));
        Assert.IsType<UpdateAction.WindowsZip>(UpdatePlan.Plan(stable, "0.9.14", InstallKind.WindowsZip));
        Assert.Equal(new UpdateAction.Brew("brew upgrade dwagwd/quotapilot/quotapilot", stable.PageUrl), UpdatePlan.Plan(stable, "0.9.14", InstallKind.Homebrew));
        Assert.Equal(new UpdateAction.ReleasePage(pre.PageUrl, false), UpdatePlan.Plan(pre, "0.9.14", InstallKind.Homebrew));
        Assert.Equal(new UpdateAction.ReleasePage(stable.PageUrl, true), UpdatePlan.Plan(stable, "0.9.14", InstallKind.MacApp));
        var linux = Assert.IsType<UpdateAction.LinuxDownload>(UpdatePlan.Plan(stable, "0.9.14", InstallKind.Linux, "arm64"));
        Assert.EndsWith("quotapilot-linux-arm64.tar.gz", linux.Url); Assert.Contains("tar -xzf quotapilot-linux-arm64.tar.gz", linux.Command);
        Assert.IsType<UpdateAction.UpToDate>(UpdatePlan.Plan(stable, "0.9.15", InstallKind.Linux));
        Assert.IsType<UpdateAction.UpToDate>(UpdatePlan.Plan(stable, "0.9.16", InstallKind.Homebrew));
        Assert.IsNotType<UpdateAction.UpToDate>(UpdatePlan.Plan(stable, "0.9.15-rc.1", InstallKind.Linux));
    }
}

public class UpdateServiceTests : IDisposable
{
    readonly string dir = Path.Combine(Path.GetTempPath(), "qp-upd-" + Guid.NewGuid().ToString("N"));
    readonly string tempRoot;
    readonly string statePath;

    public UpdateServiceTests()
    {
        Directory.CreateDirectory(dir);
        tempRoot = Path.Combine(dir, "tmp"); Directory.CreateDirectory(tempRoot);
        statePath = Path.Combine(dir, "tray-state.json");
    }

    public void Dispose() { try { Directory.Delete(dir, true); } catch (IOException) { } }

    static readonly byte[] InstallerBytes = Encoding.UTF8.GetBytes("MZ pretend installer 0.9.15");
    static readonly string InstallerSha = UpdateFixtures.Sha(InstallerBytes);

    /// <summary>A service for a Windows installer install at 0.9.14 that has found 0.9.15 and downloads from a stub.</summary>
    (UpdateService Service, UpdateFixtures.Launcher Launcher, UpdateFixtures.Stub Stub, List<string> Opened) Make(
        string? sums = null, Func<HttpRequestMessage, HttpResponseMessage>? respond = null, InstallKind kind = InstallKind.WindowsInstaller, string? installerDigest = null,
        string channel = "stable", string json = "")
    {
        sums ??= $"{InstallerSha}  QuotaPilot-Setup-x64.exe\n";
        var stub = new UpdateFixtures.Stub(respond ?? (r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt") ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes(sums)) : UpdateFixtures.Ok(InstallerBytes)));
        var launcher = new UpdateFixtures.Launcher();
        var opened = new List<string>();
        var feed = json.Length > 0 ? json : UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.15", installerDigest: installerDigest));
        var service = new UpdateService(new AlertState(), statePath, () => channel, "0.9.14", () => kind,
            (c, ct) => Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))), new UpdateDownloader(() => stub), launcher, () => 1000, tempRoot, opened.Add, "x64");
        return (service, launcher, stub, opened);
    }

    [Fact]
    public async Task CheckStoresTheLatestReleaseAndTheTime()
    {
        var (service, _, _, _) = Make();
        Assert.Equal(0, service.Summary.LastChecked);
        Assert.Equal("—", service.Summary.LatestText);
        var result = await service.CheckAsync();
        Assert.True(result.Completed);
        Assert.Equal("0.9.15", service.Latest!.Version);
        Assert.Equal(1000, service.Summary.LastChecked);
        Assert.True(service.Summary.CanUpdateNow);
        Assert.Equal("0.9.15", service.NewerRelease!.Version);
        Assert.False(service.Failed);
        // The state survives a restart.
        var state = AlertState.Load(statePath);
        Assert.Equal("0.9.15", state.LatestRelease!.Version);
        Assert.Equal("stable", state.LatestChannel);
    }

    [Fact]
    public async Task AFailedCheckKeepsTheLastAnswerAndSaysSo()
    {
        var state = new AlertState();
        var calls = 0;
        var service = new UpdateService(state, statePath, () => "stable", "0.9.14", () => InstallKind.Linux,
            (c, ct) => Task.FromResult(++calls == 1 ? new UpdateResult(true, UpdateCheck.Parse(UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.15")), c)) : new UpdateResult(false, null)),
            clock: () => 5000, tempRoot: tempRoot);
        await service.CheckAsync();
        await service.CheckAsync();
        Assert.True(service.Failed);
        Assert.Equal("0.9.15", service.Latest!.Version);
        Assert.Equal(5000, state.LastUpdateCheck);
        Assert.Equal(En["upd.failed"], service.Summary.Status(En));
    }

    [Fact]
    public async Task ChannelSwitchForgetsWhatTheOtherChannelFound()
    {
        var channel = "latest";
        var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15"));
        var service = new UpdateService(new AlertState(), statePath, () => channel, "0.9.14", () => InstallKind.Linux,
            (c, ct) => Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))), tempRoot: tempRoot);
        await service.CheckAsync();
        Assert.Equal("0.9.16-rc.1", service.Latest!.Version);
        channel = "stable";
        Assert.Null(service.Latest);  // a version from the other channel is never shown
        service.ChannelChanged();
        Assert.Equal(0, service.Summary.LastChecked);
        await service.CheckAsync();
        Assert.Equal("0.9.15", service.Latest!.Version);
    }

    [Fact]
    public async Task WindowsInstallerIsVerifiedThenRunQuietlyAndTheTempFolderIsRemoved()
    {
        var (service, launcher, stub, _) = Make(installerDigest: InstallerSha);
        await service.CheckAsync();
        await service.UpdateNowAsync();
        Assert.Null(service.ErrorKey);
        var run = Assert.Single(launcher.Runs);
        Assert.True(run.Existed, "the verified file is on disk when the installer starts");
        Assert.StartsWith(Path.Combine(tempRoot, UpdateService.TempPrefix), run.Path);
        Assert.Equal(["/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CLOSEAPPLICATIONS", "/RELAUNCH=1"], run.Args);
        Assert.Empty(Directory.GetDirectories(tempRoot));
        Assert.Equal(2, stub.Requests.Count);
        Assert.All(stub.Requests, r => Assert.StartsWith("https://github.com/dwagwd/quotapilot/releases/download/v0.9.15/", r));
        Assert.Equal(UpdatePhase.Idle, service.Phase);
    }

    [Fact]
    public async Task ABadHashRunsNothingAndDeletesTheFile()
    {
        var (service, launcher, _, _) = Make(sums: new string('0', 64) + "  QuotaPilot-Setup-x64.exe\n");
        await service.CheckAsync();
        await service.UpdateNowAsync();
        Assert.Equal("upd.err.verify", service.ErrorKey);
        Assert.Empty(launcher.Runs);
        Assert.Empty(Directory.GetDirectories(tempRoot));
    }

    [Fact]
    public async Task AMissingChecksumLineOrFileRunsNothing()
    {
        var (service, launcher, _, _) = Make(sums: $"{InstallerSha}  QuotaPilot-0.9.15-source.zip\n");
        await service.CheckAsync(); await service.UpdateNowAsync();
        Assert.Equal("upd.err.nosums", service.ErrorKey); Assert.Empty(launcher.Runs);

        var (noFile, launcher2, _, _) = Make(respond: r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt") ? new HttpResponseMessage(HttpStatusCode.NotFound) : UpdateFixtures.Ok(InstallerBytes));
        await noFile.CheckAsync(); await noFile.UpdateNowAsync();
        Assert.Equal("upd.err.download", noFile.ErrorKey); Assert.Empty(launcher2.Runs);
        Assert.Empty(Directory.GetDirectories(tempRoot));
    }

    [Fact]
    public async Task TheDigestGitHubReportsMustAgreeToo()
    {
        var (service, launcher, _, _) = Make(installerDigest: new string('1', 64));
        await service.CheckAsync(); await service.UpdateNowAsync();
        Assert.Equal("upd.err.verify", service.ErrorKey); Assert.Empty(launcher.Runs);
    }

    [Fact]
    public async Task ARedirectAwayFromGitHubRunsNothing()
    {
        var (service, launcher, _, _) = Make(respond: r => r.RequestUri!.Host == "github.com" ? UpdateFixtures.Redirect("https://evil.example/QuotaPilot-Setup-x64.exe") : UpdateFixtures.Ok(InstallerBytes));
        await service.CheckAsync(); await service.UpdateNowAsync();
        Assert.Equal("upd.err.host", service.ErrorKey); Assert.Empty(launcher.Runs);
    }

    [Fact]
    public async Task AnInstallerThatDoesNotStartOrFailsIsReported()
    {
        var (service, launcher, _, _) = Make();
        launcher.Code = null;
        await service.CheckAsync(); await service.UpdateNowAsync();
        Assert.Equal("upd.err.start", service.ErrorKey);
        launcher.Code = 5;
        await service.UpdateNowAsync();
        Assert.Equal("upd.err.start", service.ErrorKey);
        Assert.Empty(Directory.GetDirectories(tempRoot));
    }

    [Theory]
    [InlineData(InstallKind.WindowsZip)]
    [InlineData(InstallKind.Linux)]
    [InlineData(InstallKind.Homebrew)]
    [InlineData(InstallKind.MacApp)]
    public async Task OtherInstallsNeverDownloadAndOpenTheReleasePage(InstallKind kind)
    {
        var (service, launcher, stub, opened) = Make(kind: kind);
        await service.CheckAsync(); await service.UpdateNowAsync();
        Assert.Empty(stub.Requests);
        Assert.Empty(launcher.Runs);
        Assert.Equal(["https://github.com/dwagwd/quotapilot/releases/tag/v0.9.15"], opened);
    }

    [Fact]
    public async Task UpdateNowDoesNothingWhenUpToDate()
    {
        var (service, launcher, stub, opened) = Make();
        await service.UpdateNowAsync();
        Assert.Empty(opened); Assert.Empty(launcher.Runs); Assert.Empty(stub.Requests);
    }

    [Fact]
    public void AFailureTheInstallerLeftBehindIsShownOnceWhenTheTrayStartsAgain()
    {
        // The installer stopped the tray, could not finish, started the installed tray again and wrote this file next to the tray state.
        var resultFile = Path.Combine(dir, UpdateService.ResultFileName);
        File.WriteAllText(resultFile, "failed:files-in-use\r\n");
        var (service, _, _, _) = Make();
        Assert.Equal("upd.err.interrupted", service.ErrorKey);
        Assert.False(File.Exists(resultFile), "read once");
        var (again, _, _, _) = Make();
        Assert.Null(again.ErrorKey);
        File.WriteAllText(resultFile, "ok");
        Assert.Null(Make().Service.ErrorKey);
    }

    [Fact]
    public async Task StartingAnInstallerForgetsAnOldFailureNote()
    {
        var resultFile = Path.Combine(dir, UpdateService.ResultFileName);
        var (service, launcher, _, _) = Make();
        await service.CheckAsync();
        File.WriteAllText(resultFile, "failed:files-in-use");
        await service.UpdateNowAsync();
        Assert.Single(launcher.Runs);
        Assert.False(File.Exists(resultFile));
    }

    [Fact]
    public async Task SwitchingBackToStableWhileAPreviewDownloadsNeverStartsThePreviewInstaller()
    {
        var gate = new TaskCompletionSource();
        var previewInstaller = Encoding.UTF8.GetBytes("preview installer");
        var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15"));
        var channel = "latest";
        var launcher = new UpdateFixtures.Launcher();
        var asked = new List<string>();
        var stub = new UpdateFixtures.Stub(r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes(UpdateFixtures.Sha(previewInstaller) + "  QuotaPilot-Setup-x64.exe\n"))
            : UpdateFixtures.Ok(previewInstaller));
        var held = new HoldingHandler(stub, gate.Task);
        SettingsModel? model = null;
        var service = new UpdateService(new AlertState(), statePath, () => channel, "0.9.14", () => InstallKind.WindowsInstaller,
            (c, ct) => { asked.Add(c); return Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))); }, new UpdateDownloader(() => held), launcher, () => 1000, tempRoot, null, "x64");
        model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { Language = "en", UpdateChannel = "latest" }, Path.Combine(dir, "tray-settings.json"), service);
        await service.CheckAsync();
        Assert.Equal("0.9.16-rc.1", service.Latest!.Version);

        var install = service.UpdateNowAsync();
        await held.FirstRequest;                       // the preview's download has started and is paused
        channel = "stable";
        var switched = model.SetUpdateChannelAsync("stable");
        Assert.False(switched.IsCompleted, "the new check waits for the old download to end");
        gate.SetResult();                              // let the paused download go on
        await Task.WhenAll(install, switched);

        Assert.Empty(launcher.Runs);                   // the preview installer never started
        Assert.Null(service.ErrorKey);                 // and it is not reported as a failure
        Assert.Equal(["latest", "stable"], asked);     // the stable channel was asked after the old work ended
        Assert.Equal("0.9.15", service.Latest!.Version);
        Assert.Equal(UpdatePhase.Idle, service.Phase);
        Assert.Empty(Directory.GetDirectories(tempRoot));
    }

    [Fact]
    public async Task WaitingForIdleNeverMissesTheEndOfARun()
    {
        // Many runs end at the moment someone starts waiting for them: every waiter must be released (a lost wake-up would hang here).
        for (var round = 0; round < 200; round++)
        {
            var (service, _, _, _) = Make();
            await service.CheckAsync();
            var run = Task.Run(() => service.UpdateNowAsync());
            var waiters = Enumerable.Range(0, 4).Select(_ => Task.Run(async () => { await Task.Yield(); await service.WhenIdleAsync(); })).ToArray();
            var all = Task.WhenAll(waiters.Append(run));
            Assert.Same(all, await Task.WhenAny(all, Task.Delay(TimeSpan.FromSeconds(10))));
            Assert.Equal(UpdatePhase.Idle, service.Phase);
        }
    }

    [Fact]
    public async Task AChannelChangeAfterTheInstallerStartedDoesNotCancelItAndTheNewCheckWaitsForIt()
    {
        var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15"));
        var channel = "latest";
        var entered = new TaskCompletionSource(); var release = new TaskCompletionSource();
        var launcher = new BlockingLauncher(entered, release.Task);
        var asked = new List<string>();
        var bytes = Encoding.UTF8.GetBytes("installer");
        var stub = new UpdateFixtures.Stub(r => r.RequestUri!.AbsolutePath.EndsWith("SHA256SUMS.txt")
            ? UpdateFixtures.Ok(Encoding.UTF8.GetBytes(UpdateFixtures.Sha(bytes) + "  QuotaPilot-Setup-x64.exe\n")) : UpdateFixtures.Ok(bytes));
        var service = new UpdateService(new AlertState(), statePath, () => channel, "0.9.14", () => InstallKind.WindowsInstaller,
            (c, ct) => { asked.Add(c); return Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))); }, new UpdateDownloader(() => stub), launcher, () => 1000, tempRoot, null, "x64");
        var model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { Language = "en", UpdateChannel = "latest" }, Path.Combine(dir, "tray-settings.json"), service);
        await service.CheckAsync();
        var install = service.UpdateNowAsync();
        await entered.Task;                                  // the installer is running
        channel = "stable";
        var switched = model.SetUpdateChannelAsync("stable");
        await Task.Delay(100);
        Assert.False(launcher.Cancelled, "a running installer is not cancelled by a channel change");
        Assert.False(switched.IsCompleted);
        release.SetResult();
        await Task.WhenAll(install, switched);
        Assert.Equal(1, launcher.Runs);
        Assert.Equal(["latest", "stable"], asked);
    }

    sealed class BlockingLauncher(TaskCompletionSource entered, Task release) : IInstallerLauncher
    {
        public int Runs; public bool Cancelled;
        public async Task<int?> RunAsync(string installerPath, IReadOnlyList<string> arguments, CancellationToken ct)
        {
            Runs++; entered.TrySetResult();
            await release;
            Cancelled = ct.IsCancellationRequested;
            return 0;
        }
    }

    /// <summary>Holds every request until released, so a download can be paused between its start and its end.</summary>
    sealed class HoldingHandler(HttpMessageHandler inner, Task gate) : DelegatingHandler(inner)
    {
        readonly TaskCompletionSource first = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task FirstRequest => first.Task;
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            first.TrySetResult();
            await gate;
            return await base.SendAsync(request, cancellationToken);
        }
    }

    [Fact]
    public void SweepRemovesOnlyOldUpdateFolders()
    {
        var old = Path.Combine(tempRoot, UpdateService.TempPrefix + Guid.NewGuid().ToString("N"));
        var young = Path.Combine(tempRoot, UpdateService.TempPrefix + Guid.NewGuid().ToString("N"));
        var other = Path.Combine(tempRoot, "something-else");
        var lookalike = Path.Combine(tempRoot, UpdateService.TempPrefix + "not-a-guid");
        foreach (var d in new[] { old, young, other, lookalike }) Directory.CreateDirectory(d);
        Directory.SetCreationTimeUtc(old, DateTime.UtcNow.AddHours(-1));
        Assert.Equal(1, UpdateService.SweepTemp(tempRoot, TimeSpan.FromMinutes(10)));
        Assert.False(Directory.Exists(old));
        Assert.True(Directory.Exists(young)); Assert.True(Directory.Exists(other)); Assert.True(Directory.Exists(lookalike));
    }

    [Fact]
    public async Task SettingsModelSwitchesTheChannelAndChecksAgain()
    {
        var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15"));
        var asked = new List<string>();
        SettingsModel? model = null;
        var service = new UpdateService(new AlertState(), statePath, () => model!.Tray.UpdateChannel, "0.9.14", () => InstallKind.Linux,
            (c, ct) => { asked.Add(c); return Task.FromResult(new UpdateResult(true, UpdateCheck.Parse(feed, c))); }, tempRoot: tempRoot);
        model = new SettingsModel(new FakeCli(), new FakeAutostart(), En, new TraySettings { Language = "en" }, Path.Combine(dir, "tray-settings.json"), service);
        await model.SetUpdateChannelAsync("latest");
        Assert.Equal(["latest"], asked);
        Assert.Equal("0.9.16-rc.1", model.Updates.Latest!.Version);
        Assert.Equal("latest", TraySettings.Load(Path.Combine(dir, "tray-settings.json")).UpdateChannel);
        await model.SetUpdateChannelAsync("nonsense");  // not a channel: back to stable
        Assert.Equal(["latest", "stable"], asked);
        Assert.Equal("0.9.15", model.Updates.Latest!.Version);
    }
}

public class UpdateStringsTests
{
    static readonly string[] Keys =
    [
        "upd.section", "upd.version", "upd.latest", "upd.lastChecked", "upd.channel", "upd.channel.stable", "upd.channel.latest", "upd.channelHelp", "upd.never", "upd.check",
        "upd.checking", "upd.now", "upd.upToDate", "upd.newer", "upd.noRelease", "upd.failed", "upd.devBuild", "upd.how.installer", "upd.how.zip", "upd.how.brew", "upd.how.macApp",
        "upd.how.prerelease", "upd.how.linux", "upd.copy", "upd.copied", "upd.downloading", "upd.verifying", "upd.installing", "upd.err.download", "upd.err.verify", "upd.err.nosums",
        "upd.err.start", "upd.err.interrupted", "upd.err.host", "upd.openPage", "update.body", "update.title",
    ];

    [Fact]
    public void EveryUpdateTextExistsInAllTenLanguages()
    {
        foreach (var lang in GeneratedStrings.LanguageCodes)
        {
            var table = Loc.Tables[lang];
            foreach (var key in Keys) Assert.True(table.TryGetValue(key, out var v) && v.Length > 0, $"{key} {lang}");
        }
        foreach (var lang in GeneratedStrings.LanguageCodes)
            foreach (var key in new[] { "upd.newer", "upd.downloading", "upd.installing" })
                Assert.Contains("{0}", Loc.Tables[lang][key]);
    }

    [Fact]
    public void WordingFollowsTheState()
    {
        var stable = UpdateCheck.Parse(UpdateFixtures.Release("v0.9.15"))!;
        UpdateSummary S(string current = "0.9.14", ReleaseInfo? latest = null, double checkedAt = 1, bool failed = false, InstallKind kind = InstallKind.WindowsInstaller) =>
            UpdateSummary.Make(current, "stable", latest, checkedAt, failed, kind);
        Assert.Equal(En["upd.never"], S(checkedAt: 0).Status(En));
        Assert.Equal(En["upd.failed"], S(failed: true).Status(En));
        Assert.Equal(En["upd.noRelease"], S().Status(En));
        Assert.Equal(En.Format("upd.newer", "0.9.15"), S(latest: stable).Status(En));
        Assert.Equal(En["upd.upToDate"], S("0.9.15", stable).Status(En));
        Assert.Equal(En["upd.devBuild"], S("0.0.0", stable).Status(En));
        Assert.Equal(En["upd.how.installer"], S(latest: stable).How(En));
        Assert.Equal(En["upd.how.zip"], S(latest: stable, kind: InstallKind.WindowsZip).How(En));
        Assert.Equal("brew upgrade dwagwd/quotapilot/quotapilot", S(latest: stable, kind: InstallKind.Homebrew).Command);
        Assert.Equal("立即更新", Zh["upd.now"]);
        Assert.NotEqual(Zh["upd.now"], Zh["card.refresh"]);
    }
}

/// <summary>PNGs of Settings → General with the Updates section in the states a person sees (screenshots/ or QUOTAPILOT_SCREENSHOT_DIR).</summary>
public class UpdateRenderTests
{
    static string OutDir()
    {
        var dir = Environment.GetEnvironmentVariable("QUOTAPILOT_SCREENSHOT_DIR") is { Length: > 0 } d ? d : Path.Combine(AppContext.BaseDirectory, "screenshots");
        Directory.CreateDirectory(dir);
        return dir;
    }

    [AvaloniaTheory]
    [InlineData("upto-date", "en")]
    [InlineData("installer-newer", "en")]
    [InlineData("installer-newer", "zh")]
    [InlineData("zip-newer", "en")]
    [InlineData("linux-newer-latest", "en")]
    [InlineData("failed", "en")]
    [InlineData("installing", "en")]
    public void RendersTheUpdatesSection(string scenario, string lang)
    {
        var loc = lang == "zh" ? Zh : En;
        var root = Path.Combine(Path.GetTempPath(), "qp-render-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        try
        {
            var kind = scenario.StartsWith("zip") ? InstallKind.WindowsZip : scenario.StartsWith("linux") ? InstallKind.Linux : InstallKind.WindowsInstaller;
            var channel = scenario.EndsWith("latest") ? "latest" : "stable";
            var current = scenario == "upto-date" ? "0.9.15" : "0.9.14";
            var feed = UpdateFixtures.Feed(UpdateFixtures.Release("v0.9.16-rc.1", prerelease: true), UpdateFixtures.Release("v0.9.15"));
            var state = new AlertState();
            var stub = new UpdateFixtures.Stub(_ => new HttpResponseMessage(HttpStatusCode.NotFound));
            var service = new UpdateService(state, null, () => channel, current, () => kind,
                (c, ct) => Task.FromResult(scenario == "failed" ? new UpdateResult(false, null) : new UpdateResult(true, UpdateCheck.Parse(feed, c))),
                new UpdateDownloader(() => stub), clock: () => new DateTimeOffset(2026, 12, 1, 9, 30, 0, TimeSpan.Zero).ToUnixTimeSeconds(), tempRoot: root, openUrl: _ => { }, arch: "x64");
            service.CheckAsync().GetAwaiter().GetResult();
            if (scenario == "installing") service.UpdateNowAsync().GetAwaiter().GetResult();  // the stub has no files: shows the download error
            var model = new SettingsModel(new FakeCli(), new FakeAutostart(), loc, new TraySettings { Language = lang == "zh" ? "zh-Hant" : "en", UpdateChannel = channel },
                Path.Combine(root, "tray-settings.json"), service);
            var window = new SettingsWindow(model, 0) { Height = 1000 };
            window.Show();
            var frame = window.CaptureRenderedFrame();
            Assert.NotNull(frame);
            var path = Path.Combine(OutDir(), $"settings-general-updates-{scenario}-{lang}.png");
            frame!.Save(path);
            Assert.True(new FileInfo(path).Length > 8000, "PNG looks blank: " + path);
            window.Close();
        }
        finally { try { Directory.Delete(root, true); } catch (IOException) { } }
    }
}
