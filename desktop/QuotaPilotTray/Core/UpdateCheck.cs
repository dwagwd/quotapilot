using System.Text.Json;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

public sealed record ReleaseInfo(string Version, string PageUrl);

/// <summary>Completed is true when GitHub answered with a readable body (even when there is nothing newer to show).</summary>
public sealed record UpdateResult(bool Completed, ReleaseInfo? Release);

/// <summary>
/// The daily "is there a newer QuotaPilot" check (on by default, as on macOS). It makes one HTTPS GET to the GitHub releases API and
/// nothing else; the answer is only compared and shown, never downloaded or installed.
/// </summary>
public static class UpdateCheck
{
    public const string LatestUrl = "https://api.github.com/repos/dwagwd/quotapilot/releases/latest";
    public const double Interval = 86400;

    static readonly Regex SafeVersion = new(@"^[0-9]+(\.[0-9]+){0,3}([-+][A-Za-z0-9.]{1,32})?$", RegexOptions.Compiled);

    /// <summary>Numeric dotted comparison; 0.10.0 is newer than 0.9.2. Anything after + or - is ignored (the macOS isNewer).</summary>
    public static bool IsNewer(string candidate, string current)
    {
        static int[] Parts(string v) => v.Split('+', '-')[0].Split('.').Select(p => int.TryParse(p, out var n) ? n : 0).ToArray();
        var a = Parts(candidate); var b = Parts(current);
        for (var i = 0; i < Math.Max(a.Length, b.Length); i++)
        {
            var x = i < a.Length ? a[i] : 0; var y = i < b.Length ? b[i] : 0;
            if (x != y) return x > y;
        }
        return false;
    }

    /// <summary>The latest published release from the API's JSON; null for drafts, prereleases, unsafe versions or a page outside github.com.</summary>
    public static ReleaseInfo? Parse(string json)
    {
        try
        {
            using var doc = JsonDocument.Parse(json);
            var o = doc.RootElement;
            if (o.ValueKind != JsonValueKind.Object) return null;
            if (o.TryGetProperty("draft", out var d) && d.ValueKind == JsonValueKind.True) return null;
            if (o.TryGetProperty("prerelease", out var p) && p.ValueKind == JsonValueKind.True) return null;
            var tag = o.TryGetProperty("tag_name", out var t) && t.ValueKind == JsonValueKind.String ? t.GetString() : null;
            var page = o.TryGetProperty("html_url", out var h) && h.ValueKind == JsonValueKind.String ? h.GetString() : null;
            if (tag is null || page is null) return null;
            var version = tag.StartsWith('v') ? tag[1..] : tag;
            if (!SafeVersion.IsMatch(version)) return null;
            if (!Uri.TryCreate(page, UriKind.Absolute, out var uri) || uri.Scheme != "https" || uri.Host != "github.com" ||
                !uri.AbsolutePath.StartsWith("/dwagwd/quotapilot/", StringComparison.Ordinal)) return null;
            return new ReleaseInfo(version, uri.AbsoluteUri);
        }
        catch (JsonException) { return null; }
    }

    /// <summary>A development build (0.0.0 or no readable version) never claims that a release is newer.</summary>
    public static bool CanCompare(string current) => SafeVersion.IsMatch(current) && current.Split('+', '-')[0].Split('.').Any(p => p != "0");

    public const long MaxResponseBytes = 1_000_000;

    public static async Task<UpdateResult> FetchLatestAsync(CancellationToken ct = default)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15), MaxResponseContentBufferSize = MaxResponseBytes };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("QuotaPilot-tray");
        http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        try
        {
            var text = await http.GetStringAsync(LatestUrl, ct).ConfigureAwait(false);
            return new UpdateResult(true, Parse(text));
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or OperationCanceledException) { return new UpdateResult(false, null); }
    }

    /// <summary>True when a check is due: setting on and a day since the last completed one (a stamp in the future, from clock skew, counts as due).</summary>
    public static bool Due(bool enabled, double lastCheck, double now) => enabled && (lastCheck > now || now - lastCheck >= Interval);

    /// <summary>After a failed request (offline, GitHub down) the next try is an hour later, not tomorrow.</summary>
    public const double RetryAfterFailure = 3600;
}
