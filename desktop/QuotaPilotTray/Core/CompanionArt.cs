using System.Globalization;
using System.Text;

namespace QuotaPilotTray.Core;

// "Pilot", the quota companion's character: an original paper plane with eyes, drawn from a few paths on a 100 x 100 canvas, y pointing down. This file is a direct
// port of Sources/UsageCore/CompanionArt.swift (drawing, palette, sizes, the offer rule): every number is copied, and the golden test compares the output with
// Tests/Fixtures/companion-drawing.txt, the file the Swift side generates. Change both together.

public readonly record struct CompanionPoint(double X, double Y);

public enum CompanionPathKind { Move, Line, Quad, Cubic, Close, Ellipse }

/// <summary>Path commands, the subset every 2D API has (CoreGraphics, Avalonia StreamGeometry, SVG). Quad: A = control, B = end. Cubic: A and B = controls, C = end.
/// Ellipse: A = centre, Rx and Ry the radii (a whole closed sub-path).</summary>
public readonly record struct CompanionPathOp(CompanionPathKind Kind, CompanionPoint A = default, CompanionPoint B = default, CompanionPoint C = default, double Rx = 0, double Ry = 0)
{
    public static CompanionPathOp Move(CompanionPoint p) => new(CompanionPathKind.Move, p);
    public static CompanionPathOp Line(CompanionPoint p) => new(CompanionPathKind.Line, p);
    public static CompanionPathOp Quad(CompanionPoint control, CompanionPoint end) => new(CompanionPathKind.Quad, control, end);
    public static CompanionPathOp Cubic(CompanionPoint control1, CompanionPoint control2, CompanionPoint end) => new(CompanionPathKind.Cubic, control1, control2, end);
    public static CompanionPathOp Close() => new(CompanionPathKind.Close);
    public static CompanionPathOp Ellipse(CompanionPoint centre, double rx, double ry) => new(CompanionPathKind.Ellipse, centre, Rx: rx, Ry: ry);
}

/// <summary>Named inks; <see cref="CompanionPalette"/> turns them into colours for a mood and an appearance. The order is the Swift declaration order (the golden file lists them so).</summary>
public enum CompanionInk { Outline, Body, Keel, Eye, Pupil, Highlight, Accent, Sweat, Ground, SparkleA, SparkleB, SparkleC, HaloLight, HaloDark }

public sealed record CompanionShape(IReadOnlyList<CompanionPathOp> Ops, CompanionInk? Fill = null, CompanionInk? Stroke = null, double LineWidth = 0);

public enum CompanionAppearance { Light, Dark }

public readonly record struct CompanionRgba(double Red, double Green, double Blue, double Alpha = 1)
{
    /// <summary>Perceived brightness, 0 (black) to 1 (white): Rec. 709 weights on the encoded values.</summary>
    public double Luminance => 0.2126 * Red + 0.7152 * Green + 0.0722 * Blue;

    public static CompanionRgba Hex(uint hex, double alpha = 1) =>
        new(((hex >> 16) & 0xFF) / 255.0, ((hex >> 8) & 0xFF) / 255.0, (hex & 0xFF) / 255.0, alpha);
}

/// <summary>The colours are Apple's system colours (light and dark values), written out so every platform uses the same numbers.</summary>
public static class CompanionPalette
{
    public static readonly CompanionInk[] AllInks =
    [
        CompanionInk.Outline, CompanionInk.Body, CompanionInk.Keel, CompanionInk.Eye, CompanionInk.Pupil, CompanionInk.Highlight, CompanionInk.Accent,
        CompanionInk.Sweat, CompanionInk.Ground, CompanionInk.SparkleA, CompanionInk.SparkleB, CompanionInk.SparkleC, CompanionInk.HaloLight, CompanionInk.HaloDark,
    ];

