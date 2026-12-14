using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;
using QuotaPilotTray.Core;

namespace QuotaPilotTray.UI;

/// <summary>Draws Pilot from the shared path data (<see cref="CompanionDrawing"/>) with Avalonia geometry: the same shapes and numbers as the macOS renderer
/// (<c>CompanionRenderer</c>), scaled from the 100-unit canvas to the rectangle.</summary>
public static class PilotArt
{
    static readonly Dictionary<CompanionMood, List<(StreamGeometry Geometry, CompanionShape Shape)>> Cache = new();

    static IBrush Solid(CompanionRgba c) =>
        new SolidColorBrush(Color.FromArgb(Channel(c.Alpha), Channel(c.Red), Channel(c.Green), Channel(c.Blue)));

    static byte Channel(double v) => (byte)Math.Clamp((int)Math.Round(v * 255, MidpointRounding.AwayFromZero), 0, 255);

    static Point Pt(CompanionPoint p) => new(p.X, p.Y);

    /// <summary>The path commands as one geometry: a Move starts a figure, a Close ends it closed, an ellipse is its own closed figure (four cubic arcs).</summary>
    public static StreamGeometry BuildGeometry(IReadOnlyList<CompanionPathOp> ops)
    {
        const double Kappa = 0.5522847498307936;
        var geometry = new StreamGeometry();
        using (var context = geometry.Open())
        {
            var open = false;
            foreach (var op in ops)
            {
                switch (op.Kind)
                {
                    case CompanionPathKind.Move:
                        if (open) context.EndFigure(false);
                        context.BeginFigure(Pt(op.A), true);
                        open = true;
                        break;
                    case CompanionPathKind.Line:
                        if (open) context.LineTo(Pt(op.A));
                        break;
                    case CompanionPathKind.Quad:
                        if (open) context.QuadraticBezierTo(Pt(op.A), Pt(op.B));
                        break;
                    case CompanionPathKind.Cubic:
                        if (open) context.CubicBezierTo(Pt(op.A), Pt(op.B), Pt(op.C));
                        break;
                    case CompanionPathKind.Close:
                        if (open) { context.EndFigure(true); open = false; }
                        break;
                    default:
                    {
                        if (open) { context.EndFigure(false); open = false; }
                        double cx = op.A.X, cy = op.A.Y, rx = op.Rx, ry = op.Ry;
                        context.BeginFigure(new Point(cx + rx, cy), true);
                        context.CubicBezierTo(new Point(cx + rx, cy + Kappa * ry), new Point(cx + Kappa * rx, cy + ry), new Point(cx, cy + ry));
                        context.CubicBezierTo(new Point(cx - Kappa * rx, cy + ry), new Point(cx - rx, cy + Kappa * ry), new Point(cx - rx, cy));
                        context.CubicBezierTo(new Point(cx - rx, cy - Kappa * ry), new Point(cx - Kappa * rx, cy - ry), new Point(cx, cy - ry));
                        context.CubicBezierTo(new Point(cx + Kappa * rx, cy - ry), new Point(cx + rx, cy - Kappa * ry), new Point(cx + rx, cy));
                        context.EndFigure(true);
                        break;
                    }
                }
            }
            if (open) context.EndFigure(false);
        }
        return geometry;
    }

    static List<(StreamGeometry Geometry, CompanionShape Shape)> ShapesOf(CompanionMood mood)
    {
        lock (Cache)
        {
            if (!Cache.TryGetValue(mood, out var list))
            {
                list = CompanionDrawing.Make(mood).Shapes.Select(shape => (BuildGeometry(shape.Ops), shape)).ToList();
                Cache[mood] = list;
            }
            return list;
        }
    }

    /// <summary>Draws <paramref name="mood"/> into <paramref name="rect"/> (the 100-unit canvas is scaled to fit the smaller side and centred). <paramref name="halo"/> false
    /// leaves out the rim under the coloured marks, for a picture with a known, opaque background (the share image).</summary>
    public static void Draw(DrawingContext context, Rect rect, CompanionMood mood, CompanionAppearance appearance, bool halo = true)
    {
        var side = Math.Min(rect.Width, rect.Height);
        if (!(side > 0)) return;
        var scale = side / CompanionDrawing.Canvas;
        var left = rect.X + (rect.Width - side) / 2;
        var top = rect.Y + (rect.Height - side) / 2;
        using (context.PushTransform(new Matrix(scale, 0, 0, scale, left, top)))
        {
            foreach (var (geometry, shape) in ShapesOf(mood))
            {
                if (!halo && shape.Stroke is { } rim && (rim == CompanionInk.HaloLight || rim == CompanionInk.HaloDark)) continue;
                IBrush? fill = shape.Fill is { } fillInk ? Solid(CompanionPalette.Color(fillInk, mood, appearance)) : null;
                // Never thinner than one device pixel, so the small size stays crisp (the width is in canvas units).
                IPen? pen = shape.Stroke is { } strokeInk
                    ? new Pen(Solid(CompanionPalette.Color(strokeInk, mood, appearance)), Math.Max(shape.LineWidth, 1 / scale), null, PenLineCap.Round, PenLineJoin.Round)
                    : null;
                context.DrawGeometry(fill, pen, geometry);
            }
        }
    }
}

/// <summary>Pilot as a control: the mood, the appearance and a short motion (a turn and a hop, set by the window while it animates a mood change).</summary>
public sealed class PilotView : Control
{
    CompanionMood mood = CompanionMood.Unknown;
    CompanionAppearance appearance = CompanionAppearance.Light;
    double rotation, lift;

    public CompanionMood Mood
    {
        get => mood;
        set { if (value != mood) { mood = value; InvalidateVisual(); } }
    }

    public CompanionAppearance Appearance
    {
        get => appearance;
        set { if (value != appearance) { appearance = value; InvalidateVisual(); } }
    }

    /// <summary>The turn in radians about the centre and the hop as a share of the height (positive lifts Pilot).</summary>
    public void SetMotion(double rotationRadians, double liftShare)
    {
        if (rotationRadians == rotation && liftShare == lift) return;
        rotation = rotationRadians; lift = liftShare;
        InvalidateVisual();
    }

    public override void Render(DrawingContext context)
    {
        var width = Bounds.Width;
        var height = Bounds.Height;
        if (!(width > 0) || !(height > 0)) return;
        var motion = Matrix.CreateTranslation(-width / 2, -height / 2) * Matrix.CreateRotation(rotation) * Matrix.CreateTranslation(width / 2, height / 2 - lift * height);
        using (context.PushTransform(motion)) PilotArt.Draw(context, new Rect(0, 0, width, height), mood, appearance);
    }
}
