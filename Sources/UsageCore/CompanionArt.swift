import Foundation

/// "Pilot", the quota companion's character (0.10.0 C2): an original paper plane with eyes, drawn from a few paths. Nothing here is
/// borrowed art; every point is written out below. The drawing is plain data on a 100 x 100 canvas, y pointing down, so the macOS renderer
/// (`CompanionRenderer`, CoreGraphics), the share image (C3) and the C# tray (C4) draw exactly the same shapes from the same numbers.
///
/// One static pose per mood:
///  - cruising: level glide, calm eyes, two green speed lines
///  - alert: nose a little up, eyes wide open, an orange "!"
///  - worried: nose down, worried brows, a sweat drop, a red wobble line
///  - grounded: resting on a ground line, eyes closed, "Zz"
///  - celebrating: climbing, happy eyes, a loop trail and three sparkles
///  - unknown: grey and level, flat eyes, a "no signal" mark (kept clearly different from grounded)
public struct CompanionPoint: Equatable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// Path commands, the subset every 2D API has (CoreGraphics, Avalonia StreamGeometry, SVG).
public enum CompanionPathOp: Equatable {
    case move(CompanionPoint)
    case line(CompanionPoint)
    case quad(CompanionPoint, CompanionPoint)                  // control, end
    case cubic(CompanionPoint, CompanionPoint, CompanionPoint) // control 1, control 2, end
    case close
    case ellipse(CompanionPoint, Double, Double)               // centre, radius x, radius y (a whole closed sub-path)

    /// Every point the command names (controls included), for bounds checks.
    public var points: [CompanionPoint] {
        switch self {
        case .move(let p), .line(let p): return [p]
        case .quad(let c, let p): return [c, p]
        case .cubic(let a, let b, let p): return [a, b, p]
        case .close: return []
        case .ellipse(let c, let rx, let ry):
            return [CompanionPoint(c.x - rx, c.y - ry), CompanionPoint(c.x + rx, c.y + ry)]
        }
    }
}

/// Named inks; `CompanionPalette` turns them into colours for a mood and an appearance.
public enum CompanionInk: String, CaseIterable, Equatable {
    case outline, body, keel, eye, pupil, highlight, accent, sweat, ground, sparkleA, sparkleB, sparkleC
    /// A soft rim under the thin coloured marks, so they stay visible on any wallpaper (the window is transparent). The rim is the inverse
    /// of the mark's own luminance: a light mark (yellow, orange, green, teal) gets a dark rim, a dark mark (red, indigo, blue, pink) a light
    /// one, in both appearances (`CompanionDrawing.haloInk`).
    case haloLight, haloDark
}

public struct CompanionShape: Equatable {
    public var ops: [CompanionPathOp]
    public var fill: CompanionInk?
    public var stroke: CompanionInk?
    /// In canvas units (the canvas is 100 wide).
    public var lineWidth: Double
    public init(_ ops: [CompanionPathOp], fill: CompanionInk? = nil, stroke: CompanionInk? = nil, lineWidth: Double = 0) {
        self.ops = ops; self.fill = fill; self.stroke = stroke; self.lineWidth = lineWidth
    }
}

public enum CompanionAppearance: String, CaseIterable, Equatable { case light, dark }

public struct CompanionRGBA: Equatable {
    public var red: Double, green: Double, blue: Double, alpha: Double
    /// Perceived brightness, 0 (black) to 1 (white): Rec. 709 weights on the encoded values.
    public var luminance: Double { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
    public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) { self.red = red; self.green = green; self.blue = blue; self.alpha = alpha }
    init(hex: UInt32, alpha: Double = 1) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255, alpha)
    }
}