    /// <summary>The Swift raw value of an ink (lower camel case), as the golden file prints it.</summary>
    public static string Name(CompanionInk ink) => ink switch
    {
        CompanionInk.Outline => "outline",
        CompanionInk.Body => "body",
        CompanionInk.Keel => "keel",
        CompanionInk.Eye => "eye",
        CompanionInk.Pupil => "pupil",
        CompanionInk.Highlight => "highlight",
        CompanionInk.Accent => "accent",
        CompanionInk.Sweat => "sweat",
        CompanionInk.Ground => "ground",
        CompanionInk.SparkleA => "sparkleA",
        CompanionInk.SparkleB => "sparkleB",
        CompanionInk.SparkleC => "sparkleC",
        CompanionInk.HaloLight => "haloLight",
        _ => "haloDark",
    };

    public static CompanionRgba Color(CompanionInk ink, CompanionMood mood, CompanionAppearance appearance)
    {
        var dark = appearance == CompanionAppearance.Dark;
        var gray = CompanionRgba.Hex(0x8E8E93);
        if (ink == CompanionInk.HaloLight) return CompanionRgba.Hex(0xFFFFFF, 0.7);
        if (ink == CompanionInk.HaloDark) return CompanionRgba.Hex(0x1C1C1E, 0.4);
        if (mood == CompanionMood.Unknown)
        {
            switch (ink)
            {
                case CompanionInk.Outline: case CompanionInk.Eye: case CompanionInk.Accent: case CompanionInk.Ground: return gray;
                case CompanionInk.Body: return CompanionRgba.Hex(dark ? 0x3A3A3C : 0xF2F2F7u);
                case CompanionInk.Keel: return CompanionRgba.Hex(dark ? 0x2C2C2E : 0xD1D1D6u);
                default: return gray;
            }
        }
        switch (ink)
        {
            case CompanionInk.Outline: case CompanionInk.Eye: return CompanionRgba.Hex(dark ? 0xF2F2F7 : 0x1C1C1Eu);
            case CompanionInk.Body: return CompanionRgba.Hex(dark ? 0x48484A : 0xFFFFFFu);
            case CompanionInk.Keel: return CompanionRgba.Hex(dark ? 0x2C2C2E : 0xD1D1D6u);
            case CompanionInk.Highlight: return CompanionRgba.Hex(0xFFFFFF);
            case CompanionInk.Pupil: return CompanionRgba.Hex(0x1C1C1E);   // on the white of a wide-open eye, in both appearances
            case CompanionInk.Sweat: return CompanionRgba.Hex(dark ? 0x0A84FF : 0x007AFFu);
            case CompanionInk.Ground: return gray;
            case CompanionInk.SparkleA: return CompanionRgba.Hex(dark ? 0xFFD60A : 0xFFCC00u);
            case CompanionInk.SparkleB: return CompanionRgba.Hex(dark ? 0xFF375F : 0xFF2D55u);
            case CompanionInk.SparkleC: return CompanionRgba.Hex(dark ? 0x40C8E0 : 0x30B0C7u);
            case CompanionInk.Accent:
                switch (mood)
                {
                    case CompanionMood.Cruising: case CompanionMood.Celebrating: return CompanionRgba.Hex(dark ? 0x30D158 : 0x34C759u);
                    case CompanionMood.Alert: return CompanionRgba.Hex(dark ? 0xFF9F0A : 0xFF9500u);
                    case CompanionMood.Worried: return CompanionRgba.Hex(dark ? 0xFF453A : 0xFF3B30u);
                    case CompanionMood.Grounded: return CompanionRgba.Hex(dark ? 0x5E5CE6 : 0x5856D6u);
                    default: return gray;
                }
            default: return CompanionRgba.Hex(0xFFFFFF);   // the halos are handled above
        }
    }
}

/// <summary>The sizes of the floating companion window, in device-independent points (square): small 40, medium 64 (the default), large 96.</summary>
public static class CompanionSizes
{
    public static readonly string[] Names = ["small", "medium", "large"];
    public const string Default = "medium";

    public static double Points(string? size) => Normalize(size) switch { "small" => 40, "large" => 96, _ => 64 };

    /// <summary>"small", "medium" or "large" (also "s", "m", "l", any case); anything else is the default.</summary>
    public static string Normalize(string? text) => (text ?? "").Trim().ToLowerInvariant() switch
    {
        "s" or "small" => "small",
        "m" or "medium" => "medium",
        "l" or "large" => "large",
        _ => Default,
    };
}

