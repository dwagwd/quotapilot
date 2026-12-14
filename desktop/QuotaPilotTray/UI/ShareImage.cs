using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>The share image (the layout of the macOS <c>CompanionShareRenderer</c>, in y-down coordinates): Pilot in the matching pose on a round plate of its accent colour, the headline, the tag
/// pill, the wordmark and the repository address, on a quiet background, light or dark. It draws only <see cref="CompanionShareContent"/> strings, so the privacy of the picture is the privacy of that model.</summary>
public sealed class ShareImageControl : Control
{
    readonly CompanionShareContent content;
    readonly CompanionAppearance appearance;
    readonly CompanionShareFormat format;

    public ShareImageControl(CompanionShareContent content, CompanionAppearance appearance, CompanionShareFormat format)
    {
        this.content = content; this.appearance = appearance; this.format = format;
        Width = CompanionShareFormats.Width(format);
        Height = CompanionShareFormats.Height(format);
    }

    static Color Hex(uint hex) => Color.FromRgb((byte)((hex >> 16) & 0xFF), (byte)((hex >> 8) & 0xFF), (byte)(hex & 0xFF));
    static Color WithAlpha(Color c, double alpha) => Color.FromArgb((byte)Math.Clamp((int)Math.Round(alpha * 255), 0, 255), c.R, c.G, c.B);
    static IBrush Solid(Color c) => new SolidColorBrush(c);
    static byte Channel(double v) => (byte)Math.Clamp((int)Math.Round(v * 255, MidpointRounding.AwayFromZero), 0, 255);

    static FormattedText Make(string text, double size, bool bold, IBrush brush, double width = 0, int maxLines = 0, TextAlignment align = TextAlignment.Left)
    {
        var typeface = new Typeface(FontFamily.Default, FontStyle.Normal, bold ? FontWeight.Bold : FontWeight.Normal);
        var formatted = new FormattedText(text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, typeface, size, brush);
        if (width > 0) formatted.MaxTextWidth = width;
        if (maxLines > 0) formatted.MaxLineCount = maxLines;
        formatted.TextAlignment = align;
        return formatted;
    }

    /// <summary>Wrapped text that shrinks (down to <paramref name="minSize"/>) until it fits <paramref name="maxLines"/>; a longer text ends in an ellipsis at the smallest size. A text with few
    /// spaces (Chinese, Japanese) is shrunk to a single line when it can be. (The macOS orphan-word fix is not ported.)</summary>
    static FormattedText Fit(string text, double maxSize, double minSize, int maxLines, IBrush brush, double width, TextAlignment align)
    {
        var spaced = text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length >= 3;
        var size = maxSize;
        while (true)
        {
            var probe = Make(text, size, true, brush, width, maxLines + 1, align);
            var one = Make("Ag", size, true, brush).Height;
            var lines = one > 0 ? (int)Math.Round(probe.Height / one) : 1;
            if ((lines <= maxLines && (lines == 1 || spaced)) || size <= minSize)
            {
                var result = Make(text, size, true, brush, width, maxLines, align);
                if (lines > maxLines) result.Trimming = TextTrimming.CharacterEllipsis;
                return result;
            }
            size -= 2;
        }
    }

    public override void Render(DrawingContext context)
    {
        var wide = format == CompanionShareFormat.Wide;
        var dark = appearance == CompanionAppearance.Dark;
        double w = CompanionShareFormats.Width(format), h = CompanionShareFormats.Height(format);
        var primary = Solid(Hex(dark ? 0xF2F2F7u : 0x1C1C1Eu));
        var secondary = Solid(Hex(dark ? 0xAEAEB2u : 0x636366u));
        context.DrawRectangle(Solid(Hex(dark ? 0x1C1C1Eu : 0xF5F5F7u)), null, new Rect(0, 0, w, h), 0, 0);

        var rgba = CompanionPalette.Color(CompanionInk.Accent, content.Mood, appearance);
        var accent = Color.FromRgb(Channel(rgba.Red), Channel(rgba.Green), Channel(rgba.Blue));
        var pad = wide ? 72.0 : 80.0;
        // Pilot on a soft round plate of its own accent colour.
        var plateRadius = wide ? 172.0 : 250.0;
        var plateCenter = wide ? new Point(pad + plateRadius, h / 2 - 10) : new Point(w / 2, pad + 40 + plateRadius);
        context.DrawEllipse(Solid(WithAlpha(accent, dark ? 0.2 : 0.13)), null, plateCenter, plateRadius, plateRadius);
        var side = plateRadius * 1.9;
        PilotArt.Draw(context, new Rect(plateCenter.X - side / 2, plateCenter.Y - side / 2, side, side), content.Mood, appearance, halo: false);

        // Footer: the wordmark on the left, the address on the right.
        var footerBase = h - (pad - 8);
        var wordmark = Make(content.Wordmark, wide ? 30 : 34, true, primary);
        context.DrawText(wordmark, new Point(pad, footerBase - wordmark.Baseline));
        var address = Make(content.Address, wide ? 24 : 28, false, secondary);
        context.DrawText(address, new Point(w - pad - address.Width, footerBase - (wide ? 1 : 2) - address.Baseline));

        // Tag pill and headline.
        var textLeft = wide ? plateCenter.X + plateRadius + 64 : pad;
        var textWidth = w - pad - textLeft;
        var headline = Fit(content.Headline, wide ? 64 : 76, wide ? 34 : 40, 3, primary, textWidth, wide ? TextAlignment.Left : TextAlignment.Center);
        var pillHeight = wide ? 44.0 : 52.0;
        var gap = wide ? 30.0 : 36.0;
        var hasPill = content.Pill.Length > 0;
        var blockHeight = (hasPill ? pillHeight + gap : 0) + headline.Height;
        var cursor = wide ? h / 2 - 10 - blockHeight / 2 : plateCenter.Y + plateRadius + 70;
        if (hasPill)
        {
            var tag = Make(content.Pill, wide ? 26 : 30, true, primary);
            var pillWidth = tag.Width + (wide ? 40 : 48);
            var pillX = wide ? textLeft : (w - pillWidth) / 2;
            var rect = new Rect(pillX, cursor, pillWidth, pillHeight);
            context.DrawRectangle(Solid(WithAlpha(accent, dark ? 0.28 : 0.2)), null, rect, pillHeight / 2, pillHeight / 2);
            context.DrawText(tag, new Point(rect.X + (pillWidth - tag.Width) / 2, rect.Y + (pillHeight - tag.Height) / 2));
            cursor += pillHeight + gap;
        }
        context.DrawText(headline, new Point(textLeft, cursor));
    }
}

/// <summary>Renders the share image to a bitmap or PNG bytes (sRGB, 96 dpi, 1200 x 630 or 1080 x 1080 pixels).</summary>
public static class ShareImageRenderer
{
    public static RenderTargetBitmap Render(CompanionShareContent content, CompanionAppearance appearance, CompanionShareFormat format)
    {
        int w = CompanionShareFormats.Width(format), h = CompanionShareFormats.Height(format);
        var control = new ShareImageControl(content, appearance, format);
        control.Measure(new Size(w, h));
        control.Arrange(new Rect(0, 0, w, h));
        var bitmap = new RenderTargetBitmap(new PixelSize(w, h), new Vector(96, 96));
        bitmap.Render(control);
        return bitmap;
    }

    public static byte[] Png(CompanionShareContent content, CompanionAppearance appearance, CompanionShareFormat format)
    {
        using var bitmap = Render(content, appearance, format);
        using var stream = new MemoryStream();
        bitmap.Save(stream);
        return stream.ToArray();
    }
}