/// The colours are Apple's system colours (light and dark values of systemGreen, systemOrange, systemRed, systemIndigo, systemBlue,
/// systemYellow, systemPink, systemTeal, systemGray and the label colour), written out so other platforms use the same numbers.
public enum CompanionPalette {
    public static func color(_ ink: CompanionInk, mood: CompanionMood, appearance: CompanionAppearance) -> CompanionRGBA {
        let dark = appearance == .dark
        let gray = CompanionRGBA(hex: 0x8E8E93)
        if ink == .haloLight { return CompanionRGBA(hex: 0xFFFFFF, alpha: 0.7) }
        if ink == .haloDark { return CompanionRGBA(hex: 0x1C1C1E, alpha: 0.4) }
        if mood == .unknown {
            switch ink {
            case .outline, .eye, .accent, .ground: return gray
            case .body: return CompanionRGBA(hex: dark ? 0x3A3A3C : 0xF2F2F7)
            case .keel: return CompanionRGBA(hex: dark ? 0x2C2C2E : 0xD1D1D6)
            default: return gray
            }
        }
        switch ink {
        case .outline, .eye: return CompanionRGBA(hex: dark ? 0xF2F2F7 : 0x1C1C1E)
        case .body: return CompanionRGBA(hex: dark ? 0x48484A : 0xFFFFFF)
        case .keel: return CompanionRGBA(hex: dark ? 0x2C2C2E : 0xD1D1D6)
        case .highlight: return CompanionRGBA(hex: 0xFFFFFF)
        case .pupil: return CompanionRGBA(hex: 0x1C1C1E)   // on the white of a wide-open eye, in both appearances
        case .sweat: return CompanionRGBA(hex: dark ? 0x0A84FF : 0x007AFF)
        case .ground: return gray
        case .sparkleA: return CompanionRGBA(hex: dark ? 0xFFD60A : 0xFFCC00)
        case .sparkleB: return CompanionRGBA(hex: dark ? 0xFF375F : 0xFF2D55)
        case .sparkleC: return CompanionRGBA(hex: dark ? 0x40C8E0 : 0x30B0C7)
        case .haloLight, .haloDark: return CompanionRGBA(hex: 0xFFFFFF)   // handled above
        case .accent:
            switch mood {
            case .cruising, .celebrating: return CompanionRGBA(hex: dark ? 0x30D158 : 0x34C759)
            case .alert: return CompanionRGBA(hex: dark ? 0xFF9F0A : 0xFF9500)
            case .worried: return CompanionRGBA(hex: dark ? 0xFF453A : 0xFF3B30)
            case .grounded: return CompanionRGBA(hex: dark ? 0x5E5CE6 : 0x5856D6)
            case .unknown: return gray
            }
        }
    }
}

/// The sizes of the floating companion window, in points (square).
public enum CompanionSize: String, CaseIterable, Equatable {
    case small, medium, large
    public static let `default`: CompanionSize = .medium
    public var points: Double {
        switch self { case .small: return 40; case .medium: return 64; case .large: return 96 }
    }
    public static func parse(_ text: String?) -> CompanionSize? {
        guard let text else { return nil }
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "s", "small": return .small
        case "m", "medium": return .medium
        case "l", "large": return .large
        default: return nil
        }
    }
}

public struct CompanionDrawing: Equatable {
    public static let canvas: Double = 100
    public var mood: CompanionMood
    /// Back to front.
    public var shapes: [CompanionShape]

    /// The pose of the plane for each mood: rotation in degrees about the canvas point (50, 48) (positive turns the nose down, as the
    /// canvas y points down), then a shift.
    public static func pose(_ mood: CompanionMood) -> (degrees: Double, dx: Double, dy: Double) {
        switch mood {
        case .cruising: return (0, 0, 0)
        case .alert: return (-6, 0, 0)
        case .worried: return (8, 0, 2)
        case .grounded: return (0, 0, 10)
        case .celebrating: return (-14, 0, -2)
        case .unknown: return (0, 0, 0)
        }
    }

    /// Marks brighter than this (Rec. 709 luma of the encoded colour) get a dark rim. A little above the middle, so the mid-grey of the
    /// "no reading" marks (0.56) keeps a light rim and the lightest accent (teal, 0.59) a dark one in both appearances.
    public static let haloThreshold: Double = 0.58

    /// The rim for a coloured mark: dark under a light mark, light under a dark one. Decided on the mark's light-appearance colour, which sits
    /// on the same side of the middle as its dark-appearance colour for every ink (a test checks both), so the drawing stays appearance-free.
    public static func haloInk(for ink: CompanionInk, mood: CompanionMood) -> CompanionInk {
        CompanionPalette.color(ink, mood: mood, appearance: .light).luminance > haloThreshold ? .haloDark : .haloLight
    }