public sealed record CompanionDrawing(CompanionMood Mood, IReadOnlyList<CompanionShape> Shapes)
{
    public const double Canvas = 100;

    /// <summary>Marks brighter than this (Rec. 709 luma of the encoded colour) get a dark rim.</summary>
    public const double HaloThreshold = 0.58;

    /// <summary>The pose of the plane for each mood: rotation in degrees about the canvas point (50, 48) (positive turns the nose down), then a shift.</summary>
    public static (double Degrees, double Dx, double Dy) Pose(CompanionMood mood) => mood switch
    {
        CompanionMood.Cruising => (0, 0, 0),
        CompanionMood.Alert => (-6, 0, 0),
        CompanionMood.Worried => (8, 0, 2),
        CompanionMood.Grounded => (0, 0, 10),
        CompanionMood.Celebrating => (-14, 0, -2),
        _ => (0, 0, 0),
    };

    /// <summary>The rim for a coloured mark: dark under a light mark, light under a dark one, decided on the mark's light-appearance colour.</summary>
    public static CompanionInk HaloInk(CompanionInk ink, CompanionMood mood) =>
        CompanionPalette.Color(ink, mood, CompanionAppearance.Light).Luminance > HaloThreshold ? CompanionInk.HaloDark : CompanionInk.HaloLight;

    static CompanionPoint Q(double x, double y) => new(x, y);   // a point on the canvas, not posed
    static CompanionPathOp[] Line(CompanionPoint a, CompanionPoint b) => [CompanionPathOp.Move(a), CompanionPathOp.Line(b)];
    static List<CompanionPathOp> Join(params IEnumerable<CompanionPathOp>[] parts) => parts.SelectMany(p => p).ToList();

    /// <summary>A four-point sparkle with curved sides.</summary>
    static CompanionPathOp[] Star(double x, double y, double r)
    {
        var m = Q(x, y);
        return
        [
            CompanionPathOp.Move(Q(x, y - r)), CompanionPathOp.Quad(m, Q(x + r, y)), CompanionPathOp.Quad(m, Q(x, y + r)),
            CompanionPathOp.Quad(m, Q(x - r, y)), CompanionPathOp.Quad(m, Q(x, y - r)), CompanionPathOp.Close(),
        ];
    }

