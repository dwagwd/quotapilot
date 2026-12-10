#if canImport(CoreGraphics)
import CoreGraphics
import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// Draws Pilot (`CompanionDrawing`) with CoreGraphics. Pure: no AppKit, no window, no clock, so the app's companion window, the share image
/// (C3) and the snapshot tests use the same code. Linux and Windows builds leave this file out; the drawing data itself is portable.
public enum CompanionRenderer {
    /// Draws `mood` into `rect` of `context` (CoreGraphics coordinates, y up). The 100-unit canvas is scaled to fit the rect.
    /// `halo: false` leaves out the rim under the coloured marks, for a picture with a known, opaque background (the share card).
    public static func draw(mood: CompanionMood, appearance: CompanionAppearance, in context: CGContext, rect: CGRect, halo: Bool = true) {
        let drawing = CompanionDrawing.make(mood)
        let side = min(rect.width, rect.height)
        guard side > 0 else { return }
        let scale = side / CGFloat(CompanionDrawing.canvas)
        context.saveGState()
        defer { context.restoreGState() }
        // The canvas has y down: flip once here.
        context.translateBy(x: rect.midX - side / 2, y: rect.midY + side / 2)
        context.scaleBy(x: scale, y: -scale)
        context.setLineJoin(.round); context.setLineCap(.round)
        for shape in drawing.shapes {
            if !halo, let rim = shape.stroke, rim == .haloLight || rim == .haloDark { continue }
            let path = CGMutablePath()
            for op in shape.ops {
                switch op {
                case .move(let p): path.move(to: cg(p))
                case .line(let p): path.addLine(to: cg(p))
                case .quad(let c, let p): path.addQuadCurve(to: cg(p), control: cg(c))
                case .cubic(let a, let b, let p): path.addCurve(to: cg(p), control1: cg(a), control2: cg(b))
                case .close: path.closeSubpath()
                case .ellipse(let c, let rx, let ry):
                    path.addEllipse(in: CGRect(x: c.x - rx, y: c.y - ry, width: rx * 2, height: ry * 2))
                }
            }
            if let fill = shape.fill {
                context.addPath(path); context.setFillColor(color(fill, drawing.mood, appearance)); context.fillPath()
            }
            if let stroke = shape.stroke {
                // Never thinner than one point, so the small size stays crisp.
                context.setLineWidth(max(CGFloat(shape.lineWidth), 1 / scale))
                context.addPath(path); context.setStrokeColor(color(stroke, drawing.mood, appearance)); context.strokePath()
            }
        }
    }

    /// An offscreen RGBA bitmap of `mood`, `points` wide and high at `scale` pixels per point, on a transparent background.
    public static func image(mood: CompanionMood, points: Double, appearance: CompanionAppearance, scale: Double = 2) -> CGImage? {
        let pixels = Int((points * scale).rounded())
        guard pixels > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(mood: mood, appearance: appearance, in: context, rect: CGRect(x: 0, y: 0, width: points, height: points))
        return context.makeImage()
    }

    #if canImport(ImageIO)
    /// PNG bytes of `image`.
    public static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    public static func pngData(mood: CompanionMood, points: Double, appearance: CompanionAppearance, scale: Double = 2) -> Data? {
        image(mood: mood, points: points, appearance: appearance, scale: scale).flatMap(png)
    }
    #endif

    private static func cg(_ p: CompanionPoint) -> CGPoint { CGPoint(x: p.x, y: p.y) }
    private static func color(_ ink: CompanionInk, _ mood: CompanionMood, _ appearance: CompanionAppearance) -> CGColor {
        let c = CompanionPalette.color(ink, mood: mood, appearance: appearance)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        return CGColor(colorSpace: space, components: [c.red, c.green, c.blue, c.alpha]) ?? CGColor(gray: 0, alpha: 1)
    }
}
#endif
