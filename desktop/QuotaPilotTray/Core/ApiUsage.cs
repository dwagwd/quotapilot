using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace QuotaPilotTray.Core;

/// <summary>One provider's API usage numbers from <c>status --json</c> (<c>apiUsage.providers</c>). Numbers only: the tray never holds a key.</summary>
public sealed record ApiUsageLine(string Provider, string? Error, double? TodayCost, double? WeekCost);

/// <summary>What <c>quotapilot api-usage key status --json</c> reports: whether the system secret store exists and, per provider, whether a key is stored and its masked form.</summary>
public sealed record ApiKeyInfo(string Id, string Name, bool HasKey, string? Masked);
public sealed record ApiKeyStatus(bool StoreAvailable, bool Enabled, IReadOnlyList<ApiKeyInfo> Providers)
{
    public static ApiKeyStatus? Parse(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("providers", out var list) || list.ValueKind != JsonValueKind.Array) return null;
            var providers = new List<ApiKeyInfo>();
            foreach (var p in list.EnumerateArray())
            {
                if (p.ValueKind != JsonValueKind.Object || !p.TryGetProperty("id", out var id) || id.ValueKind != JsonValueKind.String) continue;
                string? S(string n) => p.TryGetProperty(n, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
                providers.Add(new ApiKeyInfo(id.GetString()!, S("name") ?? id.GetString()!, p.TryGetProperty("hasKey", out var h) && h.ValueKind == JsonValueKind.True, S("masked")));
            }
            bool B(string n) => root.TryGetProperty(n, out var v) && v.ValueKind == JsonValueKind.True;
            return new ApiKeyStatus(B("storeAvailable"), B("enabled"), providers);
        }
        catch (JsonException) { return null; }
    }
}

public static class ApiUsageFormat
{
    static string Money(double? v) => v is { } d ? "$" + d.ToString("0.00", CultureInfo.InvariantCulture) : "—";
    public static string Name(string provider) => provider switch { "openai" => "OpenAI", "anthropic" => "Anthropic", _ => provider };

    /// <summary><c>OpenAI $1.23 today · $8.90 7 d</c>, or the provider with a short reason when the read failed.</summary>
    public static string Line(ApiUsageLine l, Loc loc)
    {
        if (l.Error is { } e)
            return Name(l.Provider) + ": " + loc[e switch { "keyRejected" => "set.api.err.keyRejected", "network" or "rateLimited" => "set.api.err.network", _ => "set.api.err.other" }];
        return Name(l.Provider) + " " + Money(l.TodayCost) + " " + loc["set.api.today"] + " · " + Money(l.WeekCost) + " " + loc["set.api.days7"];
    }

    public static IReadOnlyList<ApiUsageLine> ParseStatus(JsonElement root)
    {
        var result = new List<ApiUsageLine>();
        if (!root.TryGetProperty("apiUsage", out var api) || api.ValueKind != JsonValueKind.Object || !api.TryGetProperty("providers", out var list) || list.ValueKind != JsonValueKind.Array) return result;
        foreach (var p in list.EnumerateArray())
        {
            if (p.ValueKind != JsonValueKind.Object || !p.TryGetProperty("provider", out var id) || id.ValueKind != JsonValueKind.String) continue;
            string? error = p.TryGetProperty("error", out var e) && e.ValueKind == JsonValueKind.String ? e.GetString() : null;
            double? Cost(string window) => p.TryGetProperty(window, out var w) && w.ValueKind == JsonValueKind.Object && w.TryGetProperty("costUSD", out var c) && c.ValueKind == JsonValueKind.Number ? c.GetDouble() : null;
            result.Add(new ApiUsageLine(id.GetString()!, error, Cost("today"), Cost("last7Days")));
        }
        return result;
    }
}

/// <summary>Removes key material from text that may be shown: the key just typed and anything shaped like an API key.</summary>
public static class KeyRedactor
{
    static readonly Regex Shaped = new(@"(sk|sk-ant|sk-admin|sk-proj)[-_][A-Za-z0-9_-]{8,}|[A-Za-z0-9_-]{32,}", RegexOptions.Compiled);

    public static string Clean(string? text, string? typedKey = null)
    {
        var result = text ?? "";
        if (!string.IsNullOrEmpty(typedKey) && typedKey.Trim().Length >= 8) result = result.Replace(typedKey.Trim(), "[redacted]", StringComparison.Ordinal);
        return Shaped.Replace(result, "[redacted]");
    }
}