    public static CompanionDrawing Make(CompanionMood mood)
    {
        var pose = Pose(mood);
        var angle = pose.Degrees * Math.PI / 180;
        var c = Math.Cos(angle);
        var s = Math.Sin(angle);
        CompanionPoint P(double x, double y)   // a point on the plane, posed
        {
            var px = x - 50;
            var py = y - 48;
            return new CompanionPoint(50 + px * c - py * s + pose.Dx, 48 + px * s + py * c + pose.Dy);
        }
        List<CompanionPathOp> Posed(IEnumerable<CompanionPathOp> ops)
        {
            var result = new List<CompanionPathOp>();
            foreach (var op in ops)
            {
                switch (op.Kind)
                {
                    case CompanionPathKind.Move: result.Add(CompanionPathOp.Move(P(op.A.X, op.A.Y))); break;
                    case CompanionPathKind.Line: result.Add(CompanionPathOp.Line(P(op.A.X, op.A.Y))); break;
                    case CompanionPathKind.Quad: result.Add(CompanionPathOp.Quad(P(op.A.X, op.A.Y), P(op.B.X, op.B.Y))); break;
                    case CompanionPathKind.Cubic: result.Add(CompanionPathOp.Cubic(P(op.A.X, op.A.Y), P(op.B.X, op.B.Y), P(op.C.X, op.C.Y))); break;
                    case CompanionPathKind.Close: result.Add(CompanionPathOp.Close()); break;
                    default: result.Add(CompanionPathOp.Ellipse(P(op.A.X, op.A.Y), op.Rx, op.Ry)); break;
                }
            }
            return result;
        }
        CompanionPathOp[] Dot(CompanionPoint centre, double rx, double ry) => [CompanionPathOp.Ellipse(centre, rx, ry)];

        // The plane, nose to the right: an upper wing and a lower keel that share the fold from (34, 54) to the nose.
        var nose = Q(88, 46);
        var tail = Q(12, 24);
        var fold = Q(34, 54);
        var keelBottom = Q(30, 70);
        var back = new List<CompanionShape>();    // drawn behind the plane (trails)
        var front = new List<CompanionShape>();   // face and marks, drawn over it
        var eyeLeft = Q(50, 44);
        var eyeRight = Q(62, 44);
        var eyes = new[] { eyeLeft, eyeRight };

        switch (mood)
        {
            case CompanionMood.Cruising:
                back.Add(new CompanionShape(Posed(Join(Line(Q(3, 34), Q(13, 34)), Line(Q(10, 45), Q(22, 45)))), Stroke: CompanionInk.Accent, LineWidth: 2.8));
                foreach (var e in eyes)
                {
                    front.Add(new CompanionShape(Posed(Dot(e, 2.8, 3.4)), Fill: CompanionInk.Eye));
                    front.Add(new CompanionShape(Posed(Dot(Q(e.X + 0.9, e.Y - 1.2), 0.9, 0.9)), Fill: CompanionInk.Highlight));
                }
                break;
            case CompanionMood.Alert:
                back.Add(new CompanionShape(Posed(Line(Q(4, 36), Q(14, 36))), Stroke: CompanionInk.Accent, LineWidth: 2.8));
                foreach (var e in eyes)
                {
                    front.Add(new CompanionShape(Posed(Dot(e, 4.2, 4.2)), Fill: CompanionInk.Highlight, Stroke: CompanionInk.Outline, LineWidth: 1.6));
                    front.Add(new CompanionShape(Posed(Dot(Q(e.X + 0.8, e.Y), 2.2, 2.2)), Fill: CompanionInk.Pupil));
                }
                front.Add(new CompanionShape(Line(Q(80, 12), Q(80, 22)), Stroke: CompanionInk.Accent, LineWidth: 3.4));
                front.Add(new CompanionShape(Dot(Q(80, 28.5), 2, 2), Fill: CompanionInk.Accent));
                break;
            case CompanionMood.Worried:
                back.Add(new CompanionShape(Posed(new[]
                {
                    CompanionPathOp.Move(Q(1, 40)), CompanionPathOp.Quad(Q(5, 35), Q(9, 40)), CompanionPathOp.Quad(Q(13, 45), Q(17, 40)),
                }), Stroke: CompanionInk.Accent, LineWidth: 2.6));
                foreach (var e in eyes) front.Add(new CompanionShape(Posed(Dot(e, 2.6, 2.6)), Fill: CompanionInk.Eye));
                front.Add(new CompanionShape(Posed(Join(Line(Q(45.5, 40), Q(52.5, 37.5)), Line(Q(59.5, 37.5), Q(66.5, 40)))), Stroke: CompanionInk.Outline, LineWidth: 1.8));
                front.Add(new CompanionShape(new[]
                {
                    CompanionPathOp.Move(Q(40, 17)), CompanionPathOp.Quad(Q(45, 25.5), Q(40, 29)), CompanionPathOp.Quad(Q(35, 25.5), Q(40, 17)), CompanionPathOp.Close(),
                }, Fill: CompanionInk.Sweat));
                break;
            case CompanionMood.Grounded:
                back.Add(new CompanionShape(Line(Q(6, 82), Q(94, 82)), Stroke: CompanionInk.Ground, LineWidth: 2.4));
                foreach (var e in eyes)
                {
                    front.Add(new CompanionShape(Posed(new[]
                    {
                        CompanionPathOp.Move(Q(e.X - 3, e.Y - 0.5)), CompanionPathOp.Quad(Q(e.X, e.Y + 3), Q(e.X + 3, e.Y - 0.5)),
                    }), Stroke: CompanionInk.Eye, LineWidth: 1.8));
                }
                front.Add(new CompanionShape(new[]
                {
                    CompanionPathOp.Move(Q(66, 16)), CompanionPathOp.Line(Q(76, 16)), CompanionPathOp.Line(Q(66, 26)), CompanionPathOp.Line(Q(76, 26)),
                }, Stroke: CompanionInk.Accent, LineWidth: 2.4));
                front.Add(new CompanionShape(new[]
                {
                    CompanionPathOp.Move(Q(80, 6)), CompanionPathOp.Line(Q(87, 6)), CompanionPathOp.Line(Q(80, 13)), CompanionPathOp.Line(Q(87, 13)),
                }, Stroke: CompanionInk.Accent, LineWidth: 2));
                break;
            case CompanionMood.Celebrating:
                back.Add(new CompanionShape(Posed(new[]
                {
                    CompanionPathOp.Move(Q(30, 58)), CompanionPathOp.Cubic(Q(12, 66), Q(2, 46), Q(12, 41)), CompanionPathOp.Cubic(Q(21, 37), Q(23, 54), Q(5, 56)),
                }), Stroke: CompanionInk.Accent, LineWidth: 2.6));
                foreach (var e in eyes)
                {
                    front.Add(new CompanionShape(Posed(new[]
                    {
                        CompanionPathOp.Move(Q(e.X - 3, e.Y + 1.5)), CompanionPathOp.Quad(Q(e.X, e.Y - 3.5), Q(e.X + 3, e.Y + 1.5)),
                    }), Stroke: CompanionInk.Eye, LineWidth: 1.8));
                }
                front.Add(new CompanionShape(Star(78, 12, 7), Fill: CompanionInk.SparkleA));
                front.Add(new CompanionShape(Star(93, 30, 4.5), Fill: CompanionInk.SparkleB));
                front.Add(new CompanionShape(Star(58, 7, 4), Fill: CompanionInk.SparkleC));
                break;
            default:   // unknown
                foreach (var e in eyes) front.Add(new CompanionShape(Posed(Line(Q(e.X - 2.6, e.Y), Q(e.X + 2.6, e.Y))), Stroke: CompanionInk.Eye, LineWidth: 1.8));
                // "No reading": a question mark in a dashed ring (eight dashes, each a short arc).
                var ring = Q(80, 16);
                var radius = 11.0;
                var dashes = new List<CompanionPathOp>();
                for (var i = 0; i < 8; i++)
                {
                    var a0 = (i * 45.0 + 8) * Math.PI / 180;
                    var a1 = (i * 45.0 + 37) * Math.PI / 180;
                    var mid = (a0 + a1) / 2;
                    var k = radius / Math.Cos((a1 - a0) / 2);   // the control point that makes the quad hug the circle
                    dashes.Add(CompanionPathOp.Move(Q(ring.X + radius * Math.Cos(a0), ring.Y + radius * Math.Sin(a0))));
                    dashes.Add(CompanionPathOp.Quad(Q(ring.X + k * Math.Cos(mid), ring.Y + k * Math.Sin(mid)), Q(ring.X + radius * Math.Cos(a1), ring.Y + radius * Math.Sin(a1))));
                }
                front.Add(new CompanionShape(dashes, Stroke: CompanionInk.Accent, LineWidth: 2));
                front.Add(new CompanionShape(new[]
                {
                    CompanionPathOp.Move(Q(76.5, 12.5)), CompanionPathOp.Quad(Q(76.5, 8.5), Q(80, 8.5)), CompanionPathOp.Quad(Q(83.5, 8.5), Q(83.5, 12)),
                    CompanionPathOp.Quad(Q(83.5, 14.5), Q(80, 16)), CompanionPathOp.Line(Q(80, 18.5)),
                }, Stroke: CompanionInk.Accent, LineWidth: 2.2));
                front.Add(new CompanionShape(Dot(Q(80, 22.5), 1.5, 1.5), Fill: CompanionInk.Accent));
                break;
        }

        // Every coloured mark gets a halo drawn just under it: the same path, stroked wider in the inverse-luminance halo ink.
        List<CompanionShape> WithHalo(List<CompanionShape> list)
        {
            var coloured = new HashSet<CompanionInk> { CompanionInk.Accent, CompanionInk.Ground, CompanionInk.Sweat, CompanionInk.SparkleA, CompanionInk.SparkleB, CompanionInk.SparkleC };
            var result = new List<CompanionShape>();
            foreach (var shape in list)
            {
                CompanionInk? ink = null;
                if (shape.Fill is { } f && coloured.Contains(f)) ink = f;
                else if (shape.Stroke is { } st && coloured.Contains(st)) ink = st;
                if (ink is not { } markInk) { result.Add(shape); continue; }
                result.Add(new CompanionShape(shape.Ops, Stroke: HaloInk(markInk, mood), LineWidth: (shape.Stroke is null ? 0 : shape.LineWidth) + 2.4));
                result.Add(shape);
            }
            return result;
        }

        var shapes = new List<CompanionShape>();
        shapes.AddRange(WithHalo(back));
        shapes.Add(new CompanionShape(Posed(new[] { CompanionPathOp.Move(nose), CompanionPathOp.Line(fold), CompanionPathOp.Line(keelBottom), CompanionPathOp.Close() }),
                                      Fill: CompanionInk.Keel, Stroke: CompanionInk.Outline, LineWidth: 3));
        shapes.Add(new CompanionShape(Posed(new[] { CompanionPathOp.Move(nose), CompanionPathOp.Line(tail), CompanionPathOp.Line(fold), CompanionPathOp.Close() }),
                                      Fill: CompanionInk.Body, Stroke: CompanionInk.Outline, LineWidth: 3));
        shapes.AddRange(WithHalo(front));
        return new CompanionDrawing(mood, shapes);
    }