    public static func make(_ mood: CompanionMood) -> CompanionDrawing {
        let pose = pose(mood)
        let angle = pose.degrees * .pi / 180, c = cos(angle), s = sin(angle)
        func P(_ x: Double, _ y: Double) -> CompanionPoint {   // a point on the plane, posed
            let px = x - 50, py = y - 48
            return CompanionPoint(50 + px * c - py * s + pose.dx, 48 + px * s + py * c + pose.dy)
        }
        func Q(_ x: Double, _ y: Double) -> CompanionPoint { CompanionPoint(x, y) }   // a point on the canvas, not posed
        func posed(_ ops: [CompanionPathOp]) -> [CompanionPathOp] {
            ops.map { op in
                switch op {
                case .move(let p): return .move(P(p.x, p.y))
                case .line(let p): return .line(P(p.x, p.y))
                case .quad(let a, let p): return .quad(P(a.x, a.y), P(p.x, p.y))
                case .cubic(let a, let b, let p): return .cubic(P(a.x, a.y), P(b.x, b.y), P(p.x, p.y))
                case .close: return .close
                case .ellipse(let p, let rx, let ry): return .ellipse(P(p.x, p.y), rx, ry)
                }
            }
        }
        func line(_ a: CompanionPoint, _ b: CompanionPoint) -> [CompanionPathOp] { [.move(a), .line(b)] }
        func star(_ x: Double, _ y: Double, _ r: Double) -> [CompanionPathOp] {   // a four-point sparkle with curved sides
            let m = Q(x, y)
            return [.move(Q(x, y - r)), .quad(m, Q(x + r, y)), .quad(m, Q(x, y + r)), .quad(m, Q(x - r, y)), .quad(m, Q(x, y - r)), .close]
        }

        // The plane, nose to the right: an upper wing and a lower keel that share the fold from (34, 54) to the nose.
        let nose = Q(88, 46), tail = Q(12, 24), fold = Q(34, 54), keelBottom = Q(30, 70)
        var shapes: [CompanionShape] = []
        var back: [CompanionShape] = []    // drawn behind the plane (trails)
        var front: [CompanionShape] = []   // face and marks, drawn over it
        let eyes = (left: Q(50, 44), right: Q(62, 44))

        switch mood {
        case .cruising:
            back.append(CompanionShape(posed(line(Q(3, 34), Q(13, 34)) + line(Q(10, 45), Q(22, 45))), stroke: .accent, lineWidth: 2.8))
            for e in [eyes.left, eyes.right] {
                front.append(CompanionShape(posed([.ellipse(e, 2.8, 3.4)]), fill: .eye))
                front.append(CompanionShape(posed([.ellipse(Q(e.x + 0.9, e.y - 1.2), 0.9, 0.9)]), fill: .highlight))
            }
        case .alert:
            back.append(CompanionShape(posed(line(Q(4, 36), Q(14, 36))), stroke: .accent, lineWidth: 2.8))
            for e in [eyes.left, eyes.right] {
                front.append(CompanionShape(posed([.ellipse(e, 4.2, 4.2)]), fill: .highlight, stroke: .outline, lineWidth: 1.6))
                front.append(CompanionShape(posed([.ellipse(Q(e.x + 0.8, e.y), 2.2, 2.2)]), fill: .pupil))
            }
            front.append(CompanionShape(line(Q(80, 12), Q(80, 22)), stroke: .accent, lineWidth: 3.4))
            front.append(CompanionShape([.ellipse(Q(80, 28.5), 2, 2)], fill: .accent))
        case .worried:
            back.append(CompanionShape(posed([.move(Q(1, 40)), .quad(Q(5, 35), Q(9, 40)), .quad(Q(13, 45), Q(17, 40))]), stroke: .accent, lineWidth: 2.6))
            for e in [eyes.left, eyes.right] { front.append(CompanionShape(posed([.ellipse(e, 2.6, 2.6)]), fill: .eye)) }
            front.append(CompanionShape(posed(line(Q(45.5, 40), Q(52.5, 37.5)) + line(Q(59.5, 37.5), Q(66.5, 40))), stroke: .outline, lineWidth: 1.8))
            front.append(CompanionShape([.move(Q(40, 17)), .quad(Q(45, 25.5), Q(40, 29)), .quad(Q(35, 25.5), Q(40, 17)), .close], fill: .sweat))
        case .grounded:
            back.append(CompanionShape(line(Q(6, 82), Q(94, 82)), stroke: .ground, lineWidth: 2.4))
            for e in [eyes.left, eyes.right] {
                front.append(CompanionShape(posed([.move(Q(e.x - 3, e.y - 0.5)), .quad(Q(e.x, e.y + 3), Q(e.x + 3, e.y - 0.5))]), stroke: .eye, lineWidth: 1.8))
            }
            front.append(CompanionShape([.move(Q(66, 16)), .line(Q(76, 16)), .line(Q(66, 26)), .line(Q(76, 26))], stroke: .accent, lineWidth: 2.4))
            front.append(CompanionShape([.move(Q(80, 6)), .line(Q(87, 6)), .line(Q(80, 13)), .line(Q(87, 13))], stroke: .accent, lineWidth: 2))
        case .celebrating:
            back.append(CompanionShape(posed([.move(Q(30, 58)), .cubic(Q(12, 66), Q(2, 46), Q(12, 41)), .cubic(Q(21, 37), Q(23, 54), Q(5, 56))]),
                                       stroke: .accent, lineWidth: 2.6))
            for e in [eyes.left, eyes.right] {
                front.append(CompanionShape(posed([.move(Q(e.x - 3, e.y + 1.5)), .quad(Q(e.x, e.y - 3.5), Q(e.x + 3, e.y + 1.5))]), stroke: .eye, lineWidth: 1.8))
            }
            front.append(CompanionShape(star(78, 12, 7), fill: .sparkleA))
            front.append(CompanionShape(star(93, 30, 4.5), fill: .sparkleB))
            front.append(CompanionShape(star(58, 7, 4), fill: .sparkleC))
        case .unknown:
            for e in [eyes.left, eyes.right] { front.append(CompanionShape(posed(line(Q(e.x - 2.6, e.y), Q(e.x + 2.6, e.y))), stroke: .eye, lineWidth: 1.8)) }
            // "No reading": a question mark in a dashed ring (eight dashes, each a short arc).
            let ring = Q(80, 16), radius = 11.0
            var dashes: [CompanionPathOp] = []
            for i in 0..<8 {
                let a0 = (Double(i) * 45 + 8) * .pi / 180, a1 = (Double(i) * 45 + 37) * .pi / 180, mid = (a0 + a1) / 2
                let k = radius / cos((a1 - a0) / 2)   // the control point that makes the quad hug the circle
                dashes += [.move(Q(ring.x + radius * cos(a0), ring.y + radius * sin(a0))),
                           .quad(Q(ring.x + k * cos(mid), ring.y + k * sin(mid)), Q(ring.x + radius * cos(a1), ring.y + radius * sin(a1)))]
            }
            front.append(CompanionShape(dashes, stroke: .accent, lineWidth: 2))
            front.append(CompanionShape([.move(Q(76.5, 12.5)), .quad(Q(76.5, 8.5), Q(80, 8.5)), .quad(Q(83.5, 8.5), Q(83.5, 12)),
                                         .quad(Q(83.5, 14.5), Q(80, 16)), .line(Q(80, 18.5))], stroke: .accent, lineWidth: 2.2))
            front.append(CompanionShape([.ellipse(Q(80, 22.5), 1.5, 1.5)], fill: .accent))
        }

        // Every coloured mark gets a halo drawn just under it: the same path, stroked wider in the inverse-luminance halo ink.
        func withHalo(_ list: [CompanionShape]) -> [CompanionShape] {
            list.flatMap { shape -> [CompanionShape] in
                let coloured: Set<CompanionInk> = [.accent, .ground, .sweat, .sparkleA, .sparkleB, .sparkleC]
                guard let ink = [shape.fill, shape.stroke].compactMap({ $0 }).first(where: coloured.contains) else { return [shape] }
                return [CompanionShape(shape.ops, stroke: haloInk(for: ink, mood: mood), lineWidth: (shape.stroke == nil ? 0 : shape.lineWidth) + 2.4), shape]
            }
        }
        back = withHalo(back); front = withHalo(front)
        shapes += back
        shapes.append(CompanionShape(posed([.move(nose), .line(fold), .line(keelBottom), .close]), fill: .keel, stroke: .outline, lineWidth: 3))
        shapes.append(CompanionShape(posed([.move(nose), .line(tail), .line(fold), .close]), fill: .body, stroke: .outline, lineWidth: 3))
        shapes += front
        return CompanionDrawing(mood: mood, shapes: shapes)
    }
}

