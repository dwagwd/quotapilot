using System.Text.Json;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

public sealed record ReleaseInfo(string Version, string PageUrl);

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
            if (!Uri.TryCreate(page, UriKind.Absolute, out var uri) || uri.Scheme != "https" || uri.Host != "github.com") return null;
            return new ReleaseInfo(version, page);
        }
        catch (JsonException) { return null; }
    }

    public static async Task<ReleaseInfo?> FetchLatestAsync(CancellationToken ct = default)
    {
        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        http.DefaultRequestHeaders.UserAgent.ParseAdd("QuotaPilot-tray");
        http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        try { return Parse(await http.GetStringAsync(LatestUrl, ct).ConfigureAwait(false)); }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or OperationCanceledException) { return null; }
    }

    /// <summary>True when a check is due (setting on and a day since the last one).</summary>
    public static bool Due(bool enabled, double lastCheck, double now) => enabled && now - lastCheck >= Interval;
}