    // MARK: Golden dump (the numbers the Swift side generated)

    static string N(double v)
    {
        var text = v.ToString("F4", CultureInfo.InvariantCulture);
        return text == "-0.0000" ? "0.0000" : text;
    }
    static string Pt(CompanionPoint p) => N(p.X) + "," + N(p.Y);
    static string Rgba(CompanionRgba c) => string.Join(",", new[] { c.Red, c.Green, c.Blue, c.Alpha }.Select(N));

    /// <summary>A stable text form of the drawing and its colours, four decimals, one shape per line: exactly <c>CompanionDrawing.goldenText()</c> of the Swift side
    /// (with "\n" line ends), compared with <c>Tests/Fixtures/companion-drawing.txt</c> by the golden test.</summary>
    public static string GoldenText()
    {
        var lines = new List<string> { "# Pilot drawing data: canvas 100x100, y down. Generated by CompanionDrawing.goldenText(); do not edit by hand." };
        foreach (var mood in CompanionMoods.All)
        {
            var pose = Pose(mood);
            lines.Add($"mood {CompanionMoods.Name(mood)} pose {N(pose.Degrees)} {N(pose.Dx)} {N(pose.Dy)}");
            foreach (var shape in Make(mood).Shapes)
            {
                var ops = string.Join(" ", shape.Ops.Select(op => op.Kind switch
                {
                    CompanionPathKind.Move => "M " + Pt(op.A),
                    CompanionPathKind.Line => "L " + Pt(op.A),
                    CompanionPathKind.Quad => "Q " + Pt(op.A) + " " + Pt(op.B),
                    CompanionPathKind.Cubic => "C " + Pt(op.A) + " " + Pt(op.B) + " " + Pt(op.C),
                    CompanionPathKind.Close => "Z",
                    _ => "E " + Pt(op.A) + " " + N(op.Rx) + "," + N(op.Ry),
                }));
                var fill = shape.Fill is { } f ? CompanionPalette.Name(f) : "-";
                var stroke = shape.Stroke is { } s ? CompanionPalette.Name(s) : "-";
                lines.Add($"  shape fill={fill} stroke={stroke} width={N(shape.LineWidth)} : {ops}");
            }
            foreach (var appearance in new[] { CompanionAppearance.Light, CompanionAppearance.Dark })
            {
                var colours = CompanionPalette.AllInks.Select(ink => CompanionPalette.Name(ink) + "=" + Rgba(CompanionPalette.Color(ink, mood, appearance)));
                lines.Add($"  palette {(appearance == CompanionAppearance.Light ? "light" : "dark")} " + string.Join(" ", colours));
            }
        }
        var text = new StringBuilder(string.Join("\n", lines));
        text.Append('\n');
        return text.ToString();
    }
}