// MARK: - Placement of the floating window

/// Where the companion window goes: one remembered spot per screen (relative to that screen's visible area), the screen it was last on
/// first, then any screen with a remembered spot, else the lower-right corner of the first screen; always moved fully onto a visible screen.
public enum CompanionPlacement {
    public struct Screen: Equatable {
        public var key: String
        public var frame: CGRect   // the visible frame (menu bar and Dock excluded)
        public init(key: String, frame: CGRect) { self.key = key; self.frame = frame }
    }
    public static let margin: Double = 24

    public static func defaultFrame(size: CGSize, on screen: CGRect) -> CGRect {
        CGRect(x: screen.maxX - size.width - margin, y: screen.minY + margin, width: size.width, height: size.height)
    }

    /// The screen that holds most of `frame`, and the frame's origin relative to that screen's visible area.
    public static func record(frame: CGRect, screens: [Screen]) -> (key: String, offset: CGPoint)? {
        guard let first = screens.first else { return nil }
        let screen = screens.max { a, b in
            let ai = a.frame.intersection(frame), bi = b.frame.intersection(frame)
            return (ai.isNull ? 0 : ai.width * ai.height) < (bi.isNull ? 0 : bi.width * bi.height)
        } ?? first
        return (screen.key, CGPoint(x: frame.minX - screen.frame.minX, y: frame.minY - screen.frame.minY))
    }

