import AppKit
import QuartzCore
import UsageCore

/// The floating companion "Pilot" (0.10.0 C2): a small borderless, transparent window that never takes focus. It draws the mood the app
/// passes in with `CompanionRenderer`, animates once when the mood changes (Core Animation, nothing runs between changes) and stays still
/// with Reduce Motion. A click opens the card, a drag moves it (one remembered spot per screen), a right-click opens its menu.
final class CompanionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Pilot's layer: redrawn only when the mood, the appearance, the size or the screen scale changes.
final class PilotLayer: CALayer {
    var mood: CompanionMood = .unknown { didSet { if mood != oldValue { setNeedsDisplay() } } }
    var appearance: CompanionAppearance = .light { didSet { if appearance != oldValue { setNeedsDisplay() } } }
    override func draw(in ctx: CGContext) {
        CompanionRenderer.draw(mood: mood, appearance: appearance, in: ctx, rect: bounds)
    }
}

final class CompanionView: NSView, NSViewToolTipOwner {
    let pilot = PilotLayer()
    var onClick: (() -> Void)?
    var onMoved: (() -> Void)?
    var makeMenu: (() -> NSMenu?)?
    var tooltip: (() -> String)?
    /// The mood line, for VoiceOver.
    var label = "" { didSet { if label != oldValue { NSAccessibility.post(element: self, notification: .valueChanged) } } }
    var help = ""
    private var dragStart: NSPoint?
    private var originStart: NSPoint = .zero
    private var dragged = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        // Almost invisible, so a click between the plane's strokes still lands on the companion instead of the window below.
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.004).cgColor
        pilot.needsDisplayOnBoundsChange = true
        pilot.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        pilot.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]   // no implicit cross-fades
        layer?.addSublayer(pilot)
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layout() {
        super.layout()
        pilot.frame = bounds
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pilot.contentsScale = window?.backingScaleFactor ?? 2
        pilot.setNeedsDisplay()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        pilot.appearance = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewDidChangeEffectiveAppearance(); viewDidChangeBackingProperties()
    }

    /// Shows `mood`; `animated` plays the short change animation (never with Reduce Motion).
    func show(_ mood: CompanionMood, animated: Bool) {
        guard mood != pilot.mood else { return }
        pilot.mood = mood
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pilot.removeAllAnimations()
        if mood == .celebrating {
            // One loop and a small hop, about a second, then still again.
            let loop = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            loop.values = [0, Double.pi, 2 * Double.pi]
            let hop = CAKeyframeAnimation(keyPath: "transform.translation.y")
            hop.values = [0, bounds.height * 0.12, 0]
            let group = CAAnimationGroup()
            group.animations = [loop, hop]; group.duration = 1.0
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pilot.add(group, forKey: "celebrate")
        } else {
            // A gentle wobble as the pose changes.
            let wobble = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            wobble.values = [0, 0.12, -0.08, 0.04, 0]
            wobble.duration = 0.7
            wobble.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            pilot.add(wobble, forKey: "mood")
        }
    }

    // MARK: Mouse: click opens the card, drag moves the window, right-click shows the menu

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        dragStart = NSEvent.mouseLocation; originStart = window?.frame.origin ?? .zero; dragged = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let window else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if !dragged && hypot(dx, dy) < 3 { return }
        dragged = true
        window.setFrameOrigin(NSPoint(x: originStart.x + dx, y: originStart.y + dy))
    }
    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        if dragged { onMoved?() } else if event.clickCount <= 1 { onClick?() }
    }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu?() }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tooltip?() ?? label
    }

    // MARK: Accessibility: a button whose label is the mood line; pressing it opens the card

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { label }
    override func accessibilityHelp() -> String? { help }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = makeMenu?() else { return false }
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.midX, y: bounds.midY), in: self)
        return true
    }
}

final class CompanionController: NSObject {
    private(set) var panel: CompanionPanel?
    private var view: CompanionView?
    private let defaults: UserDefaults
    private var size: CompanionSize = .default
    private var onTop = true
    /// Asked for the menu each time it opens, so it always shows the current settings.
    var makeMenu: (() -> NSMenu?)?
    var onClick: (() -> Void)?
    var tooltip: (() -> String)?

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isShown: Bool { panel?.isVisible ?? false }

