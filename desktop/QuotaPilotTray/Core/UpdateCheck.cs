using System.Text.Json;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

public sealed record ReleaseAsset(string Name, string Url, long Size, string? Sha256);

/// <summary>One GitHub release the channel may offer. Mirrors <c>ReleaseInfo</c> in UsageCore (Swift).</summary>
public sealed record ReleaseInfo(string Tag, string Version, bool Prerelease, string PageUrl, IReadOnlyList<ReleaseAsset> Assets, string? PublishedAt = null, string? Notes = null)
{
    public ReleaseAsset? Asset(string name) => Assets.FirstOrDefault(a => a.Name == name);
}

/// <summary>Completed is true when GitHub answered with a readable body (even when there is nothing newer to show).</summary>
public sealed record UpdateResult(bool Completed, ReleaseInfo? Release);

/// <summary>Stable (default, <c>prerelease=false</c>) or Latest (also pre-releases). The same two words the CLI and the macOS app store.</summary>
public static class UpdateChannels
{
    public const string Stable = "stable", Latest = "latest";
    public static readonly string[] All = [Stable, Latest];
    public static string Normalize(string? value) => value is not null && All.Contains(value.Trim().ToLowerInvariant()) ? value.Trim().ToLowerInvariant() : Stable;
    public static bool IsValid(string? value) => value is not null && All.Contains(value.Trim().ToLowerInvariant());
}

/// <summary>
/// The "is there a newer QuotaPilot" check (on by default, as on macOS). It makes one HTTPS GET to the GitHub releases list
/// (<see cref="ReleasesUrl"/>) and nothing else; the channel decides which of the releases count.
/// </summary>
public static class UpdateCheck
{
    public const string ReleasesUrl = "https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30";
    public const double Interval = 86400;
    public const long MaxResponseBytes = 2_000_000;

    static readonly Regex SafeVersion = new(@"^[0-9]+(\.[0-9]+){0,3}([-+][A-Za-z0-9.]{1,32})?$", RegexOptions.Compiled);
    static readonly Regex SafeName = new(@"^[A-Za-z0-9][A-Za-z0-9._-]*$", RegexOptions.Compiled);
    static readonly Regex Hex64 = new(@"^[0-9a-f]{64}$", RegexOptions.Compiled);

    /// <summary>
    /// SemVer 2 order, the same as <c>UpdateVersion.compare</c> in Swift: numeric dotted core (0.10.0 is newer than 0.9.2); a pre-release
    /// (0.9.15-rc.1) is older than its release; identifiers compare as numbers when both are numeric, else as text; a shorter list is older;
    /// +build is ignored. Returns -1, 0 or 1.
    /// </summary>
    public static int Compare(string a, string b)
    {
        var (coreA, preA) = Split(a); var (coreB, preB) = Split(b);
        for (var i = 0; i < Math.Max(coreA.Length, coreB.Length); i++)
        {
            var x = i < coreA.Length ? coreA[i] : 0; var y = i < coreB.Length ? coreB[i] : 0;
            if (x != y) return x < y ? -1 : 1;
        }
        if (preA is null && preB is null) return 0;
        if (preA is null) return 1;
        if (preB is null) return -1;
        for (var i = 0; i < Math.Max(preA.Length, preB.Length); i++)
        {
            if (i >= preA.Length) return -1;
            if (i >= preB.Length) return 1;
            var p = preA[i]; var q = preB[i];
            var pn = long.TryParse(p, System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var m);
            var qn = long.TryParse(q, System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var n);
            if (pn && qn) { if (m != n) return m < n ? -1 : 1; continue; }
            if (pn) return -1;
            if (qn) return 1;
            var c = string.CompareOrdinal(p, q);
            if (c != 0) return c < 0 ? -1 : 1;
        }
        return 0;
    }

    static (int[] Core, string[]? Pre) Split(string version)
    {
        var noBuild = version.Split('+')[0];
        var dash = noBuild.IndexOf('-');
        var core = (dash < 0 ? noBuild : noBuild[..dash]).Split('.', StringSplitOptions.RemoveEmptyEntries).Select(p => int.TryParse(p, out var n) ? n : 0).ToArray();
        return (core, dash < 0 ? null : noBuild[(dash + 1)..].Split('.'));
    }

    public static bool IsNewer(string candidate, string current) => Compare(candidate, current) > 0;

    /// <summary>A development build (0.0.0 or no readable version) never claims that a release is newer.</summary>
    public static bool CanCompare(string current) => SafeVersion.IsMatch(current) && Split(current).Core.Any(p => p != 0);

    /// <summary>The newest release the channel allows from the API's JSON (a list, or one release object); null for nothing, drafts, unsafe tags or pages outside the repository (old or new name).</summary>
    public static ReleaseInfo? Parse(string json, string channel = UpdateChannels.Stable) => Newest(ParseAll(json), channel);

    public static ReleaseInfo? Newest(IEnumerable<ReleaseInfo> releases, string channel)
    {
        var latest = UpdateChannels.Normalize(channel) == UpdateChannels.Latest;
        ReleaseInfo? best = null;
        foreach (var r in releases)
        {
            if (r.Prerelease && !latest) continue;
            if (best is null || IsNewer(r.Version, best.Version)) best = r;
        }
        return best;
    }

