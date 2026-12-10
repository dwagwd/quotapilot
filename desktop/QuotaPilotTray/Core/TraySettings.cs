using System.Text.Json;
using System.Text.Json.Serialization;

namespace QuotaPilotTray.Core;

/// <summary>
/// Settings that belong to the tray app alone (language, refresh interval, energy saver). They live in one small JSON file under
/// LocalApplicationData/QuotaPilot. Everything the CLI also uses stays in the CLI and is changed through <see cref="ICliConfig"/>.
/// </summary>
public sealed record TraySettings
{
    public const string FollowSystem = "system";
    public static readonly string[] Languages = [FollowSystem, "en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"];
    public static readonly string[] Units = ["seconds", "minutes", "hours"];
    public static readonly TimeSpan MinInterval = TimeSpan.FromSeconds(30);
    public static readonly TimeSpan MaxInterval = TimeSpan.FromHours(24);
    /// <summary>Energy saver refreshes at most every 120 s, as on macOS.</summary>
    public static readonly TimeSpan EnergySaverInterval = TimeSpan.FromSeconds(120);

    public string Language { get; init; } = FollowSystem;
    public int RefreshValue { get; init; } = 1;
    public string RefreshUnit { get; init; } = "minutes";
    public bool EnergySaver { get; init; }

    // Card window (macOS: "Always on top", position, collapsed) and display-only card options.
    /// <summary>Quota alerts (macOS default: off). Update checks (macOS default: on).</summary>
    public bool QuotaAlerts { get; init; }
    public bool UpdateChecks { get; init; } = true;
    /// <summary>"Install updates automatically": off by default; only the Windows installer copy ever installs by itself.</summary>
    public bool AutoUpdate { get; init; }
    /// <summary>stable (default) or latest (also pre-releases). The CLI keeps its own value (<c>quotapilot config update-channel</c>).</summary>
    public string UpdateChannel { get; init; } = UpdateChannels.Stable;
    public bool AlwaysOnTop { get; init; } = true;
    public bool Collapsed { get; init; }
    /// <summary>Last card position in screen pixels; null until the card was moved.</summary>
    public int? CardX { get; init; }
    public int? CardY { get; init; }
    public string CardStyle { get; init; } = "bars";
    public bool MultipleQuotas { get; init; }
    public string[] WindowIds { get; init; } = [];
    public string QuotaSort { get; init; } = "detected";
    /// <summary>"Windows per agent": <c>all</c> (default) or <c>tightest</c>; an unknown stored value reads as <c>all</c>.</summary>
    public string WindowsPerAgent { get; init; } = WindowsPerAgentMode.All;
    public string PinnedProvider { get; init; } = "";
    public bool CustomColors { get; init; }
    /// <summary>System readings shown on the card (none by default) and the temperature unit, as on macOS.</summary>
    public string[] SystemFields { get; init; } = [];
    public bool Fahrenheit { get; init; }
    /// <summary>The person agreed to "Connect detected agents automatically" (off until they tick it; it changes other tools' settings files).</summary>
    public bool AutoConnectConsent { get; init; }
    public string TextColor { get; init; } = CardOptions.DefaultText;
    public string BackgroundColor { get; init; } = CardOptions.DefaultBackground;

    // The quota companion "Pilot" (0.10.0). Off for everyone who had the tray before it (a missing value reads as off); a new install is offered it once.
    /// <summary>"Show Pilot on the desktop".</summary>
    public bool CompanionEnabled { get; init; }
    /// <summary>"small", "medium" (default) or "large"; anything else reads as medium.</summary>
    public string CompanionSize { get; init; } = CompanionSizes.Default;
    /// <summary>"Keep Pilot on top": on unless turned off.</summary>
    public bool CompanionOnTop { get; init; } = true;
    /// <summary>"Offer a share image on reset": on unless turned off. Nothing is copied, saved or uploaded without a click.</summary>
    public bool CompanionShareOnReset { get; init; } = true;
    /// <summary>The first-run offer was made (once).</summary>
    public bool CompanionOffered { get; init; }
    /// <summary>One remembered spot per screen: key -> [x, y, last used] (pixels relative to the screen's working area).</summary>
    public Dictionary<string, double[]> CompanionPositions { get; init; } = NoPositions;
    /// <summary>The one empty table every default shares (records compare a dictionary by reference, so two default settings stay equal); nothing ever changes it.</summary>
    static readonly Dictionary<string, double[]> NoPositions = new();
    public string? CompanionLastScreen { get; init; }

    [JsonIgnore] public TimeSpan Interval => ToInterval(RefreshValue, RefreshUnit) ?? TimeSpan.FromSeconds(60);
    [JsonIgnore] public TimeSpan EffectiveInterval => EnergySaver && Interval < EnergySaverInterval ? EnergySaverInterval : Interval;