    /// Shows, hides, resizes and re-levels the window to match the settings.
    func apply(enabled: Bool, size: CompanionSize, onTop: Bool, help: String) {
        guard enabled else { panel?.orderOut(nil); return }
        let panel = self.panel ?? makePanel()
        view?.help = help
        if size != self.size || !panel.isVisible {
            let side = CGFloat(size.points)
            let screens = Self.screens()
            let frame = panel.isVisible && size != self.size
                ? CompanionPlacement.resized(panel.frame, to: CGSize(width: side, height: side), screens: screens)
                : CompanionPlacement.frame(size: CGSize(width: side, height: side), saved: savedSpots(), lastScreen: defaults.string(forKey: "companionLastScreen"), screens: screens)
            self.size = size
            panel.setFrame(frame, display: true)
            if panel.isVisible { savePosition() }
        }
        self.onTop = onTop
        panel.level = onTop ? .floating : .normal
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func update(mood: CompanionMood, label: String, animated: Bool) {
        view?.label = label
        view?.show(mood, animated: animated && isShown)
    }

    /// A screen was added, removed or rearranged: back to the remembered spot of a connected screen, fully visible.
    func screensChanged() {
        guard let panel, panel.isVisible else { return }
        let frame = CompanionPlacement.frame(size: panel.frame.size, saved: savedSpots(), lastScreen: defaults.string(forKey: "companionLastScreen"), screens: Self.screens())
        if frame != panel.frame { panel.setFrame(frame, display: true) }
    }

    private func makePanel() -> CompanionPanel {
        let side = CGFloat(size.points)
        let panel = CompanionPanel(contentRect: NSRect(x: 0, y: 0, width: side, height: side), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Pilot"
        panel.isFloatingPanel = true; panel.hidesOnDeactivate = false; panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.isMovable = false   // moved by the view's own drag, so a click is told apart from a drag
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let view = CompanionView(frame: NSRect(x: 0, y: 0, width: side, height: side))
        view.autoresizingMask = [.width, .height]
        view.onClick = { [weak self] in self?.onClick?() }
        view.onMoved = { [weak self] in self?.savePosition() }
        view.makeMenu = { [weak self] in self?.makeMenu?() }
        view.tooltip = { [weak self] in self?.tooltip?() ?? "" }
        panel.contentView = view
        self.panel = panel; self.view = view
        return panel
    }

    private func savedSpots() -> [String: CGPoint] {
        guard let raw = defaults.dictionary(forKey: "companionPositions") as? [String: [Double]] else { return [:] }
        return raw.compactMapValues { $0.count == 2 && $0.allSatisfy(\.isFinite) ? CGPoint(x: $0[0], y: $0[1]) : nil }
    }

    private func savePosition() {
        guard let panel, let record = CompanionPlacement.record(frame: panel.frame, screens: Self.screens()) else { return }
        var raw = (defaults.dictionary(forKey: "companionPositions") as? [String: [Double]]) ?? [:]
        raw[record.key] = [Double(record.offset.x), Double(record.offset.y)]
        // A handful of screens is plenty; an endless list of one-off projectors is not kept.
        if raw.count > 8, let drop = raw.keys.first(where: { $0 != record.key }) { raw[drop] = nil }
        defaults.set(raw, forKey: "companionPositions")
        defaults.set(record.key, forKey: "companionLastScreen")
    }

    /// Connected screens, the menu-bar screen first, keyed by the display's UUID (stable across reboots and rearrangements).
    static func screens() -> [CompanionPlacement.Screen] {
        NSScreen.screens.map { screen in
            var key = "main"
            if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let id = CGDirectDisplayID(number.uint32Value)
                if let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(), let text = CFUUIDCreateString(nil, uuid) as String? {
                    key = text
                } else { key = "display-\(id)" }
            }
            return CompanionPlacement.Screen(key: key, frame: screen.visibleFrame)
        }
    }

    /// Pilot as an image for menus and Settings, drawn in the appearance of wherever it is shown.
    static func image(_ mood: CompanionMood, points: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: points, height: points), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            CompanionRenderer.draw(mood: mood, appearance: dark ? .dark : .light, in: context, rect: rect)
            return true
        }
        return image
    }
}
