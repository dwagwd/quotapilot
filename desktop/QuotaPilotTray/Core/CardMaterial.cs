namespace QuotaPilotTray.Core;

/// <summary>
/// The card's system material on Windows, like the macOS card's HUD material (NSVisualEffectView): Acrylic (blur of what is behind) on Windows 11,
/// Mica where Acrylic is not available, and the solid dark card on Windows 10 and Linux. Over a material the card's own tint stays dark and
/// its text colors are brighter than on the solid card, so body text keeps at least 4.5:1 contrast (WCAG AA) whatever is behind the window,
/// light or dark desktop (<see cref="WorstContrast"/> checks it against white, black and grey backdrops).
/// </summary>
public static class CardMaterial
{
    // One dark tint (about 86% opaque) over the blurred backdrop; text colors chosen so the worst case still reads.
    public const string Tint = "#DB1E1E20", Text = "#F2F2F5", Muted = "#C4C4CC", Danger = "#FF8A8D", Warn = "#FFC24D", Ok = "#6FE39A";
    public const int TintAlpha = 0xDB;
    /// <summary>Windows 11 corner radius is 8 device-independent pixels; the card's own corners match it where the system rounds the window.</summary>
    public const double WindowCornerRadius = 8;
    /// <summary>Windows 11 starts at build 22000; earlier Windows and Linux keep the solid card.</summary>
    public static bool Supported(bool isWindows, int build) => isWindows && build >= 22000;

    public static bool Wanted =>
        Supported(OperatingSystem.IsWindows(), Environment.OSVersion.Version.Build) &&
        !string.Equals(Environment.GetEnvironmentVariable("QUOTAPILOT_TRAY_MATERIAL"), "off", StringComparison.OrdinalIgnoreCase);

    public static (byte R, byte G, byte B) Parse(string hex) =>
        (Convert.ToByte(hex.TrimStart('#')[^6..^4], 16), Convert.ToByte(hex.TrimStart('#')[^4..^2], 16), Convert.ToByte(hex.TrimStart('#')[^2..], 16));

    static double Lin(byte c) { var s = c / 255.0; return s <= 0.04045 ? s / 12.92 : Math.Pow((s + 0.055) / 1.055, 2.4); }
    public static double Luminance((byte R, byte G, byte B) c) => 0.2126 * Lin(c.R) + 0.7152 * Lin(c.G) + 0.0722 * Lin(c.B);

    public static double Ratio((byte R, byte G, byte B) a, (byte R, byte G, byte B) b)
    {
        var (hi, lo) = (Math.Max(Luminance(a), Luminance(b)), Math.Min(Luminance(a), Luminance(b)));
        return (hi + 0.05) / (lo + 0.05);
    }

    /// <summary>The tint composited over a backdrop colour (what the person actually sees behind the text).</summary>
    public static (byte R, byte G, byte B) Over((byte R, byte G, byte B) tint, double alpha, (byte R, byte G, byte B) backdrop) =>
        ((byte)Math.Round(tint.R * alpha + backdrop.R * (1 - alpha)), (byte)Math.Round(tint.G * alpha + backdrop.G * (1 - alpha)), (byte)Math.Round(tint.B * alpha + backdrop.B * (1 - alpha)));

    public static readonly (byte R, byte G, byte B)[] Backdrops = [(255, 255, 255), (0, 0, 0), (128, 128, 128), (200, 200, 255), (255, 230, 200)];

    /// <summary>The lowest contrast of a text colour on the tint over any of the test backdrops.</summary>
    public static double WorstContrast(string textHex, string tintHex = Tint)
    {
        var tint = Parse(tintHex);
        var alpha = Convert.ToInt32(tintHex.TrimStart('#')[..2], 16) / 255.0;
        var text = Parse(textHex);
        return Backdrops.Min(b => Ratio(text, Over(tint, alpha, b)));
    }
}
