import AppKit
import UniformTypeIdentifiers
import UsageCore

/// The share image preview (0.10.0 C3): a small window with the picture, Wide / Square, Copy, Save… (NSSavePanel) and Close. The image is
/// drawn here from `CompanionShareContent` (fixed agent name, window tag, share left, wordmark, repository address); nothing is uploaded,
/// and nothing is copied or saved until a button is pressed. Return copies, Command-S saves, Escape closes.
final class ShareImageWindowController: NSObject, NSWindowDelegate {
    private let content: CompanionShareContent
    private let l: L10n
    private var format: CompanionShareFormat = .wide
    private(set) var window: NSWindow?
    private let imageView = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private var imageWidth: NSLayoutConstraint?, imageHeight: NSLayoutConstraint?
    private var appearanceObservation: NSKeyValueObservation?
    var onClose: (() -> Void)?

    init(content: CompanionShareContent, language: L10n) {
        self.content = content; self.l = language
        super.init()
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func present() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    // MARK: Image

    private var appearance: CompanionAppearance {
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    private func png() -> Data? { CompanionShareRenderer.pngData(content, appearance: appearance, format: format) }

    private func refresh() {
        guard let cg = CompanionShareRenderer.image(content, appearance: appearance, format: format) else { return }
        imageView.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        let width: CGFloat = format == .wide ? 480 : 360
        imageWidth?.constant = width
        imageHeight?.constant = (width * CGFloat(format.height) / CGFloat(format.width)).rounded()
        imageView.setAccessibilityLabel(content.accessibilityLabel)
        window?.layoutIfNeeded()
    }

    // MARK: Window

    private func build() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = l.text("share.title")
        window.isReleasedWhenClosed = false
        window.delegate = self
        // The picture follows a system appearance change while the window is open.
        appearanceObservation = window.observe(\.effectiveAppearance) { [weak self] _, _ in self?.refresh() }

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageFrameStyle = .none
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 8; imageView.layer?.masksToBounds = true
        imageView.layer?.borderWidth = 0.5; imageView.layer?.borderColor = NSColor.separatorColor.cgColor
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.setAccessibilityRole(.image)
        imageWidth = imageView.widthAnchor.constraint(equalToConstant: 480)
        imageHeight = imageView.heightAnchor.constraint(equalToConstant: 252)
        NSLayoutConstraint.activate([imageWidth!, imageHeight!])

        let segments = NSSegmentedControl(labels: [l.text("share.wide"), l.text("share.square")], trackingMode: .selectOne, target: self, action: #selector(formatChanged(_:)))
        segments.selectedSegment = 0
        segments.setAccessibilityLabel(l.text("share.format"))

        let note = NSTextField(wrappingLabelWithString: l.text("share.note"))
        note.font = .systemFont(ofSize: 11); note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = 480

        status.font = .systemFont(ofSize: 11); status.textColor = .secondaryLabelColor
        status.setAccessibilityRole(.staticText)

        let close = NSButton(title: l.text("share.close"), target: self, action: #selector(closePressed))
        close.keyEquivalent = "\u{1b}"
        let save = NSButton(title: l.text("share.save"), target: self, action: #selector(save))
        save.keyEquivalent = "s"; save.keyEquivalentModifierMask = .command
        let copy = NSButton(title: l.text("share.copy"), target: self, action: #selector(copyImage))
        copy.keyEquivalent = "\r"
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [status, spacer, close, save, copy])
        buttons.orientation = NSUserInterfaceLayoutOrientation.horizontal; buttons.spacing = 8; buttons.alignment = NSLayoutConstraint.Attribute.centerY

        let stack = NSStackView(views: [imageView, segments, note, buttons])
        stack.orientation = NSUserInterfaceLayoutOrientation.vertical; stack.alignment = NSLayoutConstraint.Attribute.centerX; stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 18, right: 20)
        buttons.widthAnchor.constraint(equalToConstant: 480).isActive = true
        note.widthAnchor.constraint(equalToConstant: 480).isActive = true
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        window.center()
        window.defaultButtonCell = copy.cell as? NSButtonCell
        self.window = window
    }

    func windowWillClose(_ notification: Notification) { appearanceObservation = nil; onClose?() }

    // MARK: Actions

    @objc private func formatChanged(_ sender: NSSegmentedControl) {
        format = sender.selectedSegment == 1 ? .square : .wide
        status.stringValue = ""
        refresh()
        window?.setContentSize(window?.contentView?.fittingSize ?? .zero)
    }

    @objc private func closePressed() { window?.close() }

    @objc private func copyImage() {
        guard let data = png() else { return tell(l.text("share.failed")) }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(data, forType: .png)
        if let tiff = NSImage(data: data)?.tiffRepresentation { board.setData(tiff, forType: .tiff) }
        tell(l.text("share.copied"))
    }

    @objc private func save() {
        guard let window, let data = png() else { return tell(l.text("share.failed")) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "QuotaPilot-share.png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            // Owner-only, through a same-folder temporary file and an atomic replace (a failed save leaves the old image alone); the panel already asked about overwriting.
            self.tell(self.l.text(Portable.writePrivate(data, to: url) ? "share.saved" : "share.failed"))
        }
    }

    /// Shows the result next to the buttons and says it to VoiceOver once.
    private func tell(_ text: String) {
        status.stringValue = text
        NSAccessibility.post(element: status, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// The small offer that appears next to Pilot after a celebrated reset: one button that opens the preview, and a dismiss button. It is a
/// child of Pilot's window (it moves with it), never takes focus, hides itself after `lifetime` seconds, needs no motion, and uses no sound
/// or notification. The same action is always in the menus, so a keyboard user never depends on it.
/// A button that takes the click that also brings its app forward: the bubble sits in a non-activating panel while another app is in front.
private final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class CompanionOfferBubble: NSObject {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }
    static let lifetime: TimeInterval = 45
    private var panel: Panel?
    private var timer: Timer?
    private var onShare: (() -> Void)?

    var isShown: Bool { panel != nil }

    func show(title: String, dismissLabel: String, parent: NSWindow, onShare: @escaping () -> Void) {
        hide()
        self.onShare = onShare
        let share = FirstMouseButton(title: title, target: self, action: #selector(sharePressed))
        share.bezelStyle = .recessed; share.controlSize = .small; share.font = .systemFont(ofSize: 12, weight: .medium)
        let dismiss = FirstMouseButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: dismissLabel) ?? NSImage(), target: self, action: #selector(dismissPressed))
        dismiss.isBordered = false; dismiss.imagePosition = .imageOnly; dismiss.contentTintColor = .secondaryLabelColor
        dismiss.setAccessibilityLabel(dismissLabel); dismiss.toolTip = dismissLabel
        let row = NSStackView(views: [share, dismiss])
        row.orientation = .horizontal; row.spacing = 4; row.alignment = .centerY
        row.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 6)
        let background = NSVisualEffectView()
        background.material = .popover; background.state = .active; background.blendingMode = .behindWindow
        background.wantsLayer = true; background.layer?.cornerRadius = 10; background.layer?.masksToBounds = true
        row.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: background.leadingAnchor), row.trailingAnchor.constraint(equalTo: background.trailingAnchor),
                                     row.topAnchor.constraint(equalTo: background.topAnchor), row.bottomAnchor.constraint(equalTo: background.bottomAnchor)])
        let size = row.fittingSize
        let panel = Panel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.contentView = background
        let area = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? parent.frame
        panel.setFrame(CompanionPlacement.offerFrame(size: size, beside: parent.frame, in: area), display: true)
        panel.level = parent.level
        panel.collectionBehavior = parent.collectionBehavior   // the same Spaces behaviour as Pilot
        parent.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        self.panel = panel
        timer = Timer.scheduledTimer(withTimeInterval: Self.lifetime, repeats: false) { [weak self] _ in self?.hide() }
    }

    /// Keeps the bubble beside Pilot after Pilot's size changed.
    func reposition(beside parent: NSWindow) {
        guard let panel else { return }
        let area = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? parent.frame
        panel.setFrame(CompanionPlacement.offerFrame(size: panel.frame.size, beside: parent.frame, in: area), display: true)
    }

    func hide() {
        timer?.invalidate(); timer = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil) }
        panel = nil; onShare = nil
    }

    // The panel is torn down on the next run-loop turn, never inside the button's own action.
    @objc private func sharePressed() {
        let action = onShare
        DispatchQueue.main.async { [weak self] in self?.hide(); action?() }
    }
    @objc private func dismissPressed() { DispatchQueue.main.async { [weak self] in self?.hide() } }
}