    public static func frame(size: CGSize, saved: [String: CGPoint], lastScreen: String?, screens: [Screen]) -> CGRect {
        guard let first = screens.first else { return CGRect(origin: .zero, size: size) }
        let chosen = screens.first { $0.key == lastScreen && saved[$0.key] != nil } ?? screens.first { saved[$0.key] != nil }
        var frame: CGRect
        if let chosen, let offset = saved[chosen.key] {
            frame = CGRect(x: chosen.frame.minX + offset.x, y: chosen.frame.minY + offset.y, width: size.width, height: size.height)
        } else {
            frame = defaultFrame(size: size, on: first.frame)
        }
        frame.origin = visibleOrigin(for: frame, screens: screens.map(\.frame))
        return frame
    }

    /// Where a dragged window settles when it is let go: fully on the visible screen it is mostly on (never over the menu bar or the Dock).
    public static func dropped(_ frame: CGRect, screens: [Screen]) -> CGRect {
        guard !screens.isEmpty else { return frame }
        return CGRect(origin: visibleOrigin(for: frame, screens: screens.map(\.frame)), size: frame.size)
    }

    /// Remembered spots as stored in the preferences: screen key -> [x, y, last used]. Entries written before the last-used time (two
    /// numbers) read as never used.
    public static func spots(_ stored: [String: [Double]]) -> [String: CGPoint] {
        stored.compactMapValues { $0.count >= 2 && $0.allSatisfy(\.isFinite) ? CGPoint(x: $0[0], y: $0[1]) : nil }
    }

    /// Stores the spot for `key` with its last-used time; beyond `limit` screens the least recently used other screen is forgotten.
    public static func remember(_ stored: [String: [Double]], key: String, offset: CGPoint, now: Double, limit: Int = 8) -> [String: [Double]] {
        var next = stored
        next[key] = [Double(offset.x), Double(offset.y), now]
        while next.count > max(1, limit) {
            func used(_ v: [Double]) -> Double { v.count > 2 ? v[2] : 0 }
            guard let oldest = next.filter({ $0.key != key })
                .min(by: { used($0.value) != used($1.value) ? used($0.value) < used($1.value) : $0.key < $1.key })?.key else { break }
            next[oldest] = nil
        }
        return next
    }

