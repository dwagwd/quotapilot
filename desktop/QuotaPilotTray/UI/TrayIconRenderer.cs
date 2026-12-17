using System.Globalization;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>Renders a <see cref="TrayIconModel"/> as a rounded-square badge with a bold centred number.</summary>
public static class TrayIconRenderer
{
    static readonly Typeface BoldTypeface = new(FontFamily.Default, FontStyle.Normal, FontWeight.Bold);

    public static RenderTargetBitmap Render(TrayIconModel model, int size = 32)
    {
        ArgumentNullException.ThrowIfNull(model);
        if (size <= 0) throw new ArgumentOutOfRangeException(nameof(size));

        var control = new BadgeControl(model, size);
        control.Measure(new Size(size, size));
        control.Arrange(new Rect(0, 0, size, size));
        var bitmap = new RenderTargetBitmap(new PixelSize(size, size), new Vector(96, 96));
        try
        {
            bitmap.Render(control);
            return bitmap;
        }
        catch
        {
            bitmap.Dispose();
            throw;
        }
    }

    sealed class BadgeControl : Control
    {
        readonly TrayIconModel model;
        readonly int size;

        public BadgeControl(TrayIconModel model, int size)
        {
            this.model = model;
            this.size = size;
            Width = size;
            Height = size;
        }

        public override void Render(DrawingContext context)
        {
            var bg = new SolidColorBrush(QuotaPilotTray.UI.Theme.LightSeverityColor(model.Severity));
            var radius = size * 0.22;
            context.DrawRectangle(bg, null, new Rect(0, 0, size, size), radius, radius);

            var ft = FitText(model.Text, size);
            var x = (size - ft.Width) / 2;
            var y = (size - ft.Height) / 2;
            context.DrawText(ft, new Point(x, y));
        }

        static FormattedText FitText(string text, int size)
        {
            var pad = Math.Max(1.0, size * 0.06);
            var maxW = size - pad * 2;
            var maxH = size - pad * 2;
            var fontSize = size * 0.85;
            const double minFontSize = 4.0;

            while (true)
            {
                var ft = new FormattedText(text, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, BoldTypeface, fontSize, Brushes.White);
                if ((ft.Width <= maxW && ft.Height <= maxH) || fontSize <= minFontSize)
                    return ft;
                fontSize = Math.Max(minFontSize, fontSize - 0.5);
            }
        }
    }
}
