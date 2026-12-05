using System.Text.Json;

namespace QuotaPilotTray.Core;

/// <summary>Where one thing was found: a path, how it was found (<c>chosen</c>, <c>home</c>, <c>App package</c>, ...) and, for data folders, how many log files it holds.</summary>
public sealed record FoundPlace(string Path, string Source, int? Files);

/// <summary>What <c>quotapilot doctor --json</c> reports for Codex and Claude Code. Null members mean "not found".</summary>
public sealed record DoctorInfo(FoundPlace? CodexProgram, FoundPlace? CodexData, FoundPlace? ClaudeData, IReadOnlyDictionary<string, string>? SourceStates = null)
{
    /// <summary>True when <c>doctor</c> says the provider's bridge is an older one that needs reconnecting (<c>bridgeUpdateRequired</c>).</summary>
    public bool BridgeNeedsUpdate(string provider) => SourceStates is not null && SourceStates.TryGetValue(provider, out var state) && state == "bridgeUpdateRequired";

    /// <summary>Parses the JSON; null when it is not a doctor report (older CLI without the command, error text).</summary>
    public static DoctorInfo? Parse(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object || !root.TryGetProperty("codex", out var codex) || !root.TryGetProperty("claude", out var claude)) return null;
            return new DoctorInfo(Place(codex, "program"), Place(codex, "data"), Place(claude, "data"), States(root));
        }
        catch (JsonException) { return null; }
    }

    static Dictionary<string, string> States(JsonElement root)
    {
        var states = new Dictionary<string, string>();
        if (root.TryGetProperty("usageSources", out var sources) && sources.ValueKind == JsonValueKind.Object)
            foreach (var source in sources.EnumerateObject())
                if (source.Value.ValueKind == JsonValueKind.Object && source.Value.TryGetProperty("state", out var state) && state.ValueKind == JsonValueKind.String)
                    states[source.Name] = state.GetString() ?? "";
        return states;
    }

    static FoundPlace? Place(JsonElement parent, string name)
    {
        if (parent.ValueKind != JsonValueKind.Object || !parent.TryGetProperty(name, out var section) || section.ValueKind != JsonValueKind.Object) return null;
        if (!section.TryGetProperty("found", out var f) || f.ValueKind != JsonValueKind.Object) return null;
        var path = f.TryGetProperty("path", out var p) && p.ValueKind == JsonValueKind.String ? p.GetString() : null;
        if (string.IsNullOrEmpty(path)) return null;
        var source = f.TryGetProperty("source", out var s) && s.ValueKind == JsonValueKind.String ? s.GetString() ?? "" : "";
        int? files = f.TryGetProperty("files", out var n) && n.ValueKind == JsonValueKind.Number && n.TryGetInt32(out var count) ? count : null;
        return new FoundPlace(path, source, files);
    }
}
