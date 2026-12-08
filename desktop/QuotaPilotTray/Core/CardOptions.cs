using System.Globalization;

namespace QuotaPilotTray.Core;

/// <summary>The display-only card choices (the same ones the macOS Settings → Card tab has), read from <see cref="TraySettings"/>.</summary>
public sealed record CardOptions
{
    public static readonly string[] Styles = ["detailed", "compact", "bars"];
    public static readonly string[] Sorts = ["detected", "mostUsed", "resetSoonest", "name"];
    /// <summary>Providers that can be pinned first; "" means no pin (the macOS list).</summary>
    public static readonly string[] Pins = ["", "codex", "claude", "antigravity", "cursor"];
    public const string DefaultText = "#F0F0F5", DefaultBackground = "#1C1E24";

    public string Style { get; init; } = "bars";
    public bool Multiple { get; init; }
    /// <summary>Ticked quota windows (ids); empty shows every window, as on macOS.</summary>
    public IReadOnlyList<string> WindowIds { get; init; } = [];
    /// <summary>"all" (every window of an agent) or "tightest" (one window per agent, see <see cref="WindowsPerAgentMode"/>).</summary>
    public string WindowsPerAgent { get; init; } = WindowsPerAgentMode.All;
    public string Sort { get; init; } = "detected";
    public string Pinned { get; init; } = "";
    public bool CustomColors { get; init; }
    public string TextColor { get; init; } = DefaultText;
    public string BackgroundColor { get; init; } = DefaultBackground;
    public bool Collapsed { get; init; }
    public IReadOnlyList<string> SystemFields { get; init; } = [];
    public bool Fahrenheit { get; init; }

    public static CardOptions From(TraySettings s) => new()
    {
        Style = s.CardStyle, Multiple = s.MultipleQuotas, WindowIds = s.WindowIds, Sort = s.QuotaSort, WindowsPerAgent = WindowsPerAgentMode.Normalize(s.WindowsPerAgent), Pinned = s.PinnedProvider,
        SystemFields = s.SystemFields, Fahrenheit = s.Fahrenheit, CustomColors = s.CustomColors, TextColor = s.TextColor, BackgroundColor = s.BackgroundColor, Collapsed = s.Collapsed,
    };

    /// <summary>Width of the card in device-independent pixels (macOS: compact is wider than detailed and bars; collapsed is a short title row).</summary>
    public double Width => Collapsed ? 230 : Style == "compact" ? 360 : 320;

    public static bool TryParseColor(string? text, out (byte R, byte G, byte B) rgb)
    {
        rgb = default;
        if (text is not { Length: 7 } || text[0] != '#') return false;
        if (!int.TryParse(text.AsSpan(1), NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out var v)) return false;
        rgb = ((byte)(v >> 16), (byte)(v >> 8), (byte)v);
        return true;
    }
}