    /// <summary>Every non-draft release with a safe tag; assets with an unsafe name or link are dropped, not the release.</summary>
    public static List<ReleaseInfo> ParseAll(string json)
    {
        var result = new List<ReleaseInfo>();
        try
        {
            if (json.Length > MaxResponseBytes) return result;
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind == JsonValueKind.Array) { foreach (var e in root.EnumerateArray()) if (One(e) is { } r) result.Add(r); }
            else if (root.ValueKind == JsonValueKind.Object && One(root) is { } single) result.Add(single);
        }
        catch (JsonException) { }
        return result;
    }

    static ReleaseInfo? One(JsonElement o)
    {
        if (o.ValueKind != JsonValueKind.Object) return null;
        if (Flag(o, "draft")) return null;
        var tag = Str(o, "tag_name"); var page = Str(o, "html_url");
        if (tag is null || page is null) return null;
        var version = tag.StartsWith('v') ? tag[1..] : tag;
        if (!SafeVersion.IsMatch(version)) return null;
        if (!Uri.TryCreate(page, UriKind.Absolute, out var uri) || uri.Scheme != "https" || uri.Host != "github.com" ||
            !DownloadPolicy.IsRepositoryPath(uri.AbsolutePath)) return null;
        var assets = new List<ReleaseAsset>();
        if (o.TryGetProperty("assets", out var list) && list.ValueKind == JsonValueKind.Array)
            foreach (var a in list.EnumerateArray())
            {
                var name = Str(a, "name"); var link = Str(a, "browser_download_url");
                if (name is null || link is null || name.Length > 128 || name.Contains("..") || !SafeName.IsMatch(name)) continue;
                if (!DownloadPolicy.IsReleaseLink(link, tag) || !link.EndsWith("/" + name, StringComparison.Ordinal)) continue;
                var digest = Str(a, "digest");
                var hex = digest is not null && digest.StartsWith("sha256:", StringComparison.Ordinal) ? digest[7..].ToLowerInvariant() : null;
                var size = a.TryGetProperty("size", out var s) && s.ValueKind == JsonValueKind.Number && s.TryGetInt64(out var n) ? n : 0;
                assets.Add(new ReleaseAsset(name, link, size, hex is not null && Hex64.IsMatch(hex) ? hex : null));
            }
        return new ReleaseInfo(tag, version, Flag(o, "prerelease"), uri.AbsoluteUri, assets, Str(o, "published_at"), ReleaseNotes.Summary(Str(o, "body")));
    }

    static bool Flag(JsonElement o, string name) => o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.True;
    static string? Str(JsonElement o, string name) => o.ValueKind == JsonValueKind.Object && o.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    /// <summary>One request. A null handler uses the system's; tests pass a stub.</summary>
    public static async Task<UpdateResult> FetchAsync(string channel, HttpMessageHandler? handler = null, CancellationToken ct = default)
    {
        using var http = handler is null ? new HttpClient() : new HttpClient(handler, disposeHandler: false);
        http.Timeout = TimeSpan.FromSeconds(15);
        http.MaxResponseContentBufferSize = MaxResponseBytes;
        http.DefaultRequestHeaders.UserAgent.ParseAdd("QuotaPilot-tray");
        http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        try
        {
            var text = await http.GetStringAsync(ReleasesUrl, ct).ConfigureAwait(false);
            // A body that is not JSON (a proxy's error page) is a failed check, not "nothing newer".
            using (JsonDocument.Parse(text)) { }
            return new UpdateResult(true, Parse(text, channel));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or OperationCanceledException or JsonException) { return new UpdateResult(false, null); }
    }

    /// <summary>True when a check is due: setting on and a day since the last completed one (a stamp in the future, from clock skew, counts as due).</summary>
    public static bool Due(bool enabled, double lastCheck, double now) => enabled && (lastCheck > now || now - lastCheck >= Interval);

    /// <summary>After a failed request (offline, GitHub down) the next try is an hour later, not tomorrow.</summary>
    public const double RetryAfterFailure = 3600;
}

/// <summary>Where release files may come from: https only, on GitHub's own hosts. Applied to the first request and to every redirect hop.</summary>
public static class DownloadPolicy
{
    const string AssetHostSuffix = ".githubusercontent.com";

    /// <summary>
    /// The repository before and after its rename. GitHub redirects requests for the old name but answers with links under the new one,
    /// so an app that knows only one name stops seeing releases on the day of the rename. The same list as in Swift.
    /// </summary>
    public static readonly string[] RepositoryPaths = ["/dwagwd/quotapilot/", "/dwagwd/coderation/"];

    public static bool IsRepositoryPath(string path, string below = "") => RepositoryPaths.Any(r => path.StartsWith(r + below, StringComparison.Ordinal));

    public static bool IsGitHubHost(string? host)
    {
        if (string.IsNullOrEmpty(host)) return false;
        host = host.ToLowerInvariant();
        return host == "github.com" || (host.EndsWith(AssetHostSuffix, StringComparison.Ordinal) && host.Length > AssetHostSuffix.Length);
    }

    /// <summary>https, a GitHub host, no user name or password, default port.</summary>
    public static bool IsAllowed(Uri uri) => uri.Scheme == Uri.UriSchemeHttps && IsGitHubHost(uri.Host) && string.IsNullOrEmpty(uri.UserInfo) && uri.IsDefaultPort;

    /// <summary>The first link of a download is a github.com release link of this tag; only redirects may go to the asset hosts.</summary>
    public static bool IsReleaseLink(string url, string tag) =>
        Uri.TryCreate(url, UriKind.Absolute, out var u) && IsAllowed(u) && u.Host.Equals("github.com", StringComparison.OrdinalIgnoreCase)
        && IsRepositoryPath(u.AbsolutePath, $"releases/download/{tag}/");
}
