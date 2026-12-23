import AppKit
import UsageCore
import UsageTransport

/// Things the Settings window asks the app to do. Each one reuses the action the menu bar already has.
enum SettingsAction {
    case toggleUpdateChecks, toggleAutoShare, previewShare, forgetShared
    case checkUpdates, updateNow
    case setUpdateChannel(UpdateChannel)
    case toggleShareCategory(ShareCategory)
    case connectBridge(String), deepSeekKey
    case exportUsageEvents, showLocalModels
}

/// Tabbed preferences window. Every change is validated and applied immediately; there is no Cancel/Apply.
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    private var settings: WidgetSettings
    private let applySettings: (WidgetSettings) -> Void
    private let windows: [(String, String)]
    /// Runs an app-level action (sharing, connecting agents, export, local models).
    var perform: ((SettingsAction) -> Void)?
    /// The app's current settings, read after an action so checkboxes show what really happened (an alert may have been cancelled).
    var currentSettings: (() -> WidgetSettings)?
    var codexInstalled: () -> Bool = { true }
    /// The Updates section of General: the app's latest check result and what "Update now" would do.
    var updateSummary: (() -> UpdateSummary?)? { didSet { refreshUpdates() } }
    var updateChecking: () -> Bool = { false }
    var copy: ((String) -> Void)?
    /// Asks the person to confirm turning on a switch that reads other agents' files ("agentLogs",
    /// "autoConnect"). Returns false when they cancel; the checkbox then goes back to off.
    var confirmEnable: ((String) -> Bool)?
    private var l: L10n
    private var builtLanguage: WidgetLanguage
    /// The interval error stays visible until the next valid interval edit.
    private var intervalError: String?
    private var intervalEdited = false
    private var wellTimer: DispatchWorkItem?

    private static let size = NSSize(width: 520, height: 700)
    private static let contentWidth: CGFloat = 452
    /// Tab header and page area. A segmented control draws the same in light and dark and leaves each page free of the
    /// tab view's chrome; the pages are swapped in and out of `pageArea`.
    private let tabBar = NSSegmentedControl()
    private let pageArea = NSView()
    private var pages: [NSView] = []
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private var isBuilding = false

    // General
    private let languageMenu = NSPopUpButton()
    private let openAtLogin = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let updateChecks = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let alerts = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let resetNotify = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let eco = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let versionValue = NSTextField(labelWithString: "")
    private let latestValue = NSTextField(labelWithString: "")
    private let checkedValue = NSTextField(labelWithString: "")
    private let channelMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let checkButton = NSButton(title: "", target: nil, action: nil)
    private let updateNowButton = NSButton(title: "", target: nil, action: nil)
    private let updateStatus = NSTextField(wrappingLabelWithString: "")
    private let updateHow = NSTextField(wrappingLabelWithString: "")
    private let updateCommand = NSTextField(wrappingLabelWithString: "")
    private let copyButton = NSButton(title: "", target: nil, action: nil)
    private let autoUpdateBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let updateNotes = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "", target: nil, action: nil)
    private let reportButton = NSButton(title: "", target: nil, action: nil)
    private let reportNote = NSTextField(wrappingLabelWithString: "")
    /// The version this run was updated to (shown once, until the next check), or nil.
    var updatedNotice: (() -> String?)?
    // Card
    private let styleMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let preview = CardPreviewView()
    private let multiple = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var quotaChecks: [(String, NSButton)] = []
    private let sortMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let quotaDisplayMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let windowsPerAgentMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let pinMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let pinOptions = ["", "codex", "claude", "antigravity", "cursor"]
    private var fieldBoxes: [NSButton] = []
    private var systemBoxes: [NSButton] = []
    private let temperatureMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let colorModeMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let textWell = NSColorWell()
    private let backgroundWell = NSColorWell()
    // Companion
    private let companionShow = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let companionSizeMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    private let companionOnTop = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let companionShare = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    // Agents
    private let autoConnect = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoContinue = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let bridges = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    // Privacy
    private let agentLogs = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let claudeDesktop = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoShare = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var shareBoxes: [(ShareCategory, NSButton)] = []
    // Advanced
    private let intervalField = NSTextField()
    private let intervalMenu = NSPopUpButton()
    private let rateMenu = NSPopUpButton()

    init(settings: WidgetSettings, windows: [(String, String)], onApply: @escaping (WidgetSettings) -> Void) {
        self.settings = settings; applySettings = onApply; self.windows = windows
        l = L10n(settings.language); builtLanguage = settings.language
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.level = .floating
        NotificationCenter.default.addObserver(self, selector: #selector(flushWell), name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(flushWell), name: NSColorPanel.willCloseNotification, object: nil)
        let content = NSView(frame: NSRect(origin: .zero, size: Self.size))
        tabBar.segmentStyle = .automatic; tabBar.trackingMode = .selectOne
        tabBar.target = self; tabBar.action = #selector(tabClicked)
        pageArea.frame = NSRect(x: 10, y: 52, width: Self.size.width - 20, height: Self.size.height - 100)
        pageArea.autoresizingMask = [.width, .height]
        errorLabel.frame = NSRect(x: 20, y: 6, width: Self.size.width - 40, height: 44)
        errorLabel.font = .systemFont(ofSize: 11); errorLabel.textColor = .systemRed
        errorLabel.cell?.truncatesLastVisibleLine = false
        errorLabel.autoresizingMask = [.width]
        content.addSubview(pageArea); content.addSubview(tabBar); content.addSubview(errorLabel)
        window.contentView = content
        window.center()
        buildTabs()
    }
    required init?(coder: NSCoder) { fatalError("Not used") }

    func present() {
        showWindow(nil); NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }

    /// Selects a tab by index (used by the screenshot hook and when the language changes).
    func select(tab index: Int) {
        guard pages.indices.contains(index) else { return }
        tabBar.selectedSegment = index
        pageArea.subviews.forEach { $0.removeFromSuperview() }
        let page = pages[index]
        page.frame = pageArea.bounds; page.autoresizingMask = [.width, .height]
        pageArea.addSubview(page)
    }
    @objc private func tabClicked() { select(tab: tabBar.selectedSegment) }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Esc closes the window.
    override func cancelOperation(_ sender: Any?) { close() }

    /// Anything can change the app's settings while this window is open (menu bar, alerts, a finished bridge install).
    /// Takes the whole current settings and updates every control, without applying anything.
    func sync(_ app: WidgetSettings) {
        settings = app
        if app.language != builtLanguage {
            // Rebuild after any open popup has finished closing, so the labels switch to the new language at once.
            DispatchQueue.main.async { [weak self] in self?.rebuildIfLanguageChanged() }
            return
        }
        isBuilding = true
        defer { isBuilding = false }
        func on(_ value: Bool) -> NSControl.StateValue { value ? .on : .off }
        languageMenu.selectItem(at: WidgetLanguage.allCases.firstIndex(of: app.language) ?? 0)
        openAtLogin.state = on(LoginItem.isEnabled)
        updateChecks.state = on(app.updateChecksEnabled)
        autoUpdateBox.state = on(app.autoUpdateEnabled)
        alerts.state = on(app.quotaAlertsEnabled)
        resetNotify.state = on(app.quotaResetNotifyEnabled)
        eco.state = on(app.options.energySaver)
        styleMenu.selectItem(at: CardStyle.allCases.firstIndex(of: app.cardStyle ?? .detailed) ?? 0)
        multiple.state = on(app.options.multiple)
        for (id, box) in quotaChecks { box.state = on(app.options.windowIDs.contains(id)) }
        sortMenu.selectItem(at: QuotaSort.allCases.firstIndex(of: app.quotaSort ?? .detected) ?? 0)
        quotaDisplayMenu.selectItem(at: QuotaDisplay.allCases.firstIndex(of: app.quotaDisplayMode) ?? 0)
        windowsPerAgentMenu.selectItem(at: WindowsPerAgent.allCases.firstIndex(of: app.windowsPerAgentMode) ?? 0)
        pinMenu.selectItem(at: pinOptions.firstIndex(of: app.pinnedProviders?.first ?? "") ?? 0)
        for box in fieldBoxes { if let raw = box.identifier?.rawValue, let field = CardField(rawValue: raw) { box.state = on(app.shows(field)) } }
        for box in systemBoxes { if let raw = box.identifier?.rawValue, let field = SystemField(rawValue: raw) { box.state = on(app.showsSystem(field)) } }
        temperatureMenu.selectItem(at: app.usesFahrenheit ? 1 : 0)
        colorModeMenu.selectItem(at: app.options.customColors ? 1 : 0)
        if Self.rgb(textWell.color) != app.options.foreground { textWell.color = Self.nsColor(app.options.foreground) }
        if Self.rgb(backgroundWell.color) != app.options.background { backgroundWell.color = Self.nsColor(app.options.background) }
        companionShow.state = on(app.companionEnabled)
        companionSizeMenu.selectItem(at: CompanionSize.allCases.firstIndex(of: app.companionSizeValue) ?? 1)
        companionOnTop.state = on(app.companionOnTopEnabled)
        companionShare.state = on(app.companionShareOnResetEnabled)
        companionSizeMenu.isEnabled = app.companionEnabled; companionOnTop.isEnabled = app.companionEnabled; companionShare.isEnabled = app.companionEnabled
        autoConnect.state = on(app.autoConnectEnabled)
        autoContinue.state = on(app.autoContinueEnabled)
        bridges.state = on(app.options.bridges)
        agentLogs.state = on(app.agentLogsEnabled)
        claudeDesktop.state = on(app.claudeDesktopEnabled)
        autoShare.state = on(app.autoShareEnabled)
        for (category, box) in shareBoxes { box.state = on(app.sharedCategories.contains(category)) }
        if intervalField.currentEditor() == nil { intervalField.stringValue = String(app.intervalValue) }
        intervalMenu.selectItem(at: TimeUnit.intervalUnits.firstIndex(of: app.intervalUnit) ?? 1)
        rateMenu.selectItem(at: TimeUnit.rateUnits.firstIndex(of: app.rateUnit) ?? 2)
        refreshUpdates()
        updatePreview()
    }

    /// Rebuilds every tab from the app's current settings, e.g. once a bridge install has finished and the Agents tab
    /// should show the new state.
    func reload(_ app: WidgetSettings) {
        settings = app
        buildTabs()
    }

    private func rebuildIfLanguageChanged() {
        if let app = currentSettings?() { settings = app }
        if settings.language != builtLanguage { buildTabs() }
    }

    // MARK: Building

    private func buildTabs() {
        isBuilding = true
        defer { isBuilding = false }
        l = L10n(settings.language); builtLanguage = settings.language
        window?.title = "Coderation · " + l.text("settings")
        let selected = max(0, tabBar.selectedSegment)
        quotaChecks = []; fieldBoxes = []; systemBoxes = []; shareBoxes = []
        let built: [(String, NSView)] = [("tab.general", generalPage()), ("tab.card", cardPage()), ("tab.companion", companionPage()), ("tab.agents", agentsPage()),
                                         ("tab.privacy", privacyPage()), ("tab.advanced", advancedPage())]
        pages = built.map(\.1)
        tabBar.segmentCount = built.count
        for (index, entry) in built.enumerated() {
            tabBar.setLabel(l.text(entry.0), forSegment: index)
            tabBar.setWidth(0, forSegment: index)
        }
        tabBar.sizeToFit()
        tabBar.frame.origin = NSPoint(x: (Self.size.width - tabBar.frame.width) / 2, y: Self.size.height - 40)
        select(tab: selected)
    }

    private func page(_ rows: [NSView]) -> NSView {
        let container = NSView()
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            stack.widthAnchor.constraint(equalToConstant: Self.contentWidth)])
        for view in rows { view.setContentHuggingPriority(.defaultLow, for: .horizontal) }
        return container
    }

    private func note(_ text: String, size: CGFloat = 11, width: CGFloat = contentWidth) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: size); field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = width
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    private func heading(_ key: String) -> NSTextField {
        let field = NSTextField(labelWithString: l.text(key))
        field.font = .systemFont(ofSize: 12, weight: .semibold)
        return field
    }

    /// Label column on the left (wraps when a language needs more room), control on the right.
    private func row(_ key: String, _ controls: [NSView], labelWidth: CGFloat = 176) -> NSView {
        let label = NSTextField(wrappingLabelWithString: l.text(key))
        label.preferredMaxLayoutWidth = labelWidth
        label.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        let stack = NSStackView(views: [label] + controls)
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 8
        stack.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        return stack
    }

    private func check(_ box: NSButton, _ key: String, on: Bool, help: String? = nil, action: Selector = #selector(changed), id: String? = nil) -> NSButton {
        box.identifier = id.map { NSUserInterfaceItemIdentifier($0) }
        box.title = l.text(key); box.state = on ? .on : .off
        box.target = self; box.action = action
        box.toolTip = help
        return box
    }

    private func popup(_ menu: NSPopUpButton, _ titles: [String], selected: Int, width: CGFloat) -> NSPopUpButton {
        menu.removeAllItems(); menu.addItems(withTitles: titles); menu.selectItem(at: max(0, selected))
        menu.target = self; menu.action = #selector(changed)
        menu.translatesAutoresizingMaskIntoConstraints = false
        menu.widthAnchor.constraint(equalToConstant: width).isActive = true
        return menu
    }

    private func button(_ title: String, _ action: Selector, id: String? = nil) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        if let id { button.identifier = NSUserInterfaceItemIdentifier(id) }
        return button
    }

    private func generalPage() -> NSView {
        let language = popup(languageMenu, WidgetLanguage.allCases.map { $0 == .system ? l.text("system") : $0.nativeName },
                             selected: WidgetLanguage.allCases.firstIndex(of: settings.language) ?? 0, width: 240)
        language.setAccessibilityLabel(l.text("language"))
        // Language changes rebuild the window, so it has its own action.
        language.action = #selector(languageChanged)
        openAtLogin.state = LoginItem.isEnabled ? .on : .off
        let login = check(openAtLogin, "openAtLogin", on: LoginItem.isEnabled, help: l.text("openAtLoginHelp"))
        let updates = check(updateChecks, "autoUpdateChecks", on: settings.updateChecksEnabled, action: #selector(updateChecksClicked))
        let updatesSection = updatesSection()
        let autoUpdate = check(autoUpdateBox, "upd.autoLabelNotify", on: settings.autoUpdateEnabled, help: l.text("upd.autoHelpNotifyOnly"))
        let alertsBox = check(alerts, "quotaAlerts", on: settings.quotaAlertsEnabled, help: l.text("quotaAlertsHelp"))
        let resetBox = check(resetNotify, "quotaResetNotify", on: settings.quotaResetNotifyEnabled, help: l.text("quotaResetNotifyHelp"))
        let saver = check(eco, "eco", on: settings.options.energySaver)
        return page([row("language", [language]), login, note(l.text("openAtLoginHelp")), alertsBox,
                     note(l.text("quotaAlertsHelp")), resetBox, note(l.text("quotaResetNotifyHelp")), saver, updatesSection, updates, autoUpdate, note(l.text("upd.autoHelpNotifyOnly")), reportSection()])
    }

    /// "Report a problem": copies the redacted diagnostics and opens the repository's bug form. QuotaPilot sends nothing itself.
    private func reportSection() -> NSView {
        reportButton.title = l.text("report.button"); reportButton.bezelStyle = .rounded
        reportButton.target = self; reportButton.action = #selector(reportProblemClicked)
        reportNote.stringValue = l.text("report.help"); reportNote.font = .systemFont(ofSize: 11); reportNote.textColor = .secondaryLabelColor
        reportNote.preferredMaxLayoutWidth = Self.contentWidth; reportNote.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        let box = NSStackView(views: [reportButton, reportNote])
        box.orientation = .vertical; box.alignment = .leading; box.spacing = 6
        return box
    }

    private var reporting = false

    @objc private func reportProblemClicked() {
        guard !reporting else { return }   // a second click while the report is being built would open a second browser tab
        reporting = true; reportButton.isEnabled = false
        let current = settings
        DispatchQueue.global(qos: .userInitiated).async {
            let text = DoctorReport.complete(version: Self.appVersion, home: FileManager.default.homeDirectoryForCurrentUser.path,
                                             overrides: current.agentOverrides, settings: current).diagnosticsText()
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                let copied = NSPasteboard.general.setString(text, forType: .string)
                self.reportNote.stringValue = self.l.text(copied ? "report.copied" : "report.failed")
                NSWorkspace.shared.open(ReportProblem.issueURL)
                self.reporting = false; self.reportButton.isEnabled = true
            }
        }
    }

    /// Version, latest version for the channel, last check, channel, and the two buttons. Same wording as the tray's General page.
    private func updatesSection() -> NSView {
        channelMenu.removeAllItems()
        channelMenu.addItems(withTitles: UpdateChannel.allCases.map { l.text("upd.channel." + $0.rawValue) })
        channelMenu.target = self; channelMenu.action = #selector(channelChanged)
        channelMenu.setAccessibilityLabel(l.text("upd.channel"))
        checkButton.title = l.text("upd.check"); checkButton.bezelStyle = .rounded
        checkButton.target = self; checkButton.action = #selector(checkUpdatesClicked)
        updateNowButton.title = l.text("upd.now"); updateNowButton.bezelStyle = .rounded
        updateNowButton.target = self; updateNowButton.action = #selector(updateNowClicked)
        copyButton.title = l.text("upd.copy"); copyButton.bezelStyle = .rounded
        copyButton.target = self; copyButton.action = #selector(copyCommandClicked)
        for field in [updateStatus, updateHow] { field.font = .systemFont(ofSize: 11); field.preferredMaxLayoutWidth = Self.contentWidth; field.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true }
        updateStatus.font = .systemFont(ofSize: 12, weight: .medium)
        updateHow.textColor = .secondaryLabelColor
        updateNotes.font = .systemFont(ofSize: 11); updateNotes.textColor = .secondaryLabelColor
        updateNotes.preferredMaxLayoutWidth = Self.contentWidth; updateNotes.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        retryButton.title = l.text("upd.retry"); retryButton.bezelStyle = .rounded
        retryButton.target = self; retryButton.action = #selector(checkUpdatesClicked)
        updateCommand.font = .monospacedSystemFont(ofSize: 11, weight: .regular); updateCommand.isSelectable = true
        updateCommand.preferredMaxLayoutWidth = Self.contentWidth - 100
        let commandRow = row([updateCommand, copyButton])
        let box = NSStackView(views: [heading("upd.section"), row("upd.version", [versionValue]), row("upd.latest", [latestValue]),
                                      row("upd.lastChecked", [checkedValue]), row("upd.channel", [channelMenu]),
                                      row([checkButton, updateNowButton, retryButton]), updateStatus, updateNotes, updateHow, commandRow])
        box.orientation = .vertical; box.alignment = .leading; box.spacing = 8
        refreshUpdates()
        return box
    }

    /// Shows the app's latest check result. Called when the page is built and whenever a check starts or ends.
    func refreshUpdates() {
        guard let summary = updateSummary?() else { return }
        let checking = updateChecking()
        versionValue.stringValue = summary.current
        latestValue.stringValue = summary.latestText
        if let stamp = summary.lastChecked {
            let formatter = DateFormatter(); formatter.locale = l.locale; formatter.dateStyle = .medium; formatter.timeStyle = .short
            checkedValue.stringValue = formatter.string(from: stamp)
        } else { checkedValue.stringValue = l.text("upd.never") }
        channelMenu.selectItem(at: UpdateChannel.allCases.firstIndex(of: summary.channel) ?? 0)
        checkButton.title = checking ? l.text("upd.checking") : l.text("upd.check"); checkButton.isEnabled = !checking
        updateNowButton.isHidden = !summary.canUpdateNow; updateNowButton.isEnabled = !checking
        var status = checking ? l.text("upd.checking") : summary.status(l)
        // Right after a restart into a newer version: say so once, in place of "You are up to date."
        if !checking, !summary.isNewer, !summary.failed, let version = updatedNotice?() { status = String(format: l.text("updatedTo"), version) }
        updateStatus.stringValue = status
        retryButton.isHidden = !summary.failed || checking
        let notes = summary.canUpdateNow ? summary.latest?.notes : nil
        updateNotes.stringValue = notes.map { l.text("upd.notes") + "\n" + $0 } ?? ""; updateNotes.isHidden = notes == nil
        updateHow.stringValue = summary.how(l) ?? ""; updateHow.isHidden = updateHow.stringValue.isEmpty
        let command = summary.command
        updateCommand.stringValue = command ?? ""
        updateCommand.superview?.isHidden = command == nil
    }

    private func cardPage() -> NSView {
        let style = popup(styleMenu, CardStyle.allCases.map { l.text("style." + $0.rawValue) },
                          selected: CardStyle.allCases.firstIndex(of: settings.cardStyle ?? .detailed) ?? 0, width: 270)
        style.action = #selector(styleChanged)
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 58).isActive = true
        preview.setAccessibilityLabel(l.text("preview"))

        let many = check(multiple, "multiple", on: settings.options.multiple, help: l.text("selectionHint"))
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder; scroll.drawsBackground = true
        let list = NSView(frame: NSRect(x: 0, y: 0, width: Self.contentWidth - 20, height: max(90, CGFloat(windows.count) * 24)))
        for (index, pair) in windows.enumerated() {
            let box = NSButton(checkboxWithTitle: pair.1, target: self, action: #selector(quotaToggled(_:)))
            box.frame = NSRect(x: 6, y: list.frame.height - CGFloat(index + 1) * 24, width: list.frame.width - 12, height: 22)
            box.state = settings.options.windowIDs.contains(pair.0) ? .on : .off
            box.toolTip = pair.1; list.addSubview(box); quotaChecks.append((pair.0, box))
        }
        scroll.documentView = list
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let sort = popup(sortMenu, QuotaSort.allCases.map { l.text("sort." + $0.rawValue) },
                         selected: QuotaSort.allCases.firstIndex(of: settings.quotaSort ?? .detected) ?? 0, width: 150)
        let display = popup(quotaDisplayMenu, QuotaDisplay.allCases.map { l.text($0 == .used ? "quotaDisplayUsed" : "quotaDisplayRemaining") },
                            selected: QuotaDisplay.allCases.firstIndex(of: settings.quotaDisplayMode) ?? 0, width: 150)
        let perAgent = popup(windowsPerAgentMenu, WindowsPerAgent.allCases.map { l.text($0 == .all ? "windowsPerAgentAll" : "windowsPerAgentTightest") },
                             selected: WindowsPerAgent.allCases.firstIndex(of: settings.windowsPerAgentMode) ?? 0,
                             width: max(150, WindowsPerAgent.allCases.map { (l.text($0 == .all ? "windowsPerAgentAll" : "windowsPerAgentTightest") as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width }.max()! + 44))
        let names = ["codex": "Codex", "claude": "Claude", "antigravity": "Antigravity", "cursor": "Grok Build"]
        let pin = popup(pinMenu, pinOptions.map { $0.isEmpty ? l.text("pinNone") : l.text("pinFirst") + " " + names[$0, default: $0] },
                        selected: pinOptions.firstIndex(of: settings.pinnedProviders?.first ?? "") ?? 0, width: 150)

        let fieldGrid = checkGrid(CardField.allCases.map { field in
            let box = NSButton(checkboxWithTitle: l.text("field." + field.rawValue), target: self, action: #selector(changed))
            box.state = settings.shows(field) ? .on : .off
            box.identifier = NSUserInterfaceItemIdentifier(field.rawValue)
            fieldBoxes.append(box); return box
        }, columns: 4)
        var systemViews: [NSView] = SystemField.allCases.map { field in
            let box = NSButton(checkboxWithTitle: l.text("system." + field.rawValue), target: self, action: #selector(changed))
            box.state = settings.showsSystem(field) ? .on : .off
            box.identifier = NSUserInterfaceItemIdentifier(field.rawValue)
            systemBoxes.append(box); return box
        }
        systemViews.append(popup(temperatureMenu, ["°C", "°F"], selected: settings.usesFahrenheit ? 1 : 0, width: 64))
        let systemRow = NSStackView(views: systemViews)
        systemRow.orientation = .horizontal; systemRow.spacing = 12; systemRow.alignment = .centerY

        let mode = popup(colorModeMenu, [l.text("colorSystem"), l.text("colorCustom")], selected: settings.options.customColors ? 1 : 0, width: 130)
        mode.action = #selector(changed)
        for well in [textWell, backgroundWell] {
            well.translatesAutoresizingMaskIntoConstraints = false
            well.widthAnchor.constraint(equalToConstant: 44).isActive = true
            well.heightAnchor.constraint(equalToConstant: 24).isActive = true
            well.target = self; well.action = #selector(wellChanged)
        }
        textWell.color = Self.nsColor(settings.options.foreground); backgroundWell.color = Self.nsColor(settings.options.background)
        textWell.setAccessibilityLabel(l.text("textColor")); backgroundWell.setAccessibilityLabel(l.text("backgroundColor"))
        let colorRow = NSStackView(views: [labelled("textColor", textWell), labelled("backgroundColor", backgroundWell)])
        colorRow.orientation = .horizontal; colorRow.spacing = 18; colorRow.alignment = .centerY
        updatePreview()

        let selectionHint = note(l.text("selectionHint"))
        return page([row("cardStyle", [style]), preview, many, scroll, selectionHint,
                     row("quotaSort", [sort, pin]), row("quotaDisplay", [display]), note(l.text("quotaDisplayHelp")),
                     row("windowsPerAgent", [perAgent]), note(l.text("windowsPerAgentHelp")), heading("cardFields"), fieldGrid,
                     heading("systemFields"), systemRow, row("colorMode", [mode]), colorRow])
    }

    /// The quota companion: show it, its size, always on top, and every pose (hover one for an example of its line).
    private func companionPage() -> NSView {
        let show = check(companionShow, "companion.show", on: settings.companionEnabled)
        let sizes = CompanionSize.allCases.map { l.text("companion.size." + $0.rawValue) }
        let size = popup(companionSizeMenu, sizes, selected: CompanionSize.allCases.firstIndex(of: settings.companionSizeValue) ?? 1,
                         width: max(120, sizes.map { ($0 as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width }.max()! + 44))
        size.setAccessibilityLabel(l.text("companion.size"))
        let onTop = check(companionOnTop, "companion.onTop", on: settings.companionOnTopEnabled)
        let share = check(companionShare, "share.offerSetting", on: settings.companionShareOnResetEnabled)
        companionSizeMenu.isEnabled = settings.companionEnabled; companionOnTop.isEnabled = settings.companionEnabled; companionShare.isEnabled = settings.companionEnabled
        let poses = CompanionMood.allCases.map { mood -> NSView in
            let image = NSImageView(image: CompanionController.image(mood, points: 56))
            image.imageScaling = .scaleNone
            let sample = CompanionState(mood: mood, windowID: mood == .unknown ? nil : "codex:primary", resetsAt: nil,
                                        agentName: mood == .unknown ? nil : "Codex", windowDurationMins: mood == .unknown ? nil : 300,
                                        leftPercent: [.cruising: 72, .alert: 35, .worried: 8, .grounded: 0, .celebrating: 100][mood])
            image.toolTip = l.companionLine(sample)
            image.setAccessibilityLabel(image.toolTip)
            return image
        }
        let gallery = NSStackView(views: poses)
        gallery.orientation = .horizontal; gallery.spacing = 12; gallery.alignment = .centerY
        return page([show, row("companion.size", [size]), onTop, share, gallery, note(l.text("companion.help")), note(l.text("companion.helpMotion"))])
    }

    private func labelled(_ key: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: l.text(key))
        let stack = NSStackView(views: [label, control])
        stack.orientation = .horizontal; stack.spacing = 6; stack.alignment = .centerY
        return stack
    }

    private func checkGrid(_ boxes: [NSButton], columns: Int) -> NSView {
        let rows = stride(from: 0, to: boxes.count, by: columns).map { start -> NSView in
            let slice = Array(boxes[start..<min(start + columns, boxes.count)])
            for box in slice { box.widthAnchor.constraint(equalToConstant: (Self.contentWidth - CGFloat(columns - 1) * 6) / CGFloat(columns)).isActive = true }
            let stack = NSStackView(views: slice)
            stack.orientation = .horizontal; stack.spacing = 6; stack.alignment = .centerY; stack.distribution = .fill
            return stack
        }
        let grid = NSStackView(views: rows)
        grid.orientation = .vertical; grid.alignment = .leading; grid.spacing = 4
        return grid
    }

    private var doctorCache: (key: String, report: DoctorReport)?
    private var doctorPendingKey: String?
    private static var appVersion: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "" }

    /// The doctor report for these overrides. Searching folders can be slow (external or network disks), so it runs off the main
    /// thread: nil until the first answer arrives, then the tab rebuilds once with it.
    private func doctorReport(_ overrides: AgentOverrides) -> DoctorReport? {
        let key = "\(overrides.codexHome ?? "")|\(overrides.codexPath ?? "")|\(overrides.claudeHome ?? "")"
        if let cache = doctorCache, cache.key == key { return cache.report }
        guard doctorPendingKey != key else { return nil }
        doctorPendingKey = key
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = DoctorReport.make(version: Self.appVersion, home: FileManager.default.homeDirectoryForCurrentUser.path, overrides: overrides)
            DispatchQueue.main.async {
                guard let self else { return }
                self.doctorPendingKey = nil
                self.doctorCache = (key, report)
                self.buildTabs()
            }
        }
        return nil
    }

    private func agentsPage() -> NSView {
        func state(_ installed: Bool, _ connected: Bool) -> String { installed ? l.text(connected ? "connected" : "notConnected") : l.text("notInstalled") }
        let tokens = settings.agentLogsEnabled ? l.text("agentTokensAuto") : l.text("agentLogsOff")
        let claudeBridge = AgentDetection.bridgeInstalled("claude"), antigravityBridge = AgentDetection.bridgeInstalled("antigravity")
        func agent(_ name: String, _ status: String, button: NSButton? = nil) -> NSView {
            let title = NSTextField(labelWithString: name); title.font = .systemFont(ofSize: 13, weight: .medium)
            let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
            let head = NSStackView(views: [title, spacer] + (button.map { [$0] } ?? []))
            head.orientation = .horizontal; head.alignment = .centerY; head.spacing = 8
            head.widthAnchor.constraint(equalToConstant: Self.contentWidth).isActive = true
            let detail = note(status, size: 12)
            let stack = NSStackView(views: [head, detail])
            stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 1
            return stack
        }
        func small(_ title: String, _ action: Selector, id: String) -> NSButton {
            let b = button(title, action, id: id); b.controlSize = .small; b.font = .systemFont(ofSize: 11); return b
        }
        var rows: [NSView] = [heading("agentsDetected")]
        rows.append(agent("Codex", l.text(codexInstalled() ? "connected" : "notInstalled") + " · " + tokens))
        rows.append(agent("Claude Code", tokens + " · " + l.text("agentQuotaBridge") + ": " + state(AgentDetection.claudeInstalled, claudeBridge),
                          button: AgentDetection.claudeInstalled && !claudeBridge ? small(l.text("connectClaude"), #selector(connectBridge(_:)), id: "claude") : nil))
        let overrides = settings.agentOverrides
        let report = doctorReport(overrides)
        func fill(_ key: String, _ value: String) -> String { l.text(key).replacingOccurrences(of: "{0}", with: value) }
        func dataLine(_ d: DataLocation) -> String {
            guard let c = d.chosen else { return l.text("agent.notFound") }
            return fill("agent.dataFound", c.path) + (c.source == "chosen" ? " (" + l.text("agent.chosenByYou") + ")" : "") + (c.files == 0 ? " — " + l.text("agent.noSessions") : "")
        }
        let codexLocation = NSStackView(views: [
            note(report.map { $0.codexProgram.chosen.map { fill("agent.programFound", $0.path) } ?? l.text("agent.notFound") } ?? "…", size: 11),
            note(report.map { dataLine($0.codexData) } ?? "…", size: 11),
            row([small(l.text("agent.chooseFolder"), #selector(chooseAgentPath(_:)), id: "codex-home"),
                 small(fill("agent.chooseProgram", "codex"), #selector(chooseAgentPath(_:)), id: "codex-path")])])
        codexLocation.orientation = .vertical; codexLocation.alignment = .leading; codexLocation.spacing = 2
        rows.append(codexLocation)
        let claudeLocation = NSStackView(views: [
            note(report.map { dataLine($0.claudeData) } ?? "…", size: 11),
            row([small(l.text("agent.chooseFolder"), #selector(chooseAgentPath(_:)), id: "claude-home")])])
        claudeLocation.orientation = .vertical; claudeLocation.alignment = .leading; claudeLocation.spacing = 2
        rows.append(claudeLocation)
        var locationButtons = [small(l.text("agent.copyDiagnostics"), #selector(copyDiagnostics), id: "diagnostics")]
        if overrides != .none { locationButtons.insert(small(l.text("agent.useAuto"), #selector(chooseAgentPath(_:)), id: "auto"), at: 0) }
        rows.append(row(locationButtons))
        rows.append(agent("Antigravity CLI", l.text("agentQuotaBridge") + ": " + state(AgentDetection.antigravityInstalled, antigravityBridge),
                          button: AgentDetection.antigravityInstalled && !antigravityBridge ? small(l.text("connectAntigravity"), #selector(connectBridge(_:)), id: "antigravity") : nil))
        rows.append(agent("DeepSeek", l.text(AgentDetection.deepSeekKey(autoConnect: settings.autoConnectEnabled) == nil ? "notConnected" : "connected") + " — " + l.text("deepSeekNote"),
                          button: small(l.text("deepSeekKey"), #selector(deepSeekKey), id: "deepseek")))
        rows.append(note(l.text("cursorNote")))
        let guide = button(l.text("bridgeHelp"), #selector(connectionGuide))
        let bridgeRow = NSStackView(views: [check(bridges, "bridges", on: settings.options.bridges), guide])
        bridgeRow.orientation = .horizontal; bridgeRow.spacing = 12; bridgeRow.alignment = .centerY
        rows.append(contentsOf: apiUsageRows(small: { small($0, $1, id: $2) }))
        rows.append(contentsOf: [check(autoConnect, "autoConnect", on: settings.autoConnectEnabled, help: l.text("autoConnectHelp"), action: #selector(consentToggled(_:)), id: "autoConnect"),
                                 check(autoContinue, "autoContinue", on: settings.autoContinueEnabled, help: l.text("autoContinueHelp")),
                                 bridgeRow,
                                 note(String(format: l.text("routingInMenu"), l.text("agentCollaboration")))])
        return page(rows)
    }

    // MARK: API usage and cost (admin keys)

    private let apiService = ApiUsageService(store: SecretStores.platform(), http: OfficialHostHTTP())
    private let apiEnable = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    private func apiUsageRows(small: (String, Selector, String) -> NSButton) -> [NSView] {
        apiEnable.title = l.text("api.enable"); apiEnable.state = settings.apiUsageEnabled ? .on : .off
        apiEnable.target = self; apiEnable.action = #selector(apiEnableClicked(_:))
        var rows: [NSView] = [heading("api.title"), apiEnable, note(l.text("api.warning"))]
        if !apiService.store.isAvailable { rows.append(note(l.text("api.storeUnavailable"))) }
        for provider in ApiUsageProvider.allCases {
            let name = NSTextField(labelWithString: provider.displayName); name.font = .systemFont(ofSize: 13, weight: .medium)
            let masked = NSTextField(labelWithString: apiService.maskedKey(for: provider) ?? l.text("api.noKey"))
            masked.font = .monospacedSystemFont(ofSize: 12, weight: .regular); masked.textColor = .secondaryLabelColor
            let set = small(l.text("api.setKey"), #selector(apiSetKey(_:)), provider.rawValue); set.isEnabled = settings.apiUsageEnabled && apiService.store.isAvailable
            let delete = small(l.text("api.deleteKey"), #selector(apiDeleteKey(_:)), provider.rawValue); delete.isEnabled = apiService.hasKey(for: provider)
            rows.append(row([name, masked, set, delete]))
        }
        return rows
    }

    /// Turning it on asks first: admin keys are high-privilege.
    @objc private func apiEnableClicked(_ sender: NSButton) {
        var next = settings
        if sender.state == .on {
            let alert = NSAlert()
            alert.messageText = l.text("api.title"); alert.informativeText = l.text("api.warning")
            alert.addButton(withTitle: l.text("apply")); alert.addButton(withTitle: l.text("cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { sender.state = .off; return }
            next.apiUsageEnabled = true
        } else { next.apiUsageEnabled = false }
        settings = next; applySettings(next); buildTabs()
    }

    @objc private func apiSetKey(_ sender: NSButton) {
        guard let provider = sender.identifier.flatMap({ ApiUsageProvider(rawValue: $0.rawValue) }) else { return }
        let alert = NSAlert()
        alert.messageText = provider.displayName + " · " + l.text("api.title")
        alert.informativeText = l.text("api.keyPrompt").replacingOccurrences(of: "{0}", with: provider.displayName)
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: l.text("api.save")); alert.addButton(withTitle: l.text("cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let result = apiService.setKey(field.stringValue, for: provider)
        field.stringValue = ""
        switch result {
        case .stored: break
        case .invalid: showNotice(l.text("api.invalidKey"))
        case .storeUnavailable: showNotice(l.text("api.storeUnavailable"))
        case .failed: showNotice(l.text("api.storeUnavailable"))
        }
        applySettings(settings); buildTabs()
    }

    @objc private func apiDeleteKey(_ sender: NSButton) {
        guard let provider = sender.identifier.flatMap({ ApiUsageProvider(rawValue: $0.rawValue) }) else { return }
        let removed = apiService.deleteKey(for: provider)
        // The numbers go with the key even while the feature is off (the refresh that would drop them returns early then).
        ApiUsageCache(directory: support).remove(provider: provider)
        if !removed { showNotice(l.text("api.deleteFailed")) }
        applySettings(settings); buildTabs()
    }

    private func showNotice(_ text: String) {
        let alert = NSAlert(); alert.messageText = text; alert.addButton(withTitle: l.text("cancel")); alert.runModal()
    }

    private func row(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal; stack.spacing = 8; stack.alignment = .centerY
        return stack
    }

    /// Choose folder / program by hand when automatic detection misses it; "auto" clears all three choices.
    @objc private func chooseAgentPath(_ sender: NSButton) {
        let key = sender.identifier?.rawValue ?? ""
        var next = settings
        if key == "auto" { next.agentOverrides = .none }
        else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = key == "codex-path"; panel.canChooseDirectories = key != "codex-path"
            panel.allowsMultipleSelection = false
            panel.showsHiddenFiles = true
            panel.message = l.text(key == "codex-path" ? "agent.chooseProgram" : "agent.chooseFolder").replacingOccurrences(of: "{0}", with: "codex")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            var o = next.agentOverrides
            switch key { case "codex-home": o.codexHome = url.path; case "codex-path": o.codexPath = url.path; default: o.claudeHome = url.path }
            next.agentOverrides = o
        }
        settings = next
        applySettings(next)
        buildTabs()
    }

    private let logLevelMenu = NSPopUpButton(frame: .zero, pullsDown: false)
    @objc private func logLevelChanged() {
        var next = settings
        next.logLevelValue = logLevelMenu.indexOfSelectedItem == 1 ? .debug : .normal
        settings = next; applySettings(next)
    }
    @objc private func openLogFolder() {
        let directory = AppLog.directory()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }

    @objc private func copyDiagnostics(_ sender: NSButton) {
        let current = settings
        DispatchQueue.global(qos: .userInitiated).async {
            let text = DoctorReport.complete(version: Self.appVersion, home: FileManager.default.homeDirectoryForCurrentUser.path, overrides: current.agentOverrides, settings: current).diagnosticsText()
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                let old = sender.title
                sender.title = self.l.text("agent.copied")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { sender.title = old }
            }
        }
    }

    /// A checkbox whose long title wraps instead of being cut off; clicking the text toggles it.
    private func wrappingCheck(_ box: NSButton, _ title: String, width: CGFloat) -> NSView {
        let label = NSTextField(wrappingLabelWithString: title)
        label.preferredMaxLayoutWidth = width - 22
        label.widthAnchor.constraint(equalToConstant: width - 22).isActive = true
        label.addGestureRecognizer(NSClickGestureRecognizer(target: box, action: #selector(NSButton.performClick(_:))))
        box.setAccessibilityLabel(title)
        let stack = NSStackView(views: [box, label])
        stack.orientation = .horizontal; stack.alignment = .firstBaseline; stack.spacing = 4
        return stack
    }

    private func privacyPage() -> NSView {
        let logs = check(agentLogs, "agentLogs", on: settings.agentLogsEnabled, action: #selector(consentToggled(_:)), id: "agentLogs")
        let desktop = check(claudeDesktop, "claudeDesktopSetting", on: settings.claudeDesktopEnabled)
        let share = check(autoShare, "autoShare", on: settings.autoShareEnabled, action: #selector(autoShareClicked))
        let boxes = ShareCategory.allCases.map { category -> NSView in
            let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(shareCategoryClicked(_:)))
            box.state = settings.sharedCategories.contains(category) ? .on : .off
            box.identifier = NSUserInterfaceItemIdentifier(category.rawValue)
            shareBoxes.append((category, box))
            return wrappingCheck(box, l.text("shareKind." + category.rawValue), width: Self.contentWidth - 18)
        }
        let kinds = NSStackView(views: boxes)
        kinds.orientation = .vertical; kinds.alignment = .leading; kinds.spacing = 4
        let indent = NSStackView(views: [NSView(), kinds])
        indent.orientation = .horizontal; indent.spacing = 0
        indent.views[0].widthAnchor.constraint(equalToConstant: 18).isActive = true
        let buttons = NSStackView(views: [button(l.text("previewShare"), #selector(previewShare)), button(l.text("forgetShared"), #selector(forgetShared))])
        buttons.orientation = .horizontal; buttons.spacing = 10
        return page([heading("sectionThisMac"), logs, note(l.text("agentLogsHelp")), desktop, note(l.text("claudeDesktopSettingHelp")),
                     heading("sectionSharing"), share, note(l.text("consentShareNote")),
                     heading("shareKinds"), indent, buttons])
    }

    private func advancedPage() -> NSView {
        intervalField.stringValue = String(settings.intervalValue)
        intervalField.delegate = self; intervalField.target = self; intervalField.action = #selector(intervalChanged)
        intervalField.alignment = .right
        intervalField.translatesAutoresizingMaskIntoConstraints = false
        intervalField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        intervalField.setAccessibilityLabel(l.text("rateWindow"))
        let unit = popup(intervalMenu, TimeUnit.intervalUnits.map { l.unit($0) },
                         selected: TimeUnit.intervalUnits.firstIndex(of: settings.intervalUnit) ?? 1, width: 130)
        unit.action = #selector(intervalChanged)
        unit.setAccessibilityLabel(l.text("observationUnit"))
        let rate = popup(rateMenu, TimeUnit.rateUnits.map { l.unit($0) },
                         selected: TimeUnit.rateUnits.firstIndex(of: settings.rateUnit) ?? 2, width: 130)
        rate.setAccessibilityLabel(l.text("speedUnit"))
        let level = popup(logLevelMenu, [l.text("log.level.normal"), l.text("log.level.debug")], selected: settings.logLevelValue == .debug ? 1 : 0, width: 170)
        level.action = #selector(logLevelChanged)
        level.setAccessibilityLabel(l.text("log.level"))
        let logButtons = row([button(l.text("log.open"), #selector(openLogFolder)), button(l.text("log.copy"), #selector(copyDiagnostics(_:)))])
        return page([row("rateWindow", [intervalField, unit]), note(l.text("rangeHint")), row("speedUnit", [rate]),
                     note(l.text("settingsNote"), size: 12),
                     button(l.text("exportUsageEvents"), #selector(exportEvents)), button(l.text("localModels"), #selector(showLocalModels)),
                     heading("log.title"), row("log.level", [level]), logButtons, note(l.text("log.help"))])
    }

    // MARK: Colours and preview

    private static func nsColor(_ rgb: UsageCore.RGBColor) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb.red) / 255, green: CGFloat(rgb.green) / 255, blue: CGFloat(rgb.blue) / 255, alpha: 1)
    }
    private static func rgb(_ color: NSColor) -> UsageCore.RGBColor {
        let c = color.usingColorSpace(.sRGB) ?? color
        func byte(_ v: CGFloat) -> Int { min(255, max(0, Int((v * 255).rounded()))) }
        return UsageCore.RGBColor(byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }

    private func updatePreview() {
        let custom = colorModeMenu.indexOfSelectedItem == 1
        textWell.isEnabled = custom; backgroundWell.isEnabled = custom
        preview.style = CardStyle.allCases[max(0, min(styleMenu.indexOfSelectedItem, CardStyle.allCases.count - 1))]
        preview.colors = custom ? (textWell.color, backgroundWell.color) : nil
    }

    // MARK: Actions

    @objc private func styleChanged() { changed() }
    @objc private func languageChanged() {
        changed()
        // Rebuild after the popup finishes closing, so the labels switch to the new language at once.
        DispatchQueue.main.async { [weak self] in self?.rebuildIfLanguageChanged() }
    }
    /// Consent-bearing switches ask first when turned on; cancelling puts the checkbox back. Turning off needs no confirmation.
    @objc private func consentToggled(_ sender: NSButton) {
        if sender.state == .on, let key = sender.identifier?.rawValue, confirmEnable?(key) == false {
            sender.state = .off; return
        }
        changed()
    }
    @objc private func intervalChanged() { intervalEdited = true; changed() }
    /// Colour wells fire continuously while dragging: the preview follows at once, the apply runs at most every 250 ms.
    @objc private func wellChanged() {
        updatePreview()
        guard wellTimer == nil else { return }
        let item = DispatchWorkItem { [weak self] in self?.flushWell() }
        wellTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }
    @objc private func flushWell() {
        guard let item = wellTimer else { return }
        item.cancel(); wellTimer = nil
        changed()
    }
    @objc private func quotaToggled(_ sender: NSButton) {
        if quotaChecks.filter({ $0.1.state == .on }).count > 8 {
            sender.state = .off
            errorLabel.stringValue = l.text("selectionHint"); return
        }
        changed()
    }
    @objc private func connectionGuide() {
        NSWorkspace.shared.open(URL(string: "https://github.com/dwagwd/coderation/blob/main/docs/providers.md")!)
    }
    private func run(_ action: SettingsAction) {
        perform?(action)
        if let app = currentSettings?() { sync(app) }
    }
    @objc private func updateChecksClicked() { run(.toggleUpdateChecks) }
    @objc private func checkUpdatesClicked() { run(.checkUpdates) }
    @objc private func updateNowClicked() { run(.updateNow) }
    @objc private func channelChanged() {
        guard !isBuilding, UpdateChannel.allCases.indices.contains(channelMenu.indexOfSelectedItem) else { return }
        run(.setUpdateChannel(UpdateChannel.allCases[channelMenu.indexOfSelectedItem]))
    }
    @objc private func copyCommandClicked() {
        if let command = updateSummary?()?.command { copy?(command) }
        copyButton.title = l.text("upd.copied")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.copyButton.title = self?.l.text("upd.copy") ?? "" }
    }
    @objc private func autoShareClicked() { run(.toggleAutoShare) }
    @objc private func shareCategoryClicked(_ sender: NSButton) {
        guard let raw = sender.identifier?.rawValue, let category = ShareCategory(rawValue: raw) else { return }
        run(.toggleShareCategory(category))
    }
    @objc private func previewShare() { run(.previewShare) }
    @objc private func forgetShared() { run(.forgetShared) }
    @objc private func connectBridge(_ sender: NSButton) {
        guard let provider = sender.identifier?.rawValue else { return }
        // The install runs in the background; the app calls reload(_:) when it has finished.
        run(.connectBridge(provider))
    }
    @objc private func deepSeekKey() {
        run(.deepSeekKey)
        DispatchQueue.main.async { [weak self] in self?.buildTabs() }
    }
    @objc private func exportEvents() { run(.exportUsageEvents) }
    @objc private func showLocalModels() { run(.showLocalModels) }

    func controlTextDidEndEditing(_ obj: Notification) {
        if (obj.object as? NSTextField) === intervalField { intervalEdited = true }
        changed()
    }

    /// Puts the interval controls back to the stored value and keeps the error showing until the next valid edit.
    private func rejectInterval() {
        intervalError = l.text("invalidInterval")
        intervalField.stringValue = String(settings.intervalValue)
        intervalMenu.selectItem(at: TimeUnit.intervalUnits.firstIndex(of: settings.intervalUnit) ?? 1)
    }

    /// Reads every control, validates, and applies. Invalid input shows its error under the tabs and is left out; the rest still applies.
    @objc private func changed() {
        guard !isBuilding else { return }
        // The app may have changed settings behind this window; start from its current values so only the control
        // the person touched changes.
        if let app = currentSettings?() { settings = app }
        updatePreview()
        var errors: [String] = []
        var next = settings
        next.language = WidgetLanguage.allCases[max(0, languageMenu.indexOfSelectedItem)]
        if intervalEdited {
            intervalEdited = false
            let text = intervalField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let unit = TimeUnit.intervalUnits[max(0, intervalMenu.indexOfSelectedItem)]
            if text == String(settings.intervalValue) && unit == settings.intervalUnit {
                // Nothing new (this also happens right after an invalid edit was put back): keep any message showing.
            } else if let value = Int(text) {
                var candidate = next
                candidate.intervalValue = value; candidate.intervalUnit = unit
                if candidate.isValid { next = candidate; intervalError = nil } else { rejectInterval() }
            } else { rejectInterval() }
        }
        next.rateUnit = TimeUnit.rateUnits[max(0, rateMenu.indexOfSelectedItem)]
        var options = settings.options
        options.multiple = multiple.state == .on
        let selected = quotaChecks.filter { $0.1.state == .on }.map { $0.0 }
        // Keep windows that are not listed right now (a provider that is temporarily offline), so they come back.
        let listed = Set(quotaChecks.map { $0.0 })
        options.windowIDs = Array((selected + settings.options.windowIDs.filter { !listed.contains($0) && !selected.contains($0) }).prefix(8))
        let custom = colorModeMenu.indexOfSelectedItem == 1
        options.customColors = custom
        // The stored RGB values stay as they were until the person picks a colour.
        if custom {
            options.foreground = Self.rgb(textWell.color); options.background = Self.rgb(backgroundWell.color)
        }
        options.energySaver = eco.state == .on; options.bridges = bridges.state == .on
        next.options = options
        next.quotaAlertsEnabled = alerts.state == .on
        next.quotaResetNotifyEnabled = resetNotify.state == .on
        next.autoUpdateEnabled = autoUpdateBox.state == .on
        next.autoContinueEnabled = autoContinue.state == .on
        next.agentLogsEnabled = agentLogs.state == .on
        next.claudeDesktopEnabled = claudeDesktop.state == .on
        next.autoConnectEnabled = autoConnect.state == .on
        next.companionEnabled = companionShow.state == .on
        next.companionSizeValue = CompanionSize.allCases[max(0, min(companionSizeMenu.indexOfSelectedItem, CompanionSize.allCases.count - 1))]
        next.companionOnTopEnabled = companionOnTop.state == .on
        next.companionShareOnResetEnabled = companionShare.state == .on
        companionSizeMenu.isEnabled = next.companionEnabled; companionOnTop.isEnabled = next.companionEnabled; companionShare.isEnabled = next.companionEnabled
        next.cardStyle = CardStyle.allCases[max(0, styleMenu.indexOfSelectedItem)]
        next.quotaSort = QuotaSort.allCases[max(0, sortMenu.indexOfSelectedItem)]
        next.quotaDisplayMode = QuotaDisplay.allCases[max(0, quotaDisplayMenu.indexOfSelectedItem)]
        next.windowsPerAgentMode = WindowsPerAgent.allCases[max(0, windowsPerAgentMenu.indexOfSelectedItem)]
        next.systemFields = systemBoxes.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
        if next.systemFields?.isEmpty == true { next.systemFields = nil }
        next.temperatureUnit = temperatureMenu.indexOfSelectedItem == 1 ? "f" : "c"
        for box in fieldBoxes {
            if let raw = box.identifier?.rawValue, let field = CardField(rawValue: raw) { next.set(field, visible: box.state == .on) }
        }
        let pin = pinOptions[max(0, pinMenu.indexOfSelectedItem)]
        next.pinnedProviders = pin.isEmpty ? nil : [pin]
        if (openAtLogin.state == .on) != LoginItem.isEnabled, !LoginItem.set(openAtLogin.state == .on) {
            errors.append(l.text("openAtLoginFailed"))
            openAtLogin.state = LoginItem.isEnabled ? .on : .off
        }
        errorLabel.stringValue = ((intervalError.map { [$0] } ?? []) + errors).joined(separator: "\n")
        guard next != settings else { return }
        settings = next
        applySettings(next)
    }
}

/// A small stand-in for the card, so the style and colour choices can be judged without leaving Settings.
final class CardPreviewView: NSView {
    var style: CardStyle = .detailed { didSet { needsDisplay = true } }
    var colors: (text: NSColor, background: NSColor)? { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let ink = colors?.text ?? .labelColor
        let card = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10)
        (colors?.background ?? NSColor.controlBackgroundColor).setFill(); path.fill()
        NSColor.separatorColor.setStroke(); path.lineWidth = 1; path.stroke()
        func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular, alpha: CGFloat = 1) {
            NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                                                       .foregroundColor: ink.withAlphaComponent(alpha)]).draw(at: NSPoint(x: x, y: y))
        }
        func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ fraction: CGFloat) {
            let track = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: 6), xRadius: 3, yRadius: 3)
            ink.withAlphaComponent(0.22).setFill(); track.fill()
            let fill = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width * fraction, height: 6), xRadius: 3, yRadius: 3)
            ink.withAlphaComponent(0.85).setFill(); fill.fill()
        }
        let w = bounds.width
        switch style {
        case .detailed:
            text("Codex 5h", 14, 8, size: 11, weight: .semibold, alpha: 0.8)
            text("42%", 14, 22, size: 22, weight: .semibold)
            bar(w * 0.36, 26, w * 0.58, 0.42)
            text("2h 10m · 18 tok/s", w * 0.36, 38, size: 10, alpha: 0.7)
        case .compact:
            text("Codex   42%   2h 10m", 14, 10, size: 12, weight: .medium)
            text("Claude  18%   4h 02m", 14, 32, size: 12, weight: .medium)
        case .bars:
            text("Codex 5h", 14, 9, size: 11, weight: .medium); bar(w * 0.3, 14, w * 0.5, 0.42); text("42%", w * 0.84, 9, size: 11, weight: .medium)
            text("Claude 5h", 14, 33, size: 11, weight: .medium); bar(w * 0.3, 38, w * 0.5, 0.18); text("18%", w * 0.84, 33, size: 11, weight: .medium)
        }
    }
}
