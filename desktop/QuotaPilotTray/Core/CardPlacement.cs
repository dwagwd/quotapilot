namespace QuotaPilotTray.Core;

public readonly record struct PixelArea(int X, int Y, int Width, int Height)
{
    public int Right => X + Width;
    public int Bottom => Y + Height;
    public long IntersectionWith(int x, int y, int w, int h)
    {
        var iw = Math.Min(Right, x + w) - Math.Max(X, x);
        var ih = Math.Min(Bottom, y + h) - Math.Max(Y, y);
        return iw > 0 && ih > 0 ? (long)iw * ih : 0;
    }
}

/// <summary>Where the overlay card sits. A remembered position is pulled back onto a screen (a monitor may have been removed).</summary>
public static class CardPlacement
{
    /// <summary>
    /// The position that keeps the whole card inside the working area it overlaps most (the first area when it overlaps none),
    /// like the macOS visibleOrigin. A card larger than the area is put at the area's top-left corner.
    /// </summary>
    public static (int X, int Y) Clamp(int x, int y, int width, int height, IReadOnlyList<PixelArea> areas, PixelArea? primary = null)
    {
        if (areas.Count == 0) return (x, y);
        // A spot that overlaps no screen goes to the primary one.
        var best = primary ?? areas[0];
        long bestOverlap = 0;
        foreach (var a in areas)
        {
            var o = a.IntersectionWith(x, y, width, height);
            if (o > bestOverlap) { best = a; bestOverlap = o; }
        }
        var cx = Math.Max(best.X, Math.Min(x, best.Right - width));
        var cy = Math.Max(best.Y, Math.Min(y, best.Bottom - height));
        return (cx, cy);
    }

    /// <summary>The default spot: the bottom-right corner of the area (where the Windows tray is), with a margin.</summary>
    public static (int X, int Y) DefaultSpot(PixelArea area, int width, int height, int margin) =>
        (area.Right - width - margin, area.Bottom - height - margin);

    /// <summary>
    /// Pulls a saved position onto a screen. The card's size is in device-independent units and is converted with the
    /// scale of the screen the saved spot lies on (one scale for width and height, not the scale of wherever the window
    /// happens to be now).
    /// </summary>
    public static (int X, int Y) ClampSaved(int x, int y, double widthDip, double heightDip, double targetScale, IReadOnlyList<PixelArea> areas, PixelArea? primary = null)
    {
        var w = (int)Math.Ceiling(widthDip * targetScale);
        var h = (int)Math.Ceiling(heightDip * targetScale);
        return Clamp(x, y, w, h, areas, primary);
    }
}
