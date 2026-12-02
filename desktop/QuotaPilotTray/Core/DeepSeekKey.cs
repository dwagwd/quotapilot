using System.Text.Json;

namespace QuotaPilotTray.Core;

/// <summary>What <c>quotapilot deepseek key status --json</c> reports: whether the system secret store exists, whether a key is stored and its masked form. Never the key.</summary>
public sealed record DeepSeekKeyStatus(bool StoreAvailable, bool HasKey, string? Masked)
{
    public static DeepSeekKeyStatus? Parse(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var r = doc.RootElement;
            if (r.ValueKind != JsonValueKind.Object || !r.TryGetProperty("hasKey", out _)) return null;
            bool B(string n) => r.TryGetProperty(n, out var v) && v.ValueKind == JsonValueKind.True;
            var masked = r.TryGetProperty("masked", out var m) && m.ValueKind == JsonValueKind.String ? m.GetString() : null;
            return new DeepSeekKeyStatus(B("storeAvailable"), B("hasKey"), masked);
        }
        catch (JsonException) { return null; }
    }
}
