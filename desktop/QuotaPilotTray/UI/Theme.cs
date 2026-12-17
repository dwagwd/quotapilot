using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>Fluent base theme plus QuotaPilot's own colors for light and dark (a translucent dark card like the macOS HUD card); the system theme decides which one is used.</summary>
public static class Theme
{
    const string LightOk = "#2E9E5B";
    const string LightWarn = "#D98A00";
    const string LightDanger = "#D13438";
    const string LightUnknown = "#9A9AA2";

    public static Color LightSeverityColor(Severity severity) => Color.Parse(severity switch
    {
        Severity.Ok => LightOk,
        Severity.Warning => LightWarn,
        Severity.Critical => LightDanger,
        _ => LightUnknown,
    });

    public static void Apply(Application app)
    {
        app.Styles.Add(new FluentTheme());
        app.RequestedThemeVariant = ThemeVariant.Default;
        app.Resources["QpCardRadius"] = new CornerRadius(14);   // the card's corners; a system material uses the window's own (CardWindow.ApplyPalette)
        app.Resources.ThemeDictionaries[ThemeVariant.Light] = Palette("#FAF7F7F9", "#1F000000", "#1C1C1E", "#6B6B73", "#DCDCE0", "#8E8E93", LightOk, LightWarn, LightDanger, LightUnknown, "#F4F4F7", "#FFFFFF", "#B8B8C0");
        app.Resources.ThemeDictionaries[ThemeVariant.Dark] = Palette("#FC1E1E20", "#33FFFFFF", "#F2F2F5", "#9B9BA4", "#46464B", "#A1A1A8", "#3DBE73", "#F0A429", "#F4585C", "#7C7C85", "#1E1E20", "#2B2B2F", "#5A5A60");
    }

    static ResourceDictionary Palette(string bg, string border, string text, string muted, string track, string fill, string ok, string warn, string danger, string unknown, string winBg, string field, string fieldBorder)
    {
        static SolidColorBrush B(string hex) => new(Color.Parse(hex));
        return new ResourceDictionary
        {
            ["QpBg"] = B(bg), ["QpBorder"] = B(border), ["QpText"] = B(text), ["QpMuted"] = B(muted), ["QpTrack"] = B(track), ["QpFill"] = B(fill),
            ["QpOk"] = B(ok), ["QpWarn"] = B(warn), ["QpDanger"] = B(danger), ["QpUnknown"] = B(unknown), ["QpWinBg"] = B(winBg), ["QpField"] = B(field), ["QpFieldBorder"] = B(fieldBorder),
        };
    }
}
