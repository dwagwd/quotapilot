#if canImport(CoreGraphics) && canImport(CoreText)
import CoreGraphics
import CoreText
import Foundation
#if canImport(ImageIO)
import ImageIO
#endif

/// The two shapes of the share image: a 1200 x 630 social card and a 1080 x 1080 square.
public enum CompanionShareFormat: String, CaseIterable, Equatable {
    case wide, square
    public var width: Int { self == .wide ? 1200 : 1080 }
    public var height: Int { self == .wide ? 630 : 1080 }
}

/// Draws the share image (0.10.0 C3) with CoreGraphics and CoreText: Pilot in the matching pose, the headline, the window tag, the app's
/// wordmark and the repository address, in the system font on a quiet background, light or dark. Pure: no AppKit, no window, no clock, no
/// files, nothing leaves the process. It draws only `CompanionShareContent.strings`, so the privacy of the picture is the privacy of that model.
public enum CompanionShareRenderer {
    private struct Theme {
        var background: CGColor, primary: CGColor, secondary: CGColor
        init(_ appearance: CompanionAppearance) {
            let dark = appearance == .dark
            background = Theme.color(dark ? 0x1C1C1E : 0xF5F5F7)
            primary = Theme.color(dark ? 0xF2F2F7 : 0x1C1C1E)
            secondary = Theme.color(dark ? 0xAEAEB2 : 0x636366)
        }
        static func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
            CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        }
    }

    public static func image(_ content: CompanionShareContent, appearance: CompanionAppearance, format: CompanionShareFormat = .wide, scale: Double = 1) -> CGImage? {
        let width = Int((Double(format.width) * scale).rounded()), height = Int((Double(format.height) * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(content, appearance: appearance, format: format, in: context)
        return context.makeImage()
    }

    #if canImport(ImageIO)
    public static func pngData(_ content: CompanionShareContent, appearance: CompanionAppearance, format: CompanionShareFormat = .wide, scale: Double = 1) -> Data? {
        image(content, appearance: appearance, format: format, scale: scale).flatMap(CompanionRenderer.png)
    }
    #endif

    /// Draws into a context whose origin is the lower left (CoreGraphics default) and whose size is `format` in points.
    public static func draw(_ content: CompanionShareContent, appearance: CompanionAppearance, format: CompanionShareFormat, in context: CGContext) {
        let theme = Theme(appearance)
        let w = CGFloat(format.width), h = CGFloat(format.height)
        context.saveGState(); defer { context.restoreGState() }
        context.setFillColor(theme.background); context.fill(CGRect(x: 0, y: 0, width: w, height: h))

        let accent = CompanionPalette.color(.accent, mood: content.mood, appearance: appearance)
        let accentColor = CGColor(srgbRed: accent.red, green: accent.green, blue: accent.blue, alpha: 1)
        let wide = format == .wide
        let pad: CGFloat = wide ? 72 : 80
        // Pilot on a soft round plate of its own accent colour.
        let plateRadius: CGFloat = wide ? 172 : 250
        let plateCenter = wide ? CGPoint(x: pad + plateRadius, y: h / 2 + 10) : CGPoint(x: w / 2, y: h - pad - 40 - plateRadius)
        context.setFillColor(accentColor.copy(alpha: appearance == .dark ? 0.2 : 0.13) ?? accentColor)
        context.fillEllipse(in: CGRect(x: plateCenter.x - plateRadius, y: plateCenter.y - plateRadius, width: plateRadius * 2, height: plateRadius * 2))
        let pilotSide = plateRadius * 1.9
        CompanionRenderer.draw(mood: content.mood, appearance: appearance,
                               in: context, rect: CGRect(x: plateCenter.x - pilotSide / 2, y: plateCenter.y - pilotSide / 2, width: pilotSide, height: pilotSide), halo: false)

        // Footer: the wordmark on the left, the address on the right.
        let footerBase = pad - 8
        let wordmark = Line(content.wordmark, size: wide ? 30 : 34, bold: true, color: theme.primary, width: w)
        wordmark.draw(in: context, x: pad, baseline: footerBase, align: .left, width: w)
        let address = Line(content.address, size: wide ? 24 : 28, bold: false, color: theme.secondary, width: w)
        address.draw(in: context, x: w - pad - address.measuredWidth(), baseline: footerBase + (wide ? 1 : 2), align: .left, width: w)

        // Tag pill and headline.
        let textLeft = wide ? plateCenter.x + plateRadius + 64 : pad
        let textWidth = w - pad - textLeft
        let headline = Block(content.headline, maxSize: wide ? 64 : 76, minSize: wide ? 34 : 40, maxLines: 3, bold: true,
                             color: theme.primary, width: textWidth)
        let pillHeight: CGFloat = wide ? 44 : 52, gap: CGFloat = wide ? 30 : 36
        let hasPill = !content.pill.isEmpty
        let blockHeight = (hasPill ? pillHeight + gap : 0) + headline.height
        let top: CGFloat
        if wide { top = h / 2 + 10 + blockHeight / 2 } else { top = plateCenter.y - plateRadius - 70 }
        var cursor = top
        let align: CTTextAlignment = wide ? .left : .center
        if hasPill {
            let tagLine = Line(content.pill, size: wide ? 26 : 30, bold: true, color: theme.primary, width: textWidth)
            let pillWidth = tagLine.measuredWidth() + (wide ? 40 : 48)
            let pillX = wide ? textLeft : (w - pillWidth) / 2
            let rect = CGRect(x: pillX, y: cursor - pillHeight, width: pillWidth, height: pillHeight)
            context.setFillColor(accentColor.copy(alpha: appearance == .dark ? 0.28 : 0.2) ?? accentColor)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: pillHeight / 2, cornerHeight: pillHeight / 2, transform: nil)); context.fillPath()
            tagLine.draw(in: context, x: rect.minX + (pillWidth - tagLine.measuredWidth()) / 2, baseline: rect.minY + (pillHeight - tagLine.lineHeight) / 2 + tagLine.descent,
                         align: .left, width: pillWidth)
            cursor -= pillHeight + gap
        }
        headline.draw(in: context, x: textLeft, top: cursor, align: align)
    }

    /// True for text in a script that separates words with spaces and has three or more of them: only such a headline may wrap before it has been
    /// shrunk to its smallest size. Chinese and Japanese (any kana or ideograph) never count, whatever spaces stand around a colon or a name.
    static func isSpaced(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }) { return false }
        let oneWordNames = AgentCatalog.names.values.filter { $0.contains(" ") }.sorted { $0.count > $1.count }
            .reduce(text) { $0.replacingOccurrences(of: $1, with: $1.replacingOccurrences(of: " ", with: "")) }
        return oneWordNames.split(separator: " ").count >= 3
    }

    /// The headline block exactly as `draw` lays it out (for the layout test).
    static func headlineBlock(_ text: String, format: CompanionShareFormat) -> Block {
        let wide = format == .wide
        return Block(text, maxSize: wide ? 64 : 76, minSize: wide ? 34 : 40, maxLines: 3, bold: true, color: Theme(.light).primary,
                     width: CGFloat(format.width) - (wide ? 72 + 480 : 160))
    }

    /// Width of `text` on one line at `size` (bold system font), for the layout test.
    static func lineWidth(_ text: String, size: CGFloat) -> CGFloat {
        Line(text, size: size, bold: true, color: Theme(.light).primary, width: 0).measuredWidth()
    }

    // MARK: Text

    private static func font(_ size: CGFloat, bold: Bool) -> CTFont {
        CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil) ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
    }
    private static func attributed(_ text: String, size: CGFloat, bold: Bool, color: CGColor) -> CFAttributedString {
        let attributes: [CFString: Any] = [kCTFontAttributeName: font(size, bold: bold), kCTForegroundColorAttributeName: color]
        return CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)
    }

    /// One line, not wrapped (wordmark, address, tag).
    private struct Line {
        let line: CTLine
        let ascent: CGFloat, descent: CGFloat
        var lineHeight: CGFloat { ascent + descent }
        init(_ text: String, size: CGFloat, bold: Bool, color: CGColor, width: CGFloat) {
            line = CTLineCreateWithAttributedString(CompanionShareRenderer.attributed(text, size: size, bold: bold, color: color))
            var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
            _ = CTLineGetTypographicBounds(line, &a, &d, &l)
            ascent = a; descent = d
        }
        func measuredWidth() -> CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }
        func draw(in context: CGContext, x: CGFloat, baseline: CGFloat, align: CTTextAlignment, width: CGFloat) {
            context.textPosition = CGPoint(x: x, y: baseline)
            CTLineDraw(line, context)
        }
    }

    /// Wrapped text that shrinks (down to `minSize`) until it fits `maxLines`; a longer text ends in an ellipsis at the smallest size.
    struct Block {
        let text: String
        var lines: [CTLine] = []
        var offsets: [CGFloat] = []
        var ascent: CGFloat = 0, pitch: CGFloat = 0, height: CGFloat = 0, fontSize: CGFloat = 0
        let width: CGFloat

        init(_ text: String, maxSize: CGFloat, minSize: CGFloat, maxLines: Int, bold: Bool, color: CGColor, width: CGFloat) {
            self.width = width; self.text = text
            var size = maxSize
            while true {
                let string = CompanionShareRenderer.attributed(text, size: size, bold: bold, color: color)
                let typesetter = CTTypesetterCreateWithAttributedString(string)
                let total = CFAttributedStringGetLength(string)
                func breakLines(_ lineWidth: CGFloat) -> [CTLine] {
                    var out: [CTLine] = [], start = 0
                    while start < total {
                        let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(lineWidth))
                        guard count > 0 else { break }
                        out.append(CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count)))
                        start += count
                    }
                    return out
                }
                var built = breakLines(width)
                // Only orphan fix: a headline of three or more space-separated words whose last line is one word moves one word down,
                // at a word boundary taken from the text itself (never by narrowing the width). CoreText's own breaking stays in charge
                // everywhere else (word boundaries for Latin text, the standard rules for CJK).
                if built.count > 1, built.count <= maxLines {
                    for _ in 0..<3 { guard let next = Self.withoutOrphan(built, text: text, typesetter: typesetter, width: width) else { break }; built = next }
                }
                // A headline with few spaces (Chinese, Japanese) is shrunk to a single line when it can be, rather than wrapped inside a word.
                // An agent's name counts as one word, so "Grok Build の週間使用枠…" is as unspaced as "Codex の週間使用枠…".
                let spaced = CompanionShareRenderer.isSpaced(text)
                if (built.count <= maxLines && (built.count == 1 || spaced)) || size <= minSize {
                    if built.count > maxLines {
                        // Still too long at the smallest size: keep what fits and end the last line with an ellipsis.
                        let from = built.prefix(maxLines - 1).reduce(0) { $0 + CTLineGetStringRange($1).length }
                        let tail = CTTypesetterCreateLine(typesetter, CFRange(location: from, length: total - from))
                        let token = CTLineCreateWithAttributedString(CompanionShareRenderer.attributed("…", size: size, bold: bold, color: color))
                        built = Array(built.prefix(maxLines - 1)) + [CTLineCreateTruncatedLine(tail, Double(width), .end, token) ?? tail]
                    }
                    lines = built; fontSize = size
                    var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                    _ = CTLineGetTypographicBounds(built.first ?? CTLineCreateWithAttributedString(string), &a, &d, &l)
                    ascent = a; pitch = (a + d + l) * 1.08
                    height = a + d + pitch * CGFloat(max(0, built.count - 1))
                    break
                }
                size -= 2
            }
        }
        /// The text of each line as laid out (for the layout test).
        var lineStrings: [String] {
            let ns = text as NSString
            return lines.map { line in
                let r = CTLineGetStringRange(line)
                return ns.substring(with: NSRange(location: r.location, length: r.length))
            }
        }

        private static func withoutOrphan(_ lines: [CTLine], text: String, typesetter: CTTypesetter, width: CGFloat) -> [CTLine]? {
            let ns = text as NSString
            func range(_ line: CTLine) -> NSRange { let r = CTLineGetStringRange(line); return NSRange(location: r.location, length: r.length) }
            let lastRange = range(lines[lines.count - 1]), prevRange = range(lines[lines.count - 2])
            let last = ns.substring(with: lastRange).trimmingCharacters(in: .whitespaces)
            guard !last.isEmpty, !last.contains(" "), text.split(separator: " ").count >= 3 else { return nil }
            let previous = (ns.substring(with: prevRange) as NSString).trimmingCharacters(in: .whitespaces) as NSString
            let space = previous.range(of: " ", options: .backwards)
            guard space.location != NSNotFound, space.location > 0 else { return nil }   // the line above holds a single word
            let wordStart = prevRange.location + space.location + 1
            let head = CTTypesetterCreateLine(typesetter, CFRange(location: prevRange.location, length: space.location))
            let tail = CTTypesetterCreateLine(typesetter, CFRange(location: wordStart, length: lastRange.location + lastRange.length - wordStart))
            guard CTLineGetTypographicBounds(tail, nil, nil, nil) <= Double(width) else { return nil }
            return Array(lines.dropLast(2)) + [head, tail]
        }

        func draw(in context: CGContext, x: CGFloat, top: CGFloat, align: CTTextAlignment) {
            for (i, line) in lines.enumerated() {
                let flush: CGFloat = align == .center ? 0.5 : 0
                let offset = CGFloat(CTLineGetPenOffsetForFlush(line, flush, Double(width)))
                context.textPosition = CGPoint(x: x + offset, y: top - ascent - pitch * CGFloat(i))
                CTLineDraw(line, context)
            }
        }
    }
}
#endif