    /// Where the small share offer goes: above Pilot with the right edges aligned, below it when there is no room above, always inside the
    /// visible screen.
    public static func offerFrame(size: CGSize, beside pilot: CGRect, in screen: CGRect) -> CGRect {
        var y = pilot.maxY + 6
        if y + size.height > screen.maxY { y = pilot.minY - size.height - 6 }
        let x = min(max(pilot.maxX - size.width, screen.minX + 4), screen.maxX - size.width - 4)
        y = min(max(y, screen.minY + 4), screen.maxY - size.height - 4)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// A size change keeps the window's centre, then keeps it on screen.
    public static func resized(_ old: CGRect, to size: CGSize, screens: [Screen]) -> CGRect {
        var frame = CGRect(x: old.midX - size.width / 2, y: old.midY - size.height / 2, width: size.width, height: size.height)
        if !screens.isEmpty { frame.origin = visibleOrigin(for: frame, screens: screens.map(\.frame)) }
        return frame
    }
}

/// Whether to offer the companion: only to a new install, once. An install is new when nothing of an earlier run is stored (no saved
/// settings, the first-run dialog never answered, no version of a previous run). Existing users keep it off until they turn it on.
public enum CompanionOffer {
    public static func isNewInstall(hasSavedSettings: Bool, consentAsked: Bool, lastRunVersion: String?) -> Bool {
        !hasSavedSettings && !consentAsked && (lastRunVersion ?? "").isEmpty
    }
    public static func shouldOffer(isNewInstall: Bool, alreadyOffered: Bool) -> Bool { isNewInstall && !alreadyOffered }