    public static string DefaultPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "QuotaPilot", "tray-settings.json");

    static TimeSpan? ToInterval(int value, string unit)
    {
        if (value <= 0) return null;
        var span = unit switch
        {
            "seconds" => TimeSpan.FromSeconds((double)value),
            "minutes" => TimeSpan.FromMinutes((double)value),
            "hours" => TimeSpan.FromHours((double)value),
            _ => (TimeSpan?)null,
        };
        return span is { } s && s >= MinInterval && s <= MaxInterval ? s : null;
    }

    /// <summary>A whole number in a known unit with a total between 30 seconds and 24 hours (the macOS rule: whole number inside the allowed range).</summary>
    public static bool TryParseInterval(string? text, string unit, out int value)
    {
        value = 0;
        if (!int.TryParse(text?.Trim(), System.Globalization.NumberStyles.None, System.Globalization.CultureInfo.InvariantCulture, out var v)) return false;
        if (ToInterval(v, unit) is null) return false;
        value = v;
        return true;
    }

    /// <summary>Settings are replaced by defaults when the file is missing, unreadable or has invalid values, field by field.</summary>
    public static TraySettings Load(string? path = null)
    {
        try
        {
            path ??= DefaultPath;
            if (!File.Exists(path)) return new TraySettings();
            // A card position outside the int range must not reset the whole file: drop just those two values first.
            var node = System.Text.Json.Nodes.JsonNode.Parse(File.ReadAllText(path)) as System.Text.Json.Nodes.JsonObject;
            if (node is null) return new TraySettings();
            foreach (var key in new[] { nameof(CardX), nameof(CardY) })
                if (node[key] is { } v && !(v is System.Text.Json.Nodes.JsonValue jv && jv.TryGetValue<int>(out _))) node.Remove(key);
            var raw = node.Deserialize<TraySettings>() ?? new TraySettings();
            return raw.Sanitized();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException or NotSupportedException)
        {
            return new TraySettings();
        }
    }

    /// <summary>Known system fields without repeats; the shared empty array when none (records compare arrays by reference).</summary>
    static string[] KnownFields(string[]? fields)
    {
        // Only Linux can have a readable temperature; elsewhere the option is hidden and could never be switched off again.
        var known = (fields ?? []).Where(f => Array.IndexOf(SystemLine.Fields, f) >= 0 && (f != "temperature" || OperatingSystem.IsLinux())).Distinct().ToArray();
        return known.Length == 0 ? [] : known;
    }

    TraySettings Sanitized()
    {
        var language = Languages.Contains(Language) ? Language : FollowSystem;
        var intervalOk = ToInterval(RefreshValue, RefreshUnit) is not null;
        return this with
        {
            Language = language,
            RefreshValue = intervalOk ? RefreshValue : 1,
            RefreshUnit = intervalOk ? RefreshUnit : "minutes",
            CardX = CardX is not null && CardY is not null && Math.Abs((long)CardX) < 100000 && Math.Abs((long)CardY) < 100000 ? CardX : null,
            CardY = CardX is not null && CardY is not null && Math.Abs((long)CardX) < 100000 && Math.Abs((long)CardY) < 100000 ? CardY : null,
            UpdateChannel = UpdateChannels.Normalize(UpdateChannel),
            CardStyle = CardOptions.Styles.Contains(CardStyle) ? CardStyle : "bars",
            WindowIds = (WindowIds ?? []).Where(id => !string.IsNullOrWhiteSpace(id)).Distinct().Take(64).ToArray(),
            SystemFields = KnownFields(SystemFields),
            QuotaSort = CardOptions.Sorts.Contains(QuotaSort) ? QuotaSort : "detected",
            WindowsPerAgent = WindowsPerAgentMode.Normalize(WindowsPerAgent),
            PinnedProvider = CardOptions.Pins.Contains(PinnedProvider) ? PinnedProvider : "",
            TextColor = CardOptions.TryParseColor(TextColor, out _) ? TextColor.ToUpperInvariant() : CardOptions.DefaultText,
            BackgroundColor = CardOptions.TryParseColor(BackgroundColor, out _) ? BackgroundColor.ToUpperInvariant() : CardOptions.DefaultBackground,
            CompanionSize = CompanionSizes.Normalize(CompanionSize),
            CompanionPositions = CompanionPlacement.Sanitize(CompanionPositions) is { Count: > 0 } spots ? spots : NoPositions,
            CompanionLastScreen = string.IsNullOrEmpty(CompanionLastScreen) ? null : CompanionLastScreen,
        };
    }

    /// <summary>Writes the file through a temporary file so a crash cannot leave half a file. Returns false when the disk refuses.</summary>
    public bool Save(string? path = null)
    {
        try
        {
            path ??= DefaultPath;
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var temp = path + ".tmp";
            File.WriteAllText(temp, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
            File.Move(temp, path, overwrite: true);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>The strings for this language setting; "system" follows the operating system (or QUOTAPILOT_TRAY_LANG).</summary>
    public Loc ToLoc() => Language == FollowSystem ? Loc.FromSystem() : new Loc(Language);
}