    /// The app's launch check, read from its preferences. It must run before launch stores `settings` or `lastRunVersion`.
    public static func pending(in defaults: UserDefaults) -> Bool {
        shouldOffer(isNewInstall: isNewInstall(hasSavedSettings: defaults.object(forKey: "settings") != nil,
                                               consentAsked: defaults.bool(forKey: "connectionConsentAsked"),
                                               lastRunVersion: defaults.string(forKey: "lastRunVersion")),
                    alreadyOffered: defaults.bool(forKey: "companionOffered"))
    }
}

public extension WidgetSettings {
    /// "Show companion": off unless turned on (a new install is offered it once, see `CompanionOffer`).
    var companionEnabled: Bool {
        get { companion ?? false }
        set { companion = newValue }
    }
    var companionSizeValue: CompanionSize {
        get { CompanionSize.parse(companionSize) ?? .default }
        set { companionSize = newValue == .default ? nil : newValue.rawValue }
    }
    /// "Offer a share image on reset" (C3): on unless turned off. Pilot shows a small dismissible offer after a celebrated reset; nothing is
    /// copied or saved without a click, and nothing is uploaded either way.
    var companionShareOnResetEnabled: Bool {
        get { companionShare ?? true }
        set { companionShare = newValue ? nil : false }
    }
    /// "Keep Pilot on top" for the companion: on unless turned off.
    var companionOnTopEnabled: Bool {
        get { companionOnTop ?? true }
        set { companionOnTop = newValue ? nil : false }
    }
}

// MARK: - Golden dump (the numbers the C# port must match)

extension CompanionDrawing {
    /// A stable text form of the drawing and its colours, four decimals, one shape per line. `Tests/Fixtures/companion-drawing.txt` holds
    /// it for every mood; the C# tray (C4) compares its own port with the same file.
    public static func goldenText() -> String {
        func n(_ v: Double) -> String {
            let text = String(format: "%.4f", v)
            return text == "-0.0000" ? "0.0000" : text
        }
        func p(_ point: CompanionPoint) -> String { n(point.x) + "," + n(point.y) }
        func rgba(_ c: CompanionRGBA) -> String { [c.red, c.green, c.blue, c.alpha].map(n).joined(separator: ",") }
        var lines: [String] = ["# Pilot drawing data: canvas 100x100, y down. Generated by CompanionDrawing.goldenText(); do not edit by hand."]
        for mood in CompanionMood.allCases {
            let pose = CompanionDrawing.pose(mood)
            lines.append("mood \(mood.rawValue) pose \(n(pose.degrees)) \(n(pose.dx)) \(n(pose.dy))")
            for shape in make(mood).shapes {
                let ops = shape.ops.map { op -> String in
                    switch op {
                    case .move(let a): return "M " + p(a)
                    case .line(let a): return "L " + p(a)
                    case .quad(let c, let a): return "Q " + p(c) + " " + p(a)
                    case .cubic(let c1, let c2, let a): return "C " + p(c1) + " " + p(c2) + " " + p(a)
                    case .close: return "Z"
                    case .ellipse(let c, let rx, let ry): return "E " + p(c) + " " + n(rx) + "," + n(ry)
                    }
                }.joined(separator: " ")
                lines.append("  shape fill=\(shape.fill?.rawValue ?? "-") stroke=\(shape.stroke?.rawValue ?? "-") width=\(n(shape.lineWidth)) : \(ops)")
            }
            for appearance in CompanionAppearance.allCases {
                let colours = CompanionInk.allCases.map { "\($0.rawValue)=" + rgba(CompanionPalette.color($0, mood: mood, appearance: appearance)) }
                lines.append("  palette \(appearance.rawValue) " + colours.joined(separator: " "))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Time-based mood changes and the resets the companion keeps

extension Companion {
    /// The next moment the mood can change with no new reading: a reading turns stale (`BridgeSnapshots.freshFor` after it was observed),
    /// a window's reset time passes, a celebration ends, or a deadline the caller adds (the app's Codex poll deadline). Nil when nothing is
    /// due. The app sets one one-shot timer for this moment and recomputes it on every update, so nothing runs in between.
    public static func nextChange(items: [WindowItem], resets: [CompanionReset], now: Double, deadlines: [Double] = []) -> Double? {
        var candidates = deadlines
        for item in items {
            if let observed = item.observedAt { candidates.append(observed + BridgeSnapshots.freshFor) }
            if let reset = item.window.resetsAt { candidates.append(reset) }
        }
        candidates += resets.map { $0.at + CompanionMood.celebrationWindow }
        // A boundary equal to `now` counts: a celebration lasts through its fifth minute and a reading is fresh through its last second, so at that
        // instant nothing has changed yet and the caller must still wake just after it (QP-A-14).
        return candidates.filter { $0.isFinite && $0 >= now }.min()
    }
}

/// The resets the companion celebrates. The app feeds every reset the tracker finds, whatever the notification setting
/// (`QuotaResetTracker.observe(_:now:notify: true)`), and posts notifications only for `toNotify`.
public struct CompanionResetLog: Equatable {
    public private(set) var resets: [CompanionReset] = []
    public init() {}

    /// Runs the tracker on `readings`; returns the readings to notify about (none when notifications are off). Every reset found is kept
    /// for the celebration window either way, under the account of its reading. A Codex reset needs a known account: without one nothing is
    /// kept. After every refresh the Codex resets of any other account are dropped, and all of them when no fresh Codex reading is left (a
    /// failed poll, a stale reading, an account not yet known); the app and the tray share this rule (`companion-account.json`).
    public mutating func observe(_ readings: [QuotaResetReading], tracker: inout QuotaResetTracker, now: Double, notify: Bool) -> [QuotaResetReading] {
        func isCodex(_ id: String) -> Bool { AgentRouter.agentID(windowID: id) == "codex" }
        func clean(_ account: String?) -> String? { account.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        let found = tracker.observe(readings, now: now, notify: true)
        let codexAccount = readings.first { isCodex($0.id) && clean($0.account) != nil }.flatMap { clean($0.account) }
        let added = found.compactMap { reading -> CompanionReset? in
            if isCodex(reading.id) { return clean(reading.account).map { CompanionReset(windowID: reading.id, at: now, account: $0) } }
            return CompanionReset(windowID: reading.id, at: now)
        }
        resets = (resets + added).filter {
            now - $0.at <= CompanionMood.celebrationWindow && (!isCodex($0.windowID) || ($0.account != nil && $0.account == codexAccount))
        }
        return notify ? found : []
    }
}
