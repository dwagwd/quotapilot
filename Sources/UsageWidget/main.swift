import AppKit
import UserNotifications
import UsageCore
import UsageTransport

let appID = "io.github.dwagwd.quotapilot"
if CommandLine.arguments.contains("--quit") {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name(appID+".quit"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}
let support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QuotaPilot", isDirectory: true)
migrateFromCodexUsageWidget()
try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
// createDirectory leaves an existing folder's mode alone; older installs may have created it 0755.
try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: support.path)

/// Atomic write readable only by the user (status, history and token files describe account usage).
func writePrivate(_ data: Data, to url: URL) {
    if (try? data.write(to: url, options: .atomic)) != nil {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
let lockFD = open(support.appendingPathComponent("instance.lock").path, O_CREAT | O_RDWR, 0o600)
guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
    DistributedNotificationCenter.default().postNotificationName(Notification.Name(appID+".show"), object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

/// One-time move from the pre-rename "Codex Usage Widget": data folder (the old path stays as a symlink so
/// installed status-line bridges keep working) and preferences.
func migrateFromCodexUsageWidget() {
    let fm = FileManager.default
    let legacy = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/CodexUsageWidget", isDirectory: true)
    var isLink = false
    if let type = try? fm.attributesOfItem(atPath: legacy.path)[.type] as? FileAttributeType { isLink = type == .typeSymbolicLink }
    if !isLink, fm.fileExists(atPath: legacy.path), !fm.fileExists(atPath: support.path) {
        if (try? fm.moveItem(at: legacy, to: support)) != nil {
            try? fm.createSymbolicLink(at: legacy, withDestinationURL: support)
        }
    }
    let defaults = UserDefaults.standard
    if defaults.object(forKey: "settings") == nil, let old = UserDefaults(suiteName: "local.codex.usage-widget") {
        for (key, value) in old.dictionaryRepresentation() where old.object(forKey: key) != nil && !key.hasPrefix("NS") && !key.hasPrefix("Apple") {
            defaults.set(value, forKey: key)
        }
    }
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
final class ColorOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
final class CardBackground: NSVisualEffectView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Real controls (title, gear, fold, other buttons/popups) keep their clicks; everything else on the card
    /// (labels, progress bars, blank space) reports this background as the hit view so a press there drags the card.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        var view: NSView? = hit
        while let current = view, current !== self {
            if current is NSButton || current is NSPopUpButton { return hit }
            view = current.superview
        }
        return self
    }
    override func mouseDown(with event: NSEvent) {
        // Native window drag: tracked by the window server, so it follows the cursor without the lag of
        // setFrameOrigin from mouseDragged. windowDidMove still fires and saves the position.
        window?.performDrag(with: event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    private let client = UsageClient()
    private var panel: FloatingPanel!
    private var status: NSStatusItem!
    private let defaults = UserDefaults.standard
    private var history = History()
    private var tokenHistory = TokenHistory()
    private var taskLedger = TaskLedger()
    private var accountObservations = AccountObservationLedger()
    private var usageEventLedger = UsageEventLedger()
    private var pendingUsageEventWrites: [UsageLedgerEvent] = []
    private let maxPendingUsageEventWrites = 1_000
    private var quotaAlertTracker = QuotaAlertTracker()
    private var quotaResetTracker = QuotaResetTracker()
    /// The floating companion "Pilot" (0.10.0) and the resets it celebrates (kept for `CompanionMood.celebrationWindow`).
    private let companion = CompanionController()
    private var companionResetLog = CompanionResetLog()
    private var companionMood: CompanionMood?
    private var companionExpiry: Timer?
    private var companionMoodItem: NSMenuItem?
    /// A new install is offered the companion once, in the first-run dialog (`CompanionOffer`).
    private var companionOfferPending = false
    /// The share image preview (C3) and whether a reset was seen since the last companion update (the offer is shown once per reset).
    private var shareWindow: ShareImageWindowController?
    private var shareOfferPending = false
    private var autoContinuePlanner = AutoContinuePlanner()
    private var autoContinueRunning = false
    private var autoContinueCapture: CodexSessionLocator.Attribution?
    private var autoContinueCaptureEpisode: Double?
    private var lastAutoContinue: (at: Double, session: String?, result: String)?
    private let agentScanQueue = DispatchQueue(label: "io.github.dwagwd.quotapilot.agent-logs", qos: .utility)
    private var agentScanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser))
    private var agentLedger = AgentTokenLedger()
    /// Earliest time the current scanner and ledger have read back to; a longer window needs a fresh scan.
    private var agentScanCoverage: Double?
    private let launchedAt = Date().timeIntervalSince1970
    private var agentScanning = false
    private var modelTracker = AgentModelTracker()
    private var agentLastScanAt: Double?
    private var agentTick: Timer?
    private let agentsLabel = NSTextField(labelWithString: "")
    /// Menu line "Today ≈ $X API-equivalent"; hidden while log reading is off or nothing is priced yet.
    private var todayCostItem: NSMenuItem?
    private var todayCostMinute: Double?
    private let deepSeekHTTP = OfficialHostHTTP()
    private var deepSeekBalances: [DeepSeekBalance] = []
    // API usage and cost through admin keys (off by default); the keys live in the Keychain only.
    private let apiUsageService = ApiUsageService(store: SecretStores.platform(), http: OfficialHostHTTP())
    private var apiSummaries: [ApiUsageSummary] = []
    private var apiFetching = false
    private var apiTimer: Timer?
    private var deepSeekError = false
    private var deepSeekTick: Timer?
    private var autoConnectTick: Timer?
    private var autoConnectResults: [String: String] = [:]
    private var lastAutoConnectSkips: [String: String] = [:]
    private var statsBackfill: Progress?
    private var statsStore = UsageStatsStore()
    private var usageDisplayCache = UsageDisplayCache()
    private let updater = AppUpdater()
    /// Speed samples from the last 24 hours, with model and effort, for the daily anonymous share.
    private var recentSpeed: [OutputSpeedSample] = []
    private var dailyTick: Timer?
    private let statsModel = StatsModel()
    /// Per-model budget of the live Codex account (docs/PLAN-model-budget.md): computed off the main thread, at most once a minute.
    private let budgetState = BudgetLiveState()
    /// Tooltips that carry a budget estimate: their text without it and the windows it belongs to, so a new or cleared block can be applied
    /// without a full render (render also does alerts and recording).
    private final class BudgetTip { let base: String; let ids: [String]; init(_ base: String, _ ids: [String]) { self.base = base; self.ids = ids } }
    private let budgetTips = NSMapTable<AnyObject, BudgetTip>(keyOptions: .weakMemory, valueOptions: .strongMemory)
    private var statsWindow: StatsWindowController?
    // Local model usage (docs/local-llm.md)
    private lazy var localLog = LocalLLMLog(url: LocalLLMLog.defaultURL(stateDirectory: support))
    private lazy var localService = LocalLLMService(log: localLog, omlxKey: { KeychainSecret.read("omlx-api-key") }, lockDirectory: support)
    private let localModelsModel = LocalModelsModel()
    private var localModelsWindow: LocalModelsWindowController?
    private let localIngestor = LocalLLMIngestor()
    private var localPollTick: Timer?
    private var localIngestTick: Timer?
    private let localQueue = DispatchQueue(label: "quotapilot.local-models", qos: .utility)
    private var localTodayItem: NSMenuItem?
    private let usageEventFileRotationBytes: UInt64 = 20 * 1_048_576
    private var usageEventLastAttemptAt: Double?
    private var usageEventLastSuccessAt: Double?
    private var usageEventLastErrorCode: String?
    private var usageEventIntegrityErrorCode: String?
    private var usageEventConsecutiveFailures = 0
    private var tokenAvailable = false
    private var settings = WidgetSettings()
    private var settingsWindow: SettingsWindowController?
    private var l: L10n { L10n(settings.language) }
    private var items: [WindowItem] = []
    private var codexItems: [WindowItem] = []
    private var bridgeSnapshots: [String: ProviderSnapshot] = [:]
    private var bridgeHistories: [String: History] = [:]
    private var bridgeDates: [String: Date] = [:]
    private var bridgeLastAttempt: [String: Double] = [:]
    private var bridgeLastError: [String: String] = [:]
    private var bridgeFailureCounts: [String: Int] = [:]
    private var bridgeTick: Timer?
    /// Approximate Claude numbers from the Claude desktop app's own file (`ClaudeDesktopUsage`): display only, flagged `isEstimate`.
    private var desktopEstimate: ClaudeDesktopUsage.Result?
    private var desktopEstimateBusy = false
    private var desktopEstimateRevision = 0
    private let desktopEstimator = ClaudeDesktopEstimator(configuration: .init(logSources: nil))
    /// The estimator follows the settings of the moment (read on the main thread): "Include Claude desktop app usage", "Local agent logs"
    /// and the Claude folder chosen by hand. Turning agent logs off stops the log reading at once; nothing is kept from before.
    private func desktopConfiguration() -> ClaudeDesktopEstimator.Configuration {
        let sources = settings.agentLogsEnabled
            ? AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: settings.agentOverrides).filter { $0.provider == "claude" } : nil
        return .init(enabled: settings.claudeDesktopEnabled, logSources: sources)
    }
    private var extraLabels: [NSTextField] = []
    private var cachedRates: [String: Rate] = [:]
    private var cachedTokenRate: Rate?
    private var ratesDirty = true
    private var lastFreshness: [Bool] = []
    private let dateFormatter = DateFormatter()
    private static let extraRowHeight: CGFloat = 16
    /// Extra windows grouped by provider, so a 5-hour and a weekly limit share one compact line. The selected window's agent
    /// is listed with its other windows; "Windows per agent: Tightest only" keeps one window per agent, and a row that would only
    /// repeat the selected window (the big number above) is left out.
    private var extraGroups: [[WindowItem]] {
        let now = Date()
        let pool = [current].compactMap { $0 } + extraItems
        let groups = QuotaWindowSelection.groups(items: pool, ticked: [], current: nil, mode: settings.windowsPerAgentMode,
                                                 isStale: { isStale($0, now: now.timeIntervalSince1970) })
            .filter { !($0.count == 1 && $0[0].id == current?.id) }
        return sortQuotaGroups(groups, sort: settings.quotaSort ?? .detected, pinned: settings.pinnedProviders ?? [], now: now.timeIntervalSince1970)
    }
    // MARK: Collapsed card

    private static let collapsedValueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
    private var collapsedTitle: String {
        current?.name ?? (errorMessage == "clientMissing" && items.isEmpty && AgentDetection.claudeInstalled ? "Coderation" : "Codex")
    }
    /// What the collapsed card says: the selected window's agent, with every window of that agent ("Windows per agent: Each window",
    /// e.g. `5h 100% · 週 100%`) or only its tightest one (`5h 100%`). The colour follows the agent's tightest window whichever are
    /// shown; the tooltip lists every window with its reset.
    private func collapsedContent(now: Double) -> (text: String, color: NSColor, tooltip: String)? {
        guard let item = current else { return nil }
        let agent = items.filter { providerKey([$0]) == providerKey([item]) }
        let group = QuotaWindowSelection.groups(items: agent, ticked: [], current: nil, mode: settings.windowsPerAgentMode,
                                                isStale: { isStale($0, now: now) }).first ?? [item]
        let text = group.map { window -> String in
            let value = window.isEstimate
                ? window.window.validUsedPercent.map { settings.quotaDisplayMode.percentText(used: $0, l, estimate: true, long: true) }
                : window.valueText(l, display: settings.quotaDisplayMode, long: true)
            return shortWindow(window.window.windowDurationMins) + " " + (value ?? "—") + (isStale(window, now: now) ? " ⚠︎" : "")
        }.joined(separator: " · ")
        let worst = QuotaWindowSelection.tightest(agent, isStale: { isStale($0, now: now) }) ?? item
        let used = worst.window.validUsedPercent
        let color: NSColor = isWarning(worst) && !worst.isEstimate ? .systemOrange
            : (isStale(worst, now: now) || worst.isEstimate || used == nil) ? .secondaryLabelColor : .labelColor
        let tooltip = group.map { title(for: $0) + " · " + resetText($0, now: now) }.joined(separator: "\n")
        return (text, color, tooltip)
    }
    /// Width of the collapsed card: the title, the windows text and the two buttons, never narrower than before (182).
    private func collapsedWidth(now: Double) -> CGFloat {
        let titleWidth = max(44, textWidth(collapsedTitle, font: titleButton.font ?? .systemFont(ofSize: 13)) + 14)
        let valueWidth = textWidth(collapsedContent(now: now)?.text ?? "—", font: Self.collapsedValueFont) + 8
        return min(520, max(182, (9 + titleWidth + 2 + valueWidth + 6 + 20 + 6 + 18 + 6).rounded(.up)))
    }

    private func shortWindow(_ minutes: Int?) -> String {
        guard let m = minutes, m > 0 else { return "?" }
        if m == 10080 { return l.text("weekTag") }
        if m % 1440 == 0 { return "\(m / 1440)d" }
        if m % 60 == 0 { return "\(m / 60)h" }
        return "\(m)m"
    }
    private func shortCountdown(_ reset: Double?, now: Double) -> String {
        guard let reset, reset > now else { return "" }
        let s = Int(reset - now)
        if s >= 86400 { return "↻\(s / 86400)d\(s % 86400 / 3600)h" }
        if s >= 3600 { return "↻\(s / 3600)h\(s % 3600 / 60)m" }
        return "↻\(max(1, s / 60))m"
    }
    /// e.g. `Claude  5h 24% ↻2h10m  週 95% ↻4h5m`
    private func compactLine(_ group: [WindowItem], now: Double) -> String {
        let name = group.first?.name ?? ""
        return name + "  " + group.map { item in
            let stale = isStale(item, now: now)
            // Remaining mode adds the short word ("8% left"): a bare "8%" next to a window name reads as 8% used.
            let pct = item.valueText(l, display: settings.quotaDisplayMode, long: true) ?? "—"
            let countdown = settings.shows(.countdown) ? " " + shortCountdown(item.window.resetsAt, now: now) : ""
            return shortWindow(item.window.windowDurationMins) + " " + pct + (stale ? " ⚠︎" : countdown)
        }.joined(separator: "  ")
    }
    private var cardStyle: CardStyle { settings.cardStyle ?? .detailed }
    private let maxExtraWindows = 8
    private let systemMonitor = SystemMonitor()
    private var systemSnapshot = SystemSnapshot()
    private var systemTick: Timer?
    private var systemLabelStyled: NSTextField?
    private var systemFieldsSelected: Set<SystemField> { Set(SystemField.allCases.filter { settings.showsSystem($0) }) }
    private var systemText: String {
        systemLine(cpu: systemSnapshot.cpuPercent, gpu: systemSnapshot.gpuPercent, temperatureC: systemSnapshot.temperatureC,
                   memory: systemSnapshot.memoryPercent, disk: systemSnapshot.diskPercent, fields: systemFieldsSelected, fahrenheit: settings.usesFahrenheit)
    }
    /// Samples system readings every 5 s (15 s with energy saver) only while some are shown.
    private func restartSystemTimer() {
        systemTick?.invalidate(); systemTick = nil
        guard !systemFieldsSelected.isEmpty else { return }
        systemSnapshot = systemMonitor.sample(fields: systemFieldsSelected)
        // CPU load needs two samples; take the second one right away instead of waiting a full interval.
        if systemFieldsSelected.contains(.cpu) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self, !self.sleeping, self.panel.isVisible, self.systemFieldsSelected.contains(.cpu) else { return }
                self.systemSnapshot = self.systemMonitor.sample(fields: self.systemFieldsSelected); self.renderSystem()
            }
        }
        systemTick = Timer(timeInterval: settings.options.energySaver ? 15 : 5, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping, self.panel.isVisible else { return }
            self.systemSnapshot = self.systemMonitor.sample(fields: self.systemFieldsSelected)
            self.renderSystem()
        }
        systemTick?.tolerance = 1
        RunLoop.main.add(systemTick!, forMode: .common)
    }
    private func renderSystem() {
        let text = systemText
        if let label = systemLabelStyled { label.stringValue = text; label.textColor = foregroundColor }
        if cardStyle == .detailed && !collapsed { render() }
        _ = text
    }
    private var styledViews: [NSView] = []
    private var styledLines: [(label: NSTextField, group: Int)] = []
    private var styledBars: [(bar: NSProgressIndicator, text: NSTextField, group: Int, window: Int)] = []
    /// Every quota window grouped by provider, for the compact and bar styles.
    private var providerGroups: [[WindowItem]] {
        // Compact and Bars show every agent that has a window ticked in Settings (and the selected window's agent), with all of that
        // agent's windows, or only its tightest one ("Windows per agent"). Ticking a window chooses its agent, so an unticked
        // 5-hour limit can no longer hide the limit that actually binds. With nothing ticked every agent shows.
        let now = Date().timeIntervalSince1970
        let groups = QuotaWindowSelection.groups(items: items, ticked: settings.options.windowIDs, current: current?.id,
                                                 mode: settings.windowsPerAgentMode, isStale: { isStale($0, now: now) })
        return sortQuotaGroups(groups, sort: settings.quotaSort ?? .detected, pinned: settings.pinnedProviders ?? [], now: now)
    }
    private func displaySnapshot(now: Double) -> UsageDisplaySnapshot {
        usageDisplayCache.snapshot(ledger: agentLedger, stats: statsStore, lookback: settings.lookback, now: now)
    }
    private func providerKey(_ group: [WindowItem]) -> String { String(group.first?.id.split(separator: ":").first ?? "") }
    /// Quota rate of the shortest window plus the provider's tokens in the observation window, one entry per figure, most
    /// important first. The card drops entries from the end when the line is too narrow (see `fittedLine`).
    private func providerExtraParts(_ group: [WindowItem], now: Double) -> [String] {
        var parts: [String] = []
        if settings.shows(.quotaRate), let first = group.first, !isStale(first, now: now), let rate = cachedRates[first.id] {
            parts.append("≈" + l.rateNumber(rate.value(per: settings.rateUnit)) + "%/" + l.unit(settings.rateUnit, short: true))
        }
        let tokens = displaySnapshot(now: now).tokens[providerKey(group)]?.total ?? 0
        if settings.shows(.tokens), tokens > 0 { parts.append(l.compact(tokens)) }
        if settings.shows(.outputSpeed), let speed = displaySnapshot(now: now).displaySpeeds[providerKey(group)] {
            parts.append(l.number(speed.tokensPerSecond, decimals: 0) + "t/s")
        }
        if let model = shortModel(providerKey(group)) { parts.append(model) }
        return parts
    }
    private static let compactFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    private func textWidth(_ text: String, font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
    /// The quota part (names, window tags, percentages, countdowns) is never cut: trailing figures are dropped one by one, last first,
    /// until the line fits `width`.
    private func fittedLine(quota: String, extras: [String], width: CGFloat, font: NSFont) -> String {
        var kept = extras
        while true {
            let text = quota + (kept.isEmpty ? "" : "  " + kept.joined(separator: " "))
            if kept.isEmpty || textWidth(text, font: font) <= width { return text }
            kept.removeLast()
        }
    }
    private func quotaPart(_ group: [WindowItem], now: Double) -> String {
        compactLine(group, now: now) + (rerouteNote(providerKey(group), now: now) != nil ? "  ⚠︎" : "")
    }
    /// Compact card width: 340 points, wider (in steps of 20) when the quota part of a line needs more room.
    private func compactWidth(_ groups: [[WindowItem]], now: Double) -> CGFloat {
        let widest = groups.map { textWidth(quotaPart($0, now: now), font: Self.compactFont) }.max() ?? 0
        return min(560, max(340, ((widest + 24 + 8) / 20).rounded(.up) * 20))
    }
    /// Output tokens per second of model-call time across agents (decode lower bound), or nil without samples.
    private func combinedOutputSpeed(now: Double) -> Double? {
        let speeds = displaySnapshot(now: now).displaySpeeds.values
        let seconds = speeds.reduce(0) { $0 + $1.seconds }
        return seconds > 0 ? speeds.reduce(0) { $0 + $1.outputTokens } / seconds : nil
    }
    private func outputSpeedText(now: Double) -> String? {
        combinedOutputSpeed(now: now).map { l.text("outputShort") + " ≈" + l.number($0, decimals: 0) + " tok/s" }
    }
    private func styledTitle(now: Double) -> String {
        let total = displaySnapshot(now: now).total.total
        guard settings.agentLogsEnabled, agentLastScanAt != nil else { return l.text("allAgents") + " · " + l.text("collecting") + " ▾" }
        var parts: [String] = []
        if settings.shows(.total) { parts.append(TokenTotalDisplay.title(total, l)) }
        if settings.shows(.outputSpeed), let speed = outputSpeedText(now: now) { parts.append(speed) }
        return (parts.isEmpty ? "Coderation" : parts.joined(separator: " · ")) + " ▾"
    }
    private func layoutStyled() {
        styledViews.forEach { $0.removeFromSuperview() }; styledViews = []; styledLines = []; styledBars = []
        guard !collapsed, cardStyle != .detailed, let content = panel.contentView else { return }
        let groups = providerGroups
        let width: CGFloat = cardStyle == .compact ? compactWidth(groups, now: Date().timeIntervalSince1970) : 260
        let rows = groups.map { cardStyle == .compact ? CGFloat(16) : 15 + CGFloat($0.count) * 13 }
        let systemRow: CGFloat = systemFieldsSelected.isEmpty ? 0 : 16
        let height = 30 + rows.reduce(0, +) + systemRow + 6
        let old = panel.frame
        // Keep the right edge in place: the card usually sits in the top-right corner.
        panel.setFrame(NSRect(x: old.maxX - width, y: old.maxY - height, width: width, height: height), display: true)
        if !NSScreen.screens.isEmpty { panel.setFrameOrigin(visibleOrigin(for: panel.frame, screens: NSScreen.screens.map(\.visibleFrame))) }
        titleButton.frame = NSRect(x: 10, y: height - 27, width: width - 58, height: 20)
        settingsButton.frame = NSRect(x: width - 44, y: height - 27, width: 20, height: 20)
        foldButton.frame = NSRect(x: width - 22, y: height - 27, width: 18, height: 20)
        func label(_ font: NSFont, _ frame: NSRect) -> NSTextField {
            let field = NSTextField(labelWithString: "")
            field.font = font; field.lineBreakMode = .byTruncatingTail; field.frame = frame
            content.addSubview(field); styledViews.append(field); return field
        }
        var y = height - 30
        for (index, group) in groups.enumerated() {
            if cardStyle == .compact {
                y -= 16
                styledLines.append((label(.monospacedDigitSystemFont(ofSize: 10, weight: .regular), NSRect(x: 12, y: y, width: width - 24, height: 14)), index))
            } else {
                y -= 15
                styledLines.append((label(.systemFont(ofSize: 10, weight: .semibold), NSRect(x: 12, y: y, width: width - 24, height: 14)), index))
                for windowIndex in group.indices {
                    y -= 13
                    let tag = label(.monospacedDigitSystemFont(ofSize: 9, weight: .regular), NSRect(x: 12, y: y, width: 26, height: 12))
                    tag.textColor = foregroundColor
                    tag.stringValue = shortWindow(group[windowIndex].window.windowDurationMins)
                    let bar = NSProgressIndicator(frame: NSRect(x: 40, y: y + 3, width: 112, height: 6))
                    bar.style = .bar; bar.isIndeterminate = false; bar.minValue = 0; bar.maxValue = 100; bar.controlSize = .mini
                    content.addSubview(bar); styledViews.append(bar)
                    let text = label(.monospacedDigitSystemFont(ofSize: 9, weight: .regular), NSRect(x: 158, y: y, width: width - 170, height: 12))
                    styledBars.append((bar, text, index, windowIndex))
                }
            }
        }
        systemLabelStyled = nil
        if !systemFieldsSelected.isEmpty {
            let field = label(.monospacedDigitSystemFont(ofSize: 9, weight: .regular), NSRect(x: 12, y: 5, width: width - 24, height: 13))
            field.stringValue = systemText; field.textColor = foregroundColor
            systemLabelStyled = field
        }
    }
    private func renderStyled(now: Double) {
        guard !collapsed, cardStyle != .detailed else { return }
        let groups = providerGroups
        let titleText = styledTitle(now: now)
        if titleButton.title != titleText { titleButton.title = titleText }
        for (field, index) in styledLines where index < groups.count {
            let group = groups[index]
            let provider = providerKey(group)
            let extras = providerExtraParts(group, now: now)
            let text: String
            if cardStyle == .compact {
                text = fittedLine(quota: quotaPart(group, now: now), extras: extras, width: field.frame.width, font: Self.compactFont)
            } else {
                text = fittedLine(quota: (group.first?.name ?? "") + (rerouteNote(provider, now: now) != nil ? "  ⚠︎" : ""), extras: extras,
                                  width: field.frame.width, font: field.font ?? Self.compactFont)
            }
            if field.stringValue != text { field.stringValue = text }
            field.textColor = group.contains { isWarning($0) } ? .systemOrange : foregroundColor
            setTip(field, (group.map { title(for: $0) + " · " + resetText($0, now: now) }
                + [modelLine(provider).map { l.text("currentModel") + ": " + $0 }, rerouteNote(provider, now: now)].compactMap { $0 })
                .joined(separator: "\n"), group.map(\.id))
        }
        for row in styledBars where row.group < groups.count && row.window < groups[row.group].count {
            let item = groups[row.group][row.window]
            let used = item.window.validUsedPercent
            let fill = used.map { settings.quotaDisplayMode.barValue(used: $0) } ?? 0
            if row.bar.doubleValue != fill { row.bar.doubleValue = fill }
            let text = (used.map { settings.quotaDisplayMode.percentText(used: $0, l, long: true) } ?? "—") + " " + (isStale(item, now: now) ? "⚠︎" : shortCountdown(item.window.resetsAt, now: now))
            if row.text.stringValue != text { row.text.stringValue = text }
            row.text.textColor = isWarning(item) ? .systemOrange : foregroundColor
            setTip(row.text, title(for: item) + " · " + resetText(item, now: now), [item.id])
        }
    }
    /// The other windows of every agent that has a window ticked in Settings (ticking a window chooses its agent).
    private var extraItems: [WindowItem] {
        guard settings.options.multiple else { return [] }
        let agents = Set(settings.options.windowIDs.map { String($0.split(separator: ":").first ?? "") })
        return Array(items.filter { $0.id != current?.id && agents.contains(String($0.id.split(separator: ":").first ?? "")) }.prefix(maxExtraWindows))
    }
    /// The windows ticked one by one (what quota alerts have always watched), independent of how the card shows them.
    private var tickedExtraItems: [WindowItem] {
        guard settings.options.multiple else { return [] }
        return Array(items.filter { $0.id != current?.id && settings.options.windowIDs.contains($0.id) }.prefix(maxExtraWindows))
    }
    private var selectedID: String?
    private var lastUpdate: Date?
    private var errorMessage: String? = "connecting"
    private var sleeping = false
    private var tick: Timer?
    private var collapsed = false
    private var pinned = true
    private var adjustingFrame = false
    private let titleButton = NSButton()
    private let foldButton = NSButton()
    private let settingsButton = NSButton()
    private let valueLabel = NSTextField(labelWithString: "—")
    private let resetLabel = NSTextField(labelWithString: "正在取得用量…")
    private let rateLabel = NSTextField(labelWithString: "近1小時 · 累積資料中")
    private let tokenLabel = NSTextField(labelWithString: "—")
    private let observationLabel = NSTextField(labelWithString: "")
    private let progress = NSProgressIndicator()
    private let colorOverlay = ColorOverlay()
    private var current: WindowItem? { items.first { $0.id == selectedID } ?? items.first }
    private var stale: Bool { lastUpdate.map { Date().timeIntervalSince($0) > self.client.pollInterval + 30 } ?? true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Decided before anything below stores settings or the version of this run.
        companionOfferPending = CompanionOffer.pending(in: defaults)
        // Versions before 0.6.8 sent the Claude and DeepSeek requests through URLSession.shared, which stored them
        // (Authorization header included) in Cache.db. Clear that once per launch; nothing else uses the shared cache.
        SecretSession.purgeSharedCache()
        // The app writes app.log; the level follows Settings → Advanced (or QUOTAPILOT_DEBUG=1).
        AppLog.shared = AppLog(component: "app")
        AppLog.storedLevel = { [weak self] in self?.settings.logLevelValue }
        AppLog.shared.info("app.started", ["version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"])
        collapsed = defaults.bool(forKey: "collapsed")
        pinned = defaults.object(forKey: "pinned") as? Bool ?? true
        selectedID = defaults.string(forKey: "selectedWindow")
        if let data = try? Data(contentsOf: support.appendingPathComponent("history.json")),
           let saved = try? JSONDecoder().decode(History.self, from: data) { history = saved }
        if let data = defaults.data(forKey: "settings"), let decoded = try? JSONDecoder().decode(WidgetSettings.self, from: data), decoded.isValid { settings = decoded }
        if let data = try? Data(contentsOf: support.appendingPathComponent("tokens.json")), let saved = try? JSONDecoder().decode(TokenHistory.self, from: data) { tokenHistory = saved }
        if let saved = loadPrivateLedger(TaskLedger.self, named: "task-ledger.json") { taskLedger = saved }
        if let saved = loadPrivateLedger(AccountObservationLedger.self, named: "account-observations.json") { accountObservations = saved }
        loadUsageEventLedger()
        if let saved = loadPrivateLedger(UsageStatsStore.self, named: "usage-stats.json") { statsStore = saved }
        client.pollInterval = settings.options.energySaver ? 120 : 60
        setupPanel(); setupStatus(); setupCompanion()
        updater.onChange = { [weak self] in self?.updaterChanged() }
        // Release testing: download, verify and install the latest release without prompts.
        if ProcessInfo.processInfo.environment["QUOTAPILOT_UPDATE_SELFTEST"] == "1" {
            updater.check(prefetch: false) { [weak self] release in if release != nil { self?.updater.download(install: true) } }
        }
        // "Updated to X": the version of the last run is compared with this one (Homebrew upgrades included).
        updatedNoticeVersion = UpdatedNotice.check(previous: defaults.string(forKey: "lastRunVersion"), current: updater.currentVersion)
        defaults.set(updater.currentVersion, forKey: "lastRunVersion")
        if let version = updatedNoticeVersion, defaults.string(forKey: "updatedTo") == nil { notifyUpdate(String(format: l.text("updatedTo"), version), l.text("updatedBody")) }
        if let updated = defaults.string(forKey: "updatedTo") {
            defaults.removeObject(forKey: "updatedTo")
            if updated == updater.currentVersion { notifyUpdate(String(format: l.text("updatedTo"), updated), l.text("updatedBody")) }
        }
        // Update checks and the opt-in daily share run at most once a day; the hourly tick only decides whether it is time.
        let daily = Timer(fire: Date().addingTimeInterval(90), interval: 3600, repeats: true) { [weak self] _ in
            self?.checkForUpdates(manual: false); self?.autoShareIfDue()
            self?.localQueue.async { [log = self?.localLog] in log?.compact(now: Date().timeIntervalSince1970) }
        }
        RunLoop.main.add(daily, forMode: .common); dailyTick = daily
        requestAlertAuthorizationIfNeeded()
        refreshApiUsage()
        apiTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in self?.refreshApiUsage() }
        client.overrides = settings.agentOverrides
        agentScanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: settings.agentOverrides))
        client.onResult = { [weak self] response, account in self?.received(response, account: account) }
        client.onReroute = { [weak self] from, to, reason in
            guard let self else { return }
            let event = AgentModelEvent(provider: "codex", timestamp: Date().timeIntervalSince1970, kind: .rerouted,
                                        model: to ?? "unknown", fromModel: from, effort: nil, reason: reason)
            if self.modelTracker.observe(event) { self.notifyReroute(event); self.render(); self.writeStatus() }
        }
        client.onTokens = { [weak self] total, account in
            guard let self else { return }
            self.tokenAvailable = total.map { $0.isFinite && $0 >= 0 } ?? false
            let now = Date().timeIntervalSince1970
            self.tokenHistory.record(account: account, total: total, now: now)
            if let data = try? JSONEncoder().encode(self.tokenHistory) { writePrivate(data, to: support.appendingPathComponent("tokens.json")) }
            self.recordUsageObservation(account: account, tokenTotal: total, now: now)
            self.ratesDirty = true; self.render(); self.writeStatus()
        }
        client.onFailure = { [weak self] message in
            guard let self else { return }
            self.errorMessage = message
            self.setLiveAccount(nil)
            self.recordUsageFailure(sourceID: "codex.quota", errorCode: message,
                                    accountKey: self.history.account, now: Date().timeIntervalSince1970)
            self.render(); self.writeStatus()
        }
        client.onDiagnostics = { [weak self] _ in
            self?.render(); self?.writeStatus()
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showPanel), name: Notification.Name(appID+".show"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(quit), name: Notification.Name(appID+".quit"), object: nil)
        startUITimer()
        bridgeTick = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping else { return }; self.reloadBridges(); self.refreshDesktopEstimate()
        }
        bridgeTick?.tolerance = 3
        RunLoop.main.add(bridgeTick!, forMode: .common)
        reloadBridges()
        refreshDesktopEstimate()
        agentTick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping else { return }; self.scanAgentLogs()
        }
        agentTick?.tolerance = 10
        RunLoop.main.add(agentTick!, forMode: .common)
        backfillStats()
        scanAgentLogs()
        startLocalModels()
        // Nothing below reads Claude Code's saved login or edits another tool's settings before this choice is made.
        askConnectionConsentIfNeeded()
        deepSeekTick = Timer(timeInterval: 600, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping else { return }; self.refreshDeepSeek()
        }
        deepSeekTick?.tolerance = 60
        RunLoop.main.add(deepSeekTick!, forMode: .common)
        refreshDeepSeek()
        autoConnectTick = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in self?.autoConnectAgents() }
        autoConnectTick?.tolerance = 120
        RunLoop.main.add(autoConnectTick!, forMode: .common)
        autoConnectAgents()
        restartSystemTimer()
        showPanel(); client.refresh()
    }
    private func startUITimer() {
        tick?.invalidate()
        guard !sleeping else { return }
        tick = Timer(timeInterval: settings.options.energySaver ? 15 : 1, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping, self.panel.isVisible else { return }
            self.renderCountdown()
        }
        tick?.tolerance = settings.options.energySaver ? 3 : 0.2
        RunLoop.main.add(tick!, forMode: .common)
    }
    private func renderCountdown() {
        let now = Date().timeIntervalSince1970
        let tokenStale = !tokenAvailable || client.diagnostics.lastTokenSuccessAt.map { now - $0 > client.pollInterval + 30 } ?? true
        let freshness = items.map { isStale($0, now: now) || ($0.window.resetsAt.map { $0 <= now } ?? false) } + [stale, tokenStale]
        if freshness != lastFreshness { render(); writeStatus(); return }
        guard !collapsed else { return }
        if cardStyle != .detailed { renderStyled(now: now); return }
        if let item = current {
            let value = item.isEstimate ? desktopEstimateNote(for: item) :
                isStale(item, now: now) ? (l.text("stale") + " · " + (sourceUpdate(for: item).map { l.text("updated") + " " + shortTime($0) + " · " } ?? "") + l.countdown(item.window.resetsAt, now: now)) : resetText(item, now: now)
            if resetLabel.stringValue != value { resetLabel.stringValue = value }
        }
        for (index, group) in extraGroups.enumerated() where index < extraLabels.count {
            let value = compactLine(group, now: now)
            if extraLabels[index].stringValue != value { extraLabels[index].stringValue = value }
        }
    }
    /// The text color from Settings (custom RGB or the system label color).
    private var foregroundColor: NSColor {
        let rgb = settings.options.foreground
        return settings.options.customColors ? NSColor(srgbRed: Double(rgb.red)/255, green: Double(rgb.green)/255, blue: Double(rgb.blue)/255, alpha: 1) : .labelColor
    }
    private func applyColors() {
        func color(_ rgb: UsageCore.RGBColor) -> NSColor { NSColor(srgbRed: Double(rgb.red)/255, green: Double(rgb.green)/255, blue: Double(rgb.blue)/255, alpha: 1) }
        let custom = settings.options.customColors
        let foreground = custom ? color(settings.options.foreground) : NSColor.labelColor
        if let bg = panel.contentView as? CardBackground {
            bg.state = custom ? .inactive : .active
            colorOverlay.isHidden = !custom
            colorOverlay.layer?.backgroundColor = color(settings.options.background).cgColor
        }
        for label in [valueLabel, resetLabel, rateLabel, tokenLabel, observationLabel] + extraLabels {
            label.textColor = foreground
        }
        for button in [titleButton, foldButton, settingsButton] { button.contentTintColor = foreground }
    }
    /// Date and time of a source's last update, in the app's language.
    private func shortTime(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = l.locale; f.dateStyle = .short; f.timeStyle = .short
        return f.string(from: date)
    }
    private func providerFor(_ item: WindowItem) -> String? {
        ["claude", "antigravity", "cursor"].first { item.id.hasPrefix($0 + ":") }
    }
    private func sourceUpdate(for item: WindowItem) -> Date? {
        if item.isEstimate {
            return desktopEstimate?.readings.first { $0.id == item.id }.map { Date(timeIntervalSince1970: $0.anchorAt) }
        }
        guard let provider = providerFor(item) else { return lastUpdate }
        return bridgeSnapshots[provider].map { Date(timeIntervalSince1970: $0.updatedAt) }
    }
    private func desktopEstimateNote(for item: WindowItem) -> String {
        l.text("claudeDesktopEstimate").replacingOccurrences(of: "{0}", with: sourceUpdate(for: item).map { shortTime($0) } ?? "—")
    }
    /// The warning colour: 90% used or more, or a window whose limit is reached (as the tray does).
    private func isWarning(_ item: WindowItem) -> Bool { item.limitReached || (item.window.validUsedPercent ?? 0) >= 90 }
    private func isStale(_ item: WindowItem, now: Double) -> Bool {
        if item.isEstimate { return false }  // an estimate is never "current" data; it is labelled and greyed instead
        guard let provider = providerFor(item) else { return stale }
        guard let snapshot = bridgeSnapshots[provider] else { return true }
        return !snapshot.routingVerified || item.isBridgeStale(now: now)
    }
    private func rebuildItems() {
        items = codexItems
        if settings.options.bridges {
            items += ["claude", "antigravity", "cursor"].flatMap { bridgeSnapshots[$0]?.windows() ?? [] }
            items += desktopEstimate?.windowItems() ?? []
        }
        if !items.contains(where: { $0.id == selectedID }) { selectedID = items.first?.id }
        recordLimitSightings(now: Date().timeIntervalSince1970)
    }
    /// First-seen times live in a JSON file in the shared state directory, so `quotapilot share` reads them too.
    private lazy var limitSightings: [String: Double] = loadLimitSightings()
    private func loadLimitSightings() -> [String: Double] {
        let url = LimitSightings.fileURL(in: Portable.stateDirectory())
        var map = LimitSightings.load(from: url)
        // One-time move from the old UserDefaults entry.
        if let old = defaults.dictionary(forKey: "limitSince") as? [String: Double] {
            map = LimitSightings.merge(map, with: old.filter { $0.value.isFinite })
            if LimitSightings.save(map, to: url) { defaults.removeObject(forKey: "limitSince") }
        }
        return map
    }
    /// Remembers when each window was first seen at its limit; forgets windows that have reset.
    private func recordLimitSightings(now: Double) {
        let before = limitSightings
        var map = LimitSightings.prune(before, now: now)
        for item in items where item.limitReached {
            guard let reset = item.window.resetsAt, reset > now else { continue }
            map = LimitSightings.record(map, windowID: item.id, resetsAt: reset, now: now)
        }
        if map != before {
            limitSightings = map
            LimitSightings.save(map, to: LimitSightings.fileURL(in: Portable.stateDirectory()))
        }
    }
    /// Recomputes the Claude desktop-app estimate off the main thread (it may read log bytes) and rebuilds the card when it changed.
    /// The Claude Code status line wins whenever it is fresh or newer than the anchor (`ClaudeDesktopUsage.estimate`).
    private func refreshDesktopEstimate() {
        guard settings.options.bridges, settings.claudeDesktopEnabled else {
            applyDesktopEstimate(nil)
            return
        }
        guard !desktopEstimateBusy else { return }
        desktopEstimateBusy = true
        let revision = desktopEstimateRevision
        let configuration = desktopConfiguration()
        let status = bridgeSnapshots["claude"].map { ClaudeStatusLine.Reading(snapshot: $0) }
        let estimator = desktopEstimator
        agentScanQueue.async { [weak self] in
            estimator.configuration = configuration
            let result = estimator.current(status: status)
            let anchors = estimator.lastAnchors
            DispatchQueue.main.async {
                guard let self else { return }
                self.desktopEstimateBusy = false
                guard revision == self.desktopEstimateRevision else { self.refreshDesktopEstimate(); return }
                if !anchors.isEmpty {
                    let now = Date().timeIntervalSince1970
                    self.recordUsageHistory(quota: ClaudeDesktopUsage.historyObservations(anchors.filter { $0.time >= now - historyRetentionSeconds }, now: now), events: [])
                }
                self.applyDesktopEstimate(result)
            }
        }
    }
    private func applyDesktopEstimate(_ result: ClaudeDesktopUsage.Result?) {
        guard result != desktopEstimate else { return }
        desktopEstimate = result
        ratesDirty = true; rebuildItems(); resize(); screensChanged(); render(); writeStatus()
    }
    private func reloadBridges() {
        guard settings.options.bridges else { return }
        var changed = false
        let now = Date().timeIntervalSince1970
        for provider in ["claude", "antigravity", "cursor"] {
            bridgeLastAttempt[provider] = now
            let path = support.appendingPathComponent("providers/" + provider + ".json")
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
                  let date = attrs[.modificationDate] as? Date else {
                markBridgeFailure(provider, code: "snapshotMissing"); continue
            }
            let size = (attrs[.size] as? NSNumber)?.intValue ?? Int.max
            guard size <= 262144 else { markBridgeFailure(provider, code: "snapshotTooLarge"); continue }
            guard date != bridgeDates[provider] || bridgeLastError[provider] != nil else { continue }
            bridgeDates[provider] = date
            guard let bytes = try? Data(contentsOf: path) else { markBridgeFailure(provider, code: "snapshotUnreadable"); continue }
            guard let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: bytes),
                  snapshot.isValid(now: now, expectedProvider: provider),
                  snapshot.limits.windows().allSatisfy({ $0.id.hasPrefix(provider + ":") }) else {
                markBridgeFailure(provider, code: "snapshotInvalid"); continue
            }
            bridgeLastError[provider] = nil; bridgeFailureCounts[provider] = 0
            if snapshot.updatedAt == bridgeSnapshots[provider]?.updatedAt { continue }
            bridgeSnapshots[provider] = snapshot
            if provider == "claude" { enableProviderRowsOnce(provider: "claude", windows: snapshot.limits.windows().map(\.id)) }
            var history = bridgeHistories[provider] ?? History()
            // A legacy Antigravity bridge reports unverified percentages: they are shown as stale and never feed the rate history or forecasts.
            if snapshot.routingVerified { history.record(account: snapshot.account, items: snapshot.limits.windows(), now: snapshot.updatedAt) }
            if snapshot.routingVerified {
                recordUsageHistory(quota: HistoryQuotaObservation.from(snapshot.limits.windows(), time: snapshot.updatedAt, account: snapshot.account), events: [])
            }
            bridgeHistories[provider] = history; changed = true
        }
        if changed { ratesDirty = true; rebuildItems(); resize(); screensChanged(); render(); writeStatus() }
        else { writeStatus() }
    }
    private func markBridgeFailure(_ provider: String, code: String) {
        bridgeLastError[provider] = code
        bridgeFailureCounts[provider, default: 0] += 1
    }
    private func setupPanel() {
        panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 128), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Coderation"
        panel.isFloatingPanel = true; panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false; panel.isOpaque = false
        panel.backgroundColor = .clear; panel.hasShadow = true
        panel.isMovable = true; panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.level = pinned ? .floating : .normal
        panel.delegate = self
        let bg = CardBackground()
        bg.material = .hudWindow; bg.blendingMode = .behindWindow; bg.state = .active
        bg.wantsLayer = true; bg.layer?.cornerRadius = 14; bg.layer?.masksToBounds = true
        panel.contentView = bg
        colorOverlay.wantsLayer = true; colorOverlay.frame = bg.bounds
        colorOverlay.autoresizingMask = [.width, .height]
        bg.addSubview(colorOverlay)
        titleButton.isBordered = false; titleButton.alignment = .left
        titleButton.font = .systemFont(ofSize: 11, weight: .medium)
        titleButton.target = self; titleButton.action = #selector(selectWindow)
        titleButton.setAccessibilityLabel(l.text("selectWindow"))
        titleButton.toolTip = l.text("dragHint")
        foldButton.isBordered = false; foldButton.target = self; foldButton.action = #selector(toggleCollapsed)
        foldButton.setAccessibilityLabel(l.text("toggleCollapsed"))
        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: l.text("settings"))
        settingsButton.target = self; settingsButton.action = #selector(openSettings)
        settingsButton.setAccessibilityLabel(l.text("settings"))
        settingsButton.toolTip = l.text("settings")
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        valueLabel.alignment = .right
        resetLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        rateLabel.font = .systemFont(ofSize: 10)
        rateLabel.textColor = .secondaryLabelColor
        tokenLabel.font = .systemFont(ofSize: 11)
        agentsLabel.font = .systemFont(ofSize: 11)
        observationLabel.font = .systemFont(ofSize: 9)
        observationLabel.textColor = .secondaryLabelColor
        for label in [valueLabel, resetLabel, rateLabel, tokenLabel, agentsLabel, observationLabel] { label.lineBreakMode = .byTruncatingTail }
        progress.style = .bar; progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 100
        for view in [titleButton, foldButton, settingsButton, valueLabel, resetLabel, rateLabel, tokenLabel, agentsLabel, observationLabel, progress] { bg.addSubview(view) }
        resize()
        if defaults.object(forKey: "positionX") != nil {
            panel.setFrameOrigin(NSPoint(x: defaults.double(forKey: "positionX"), y: defaults.double(forKey: "positionY")))
        } else if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX-panel.frame.width-24, y: screen.visibleFrame.maxY-panel.frame.height-24))
        }
        screensChanged()
    }
    private func setupStatus() {
        settingsWindow?.sync(settings)
        todayCostMinute = nil
        if status == nil { status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength) }
        status.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Coderation")
        let menu = NSMenu()
        @discardableResult func add(_ name: String, _ action: Selector, to target: NSMenu? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: name, action: action, keyEquivalent: ""); item.target = self; (target ?? menu).addItem(item)
            return item
        }
        func submenu(_ name: String) -> NSMenu {
            let sub = NSMenu(); let item = NSMenuItem(title: name, action: nil, keyEquivalent: ""); item.submenu = sub; menu.addItem(item)
            return sub
        }
        // 1. The card itself.
        add(l.text("toggleVisible"), #selector(toggleVisible))
        add(l.text("refresh"), #selector(refresh))
        add(l.text("toggleCollapsed"), #selector(toggleCollapsed))
        add(l.text("pin"), #selector(togglePinned)).state = pinned ? .on : .off
        // The companion, reachable from the keyboard here as well as from its own right-click menu.
        let pilot = submenu(l.text("companion.menu"))
        let moodItem = NSMenuItem(title: companionLine(now: Date().timeIntervalSince1970), action: nil, keyEquivalent: ""); moodItem.isEnabled = false
        pilot.addItem(moodItem); companionMoodItem = moodItem
        pilot.addItem(.separator())
        for item in companionMenuItems() { pilot.addItem(item) }
        menu.addItem(.separator())
        // 2. What people open most.
        let todayItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); todayItem.isEnabled = false; todayItem.isHidden = true
        menu.addItem(todayItem); todayCostItem = todayItem
        let localItem = NSMenuItem(title: "", action: nil, keyEquivalent: ""); localItem.isEnabled = false; localItem.isHidden = true
        menu.addItem(localItem); localTodayItem = localItem
        add(l.text("usageStats"), #selector(showStats))
        add(l.text("localModels"), #selector(showLocalModels))
        add(l.text("connectAgents"), #selector(connectAgents))
        add(l.text("consentMenu"), #selector(reviewConnectionConsent))
        add(l.text("agentCollaboration") + "…", #selector(configureCollaboration))
        add(l.text("settings") + "…", #selector(openSettings))
        menu.addItem(.separator())
        // 3. Task records, event log and diagnostics: used rarely, so one level down.
        let records = submenu(l.text("recordsMenu"))
        add(l.text(taskLedger.activeTask == nil ? "startTask" : "finishTask"), #selector(toggleTask), to: records)
        add(l.text("taskHistory"), #selector(showTaskHistory), to: records)
        add(l.text("exportTaskLedger"), #selector(exportTaskLedger), to: records)
        records.addItem(.separator())
        add(l.text("usageEventHistory"), #selector(showUsageEventHistory), to: records)
        add(l.text("exportUsageEvents"), #selector(exportUsageEvents), to: records)
        records.addItem(.separator())
        add(l.text("sourceDiagnostics"), #selector(showSourceDiagnostics), to: records)
        // 4. Anonymous sharing, each kind on its own switch.
        let sharing = submenu(l.text("sharingMenu"))
        add(l.text("autoShare"), #selector(toggleAutoShare), to: sharing).state = settings.autoShareEnabled ? .on : .off
        let kinds = NSMenu()
        for category in ShareCategory.allCases {
            let item = NSMenuItem(title: l.text("shareKind." + category.rawValue), action: #selector(toggleShareCategory(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = category.rawValue
            item.state = settings.sharedCategories.contains(category) ? .on : .off
            kinds.addItem(item)
        }
        let kindsItem = NSMenuItem(title: l.text("shareKinds"), action: nil, keyEquivalent: ""); kindsItem.submenu = kinds
        sharing.addItem(kindsItem)
        add(l.text("forgetShared"), #selector(forgetSharedData), to: sharing)
        sharing.addItem(.separator())
        add(l.text("openCommunity"), #selector(openCommunityStats), to: sharing)
        menu.addItem(.separator())
        // 5. Updates.
        switch updater.state {
        case .idle:
            add(l.text("checkUpdates"), #selector(checkUpdatesNow))
        case .available(let release):
            add(String(format: l.text("installUpdate"), release.version), #selector(installUpdate))
        case .downloading(let release, let progress):
            add(String(format: l.text("downloadingUpdate"), release.version, Int(progress * 100)), #selector(installUpdate)).isEnabled = false
        case .ready(let release):
            add(String(format: l.text("restartToUpdate"), release.version), #selector(installUpdate))
        case .failed(let release, let reason):
            add(String(format: l.text("retryUpdate"), release.version), #selector(installUpdate)).toolTip = reason
        }
        if case .idle = updater.state, updateSummary.canUpdateNow, let release = updateRelease {
            add(l.text("upd.now") + " (" + release.version + ")…", #selector(updateNow))
        }
        add(l.text("autoUpdateChecks"), #selector(toggleUpdateChecks)).state = settings.updateChecksEnabled ? .on : .off
        // 6. The project: website, source, problems, and a sponsor page once one exists.
        let about = submenu(l.text("aboutMenu"))
        for (key, link) in [("linkWebsite", ProjectLinks.website), ("linkGitHub", ProjectLinks.repository), ("linkIssue", ProjectLinks.newIssue)] {
            add(l.text(key), #selector(openProjectLink(_:)), to: about).representedObject = link
        }
        if let sponsor = ProjectLinks.sponsor { add(l.text("linkSponsor"), #selector(openProjectLink(_:)), to: about).representedObject = sponsor }
        about.addItem(.separator())
        let versionItem = NSMenuItem(title: "Coderation " + updater.currentVersion, action: nil, keyEquivalent: ""); versionItem.isEnabled = false
        about.addItem(versionItem)
        menu.addItem(.separator())
        add(l.text("uninstallMenu"), #selector(uninstallApp))
        add(l.text("quit"), #selector(quit))
        status.menu = menu
    }
    private func resize() {
        adjustingFrame = true
        defer { adjustingFrame = false }
        layoutStyled()
        let styled = !collapsed && cardStyle != .detailed
        for view in [valueLabel, progress, resetLabel, rateLabel, tokenLabel, agentsLabel, observationLabel] { view.isHidden = styled || collapsed }
        if styled {
            valueLabel.isHidden = true
            extraLabels.forEach { $0.removeFromSuperview() }; extraLabels = []
            applyColors(); foldButton.title = "−"; foldButton.toolTip = l.text("collapse")
            return
        }
        valueLabel.isHidden = false
        let old = panel.frame
        let now = Date().timeIntervalSince1970
        let size = collapsed ? NSSize(width: collapsedWidth(now: now), height: 32) : NSSize(width: 260, height: 146 + CGFloat(extraGroups.count) * Self.extraRowHeight)
        // Keep the top-right corner in both directions (collapse, expand, style change) and on screen.
        panel.setFrame(anchoredCardFrame(old: old, size: size, screens: NSScreen.screens.map(\.visibleFrame)), display: true)
        if collapsed {
            let titleWidth = max(44, textWidth(collapsedTitle, font: titleButton.font ?? .systemFont(ofSize: 13)) + 14)
            let valueWidth = size.width - (9 + titleWidth + 2 + 6 + 20 + 6 + 18 + 6)
            titleButton.frame = NSRect(x: 9, y: 6, width: titleWidth, height: 20)
            valueLabel.frame = NSRect(x: 9 + titleWidth + 2, y: 6, width: max(49, valueWidth), height: 20)
            settingsButton.frame = NSRect(x: size.width - 50, y: 6, width: 20, height: 20)
            foldButton.frame = NSRect(x: size.width - 24, y: 6, width: 18, height: 20)
            valueLabel.font = Self.collapsedValueFont
        } else {
            titleButton.frame = NSRect(x: 10, y: 119, width: 202, height: 20)
            settingsButton.frame = NSRect(x: 216, y: 119, width: 20, height: 20)
            foldButton.frame = NSRect(x: 238, y: 119, width: 18, height: 20)
            valueLabel.frame = NSRect(x: 167, y: 95, width: 78, height: 22)
            valueLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            progress.frame = NSRect(x: 12, y: 102, width: 143, height: 8)
            resetLabel.frame = NSRect(x: 12, y: 76, width: 236, height: 17)
            rateLabel.frame = NSRect(x: 12, y: 57, width: 236, height: 17)
            tokenLabel.frame = NSRect(x: 12, y: 39, width: 236, height: 17)
            agentsLabel.frame = NSRect(x: 12, y: 21, width: 236, height: 17)
            observationLabel.frame = NSRect(x: 12, y: 5, width: 236, height: 14)
        }
        extraLabels.forEach { $0.removeFromSuperview() }; extraLabels = []
        if !collapsed {
            let offset = CGFloat(extraGroups.count) * Self.extraRowHeight
            for view in [titleButton, settingsButton, foldButton, valueLabel, progress, resetLabel, rateLabel, tokenLabel, agentsLabel, observationLabel] {
                view.frame.origin.y += offset
            }
            for index in extraGroups.indices {
                let label = NSTextField(labelWithString: "")
                label.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
                label.lineBreakMode = .byTruncatingTail
                label.frame = NSRect(x: 12, y: CGFloat(extraGroups.count - index - 1) * Self.extraRowHeight + 4, width: 236, height: 14)
                extraLabels.append(label); panel.contentView?.addSubview(label)
            }
        }
        applyColors()
        foldButton.title = collapsed ? "⌄" : "−"
        foldButton.toolTip = l.text(collapsed ? "expand" : "collapse")
    }
    private func received(_ response: LimitsResponse, account: String) {
        let previousReadings = LiveWindowReading.from(codexItems)
        codexItems = response.windows(); rebuildItems(); lastUpdate = Date()
        errorMessage = items.isEmpty ? "noQuota" : nil
        if !items.contains(where: { $0.id == selectedID }) { selectedID = items.first?.id }
        if tokenHistory.account != account { tokenAvailable = false }
        history.record(account: account, items: codexItems, now: Date().timeIntervalSince1970)
        // The quota is queued for recording BEFORE any budget computation is scheduled (both run on the one serial queue), so the budget
        // is always computed from a history that holds this very reading (QP-A-5).
        recordUsageHistory(quota: HistoryQuotaObservation.from(codexItems, time: Date().timeIntervalSince1970, account: account), events: [])
        setLiveAccount(account)
        // A window that ran out, left that state or was reset: what is shown stops at once and is computed again from the new reading.
        if BudgetLiveState.changesAvailability(previous: previousReadings, current: LiveWindowReading.from(codexItems), displayed: budgetState.block) {
            budgetState.invalidate(); statsModel.budget = nil; applyBudgetTips()
            refreshBudget(now: Date().timeIntervalSince1970)
        }
        checkAutoContinue(account: account, now: Date().timeIntervalSince1970)
        if let data = try? JSONEncoder().encode(history) { writePrivate(data, to: support.appendingPathComponent("history.json")) }
        ratesDirty = true; resize(); render(); writeStatus()
    }
    private func title(for item: WindowItem) -> String {
        [item.name, PlanCatalog.displayName(provider: item.id.split(separator: ":").first.map(String.init), raw: item.planType), l.duration(item.window.windowDurationMins)].compactMap { $0 }.joined(separator: " · ")
    }
    private func rateText(_ rate: Rate?, metric: String, unavailable: Bool) -> String {
        let prefix = l.text(metric == "tokens" ? "accountTokens" : "quota")
        if unavailable { return prefix + " · —" }
        guard let rate else { return prefix + " · " + l.text("collecting") }
        let value = rate.value(per: settings.rateUnit)
        let number = metric == "tokens" ? l.compact(value) : l.rateNumber(value)
        let unit = metric == "tokens" ? "" : " " + l.text("points")
        return prefix + " · ≈" + number + unit + "/" + l.unit(settings.rateUnit, short: true)
    }
    private func render() {
        guard panel != nil else { return }
        let now = Date().timeIntervalSince1970
        let item = current
        // Someone who only uses Claude Code has no Codex to read: say what to switch on instead of a Codex error.
        let claudeOnly = errorMessage == "clientMissing" && items.isEmpty && AgentDetection.claudeInstalled
        titleButton.title = collapsed ? collapsedTitle : ((item.map { title(for: $0) } ?? "Coderation") + " ▾")
        if let used = item?.window.usedPercent, used.isFinite, (0...100).contains(used) {
            let estimated = item?.isEstimate == true
            valueLabel.stringValue = settings.quotaDisplayMode.percentText(used: used, l, estimate: estimated)
            progress.doubleValue = settings.quotaDisplayMode.barValue(used: used)
            // An estimate is greyed whatever its value: it is not an exact reading.
            valueLabel.textColor = (item.map { isStale($0, now: now) } ?? stale) || estimated ? .secondaryLabelColor : (used >= 90 ? .systemOrange : .labelColor)
        } else {
            valueLabel.stringValue = item?.window.validRemainingAmount.map { settings.quotaDisplayMode.amountText(remaining: $0, l) } ?? "—"
            valueLabel.textColor = .secondaryLabelColor
            progress.doubleValue = 0
        }
        if ratesDirty {
            usageDisplayCache.invalidate()
            cachedRates = [:]
            for window in items {
                let provider = providerFor(window)
                cachedRates[window.id] = (provider == nil ? history : bridgeHistories[provider!] ?? History()).rate(for: window.id, now: now, lookback: settings.lookback)
            }
            cachedTokenRate = tokenHistory.rate(now: now, lookback: settings.lookback)
            ratesDirty = false
        }
        let itemStale = item.map { isStale($0, now: now) } ?? stale
        let planRate = item.flatMap { cachedRates[$0.id] }
        let tokenRate = cachedTokenRate
        let tokenStale = !tokenAvailable || client.diagnostics.lastTokenSuccessAt.map { now - $0 > self.client.pollInterval + 30 } ?? true
        let sourceUpdated = item.flatMap { sourceUpdate(for: $0) }
        let sourceError = item.flatMap { providerFor($0) } == nil ? (claudeOnly ? "claudeOnlyHint" : errorMessage) : nil
        let planUnavailable = itemStale || item?.isEstimate == true || item?.window.validUsedPercent == nil || (item?.window.resetsAt.map { $0 <= now } ?? false)
        resetLabel.stringValue = item.flatMap { $0.isEstimate ? desktopEstimateNote(for: $0) : nil } ?? (itemStale ? (sourceUpdated == nil ? l.text(sourceError ?? "connecting") : l.text("stale") + " · " + l.text("updated") + " " + shortTime(sourceUpdated!) + " · " + l.countdown(item?.window.resetsAt, now: now)) :
            (item.map { resetText($0, now: now) } ?? l.countdown(nil, now: now)))
        rateLabel.stringValue = rateText(planRate, metric: "quota", unavailable: planUnavailable)
        // The account token counter is Codex's; for another agent show its own total from the local logs, or nothing.
        let tokenProvider = item.flatMap { providerFor($0) } ?? (item == nil && (claudeOnly) ? "claude" : nil)
        let codexTokens = item.map { providerFor($0) == nil } ?? !(claudeOnly)
        if codexTokens { tokenLabel.stringValue = "Codex · " + rateText(tokenRate, metric: "tokens", unavailable: tokenStale) }
        else {
            let total = tokenProvider.flatMap { displaySnapshot(now: now).tokens[$0]?.total } ?? 0
            tokenLabel.stringValue = total > 0 ? (item?.name ?? "Claude") + " · " + l.text("tokenTotal") + " " + l.compact(total) : ""
        }
        let forecast = planUnavailable ? nil : forecastQuota(used: item?.window.validUsedPercent, perHour: planRate?.perHour, resetsAt: item?.window.resetsAt, now: now)
        rateLabel.textColor = planUnavailable ? .secondaryLabelColor : (forecast?.outlook == .exhausts ? .systemOrange : .labelColor)
        tokenLabel.textColor = codexTokens && tokenStale ? .secondaryLabelColor : .labelColor
        let partial = [planRate, tokenRate].compactMap { $0 }.contains { $0.observedSeconds < settings.lookback }
        observationLabel.stringValue = l.text("last") + " \(settings.intervalValue) " + l.unit(settings.intervalUnit, short: true) + (partial ? " · " + l.text("estimate") : "")
            + (item?.isEstimate == true ? ""   // the note is already on the line above; not repeated
               : item.map { $0.id.hasPrefix("claude:") } == true ? " · " + l.text("claudeSource") + (sourceUpdated.map { " · " + shortTime($0) } ?? "") : "")
            + (systemFieldsSelected.isEmpty ? "" : " · " + systemText)
        let formatter = dateFormatter; formatter.locale = l.locale; formatter.dateStyle = .medium; formatter.timeStyle = .medium
        let resetDate = item?.window.resetsAt.map { formatter.string(from: Date(timeIntervalSince1970: $0)) } ?? l.text("unknown")
        let updated = sourceUpdated.map { formatter.string(from: $0) } ?? l.text("unavailable")
        let sourceID = item.flatMap { providerFor($0).map { "bridge.\($0)" } } ?? "codex.quota"
        let selectedSource = sourceDiagnostics(now: now).first { $0.id == sourceID }
        let tokenSource = sourceDiagnostics(now: now).first { $0.id == "codex.accountTokens" }
        let sourceState = selectedSource.map { healthTitle($0.health) } ?? l.text("unavailable")
        let tokenFreshness = tokenSource.map { healthTitle($0.health) } ?? l.text("unavailable")
        let detail = "\(valueLabel.stringValue) · \(item.map { title(for: $0) } ?? "Codex")\n\(l.text("reset")): \(resetDate)\n\(rateLabel.stringValue)\n\(tokenLabel.stringValue)\n\(observationLabel.stringValue)\n\(l.text("updated")): \(updated) · \(sourceState) · \(diagnosticAge(selectedSource?.ageSeconds))\n\(l.text("sourceCodexTokens")): \(tokenFreshness) · \(diagnosticAge(tokenSource?.ageSeconds))" + (sourceError.map { "\n"+l.text($0) } ?? "")
        let detailIDs = item.map { [$0.id] } ?? []
        if let content = panel.contentView { setTip(content, detail, detailIDs) }
        setTip(valueLabel, detail, detailIDs); setTip(resetLabel, detail, detailIDs)
        setTip(rateLabel, detail + forecastDetail(forecast, now: now) + "\n" + l.text("quotaHelp") + observedDetail(planRate), detailIDs)
        setTip(tokenLabel, codexTokens ? detail + "\n" + l.text("tokensHelp") + observedDetail(tokenRate) : detail, detailIDs)
        if let button = status?.button { setTip(button, detail, detailIDs) }
        if collapsed, let content = collapsedContent(now: now) {
            valueLabel.stringValue = content.text; valueLabel.textColor = content.color; setTip(valueLabel, content.tooltip, [])
            if let view = panel.contentView { setTip(view, content.tooltip, []) }
            if abs(collapsedWidth(now: now) - panel.frame.width) > 0.5 { resize() }
        }
        if cardStyle == .detailed && !collapsed && extraGroups.count != extraLabels.count { resize() }
        for (index, group) in extraGroups.enumerated() where index < extraLabels.count {
            extraLabels[index].stringValue = compactLine(group, now: now)
            extraLabels[index].textColor = group.contains { isWarning($0) } ? .systemOrange : .labelColor
            setTip(extraLabels[index], group.map { extra -> String in
                let old = isStale(extra, now: now)
                let percent = extra.window.validUsedPercent.map { settings.quotaDisplayMode.percentText(used: $0, l, long: true) } ?? "—"
                let rate = rateText(cachedRates[extra.id], metric: "quota", unavailable: old || extra.window.validUsedPercent == nil || (extra.window.resetsAt.map { $0 <= now } ?? false))
                return title(for: extra) + " · " + percent + "\n" + rate + "\n" + (old ? l.text("stale") + " · " + (sourceUpdate(for: extra).map { l.text("updated") + " " + shortTime($0) + " · " } ?? "") : "") + resetText(extra, now: now)
            }.joined(separator: "\n\n") + "\n" + l.text("quotaHelp"), group.map(\.id))
        }
        if cardStyle != .detailed && !collapsed {
            let groups = providerGroups
            let expectedBars = cardStyle == .bars ? groups.reduce(0) { $0 + $1.count } : 0
            if styledLines.count != groups.count || styledBars.count != expectedBars
                || (cardStyle == .compact && abs(compactWidth(groups, now: now) - panel.frame.width) > 0.5) { resize() }
        }
        renderStyled(now: now)
        checkQuotaAlerts(now: now)
        checkQuotaResets(now: now)
        for window in items where !isStale(window, now: now) && !window.isEstimate {
            statsStore.recordQuota(windowID: window.id, title: title(for: window), used: window.window.validUsedPercent, resetsAt: window.window.resetsAt, now: now)
        }
        renderAgentTokens(now: now)
        refreshBudget(now: now)
        lastFreshness = items.map { isStale($0, now: now) || ($0.window.resetsAt.map { $0 <= now } ?? false) } + [stale, tokenStale]
        applyColors()
        updateCompanion(now: now)
    }
    /// Notification delivery needs an app bundle; a bare `swift run` executable has none.
    private var notificationsAvailable: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    private func requestAlertAuthorizationIfNeeded() {
        // Only the quota alerts ask at launch; a reset notification asks the first time one would really be shown (checkQuotaResets).
        guard settings.quotaAlertsEnabled, notificationsAvailable else { return }
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // The widget is an agent app that is often frontmost; show alerts as banners anyway.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    private func checkQuotaAlerts(now: Double) {
        guard settings.quotaAlertsEnabled, notificationsAvailable, !ratesDirty else { return }
        // An estimate (Claude desktop app anchors) never raises an alert: alerts claim exact numbers.
        for item in ([current].compactMap { $0 } + tickedExtraItems) where !isStale(item, now: now) && !item.isEstimate {
            let forecast = forecastQuota(used: item.window.validUsedPercent, perHour: cachedRates[item.id]?.perHour,
                                         resetsAt: item.window.resetsAt, now: now)
            for kind in quotaAlertTracker.alerts(windowID: item.id, used: item.window.validUsedPercent,
                                                 resetsAt: item.window.resetsAt, forecast: forecast) {
                let content = UNMutableNotificationContent()
                content.title = title(for: item)
                let provider = AgentRouter.agentID(windowID: item.id)
                let advice = quotaAlertAdvice(provider: provider, items: items.filter { !isStale($0, now: now) && !$0.isEstimate }, now: now)
                content.body = l.quotaAlertBody(kind: kind, used: item.window.validUsedPercent, resetsAt: item.window.resetsAt,
                                                forecast: forecast, advice: advice, agentName: providerName, now: now)
                let request = UNNotificationRequest(identifier: "quota.\(item.id).\(kind.rawValue)", content: content, trigger: nil)
                UNUserNotificationCenter.current().add(request)
            }
        }
    }

    // MARK: Companion ("Pilot", 0.10.0)

    private func setupCompanion() {
        companion.onClick = { [weak self] in self?.showPanel() }
        companion.makeMenu = { [weak self] in
            guard let self else { return nil }
            let menu = NSMenu()
            let open = NSMenuItem(title: self.l.text("companion.open"), action: #selector(self.showPanel), keyEquivalent: ""); open.target = self
            menu.addItem(open); menu.addItem(.separator())
            for item in self.companionMenuItems(inCompanion: true) { menu.addItem(item) }
            return menu
        }
        companion.tooltip = { [weak self] in self?.companionTooltip() ?? "" }
        applyCompanion()
    }

    /// Shows or hides the companion and applies its size and level from the settings.
    private func applyCompanion() {
        companion.apply(enabled: settings.companionEnabled, size: settings.companionSizeValue, onTop: settings.companionOnTopEnabled,
                        help: l.text("companion.open"))
        updateCompanion(now: Date().timeIntervalSince1970, animated: false)
    }

    /// The mood from the windows the card shows (ticked windows, the selected window, Windows per agent), the card's own staleness rule
    /// and the resets the reset tracker saw. Redraws only when the mood changes.
    private func companionState(now: Double) -> CompanionState {
        Companion.state(items: items, ticked: settings.options.windowIDs, current: current?.id, mode: settings.windowsPerAgentMode,
                        resets: companionResetLog.resets, now: now, isStale: { [unowned self] in self.isStale($0, now: now) })
    }

    /// What the share image is made from (a model-only bucket falls back to the agent's main window); nil when there is nothing to share.
    private func companionShareState(now: Double) -> CompanionState? {
        Companion.shareState(items: items, ticked: settings.options.windowIDs, current: current?.id, mode: settings.windowsPerAgentMode,
                             resets: companionResetLog.resets, now: now, isStale: { [unowned self] in self.isStale($0, now: now) })
    }

    private func companionLine(now: Double) -> String { l.companionLine(companionState(now: now), now: now) }

    private func updateCompanion(now: Double, animated: Bool = true) {
        let state = companionState(now: now)
        companionMoodItem?.title = l.companionLine(state, now: now)
        // A celebrated reset offers the share image once, small and dismissible, only while Pilot is shown and only when the setting is on.
        // No notification, no sound, nothing copied or saved by itself.
        if CompanionShareOffer.shouldHide(state: state) { companion.hideOffer() }
        else if let shareState = companionShareState(now: now),
                CompanionShareOffer.shouldShow(pending: shareOfferPending, enabled: settings.companionShareOnResetEnabled, pilotShown: companion.isShown,
                                               sleeping: sleeping, state: shareState, language: l) {
            companion.showOffer(title: l.text("share.offer"), dismissLabel: l.text("share.offerDismiss")) { [weak self] in self?.shareCompanionImage() }
        }
        shareOfferPending = false
        // The spoken label leaves the countdown out, so VoiceOver is not re-read every minute.
        companion.update(mood: state.mood, label: l.companionLine(state), animated: animated && companionMood != nil)
        companionMood = state.mood
        // One one-shot timer for the next moment the mood can change by time alone (a reading turns stale, a reset time passes, a
        // celebration ends), so Pilot stays right while the card is hidden and nothing runs in between.
        companionExpiry?.invalidate(); companionExpiry = nil
        guard companion.isShown, !sleeping else { return }
        let codexDeadline = lastUpdate.map { $0.timeIntervalSince1970 + client.pollInterval + 30 }
        if let next = Companion.nextChange(items: items, resets: companionResetLog.resets, now: now, deadlines: codexDeadline.map { [$0] } ?? []) {
            let timer = Timer(timeInterval: max(1, next + 1 - now), repeats: false) { [weak self] _ in self?.updateCompanion(now: Date().timeIntervalSince1970) }
            timer.tolerance = 5
            RunLoop.main.add(timer, forMode: .common); companionExpiry = timer
        }
    }

    /// Hover text, worked out when the tooltip opens: the mood line, then the deciding window with its share and reset time.
    private func companionTooltip() -> String {
        let now = Date().timeIntervalSince1970
        let state = companionState(now: now)
        var lines = [l.companionLine(state, now: now)]
        if let id = state.windowID, let item = items.first(where: { $0.id == id }) {
            var reset = title(for: item) + " · " + resetText(item, now: now)
            if let at = item.window.resetsAt, at > now {
                let formatter = DateFormatter(); formatter.locale = l.locale
                formatter.dateStyle = at - now > 20 * 3600 ? .medium : .none; formatter.timeStyle = .short
                reset += " (" + formatter.string(from: Date(timeIntervalSince1970: at)) + ")"
            }
            lines.append(reset)
        }
        return lines.joined(separator: "\n")
    }

    /// Show, size and always-on-top, for the menu bar's Companion submenu and the companion's own menu.
    private func companionMenuItems(inCompanion: Bool = false) -> [NSMenuItem] {
        func item(_ title: String, _ action: Selector, state: Bool, object: Any? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self
            item.state = state ? .on : .off; item.representedObject = object
            return item
        }
        var items: [NSMenuItem] = []
        if inCompanion { items.append(item(l.text("companion.hide"), #selector(toggleCompanion), state: false)) }
        else { items.append(item(l.text("companion.show"), #selector(toggleCompanion), state: settings.companionEnabled)) }
        items.append(item(l.text("share.menu"), #selector(shareCompanionImage), state: false))
        let sizes = NSMenu()
        for size in CompanionSize.allCases {
            sizes.addItem(item(l.text("companion.size." + size.rawValue), #selector(chooseCompanionSize(_:)), state: settings.companionSizeValue == size, object: size.rawValue))
        }
        let sizeItem = NSMenuItem(title: l.text("companion.size"), action: nil, keyEquivalent: ""); sizeItem.submenu = sizes
        items.append(sizeItem)
        items.append(item(l.text("companion.onTop"), #selector(toggleCompanionOnTop), state: settings.companionOnTopEnabled))
        items.append(item(l.text("companion.resetPosition"), #selector(resetCompanionPosition), state: false))
        return items
    }

    private func changeCompanion(_ change: (inout WidgetSettings) -> Void) {
        var next = settings
        change(&next)
        guard next != settings else { return }
        let names = next.changedNames(from: settings)
        if !names.isEmpty { AppLog.shared.info("setting.changed", ["names": names.joined(separator: ",")]) }
        settings = next
        saveSettings()   // also rebuilds the menu bar menu and syncs an open Settings window
        applyCompanion()
    }
    /// "Share image…": the preview of what Pilot shows now (a reset while it celebrates, else the tightest quota). Nothing to share without a
    /// fresh reading, and then the menu item is disabled (`validateMenuItem`).
    @objc private func shareCompanionImage() {
        guard let shared = companionShareState(now: Date().timeIntervalSince1970), let content = CompanionShareContent.make(shared, language: l) else { NSSound.beep(); return }
        companion.hideOffer()
        shareWindow?.close()
        let controller = ShareImageWindowController(content: content, language: l)
        controller.onClose = { [weak self] in self?.shareWindow = nil }
        shareWindow = controller
        controller.present()
    }
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(shareCompanionImage) { return companionShareState(now: Date().timeIntervalSince1970) != nil }
        return true
    }
    @objc private func toggleCompanion() { changeCompanion { $0.companionEnabled.toggle() } }
    @objc private func resetCompanionPosition() { companion.resetPosition() }
    @objc private func toggleCompanionOnTop() { changeCompanion { $0.companionOnTopEnabled.toggle() } }
    @objc private func chooseCompanionSize(_ sender: NSMenuItem) {
        guard let size = CompanionSize.parse(sender.representedObject as? String) else { return }
        changeCompanion { $0.companionSizeValue = size }
    }

    /// One local notification when a quota window resets, seen in the readings already on the card (no request is made). Estimates never count.
    /// Every window is compared on every refresh, whatever the setting and whatever the card shows (as in the Windows tray), so the tracker never
    /// holds an old reading; the setting only decides whether a notification is posted.
    private func checkQuotaResets(now: Double) {
        let codexAccount = history.account
        let readings = items.filter { !isStale($0, now: now) && !$0.isEstimate && AgentRouter.agentID(windowID: $0.id) != "grok" }   // Grok numbers are display-only session usage
            .map { item in
                QuotaResetReading(id: item.id, account: AgentRouter.agentID(windowID: item.id) == "codex" ? codexAccount : nil,
                                  used: item.window.validUsedPercent, resetsAt: item.window.resetsAt, observedAt: item.observedAt)
            }
        let notify = settings.quotaResetNotifyEnabled && notificationsAvailable
        // Every reset found is kept for the companion; the notification setting only decides whether one is posted.
        let seenBefore = companionResetLog.resets
        let found = companionResetLog.observe(readings, tracker: &quotaResetTracker, now: now, notify: notify)
        if companionResetLog.resets.contains(where: { !seenBefore.contains($0) }) { shareOfferPending = true }
        guard notify else { return }
        for reading in found {
            guard let item = items.first(where: { $0.id == reading.id }) else { continue }
            let content = UNMutableNotificationContent()
            content.title = title(for: item)
            content.body = l.quotaResetBody(agent: providerName(AgentRouter.agentID(windowID: item.id)), durationMins: item.window.windowDurationMins)
            let request = UNNotificationRequest(identifier: "quota.\(item.id).reset", content: content, trigger: nil)
            // The permission is asked for here, the first time a reset notification would really be shown (a no-op once it was decided,
            // for example by the quota alerts).
            UNUserNotificationCenter.current().delegate = self
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
                guard granted else { DispatchQueue.main.async { self?.quotaResetTracker.unmark(reading) }; return }
                UNUserNotificationCenter.current().add(request) { error in
                    if error != nil { DispatchQueue.main.async { self?.quotaResetTracker.unmark(reading) } }
                }
            }
        }
    }

    private func resetText(_ item: WindowItem, now: Double) -> String {
        let countdown = (item.window.resetsAt.map { $0 > now } ?? false ? l.text("reset") + " " : "") + l.countdown(item.window.resetsAt, now: now)
        guard let used = item.window.validUsedPercent else { return countdown }
        return settings.quotaDisplayMode.complementText(used: used, l) + " · " + countdown
    }

    // MARK: Local agent token logs

    private func scanAgentLogs() {
        guard settings.agentLogsEnabled else {
            statsBackfill?.cancel()
            usageDisplayCache.invalidate()
            agentLedger = AgentTokenLedger(); agentLastScanAt = nil
            // Re-enabling must read the logs again, not continue from the old file offsets.
            if agentScanCoverage != nil && !agentScanning {
                agentScanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: settings.agentOverrides))
                agentScanCoverage = nil
            }
            render(); return
        }
        guard !agentScanning else { return }
        agentScanning = true
        let now = Date().timeIntervalSince1970
        // Read at least five hours so switching to a short window still has data; at most the 31-day retention.
        let windowStart = min(now - min(max(settings.lookback, 5 * 3600), agentLedger.retention), statsStore.scanStart(now: now))
        if let coverage = agentScanCoverage, windowStart < coverage - 60 {
            // The observation window grew past what was read; earlier events are behind the saved offsets.
            agentScanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: settings.agentOverrides))
            agentLedger = AgentTokenLedger()
            agentScanCoverage = windowStart
        } else {
            agentScanCoverage = min(agentScanCoverage ?? windowStart, windowStart)
        }
        let scanner = agentScanner
        agentScanQueue.async { [weak self] in
            let events = scanner.scan(windowStart: windowStart, now: now)
            let reports = scanner.lastSourceReports
            let models = scanner.lastModelEvents
            let speeds = scanner.lastSpeedSamples
            DispatchQueue.main.async {
                guard let self else { return }
                self.agentScanning = false
                guard self.settings.agentLogsEnabled else { return }
                // On the scan queue, not the main thread: it reads and writes the status file and the history state.
                self.agentScanQueue.async { AgentScanHealth.record(reports, by: "app", now: now, window: now - windowStart, directory: support) }
                for sample in speeds { self.statsStore.addSpeed(sample) }
                self.recentSpeed = (self.recentSpeed + speeds).filter { $0.timestamp >= now - 86400 }.suffix(20_000).map { $0 }
                // Notify each reroute once, across restarts: only events newer than the last one notified (or launch).
                let notifiedUntil = self.defaults.object(forKey: "rerouteNotifiedUntil") as? Double ?? self.launchedAt
                var latest = notifiedUntil
                for model in models where self.modelTracker.observe(model) && model.timestamp > max(now - 7200, notifiedUntil) {
                    self.notifyReroute(model)
                    latest = max(latest, model.timestamp)
                }
                if latest > notifiedUntil || self.defaults.object(forKey: "rerouteNotifiedUntil") == nil {
                    self.defaults.set(latest, forKey: "rerouteNotifiedUntil")
                }
                guard self.settings.agentLogsEnabled else { return }
                for event in events where !LocalLLMIntegration.skipsAgentEvent(event, settings: self.settings.localLLM) && self.agentLedger.add(event) {
                    self.statsStore.add(event)
                }
                self.recordUsageHistory(quota: [], events: events.filter { !LocalLLMIntegration.skipsAgentEvent($0, settings: self.settings.localLLM) })
                self.statsStore.completeScan(at: now)
                self.saveStats(now: now)
                self.agentLedger.prune(now: now)
                self.agentLastScanAt = now
                self.render(); self.writeStatus()
            }
        }
    }

    /// Adds quota readings and token events to the local usage history (docs/usage-history.md) off the main thread.
    private func recordUsageHistory(quota: [HistoryQuotaObservation], events: [AgentTokenEvent]) {
        let now = Date().timeIntervalSince1970, files = UsageHistoryFiles(directory: support)
        // Codex token events are recorded under the account a live read confirmed (nil: none yet, so none is stamped).
        let account = budgetState.account
        agentScanQueue.async { UsageHistoryRecorder.record(quota: quota, tokenEvents: events, tokenAccount: account, now: now, files: files) }
    }

    private func providerName(_ id: String) -> String {
        AgentCatalog.displayName(id)
    }

    private func breakdownText(_ b: TokenBreakdown) -> String {
        [l.text("tokenInput") + " " + l.compact(b.input),
         l.text("tokenCacheRead") + " " + l.compact(b.cacheRead),
         l.text("tokenCacheWrite") + " " + l.compact(b.cacheWrite),
         l.text("tokenOutput") + " " + l.compact(b.output) + (b.reasoning > 0 ? " (" + l.text("tokenReasoning") + " " + l.compact(b.reasoning) + ")" : "")]
            .joined(separator: " · ")
    }

    /// Equivalent API price of today's tokens (since local midnight), recomputed at most once a minute.
    private func todayCostText(now: Double) -> String? {
        guard settings.agentLogsEnabled, agentLastScanAt != nil else { return nil }
        let report = UsageReport(statsStore.statsInput(since: Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970, now: now))
        guard report.total.total > 0 else { return nil }
        return String(format: l.text("menuTodayCost"), l.usd(report.costUSD) + (report.hasUnpriced ? "+" : ""))
    }

    private func updateTodayCost(now: Double) {
        let minute = floor(now / 60)
        guard todayCostMinute != minute || !settings.agentLogsEnabled else { return }
        todayCostMinute = minute
        let text = todayCostText(now: now)
        todayCostItem?.title = text ?? ""
        todayCostItem?.isHidden = text == nil
        todayCostItem?.toolTip = l.text("statsApiNote") + "\n" + l.priceTableDates
        updateLocalToday(now: now)
    }

    // MARK: Local models

    /// Menu line with today's local usage and its hypothetical cloud cost.
    private func updateLocalToday(now: Double) {
        guard settings.localModels.isEnabled else { localTodayItem?.isHidden = true; return }
        let start = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        let report = LocalLLMReport(events: localModelsModel.events.filter { $0.t >= start }, reference: settings.localModels.referenceModel)
        guard !report.isEmpty else { localTodayItem?.isHidden = true; return }
        let requests = report.requestsKnown ? l.compact(Double(report.requests)) : "—"
        localTodayItem?.title = String(format: l.text("menuLocalToday"), requests, l.compact(report.totalTokens), l.usd(report.costUSD))
        localTodayItem?.toolTip = l.text("localReferenceHelp") + "\n" + l.priceTableDates
        localTodayItem?.isHidden = false
    }

    private func startLocalModels() {
        localService.onEvents = nil
        let model = localModelsModel
        model.onChange = { [weak self] next in self?.changeLocalSettings(next) }
        model.onSaveKey = { key in KeychainSecret.write("omlx-api-key", value: key) }
        localPollTick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, !self.sleeping, self.settings.localModels.isEnabled else { return }
            self.localQueue.async { [service = self.localService] in service.pollOnce() }
        }
        localPollTick?.tolerance = 10
        RunLoop.main.add(localPollTick!, forMode: .common)
        localIngestTick = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.ingestLocalEvents() }
        localIngestTick?.tolerance = 3
        RunLoop.main.add(localIngestTick!, forMode: .common)
        localQueue.async { [weak self] in
            guard let self else { return }
            self.localLog.compact(now: Date().timeIntervalSince1970)
            DispatchQueue.main.async { self.applyLocalSettings(); self.ingestLocalEvents() }
        }
    }

    private func applyLocalSettings() {
        let local = settings.localModels
        localQueue.async { [service = localService] in
            service.apply(local)
            if local.isEnabled { service.pollOnce() }
        }
    }

    private func changeLocalSettings(_ next: LocalLLMSettings) {
        guard next.validate() == nil else { return }
        settings.localModels = next
        defaults.set(try? JSONEncoder().encode(settings), forKey: "settings")
        applyLocalSettings()
        scanAgentLogs()
        localQueue.asyncAfter(deadline: .now() + 1) { [weak self] in DispatchQueue.main.async { self?.refreshLocalStatus(); self?.ingestLocalEvents() } }
    }

    /// Books events written to the shared event file (by this app's proxy and pollers or by `quotapilot local proxy`) once.
    private func ingestLocalEvents() {
        let now = Date().timeIntervalSince1970
        guard settings.localModels.isEnabled else {
            if !localModelsModel.events.isEmpty { localModelsModel.events = [] }
            updateLocalToday(now: now); return
        }
        // The ingestor follows the file, rebuilds its list when another process compacts it, and never offers an event twice.
        let update = localIngestor.poll(localLog, now: now, bookSince: statsStore.scanStart(now: now))
        if update.changed { localModelsModel.events = localIngestor.events }
        var booked = false
        for event in update.bookable where agentLedger.add(event.tokenEvent) { statsStore.add(event.tokenEvent); booked = true }
        if booked { saveStats(now: now); render() }
        if update.changed { updateLocalToday(now: now) }
        if statsWindow?.window?.isVisible == true { syncLocalStatsModel() }
    }

    private func syncLocalStatsModel() {
        statsModel.localEnabled = settings.localModels.isEnabled
        statsModel.localReference = settings.localModels.referenceModel
        statsModel.localEnergy = settings.localModels.energySettings
        statsModel.localEvents = localModelsModel.events
    }

    private func refreshLocalStatus() {
        let local = settings.localModels
        // Master switch off: no connection to any backend and no Keychain read.
        guard local.isEnabled else {
            localModelsModel.detectedPort = [:]; localModelsModel.pollStates = [:]; localModelsModel.proxyErrors = [:]; localModelsModel.keySaved = false
            return
        }
        localModelsModel.keySaved = KeychainSecret.read("omlx-api-key") != nil
        localQueue.async { [weak self] in
            guard let self else { return }
            var ports: [String: Int] = [:], states: [String: LocalPollState] = [:], errors: [String: String] = [:]
            for backend in LocalLLMBackend.allCases {
                let candidates = backend.pollPorts + (local.proxyEnabled(backend) ? [local.upstreamPort(backend)] : [])
                if let port = candidates.first(where: { LocalHTTP.portAnswers(host: local.upstreamHost(backend), port: $0) }) { ports[backend.rawValue] = port }
                states[backend.rawValue] = self.localService.pollState(backend)
                if let error = self.localService.proxyError(backend) { errors[backend.rawValue] = error }
            }
            DispatchQueue.main.async {
                self.localModelsModel.detectedPort = ports; self.localModelsModel.pollStates = states; self.localModelsModel.proxyErrors = errors
            }
        }
    }

    @objc private func showLocalModels() {
        localModelsModel.settings = settings.localModels
        localModelsModel.language = settings.language
        ingestLocalEvents()
        refreshLocalStatus()
        if localModelsWindow == nil {
            localModelsWindow = LocalModelsWindowController(model: localModelsModel, title: "Coderation · " + l.text("localModelsTitle"))
        }
        localModelsWindow?.present()
    }

    private func renderAgentTokens(now: Double) {
        updateTodayCost(now: now)
        guard settings.agentLogsEnabled else {
            agentsLabel.stringValue = l.text("allAgents") + " · " + l.text("agentLogsOff")
            agentsLabel.textColor = .secondaryLabelColor; agentsLabel.toolTip = l.text("agentLogsHelp"); return
        }
        guard agentLastScanAt != nil else {
            agentsLabel.stringValue = l.text("allAgents") + " · " + l.text("collecting")
            agentsLabel.textColor = .secondaryLabelColor; agentsLabel.toolTip = l.text("agentLogsHelp"); return
        }
        let snapshot = displaySnapshot(now: now)
        let total = snapshot.total
        let perUnit = total.total / max(settings.lookback, 60) * settings.rateUnit.seconds
        let perProvider = snapshot.tokens.sorted { $0.value.total > $1.value.total }
            .prefix(3).map { providerName($0.key) + " " + l.compact($0.value.total) }
        var parts: [String] = [TokenTotalDisplay.title(total.total, l)]
        if settings.shows(.outputSpeed), let speed = outputSpeedText(now: now) { parts.append(speed) }
        if settings.shows(.tokens) { parts += perProvider }
        if let balance = deepSeekBalances.first { parts.append("DS " + l.number(balance.total, decimals: 2) + " " + balance.currency) }
        agentsLabel.stringValue = parts.joined(separator: " · ")
        agentsLabel.textColor = .labelColor
        var lines = [l.text("allAgents") + " · " + observationLabel.stringValue,
                     l.text("tokenTotal") + " " + TokenTotalDisplay.text(total.total, l) + " · " + l.text("consumptionRate") + " ≈" + l.compact(perUnit) + "/" + l.unit(settings.rateUnit, short: true),
                     breakdownText(total)]
        for (provider, usage) in snapshot.tokens.sorted(by: { $0.value.total > $1.value.total }) {
            lines.append(providerName(provider) + " " + l.compact(usage.total) + ": " + breakdownText(usage))
        }
        if let why = TokenTotalDisplay.reason(total.total, l) { lines.insert(why, at: 1) }
        for balance in deepSeekBalances { lines.append(l.text("deepSeekBalance") + ": " + l.number(balance.total, decimals: 2) + " " + balance.currency) }
        if deepSeekError { lines.append(l.text("deepSeekError")) }
        for summary in apiSummaries { lines.append("API · " + apiLine(summary)) }
        let decision = routerDecision
        lines.append(l.text("suggestedAgent") + " (" + routerLabel(settings.routerPreference) + "): "
            + (decision.agent.map(providerName) ?? l.text("routerNone"))
            + " · " + decision.agents.map { providerName($0.provider) + " " + l.number($0.headroom, decimals: 0) + "%" }.joined(separator: " / "))
        for (provider, speed) in snapshot.speeds.sorted(by: { $0.key < $1.key }) {
            lines.append(l.text("outputSpeed") + " · " + providerName(provider) + ": ≈" + l.number(speed.tokensPerSecond, decimals: 0) + " tok/s")
        }
        if snapshot.speeds.isEmpty == false { lines.append(l.text("outputSpeedHelp")) }
        for provider in modelTracker.current.keys.sorted() {
            lines.append(l.text("currentModel") + " · " + providerName(provider) + ": " + (modelLine(provider) ?? "—"))
        }
        for provider in ["codex", "claude"] { if let note = rerouteNote(provider, now: now) { lines.append("⚠︎ " + providerName(provider) + " " + note) } }
        lines.append(l.text("agentLogsHelp"))
        agentsLabel.toolTip = lines.joined(separator: "\n")
    }

    // MARK: Statistics

    private func saveStats(now: Double) {
        todayCostMinute = nil
        usageDisplayCache.invalidate()
        statsStore.prune(now: now)
        if let data = try? JSONEncoder().encode(statsStore) {
            let url = support.appendingPathComponent("usage-stats.json")
            if (try? data.write(to: url, options: .atomic)) != nil {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
        }
        if statsWindow?.window?.isVisible == true {
            statsModel.store = statsStore; statsModel.language = settings.language
            if now - windowValuesAt > 300 { refreshWindowValues() }
        }
    }

    /// One-time history: 30 days of agent token logs and the Codex quota checkpoints already in the event ledger.
    private func backfillStats() {
        let now = Date().timeIntervalSince1970
        if statsStore.quotaBackfilledAt == nil {
            for file in usageEventFiles() {
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for line in text.split(separator: "\n") {
                    guard let event = try? JSONDecoder().decode(UsageLedgerEvent.self, from: Data(line.utf8)),
                          event.kind == .checkpoint, let observation = event.observation else { continue }
                    for window in observation.quotaWindows {
                        let title = window.name + " · " + l.duration(window.windowDurationMins)
                        statsStore.recordQuota(windowID: window.id, title: title, used: window.usedPercent, resetsAt: window.resetsAt, now: observation.capturedAt)
                    }
                }
            }
            statsStore.finishQuotaBackfill(at: now)
        }
        guard settings.agentLogsEnabled, statsStore.backfilledAt == nil, statsBackfill == nil else { return }
        statsModel.backfilling = true
        let progress = Progress(totalUnitCount: 0)
        statsBackfill = progress
        let scanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: settings.agentOverrides),
                                      isCancelled: { progress.isCancelled })
        // Separate queue: the regular one-minute scans keep running while the long backfill reads.
        // .utility, not .background: background QoS throttles disk reads heavily, which made a 30-day backfill take hours.
        let done = statsStore.backfilledFiles ?? []
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let windowStart = now - 30 * 86400
            // File by file, saving progress, so quitting the app does not lose what was already read.
            var lastSave = Date()
            for file in scanner.backfillCandidates(windowStart: windowStart) where !done.contains(file.path) {
                if progress.isCancelled { break }
                let events = scanner.backfillFile(file.path, source: file.source, windowStart: windowStart)
                let speedBatch = scanner.takeSpeedSamples()
                let save = Date().timeIntervalSince(lastSave) > 30
                if save { lastSave = Date() }
                DispatchQueue.main.sync {
                    guard let self else { return }
                    guard self.settings.agentLogsEnabled, !progress.isCancelled else { return }
                    for event in events { self.statsStore.add(event) }
                    for sample in speedBatch { self.statsStore.addSpeed(sample) }
                    self.statsStore.markBackfilled(file: file.path)
                    if save { self.saveStats(now: Date().timeIntervalSince1970) }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.statsBackfill = nil
                self.statsModel.backfilling = false
                if !progress.isCancelled { self.statsStore.finishBackfill(at: now) }
                self.saveStats(now: Date().timeIntervalSince1970)
                if progress.isCancelled && self.settings.agentLogsEnabled { self.backfillStats() }
            }
        }
    }

    private var windowValuesAt: Double = 0
    private var windowValuesBusy = false

    /// Reads the usage history off the main thread (after any recording already queued) and works out each window's value.
    private func refreshWindowValues() {
        // One at a time, and reopening the window shows what was worked out a moment ago.
        let now = Date().timeIntervalSince1970, files = UsageHistoryFiles(directory: support)
        guard !windowValuesBusy, abs(now - windowValuesAt) > 60 else { return }
        windowValuesAt = now; windowValuesBusy = true
        agentScanQueue.async { [weak self] in
            let enabled = files.isEnabled(), history = UsageHistoryStore.load(files, since: now - QuotaValue.historyDays * 86400)
            let values = QuotaValue.windows(history: history, now: now, desktop: ClaudeDesktopUsage.loadFile(now: now))
            DispatchQueue.main.async {
                self?.windowValuesBusy = false
                self?.statsModel.historyOff = !enabled
                self?.statsModel.windowValues = values
            }
        }
    }

    @objc private func showStats() {
        statsModel.store = statsStore
        statsModel.language = settings.language
        statsModel.sharing = settings.autoShareEnabled
        refreshWindowValues()
        syncLocalStatsModel()
        refreshCommunityComparison()
        if statsWindow == nil { statsWindow = StatsWindowController(model: statsModel, title: "Coderation · " + l.text("usageStats").replacingOccurrences(of: "…", with: "")) }
        statsWindow?.present()
    }

    // MARK: Connections

    /// A DeepSeek key found in Claude Code's settings is used only after the person agrees (asked once; the answer is kept).
    private func askAboutClaudeEnvDeepSeekKeyIfNeeded() {
        guard settings.autoConnectEnabled, KeychainSecret.read("deepseek") == nil, AgentDetection.claudeEnvKeyConsent == nil,
              AgentDetection.claudeSettingsDeepSeekKey() != nil else { return }
        let alert = NSAlert()
        alert.messageText = l.text("deepSeekEnvAskTitle"); alert.informativeText = l.text("deepSeekEnvAskBody")
        alert.addButton(withTitle: l.text("consentContinue")); alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        AgentDetection.claudeEnvKeyConsent = alert.runModal() == .alertFirstButtonReturn
    }

    private func refreshDeepSeek() {
        askAboutClaudeEnvDeepSeekKeyIfNeeded()
        guard let key = AgentDetection.deepSeekKey(autoConnect: settings.autoConnectEnabled) else {
            deepSeekBalances = []; deepSeekError = false; return
        }
        guard let request = DeepSeekService.balanceRequest(key: key) else { return }
        // The same transport as the command line: a redirect is never followed, so the key cannot reach another host.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let answer = self?.deepSeekHTTP.perform(request)
            let parsed = answer.flatMap { (200..<300).contains($0.status) ? DeepSeekBalance.parse($0.body) : nil }
            DispatchQueue.main.async {
                guard let self else { return }
                // The key was replaced or removed while the request was out: that answer belongs to the old key.
                guard AgentDetection.deepSeekKey(autoConnect: self.settings.autoConnectEnabled) == key else { return }
                self.deepSeekBalances = parsed?.balances ?? []
                self.deepSeekError = parsed == nil
                self.render(); self.writeStatus()
            }
        }
    }

    @objc private func connectAgents() {
        NSApp.activate(ignoringOtherApps: true)
        func state(_ installed: Bool, _ connected: Bool) -> String {
            installed ? l.text(connected ? "connected" : "notConnected") : l.text("notInstalled")
        }
        let claudeBridge = AgentDetection.bridgeInstalled("claude"), antigravityBridge = AgentDetection.bridgeInstalled("antigravity")
        let tokens = settings.agentLogsEnabled ? l.text("agentTokensAuto") : l.text("agentLogsOff")
        let lines = [
            "Codex: " + l.text(client.executable == nil ? "notInstalled" : "connected") + " · " + tokens,
            "Claude Code: " + tokens + " · " + l.text("agentQuotaBridge") + ": " + state(AgentDetection.claudeInstalled, claudeBridge),
            "Antigravity CLI: " + l.text("agentQuotaBridge") + ": " + state(AgentDetection.antigravityInstalled, antigravityBridge),
            "DeepSeek: " + l.text(AgentDetection.deepSeekKey(autoConnect: settings.autoConnectEnabled) == nil ? "notConnected" : "connected") + " — " + l.text("deepSeekNote"),
            l.text("cursorNote")
        ]
        let alert = NSAlert()
        alert.messageText = l.text("connectAgentsTitle")
        alert.informativeText = lines.joined(separator: "\n\n")
        var actions: [() -> Void] = []
        if AgentDetection.claudeInstalled && !claudeBridge {
            alert.addButton(withTitle: l.text("connectClaude")); actions.append { [weak self] in self?.installBridge("claude") }
        }
        if AgentDetection.antigravityInstalled && !antigravityBridge {
            alert.addButton(withTitle: l.text("connectAntigravity")); actions.append { [weak self] in self?.installBridge("antigravity") }
        }
        alert.addButton(withTitle: l.text("deepSeekKey")); actions.append { [weak self] in self?.editDeepSeekKey() }
        alert.addButton(withTitle: l.text("agentCollaboration")); actions.append { [weak self] in self?.configureCollaboration() }
        alert.addButton(withTitle: l.text("done")); actions.append {}
        let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if actions.indices.contains(index) { actions[index]() }
    }

    /// Asked once, on first launch: whether QuotaPilot may read Claude Code's saved login for plan usage, and whether it
    /// may edit other agents' settings files to connect them. A new install starts with both off. An install that
    /// already ran with them keeps its current values, shown ticked, so the person can confirm or turn them off.
    private func askConnectionConsentIfNeeded(force: Bool = false) {
        let asked = defaults.bool(forKey: "connectionConsentAsked")
        guard force || !asked else { return }
        let existing = asked || defaults.object(forKey: "settings") != nil
        let connect = NSButton(checkboxWithTitle: l.text("consentAutoConnect"), target: nil, action: nil)
        let share = NSButton(checkboxWithTitle: l.text("autoShare"), target: nil, action: nil)
        connect.state = existing && settings.autoConnectEnabled ? .on : .off
        // Sharing has always been off by default, so its current value is shown as is (off for a new install).
        share.state = settings.autoShareEnabled ? .on : .off
        func note(_ key: String) -> NSTextField {
            let field = NSTextField(wrappingLabelWithString: l.text(key))
            field.font = .systemFont(ofSize: 11); field.textColor = .secondaryLabelColor
            field.preferredMaxLayoutWidth = 400
            field.widthAnchor.constraint(equalToConstant: 400).isActive = true
            return field
        }
        // A new install is offered the companion here, once (ticked: it only draws on this Mac; unticking keeps it off).
        let offer = companionOfferPending && !force
        let pilot = NSButton(checkboxWithTitle: l.text("companion.offer"), target: nil, action: nil)
        pilot.state = .on
        let stack = NSStackView(views: [connect, note("consentAutoConnectNote"), share, note("consentShareNote")] + (offer ? [pilot, note("companion.offerNote")] : []))
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.setCustomSpacing(14, after: stack.views[1])
        if offer { stack.setCustomSpacing(14, after: stack.views[3]) }
        stack.layoutSubtreeIfNeeded()
        stack.setFrameSize(stack.fittingSize)
        let alert = NSAlert()
        alert.messageText = l.text("consentTitle"); alert.informativeText = l.text("consentBody")
        alert.accessoryView = stack
        alert.addButton(withTitle: l.text("consentContinue"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        var next = settings
        next.autoConnectEnabled = connect.state == .on
        let startedSharing = share.state == .on && !settings.autoShareEnabled
        next.autoShareEnabled = share.state == .on
        if offer {
            next.companionEnabled = pilot.state == .on
            companionOfferPending = false
            defaults.set(true, forKey: "companionOffered")
        }
        settings = next
        defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
        defaults.set(true, forKey: "connectionConsentAsked")
        setupStatus(); applyCompanion()
        // The first share waits a couple of minutes so the first quota and speed readings are in.
        if startedSharing { DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in self?.autoShareIfDue() } }
    }

    @objc private func openProjectLink(_ sender: NSMenuItem) {
        guard let link = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(link)
    }

    @objc private func openCommunityStats() { NSWorkspace.shared.open(ProjectLinks.community) }

    @objc private func reviewConnectionConsent() {
        askConnectionConsentIfNeeded(force: true)
        autoConnectAgents(); refreshDeepSeek(); writeStatus()
    }

    /// Connects whatever can be connected without asking: bridges whose status line is free or a command,
    /// provider imports once a snapshot exists, and the DeepSeek balance when a key is configured.
    private func autoConnectAgents() {
        DispatchQueue.global(qos: .utility).async { AgentDetection.refreshBridgeModule() }
        guard settings.autoConnectEnabled else { return }
        // Say why an agent was left alone (a fixed code per agent), once per change so the log does not repeat it every 30 minutes.
        let skipped = AgentDetection.skippedBridges()
        for provider in ["claude", "antigravity"] {
            let reason = skipped[provider]
            if lastAutoConnectSkips[provider] != reason {
                lastAutoConnectSkips[provider] = reason
                if let reason { AppLog.shared.info("autoconnect.skip", ["provider": provider, "reason": reason]) }
            }
        }
        let pending = AgentDetection.pendingBridges()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let results = pending.map { ($0, AgentDetection.installBridge($0)) }
            DispatchQueue.main.async {
                guard let self else { return }
                for (provider, result) in results { self.autoConnectResults[provider] = result.ok ? "connected" : "failed" }
                let snapshots = ["claude", "antigravity", "cursor"].contains {
                    FileManager.default.fileExists(atPath: support.appendingPathComponent("providers/\($0).json").path)
                }
                // Only once: after that, turning "Import other agents" off must stay off.
                if !self.settings.options.bridges && !self.defaults.bool(forKey: "autoEnabledBridges") && (snapshots || results.contains { $0.1.ok } || AgentDetection.bridgeInstalled("claude") || AgentDetection.bridgeInstalled("antigravity")) {
                    var next = self.settings
                    var options = next.options; options.bridges = true; next.options = options
                    self.settings = next
                    self.defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
                    self.defaults.set(true, forKey: "autoEnabledBridges")
                }
                self.reloadBridges(); self.rebuildItems(); self.refreshDeepSeek(); self.writeStatus()
                self.settingsWindow?.reload(self.settings)
            }
        }
    }

    /// The first time a provider connects automatically, show its windows on the card next to Codex.
    private func enableProviderRowsOnce(provider: String, windows: [String]) {
        let key = "autoAddedRows." + provider
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        var next = settings
        var options = next.options
        options.bridges = true
        if !options.multiple { options.multiple = true; options.windowIDs = [] }
        for id in windows.sorted() where !options.windowIDs.contains(id) && options.windowIDs.count < maxExtraWindows { options.windowIDs.append(id) }
        next.options = options
        settings = next
        defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
        rebuildItems(); resize(); render()
    }

    private var routerDecision: RouterDecision {
        AgentRouter.decide(preference: settings.routerPreference, items: items, now: Date().timeIntervalSince1970)
    }

    /// Reads API usage and cost at most every 15 minutes (or at once when a key was just added), off the main thread.
    private func refreshApiUsage() {
        guard settings.apiUsageEnabled else { apiSummaries = []; return }
        guard !apiFetching else { return }
        apiFetching = true
        let service = apiUsageService, cache = ApiUsageCache(directory: support)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = cache.refresh(service: service)
            DispatchQueue.main.async {
                guard let self else { return }
                self.apiFetching = false
                self.apiSummaries = self.settings.apiUsageEnabled ? result : []
                self.render(); self.writeStatus()
            }
        }
    }

    private func apiLine(_ s: ApiUsageSummary) -> String {
        let name = ApiUsageProvider(rawValue: s.provider)?.displayName ?? s.provider
        if let error = s.error { return name + ": " + l.text(ApiUsageSummary.errorKey(error)) }
        func money(_ t: ApiUsageTotals) -> String { t.costUSD.map { String(format: "$%.2f", $0) } ?? "—" }
        return name + " " + money(s.today) + " " + l.text("api.today") + " · " + money(s.last7Days) + " " + l.text("api.days7")
    }

    /// Agents seen from token logs or a balance (no quota windows): routable only when a rule or "first" names them.
    private func routerKnown(now: Double) -> Set<String> {
        var known = Set(agentLedger.summary(since: now - settings.lookback, now: now).keys)
        if !deepSeekBalances.isEmpty { known.insert("deepseek") }
        // Installed counts as detected, so a rule does not lapse on a day without logs ("(not detected)").
        known.formUnion(AgentCatalog.installedAgents(home: FileManager.default.homeDirectoryForCurrentUser.path))
        return known
    }

    private func routerLabel(_ preference: RouterPreference) -> String {
        guard let agent = preference.agent else { return l.text("router.auto") }
        return l.text("router.preferAgent").replacingOccurrences(of: "{0}", with: AgentCatalog.displayName(agent))
    }

    /// Menu entries for the router mode and the per-task rules: Automatic, each detected agent, and a stored agent that is gone
    /// as "<name> (not detected)" (the stored value is never changed just by opening the window).
    private func routerChoices(stored: [String]) -> [(id: String, name: String, hasQuota: Bool)] {
        let now = Date().timeIntervalSince1970
        let routable = AgentRouter.routableAgents(items: items, otherDetected: routerKnown(now: now))
        var result = routable.map { (id: $0.id, name: $0.name, hasQuota: $0.hasQuota || AgentRouter.agents.contains($0.id)) }
        for id in stored where id != "auto" && !result.contains(where: { $0.id == id }) {
            // Only the stored mode may show as a "first" choice; a stale rule-only id stays out of the mode list.
            result.append((id: id, name: l.text("router.notDetected").replacingOccurrences(of: "{0}", with: AgentCatalog.displayName(id)),
                           hasQuota: id == settings.routerPreference.agent))
        }
        return result
    }

    @objc private func configureCollaboration() {
        NSApp.activate(ignoringOtherApps: true)
        guard let codex = client.executable else { showMessage(title: l.text("sourceError"), details: "Codex CLI not found"); return }
        let links = AgentCollaboration.Link.allCases
        let current = Dictionary(uniqueKeysWithValues: links.map { ($0, AgentCollaboration.isEnabled($0, codex: codex)) })
        let alert = NSAlert()
        alert.messageText = l.text("agentCollaboration")
        alert.informativeText = l.text("collaborationIntro")
        let boxes = links.map { link -> NSButton in
            let box = NSButton(checkboxWithTitle: l.text("link." + link.rawValue), target: nil, action: nil)
            box.state = current[link] == true ? .on : .off
            box.isEnabled = AgentDetection.claudeInstalled
            return box
        }
        let modeLabel = NSTextField(labelWithString: l.text("routerMode"))
        let modes = NSPopUpButton(frame: .zero, pullsDown: false)
        let storedRules = settings.taskAssignments
        let choices = routerChoices(stored: [settings.routerPreference.agent ?? "auto"] + storedRules.values)
        // "<Agent> first" only for agents the router can rank (quota windows, plus Codex and Claude); agents without quota
        // numbers appear in the rules below, never in the mode, because Automatic cannot rank them.
        let modeChoices = choices.filter { $0.hasQuota || $0.id == settings.routerPreference.agent }
        let modeValues: [String?] = [nil] + modeChoices.map { Optional($0.id) }
        modes.addItems(withTitles: [l.text("router.auto")] + modeChoices.map { entry in
            entry.name.hasSuffix(")") && !AgentRouter.agents.contains(entry.id) && !items.contains { $0.id.hasPrefix(entry.id + ":") }
                ? entry.name : l.text("router.preferAgent").replacingOccurrences(of: "{0}", with: entry.name)
        })
        modes.selectItem(at: modeValues.firstIndex(of: settings.routerPreference.agent) ?? 0)
        let modeRow = NSStackView(views: [modeLabel, modes])
        let ruleMenus = TaskKind.allCases.map { kind -> NSPopUpButton in
            let menu = NSPopUpButton(frame: .zero, pullsDown: false)
            menu.addItems(withTitles: [l.text("router.auto")] + choices.map(\.name))
            menu.selectItem(at: (["auto"] + choices.map(\.id)).firstIndex(of: storedRules[kind] ?? "auto") ?? 0)
            return menu
        }
        let ruleRows = zip(TaskKind.allCases, ruleMenus).map { kind, menu in
            NSStackView(views: [NSTextField(labelWithString: l.text("task." + kind.rawValue)), menu])
        }
        let rulesTitle = NSTextField(labelWithString: l.text("taskRules"))
        rulesTitle.font = .boldSystemFont(ofSize: 11)
        let stack = NSStackView(views: boxes + [modeRow, rulesTitle] + ruleRows)
        stack.orientation = .vertical; stack.alignment = .leading; stack.frame = NSRect(x: 0, y: 0, width: 560, height: 300)
        alert.accessoryView = stack
        alert.addButton(withTitle: l.text("apply")); alert.addButton(withTitle: l.text("cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        var next = settings
        next.routerPreference = modeValues[modes.indexOfSelectedItem].map { RouterPreference.prefer($0) } ?? .auto
        next.taskAssignments = Dictionary(uniqueKeysWithValues: zip(TaskKind.allCases, ruleMenus).map { ($0, (["auto"] + choices.map(\.id))[$1.indexOfSelectedItem]) })
        settings = next
        defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
        var results: [String] = []
        for (link, box) in zip(links, boxes) where (box.state == .on) != current[link] {
            let r = AgentCollaboration.set(link, enabled: box.state == .on, codex: codex)
            results.append(l.text("link." + link.rawValue) + ": " + (r.ok ? "✓" : "✗ " + r.output))
        }
        render(); writeStatus()
        if !results.isEmpty { showMessage(title: l.text("agentCollaboration"), details: results.joined(separator: "\n") + "\n\n" + l.text("collaborationRestart")) }
    }

    private func installBridge(_ provider: String) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = AgentDetection.installBridge(provider)
            DispatchQueue.main.async {
                guard let self else { return }
                if result.ok {
                    var next = self.settings
                    var options = next.options; options.bridges = true; next.options = options
                    self.settings = next
                    self.defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
                    self.reloadBridges(); self.rebuildItems()
                }
                self.settingsWindow?.reload(self.settings)
                self.showMessage(title: result.ok ? self.l.text("bridgeInstalledRestart") : self.l.text("sourceError"), details: result.output)
            }
        }
    }

    private func editDeepSeekKey() {
        let alert = NSAlert()
        alert.messageText = l.text("deepSeekKey")
        alert.informativeText = l.text("deepSeekKeyPrompt")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: l.text("apply")); alert.addButton(withTitle: l.text("cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        KeychainSecret.write("deepseek", value: field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        // The balance shown belongs to the old key: clear it before anything is drawn, then fetch for the new one.
        deepSeekBalances = []; deepSeekError = false
        refreshDeepSeek(); render()
    }

    // MARK: Models

    /// e.g. `opus-5-5/med` or `gpt-6.1-sol/ultra` for the compact line.
    private func shortModel(_ provider: String) -> String? {
        guard let current = modelTracker.current[provider], settings.shows(.model) || settings.shows(.effort) else { return nil }
        var name = settings.shows(.model) ? current.model : ""
        for prefix in ["claude-", "models/"] where name.hasPrefix(prefix) { name.removeFirst(prefix.count) }
        let effort = settings.shows(.effort) ? current.effort.map { $0 == "medium" ? "med" : $0 } : nil
        if name.isEmpty { return effort }
        return name + (effort.map { "/" + $0 } ?? "")
    }
    private func modelLine(_ provider: String) -> String? {
        guard let current = modelTracker.current[provider] else { return nil }
        return current.model + (current.effort.map { " (" + $0 + ")" } ?? "")
    }

    private func rerouteNote(_ provider: String, now: Double) -> String? {
        guard let last = modelTracker.recentReroutes(provider: provider, since: now - 3600).last else { return nil }
        return l.text("rerouted") + " " + (last.fromModel ?? "?") + " → " + last.model + (last.reason.map { " · " + $0 } ?? "")
    }

    private func notifyReroute(_ event: AgentModelEvent) {
        guard notificationsAvailable else { return }
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = providerName(event.provider) + " · " + l.text("rerouted")
        content.body = (event.fromModel ?? "?") + " → " + event.model + (event.reason.map { " · " + $0 } ?? "")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "reroute.\(event.timestamp)", content: content, trigger: nil))
    }

    // MARK: Auto-continue

    private func checkAutoContinue(account: String, now: Double) {
        let windows = codexItems.map { AutoContinuePlanner.Window(id: $0.id, used: $0.window.validUsedPercent, limitReached: $0.limitReached) }
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true)
        switch autoContinuePlanner.observe(windows: windows, account: account, now: now) {
        case .none: return
        case .blocked:
            // Attribute the interruption now; sessions started after this point must never be resumed for it.
            autoContinueCapture = nil
            guard settings.autoContinueEnabled else { return }
            let episode = now
            autoContinueCaptureEpisode = episode
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let attribution = CodexSessionLocator.interruptedSession(root: root, blockedSince: now)
                DispatchQueue.main.async {
                    guard let self, self.autoContinueCaptureEpisode == episode else { return }
                    self.autoContinueCapture = attribution
                }
            }
        case .resume:
            let capture = autoContinueCapture
            autoContinueCapture = nil; autoContinueCaptureEpisode = nil
            guard settings.autoContinueEnabled, !autoContinueRunning, let executable = client.executable else { return }
            guard case .session(let session)? = capture else {
                let result: String
                if case .ambiguous(let sessions)? = capture {
                    result = "ambiguousSession"
                    appendAutoContinueLog("skip: several sessions were active when the limit was reached: " + sessions.map { $0.id + " (" + $0.cwd + ")" }.joined(separator: ", "))
                } else { result = "noSession" }
                lastAutoContinue = (now, nil, result)
                notifyAutoContinue(result: result, cwd: nil); writeStatus()
                return
            }
            autoContinueRunning = true
            let logURL = support.appendingPathComponent("auto-continue.log")
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var result = "launchFailed"
                if FileManager.default.fileExists(atPath: session.cwd) {
                    if !FileManager.default.fileExists(atPath: logURL.path) {
                        FileManager.default.createFile(atPath: logURL.path, contents: Data(), attributes: [.posixPermissions: 0o600])
                    }
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = ["exec", "resume", session.id, autoContinueDefaultPrompt]
                    process.currentDirectoryURL = URL(fileURLWithPath: session.cwd)
                    process.standardInput = FileHandle.nullDevice
                    if let log = try? FileHandle(forWritingTo: logURL) {
                        _ = try? log.seekToEnd()
                        log.write(Data("\n=== \(Date()) resume \(session.id) in \(session.cwd)\n".utf8))
                        process.standardOutput = log; process.standardError = log
                    }
                    do { try process.run(); result = "started" } catch { result = "launchFailed" }
                } else { result = "noSession" }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.autoContinueRunning = false
                    self.lastAutoContinue = (now, session.id, result)
                    self.notifyAutoContinue(result: result, cwd: session.cwd)
                    self.writeStatus()
                }
            }
        }
    }

    private func appendAutoContinueLog(_ line: String) {
        let logURL = support.appendingPathComponent("auto-continue.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
        guard let log = try? FileHandle(forWritingTo: logURL) else { return }
        _ = try? log.seekToEnd(); log.write(Data("\n=== \(Date()) \(line)\n".utf8)); try? log.close()
    }

    private func notifyAutoContinue(result: String, cwd: String?) {
        guard notificationsAvailable else { return }
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = l.text("autoContinue")
        content.body = l.text(result == "started" ? "autoContinueStarted" : result == "ambiguousSession" ? "autoContinueAmbiguous" : "autoContinueSkipped") + (cwd.map { " · " + URL(fileURLWithPath: $0).lastPathComponent } ?? "")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "autoContinue.\(Date().timeIntervalSince1970)", content: content, trigger: nil))
    }

    /// The budget estimate of the given windows for a tooltip (empty for other windows or while there is none; an expired window is left out).
    private func budgetTooltip(_ windowIDs: [String]) -> String {
        guard let panel = BudgetPanel.make(budgetState.block, l: l, now: Date().timeIntervalSince1970) else { return "" }
        var seen = Set<String>()
        let texts = windowIDs.filter { seen.insert($0).inserted }.compactMap { panel.text(windowID: $0) }
        return texts.isEmpty ? "" : "\n\n" + l.text("budgetTitle") + "\n" + texts.joined(separator: "\n\n")
    }

    /// Sets a tooltip that may carry a budget estimate and remembers how to rebuild it.
    private func setTip(_ view: NSView, _ base: String, _ windowIDs: [String]) {
        budgetTips.setObject(BudgetTip(base, windowIDs), forKey: view)
        view.toolTip = base + budgetTooltip(windowIDs)
    }

    /// Rebuilds every budget-carrying tooltip from the current block (after a block arrives, expires or is cleared). No render, no side effects.
    private var budgetExpiryTimer: Timer?

    /// One timer at the earliest reset of the windows shown: when it fires the expired windows leave the tooltips and the Stats section,
    /// whether or not the card is visible and without waiting for a successful read.
    private func scheduleBudgetExpiry() {
        budgetExpiryTimer?.invalidate(); budgetExpiryTimer = nil
        let now = Date().timeIntervalSince1970
        guard let next = BudgetPanel.nextReset(budgetState.block, after: now) else { return }
        budgetExpiryTimer = Timer.scheduledTimer(withTimeInterval: max(1, next - now + 0.5), repeats: false) { [weak self] _ in
            guard let self else { return }
            let block = self.budgetState.block
            self.statsModel.budget = nil; self.statsModel.budget = block   // publishes, so an open Stats window rebuilds without the expired window
            self.applyBudgetTips()
        }
    }

    private func applyBudgetTips() {
        defer { scheduleBudgetExpiry() }
        for view in budgetTips.keyEnumerator().allObjects.compactMap({ $0 as? NSView }) {
            if let tip = budgetTips.object(forKey: view) { view.toolTip = tip.base + budgetTooltip(tip.ids) }
        }
    }

    /// The account of a successful live read (nil: unknown). A change clears what is shown at once, so the old account's figures are never
    /// displayed under the new one, and obsoletes a computation that is still running (`BudgetLiveState`).
    private func setLiveAccount(_ account: String?) {
        guard budgetState.setAccount(account) else { return }
        statsModel.budget = nil
        applyBudgetTips()
        refreshBudget(now: Date().timeIntervalSince1970)
    }

    /// Reads the budget block off the main thread, at most once a minute (an identity change does not wait). Nothing is read without a
    /// confirmed live account, and a result that arrives after the identity changed is dropped.
    private func refreshBudget(now: Double) {
        guard let job = budgetState.begin(now: now) else { return }
        let files = UsageHistoryFiles(directory: support)
        let readings = LiveWindowReading.from(codexItems)
        // The serial history queue, so the computation always runs after the recording that was queued before it (QP-A-5): an account
        // change's own first reading is in the history when its budget is computed.
        agentScanQueue.async { [weak self] in
            let block = BudgetReport.restrictedToLive(BudgetReport.liveBlock(files: files, account: job.account, now: now, live: readings), live: readings)
            DispatchQueue.main.async {
                guard let self, self.budgetState.finish(account: job.account, generation: job.generation, block: block) else { return }
                self.statsModel.budget = block
                self.applyBudgetTips()
            }
        }
    }

    private func forecastDetail(_ forecast: QuotaForecast?, now: Double) -> String {
        guard let forecast else { return "" }
        let value = forecast.exhaustsAt.map { l.text("forecastFullIn") + " " + l.countdown($0 > now ? $0 : now + 1, now: now) }
            ?? ("≈" + l.number(forecast.projectedUsedAtReset, decimals: 0) + "% " + l.text("forecastAtReset"))
        return "\n" + l.text("paceForecast") + ": " + value + "\n" + l.text("forecastHelp")
    }
    private func observedDetail(_ rate: Rate?) -> String {
        guard let rate else { return "" }
        return "\n" + l.text("observed") + ": " + l.number(rate.observedSeconds/60, decimals: 0) + " " + l.unit(.minute)
    }
    /// The Settings window reuses the menu bar's actions, so a switch behaves the same wherever it is flipped.
    private func performSettingsAction(_ action: SettingsAction) {
        switch action {
        case .toggleUpdateChecks: toggleUpdateChecks()
        case .checkUpdates: checkForUpdates(manual: true, announce: false)
        case .updateNow: updateNow()
        case .setUpdateChannel(let channel): setUpdateChannel(channel)
        case .toggleAutoShare: toggleAutoShare()
        case .toggleShareCategory(let category): flipShareCategory(category)
        case .previewShare: previewShareData()
        case .forgetShared: forgetSharedData()
        case .connectBridge(let provider): installBridge(provider)
        case .deepSeekKey: editDeepSeekKey()
        case .exportUsageEvents: exportUsageEvents()
        case .showLocalModels: showLocalModels()
        }
    }

    /// The same consent text the first-launch alert shows, asked when a switch that reads a saved login or other agents'
    /// files is turned on from Settings.
    private func confirmSettingsEnable(_ key: String) -> Bool {
        let title: String, note: String
        switch key {
        case "autoConnect": title = "consentAutoConnect"; note = "consentAutoConnectNote"
        case "agentLogs": title = "agentLogs"; note = "agentLogsHelp"
        default: return true
        }
        let alert = NSAlert()
        alert.messageText = l.text(title); alert.informativeText = l.text(note)
        alert.addButton(withTitle: l.text("consentContinue")); alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Shows exactly what the next daily share would send, without sending anything.
    private func previewShareData() {
        refreshEngineVersions { [weak self] in
            guard let self else { return }
            let reports = self.currentShareReports(now: Date().timeIntervalSince1970, include: self.settings.sharedCategories)
            var text = self.l.text("sharePreviewNothing")
            if !reports.isEmpty, let data = try? JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys]) {
                text = String(decoding: data, as: UTF8.self)
            }
            let alert = NSAlert()
            alert.messageText = self.l.text("sharePreviewTitle"); alert.informativeText = self.l.text("sharePreviewBody")
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 260))
            scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
            let view = NSTextView(frame: scroll.bounds)
            view.isEditable = false; view.string = text
            view.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            view.autoresizingMask = [.width]; view.textContainerInset = NSSize(width: 4, height: 4)
            scroll.documentView = view
            alert.accessoryView = scroll
            alert.addButton(withTitle: self.l.text("done"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func openSettings() {
        if let window = settingsWindow, window.window?.isVisible == true { window.present(); return }
        settingsWindow = SettingsWindowController(settings: settings, windows: items.map { ($0.id, title(for: $0)) }) { [weak self] next in
            guard let self else { return }
            // The Local models window may have changed these since the Settings window was opened.
            var next = next
            next.localLLM = self.settings.localLLM
            // Sharing and update switches have their own actions (with confirmations); the menu may have changed them too.
            next.autoShare = self.settings.autoShare; next.shareCategories = self.settings.shareCategories; next.updateChecks = self.settings.updateChecks; next.updateChannel = self.settings.updateChannel
            let overridesChanged = next.agentOverrides != self.settings.agentOverrides
            let changedNames = next.changedNames(from: self.settings)
            if !changedNames.isEmpty { AppLog.shared.info("setting.changed", ["names": changedNames.joined(separator: ",")]) }
            let desktopSourceChanged = overridesChanged || next.options.bridges != self.settings.options.bridges
                || next.claudeDesktopEnabled != self.settings.claudeDesktopEnabled || next.agentLogsEnabled != self.settings.agentLogsEnabled
            self.settings = next
            if desktopSourceChanged {
                self.desktopEstimateRevision += 1
                self.desktopEstimate = nil
            }
            if overridesChanged {
                // A folder or program chosen by hand: restart the Codex connection and read the logs again from the new place.
                self.client.overrides = next.agentOverrides
                self.client.suspend(); self.client.resume()
                self.agentScanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: FileManager.default.homeDirectoryForCurrentUser, overrides: next.agentOverrides))
                self.agentLedger = AgentTokenLedger(); self.agentScanCoverage = nil
            }
            self.ratesDirty = true
            self.requestAlertAuthorizationIfNeeded()
            self.applyLocalSettings(); self.ingestLocalEvents()
            self.scanAgentLogs(); self.backfillStats(); self.autoConnectAgents(); self.restartSystemTimer(); self.refreshApiUsage()
            self.client.pollInterval = next.options.energySaver ? 120 : 60
            self.startUITimer(); self.reloadBridges(); self.rebuildItems()
            if desktopSourceChanged { self.refreshDesktopEstimate() }
            self.defaults.set(try? JSONEncoder().encode(next), forKey: "settings")
            self.titleButton.setAccessibilityLabel(self.l.text("selectWindow"))
            self.titleButton.toolTip = self.l.text("dragHint")
            self.foldButton.setAccessibilityLabel(self.l.text("toggleCollapsed"))
            self.settingsButton.setAccessibilityLabel(self.l.text("settings"))
            self.settingsButton.toolTip = self.l.text("settings")
            self.resize(); self.setupStatus(); self.render(); self.writeStatus(); self.applyCompanion()
        }
        settingsWindow?.perform = { [weak self] action in self?.performSettingsAction(action) }
        settingsWindow?.currentSettings = { [weak self] in self?.settings ?? WidgetSettings() }
        settingsWindow?.updateSummary = { [weak self] in self?.updateSummary }
        settingsWindow?.updatedNotice = { [weak self] in self?.updatedNoticeVersion }
        settingsWindow?.updateChecking = { [weak self] in self?.updateChecking ?? false }
        settingsWindow?.copy = { [weak self] text in self?.copyToPasteboard(text) }
        settingsWindow?.codexInstalled = { [weak self] in self?.client.executable != nil }
        settingsWindow?.confirmEnable = { [weak self] key in self?.confirmSettingsEnable(key) ?? false }
        settingsWindow?.present()
    }

    private func currentSourceHealth(lastSuccess: Double?, staleAfter: Double, now: Double,
                                     enabled: Bool = true, error: String? = nil) -> SourceHealth {
        sourceHealth(lastSuccessAt: lastSuccess, now: now, staleAfterSeconds: staleAfter,
                     enabled: enabled, paused: client.diagnostics.suspended, errorCode: error)
    }

    private func currentTokenSourceHealth(_ state: ClientDiagnostics, now: Double,
                                          staleAfter: Double) -> SourceHealth {
        guard !state.suspended else { return .paused }
        guard let account = history.account else { return .unavailable }
        if state.lastTokenAttemptAccountKey == account, state.lastTokenErrorCode != nil { return .error }
        guard tokenAvailable, tokenHistory.account == account,
              state.lastTokenSuccessAccountKey == account,
              let successAt = state.lastTokenSuccessAt else { return .unavailable }
        return sourceHealth(lastSuccessAt: successAt, now: now, staleAfterSeconds: staleAfter)
    }

    private func sourceDiagnostics(now: Double = Date().timeIntervalSince1970) -> [SourceDiagnostic] {
        let clientState = client.diagnostics
        let staleAfter = client.pollInterval + 30
        let quotaAge = clientState.lastQuotaSuccessAt.map { max(0, now - $0) }
        let tokenSuccessMatchesAccount = history.account != nil && clientState.lastTokenSuccessAccountKey == history.account
        let tokenAttemptMatchesAccount = history.account != nil && clientState.lastTokenAttemptAccountKey == history.account
        let tokenSuccessAt = tokenSuccessMatchesAccount ? clientState.lastTokenSuccessAt : nil
        let tokenAttemptAt = tokenAttemptMatchesAccount ? clientState.lastTokenAttemptAt : nil
        let tokenError = tokenAttemptMatchesAccount ? clientState.lastTokenErrorCode : nil
        let tokenAge = tokenSuccessAt.map { max(0, now - $0) }
        let quota = SourceDiagnostic(id: "codex.quota",
                                     health: currentSourceHealth(lastSuccess: clientState.lastQuotaSuccessAt,
                                                                 staleAfter: staleAfter, now: now,
                                                                 error: clientState.lastFailureCode),
                                     lastAttemptAt: clientState.lastAttemptAt,
                                     lastSuccessAt: clientState.lastQuotaSuccessAt,
                                     ageSeconds: quotaAge, staleAfterSeconds: staleAfter,
                                     lastErrorCode: clientState.lastFailureCode,
                                     consecutiveFailures: clientState.consecutiveFailures,
                                     nextAttemptAt: clientState.nextAttemptAt)
        let tokens = SourceDiagnostic(id: "codex.accountTokens",
                                      health: currentTokenSourceHealth(clientState, now: now, staleAfter: staleAfter),
                                      lastAttemptAt: tokenAttemptAt,
                                      lastSuccessAt: tokenSuccessAt,
                                      ageSeconds: tokenAge, staleAfterSeconds: staleAfter,
                                      lastErrorCode: tokenError,
                                      consecutiveFailures: tokenAttemptMatchesAccount ? clientState.consecutiveTokenFailures : 0,
                                      nextAttemptAt: clientState.nextAttemptAt)
        func bridge(_ provider: String) -> SourceDiagnostic {
            let snapshot = bridgeSnapshots[provider]
            let updated = snapshot?.updatedAt
            return SourceDiagnostic(id: "bridge.\(provider)",
                                    health: currentSourceHealth(lastSuccess: updated, staleAfter: 300,
                                                                now: now, enabled: settings.options.bridges,
                                                                error: bridgeLastError[provider]),
                                    enabled: settings.options.bridges,
                                    lastAttemptAt: bridgeLastAttempt[provider], lastSuccessAt: updated,
                                    ageSeconds: updated.map { max(0, now - $0) }, staleAfterSeconds: 300,
                                    lastErrorCode: bridgeLastError[provider],
                                    consecutiveFailures: bridgeFailureCounts[provider] ?? 0)
        }
        let eventStore = SourceDiagnostic(id: "local.usageEventLedger",
                                          health: sourceHealth(lastSuccessAt: usageEventLastSuccessAt,
                                                               now: now, staleAfterSeconds: 300,
                                                               errorCode: usageEventLastErrorCode),
                                          lastAttemptAt: usageEventLastAttemptAt,
                                          lastSuccessAt: usageEventLastSuccessAt,
                                          ageSeconds: usageEventLastSuccessAt.map { max(0, now - $0) },
                                          staleAfterSeconds: 300,
                                          lastErrorCode: usageEventLastErrorCode,
                                          consecutiveFailures: usageEventConsecutiveFailures)
        return [quota, tokens, bridge("claude"), bridge("antigravity"), bridge("cursor"), eventStore]
    }

    private func sourceTitle(_ id: String) -> String {
        switch id {
        case "codex.quota": return l.text("sourceCodexQuota")
        case "codex.accountTokens": return l.text("sourceCodexTokens")
        case "bridge.claude": return l.text("sourceClaude")
        case "bridge.antigravity": return l.text("sourceAntigravity")
        case "bridge.cursor": return l.text("sourceCursor")
        case "local.usageEventLedger": return l.text("sourceUsageEventLedger")
        default: return id
        }
    }

    private func healthTitle(_ health: SourceHealth) -> String {
        switch health {
        case .fresh: return l.text("sourceFresh")
        case .stale: return l.text("stale")
        case .unavailable: return l.text("unavailable")
        case .error: return l.text("sourceError")
        case .paused: return l.text("sourcePaused")
        case .disabled: return l.text("sourceDisabled")
        }
    }

    private func diagnosticAge(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return l.text("never") }
        let s = l.text("secondShort"), m = l.text("minuteShort"), h = l.text("hourShort")
        if seconds < 60 { return "\(Int(seconds))\(s)" }
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes)\(m) \(Int(seconds) % 60)\(s)" }
        return "\(minutes / 60)\(h) \(minutes % 60)\(m)"
    }

    private func diagnosticsText(now: Double = Date().timeIntervalSince1970) -> String {
        let formatter = DateFormatter()
        formatter.locale = l.locale; formatter.dateStyle = .short; formatter.timeStyle = .short
        func date(_ value: Double?) -> String {
            guard let value, value.isFinite else { return l.text("never") }
            return formatter.string(from: Date(timeIntervalSince1970: value))
        }
        var lines = [l.text("sourceDiagnosticIntro"), ""]
        for source in sourceDiagnostics(now: now) {
            lines.append("\(sourceTitle(source.id)) · \(healthTitle(source.health))")
            lines.append("\(l.text("dataAge")): \(diagnosticAge(source.ageSeconds)) (\(l.text("staleAfter")) \(diagnosticAge(source.staleAfterSeconds)))")
            lines.append("\(l.text("lastAttempt")): \(date(source.lastAttemptAt)) · \(l.text("lastSuccess")): \(date(source.lastSuccessAt))")
            var status = [String]()
            if let next = source.nextAttemptAt { status.append("\(l.text("nextAttempt")): \(date(next))") }
            if source.consecutiveFailures > 0 { status.append("\(l.text("failureCount")): \(source.consecutiveFailures)") }
            if let code = source.lastErrorCode { status.append("\(l.text("errorCode")): \(l.text(code) == code ? code : l.text(code))") }
            if !status.isEmpty { lines.append(status.joined(separator: " · ")) }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private func makeAccountSnapshot(now: Double = Date().timeIntervalSince1970) -> AccountUsageSnapshot {
        let clientState = client.diagnostics
        let staleAfter = client.pollInterval + 30
        let quotaHealth = currentSourceHealth(lastSuccess: clientState.lastQuotaSuccessAt,
                                              staleAfter: staleAfter, now: now,
                                              error: clientState.lastFailureCode)
        let tokenHealth = currentTokenSourceHealth(clientState, now: now, staleAfter: staleAfter)
        let windows = codexItems.compactMap { item -> ObservedQuotaWindow? in
            guard let used = item.window.validUsedPercent else { return nil }
            return ObservedQuotaWindow(id: item.id, name: item.name, usedPercent: used,
                                       windowDurationMins: item.window.windowDurationMins,
                                       resetsAt: item.window.resetsAt)
        }
        let tokenTotal = tokenAvailable && tokenHistory.account == history.account &&
            clientState.lastTokenSuccessAccountKey == history.account
            ? tokenHistory.samples.last?.total : nil
        let tokenObservedAt = clientState.lastTokenSuccessAccountKey == history.account
            ? clientState.lastTokenSuccessAt : nil
        return AccountUsageSnapshot(capturedAt: now, accountKey: history.account,
                                    quotaObservedAt: clientState.lastQuotaSuccessAt,
                                    quotaHealth: quotaHealth, quotaWindows: windows,
                                    accountTokenTotal: tokenTotal,
                                    tokenObservedAt: tokenObservedAt,
                                    tokenHealth: tokenHealth)
    }

    /// Decodes a ledger file. An unreadable file is moved aside instead of being overwritten by an empty ledger on the next save.
    private func loadPrivateLedger<T: Decodable>(_ type: T.Type, named name: String) -> T? {
        let url = support.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(type, from: data) { return saved }
        let stamp = Int(Date().timeIntervalSince1970)
        let aside = support.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".corrupt-\(stamp)." + url.pathExtension)
        try? FileManager.default.moveItem(at: url, to: aside)
        return nil
    }

    @discardableResult
    private func saveTaskData() -> Bool {
        var saved = true
        let files: [(String, Data?)] = [
            ("task-ledger.json", try? JSONEncoder().encode(taskLedger)),
            ("account-observations.json", try? JSONEncoder().encode(accountObservations))
        ]
        for (name, data) in files {
            guard let data else { saved = false; continue }
            let url = support.appendingPathComponent(name)
            do {
                try data.write(to: url, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            } catch { saved = false }
        }
        return saved
    }

    private func appendBoundarySnapshot() -> String {
        let snapshot = makeAccountSnapshot()
        accountObservations.append(snapshot)
        return snapshot.id
    }

    private func loadUsageEventLedger() {
        let stateURL = support.appendingPathComponent("usage-event-state.json")
        let stateFileExists = FileManager.default.fileExists(atPath: stateURL.path)
        let savedState = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(UsageEventLedgerState.self, from: $0) }
        var state = savedState ?? UsageEventLedgerState()
        let eventsURL = support.appendingPathComponent("usage-events.jsonl")
        let eventsFileExists = FileManager.default.fileExists(atPath: eventsURL.path)
        let recent = readRecentUsageEvents(from: eventsURL, limit: UsageEventLedger.recentEventLimit)
        if let checkpoint = recent.last(where: { $0.kind == .checkpoint })?.observation,
           state.latestObservation == nil || checkpoint.capturedAt > (state.latestObservation?.capturedAt ?? -.infinity) {
            state.latestObservation = checkpoint
            state.lastCheckpointAt = checkpoint.capturedAt
            state.lastCheckpointObservation = checkpoint
        }
        usageEventLedger = UsageEventLedger(state: state, recentEvents: recent)
        let eventFileAttributes = try? FileManager.default.attributesOfItem(atPath: eventsURL.path)
        let eventFileSize = (eventFileAttributes?[.size] as? NSNumber)?.intValue ?? 0
        if stateFileExists, savedState != nil, savedState?.eventCount ?? 0 > 0,
           !eventsFileExists || eventFileSize == 0 {
            usageEventIntegrityErrorCode = "eventLogMissing"
            usageEventLastErrorCode = usageEventIntegrityErrorCode
            usageEventConsecutiveFailures = 1
        } else if !stateFileExists, eventsFileExists {
            usageEventLastErrorCode = "eventStateMissing"
            usageEventConsecutiveFailures = 1
        }
        if stateFileExists {
            if savedState != nil,
               let attributes = try? FileManager.default.attributesOfItem(atPath: stateURL.path),
               let modifiedAt = attributes[.modificationDate] as? Date {
                usageEventLastSuccessAt = modifiedAt.timeIntervalSince1970
                usageEventLastAttemptAt = modifiedAt.timeIntervalSince1970
            } else {
                usageEventLastErrorCode = usageEventIntegrityErrorCode ?? "eventStateUnreadable"
                usageEventConsecutiveFailures = 1
            }
        } else {
            usageEventLastSuccessAt = nil
        }
    }

    private func readRecentUsageEvents(from url: URL, limit: Int) -> [UsageLedgerEvent] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        var offset = end
        var data = Data()
        var newlineCount = 0
        while offset > 0 && newlineCount <= limit {
            let count = min(UInt64(64 * 1024), offset)
            offset -= count
            guard (try? handle.seek(toOffset: offset)) != nil else { return [] }
            let chunk: Data
            do {
                guard let bytes = try handle.read(upToCount: Int(count)) else { return [] }
                chunk = bytes
            } catch { return [] }
            newlineCount += chunk.reduce(into: 0) { if $1 == 0x0A { $0 += 1 } }
            data.insert(contentsOf: chunk, at: 0)
        }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if offset > 0, !lines.isEmpty { lines.removeFirst() }
        if data.last != 0x0A, !lines.isEmpty { lines.removeLast() }
        return lines.suffix(limit).compactMap { line in
            try? JSONDecoder().decode(UsageLedgerEvent.self, from: Data(line))
        }
    }

    private func recordUsageObservation(account: String, tokenTotal: Double?, now: Double) {
        guard history.account == account else {
            recordUsageFailure(sourceID: "codex.account", errorCode: "accountIdentityMismatch",
                               accountKey: account, now: now)
            return
        }
        let state = client.diagnostics
        let windows = codexItems.map { item in
            UsageLedgerWindow(id: item.id, name: item.name,
                              usedPercent: item.window.validUsedPercent,
                              windowDurationMins: item.window.windowDurationMins,
                              resetsAt: item.window.resetsAt)
        }
        let tokenMatchesAccount = tokenAvailable && tokenHistory.account == account &&
            state.lastTokenSuccessAccountKey == account
        let tokenError = state.lastTokenAttemptAccountKey == account ? state.lastTokenErrorCode : nil
        let tokenHealth = currentTokenSourceHealth(state, now: now, staleAfter: client.pollInterval + 30)
        let observation = UsageLedgerObservation(capturedAt: state.lastQuotaSuccessAt ?? now,
                                                 accountKey: account, quotaWindows: windows,
                                                 quotaHealth: currentSourceHealth(lastSuccess: state.lastQuotaSuccessAt,
                                                                                  staleAfter: client.pollInterval + 30,
                                                                                  now: now, error: state.lastFailureCode),
                                                 quotaErrorCode: state.lastFailureCode,
                                                 accountTokenTotal: tokenMatchesAccount ? tokenTotal : nil,
                                                 tokenObservedAt: tokenMatchesAccount ? state.lastTokenSuccessAt : nil,
                                                 tokenHealth: tokenHealth, tokenErrorCode: tokenError)
        let events = usageEventLedger.observe(observation)
        persistUsageEventChanges(events, now: now)
    }

    private func recordUsageFailure(sourceID: String, errorCode: String, accountKey: String?, now: Double) {
        let events = usageEventLedger.recordFailure(sourceID: sourceID, timestamp: now,
                                                    accountKey: accountKey, errorCode: errorCode)
        persistUsageEventChanges(events, now: now)
    }

    private func persistUsageEventChanges(_ events: [UsageLedgerEvent], now: Double) {
        usageEventLastAttemptAt = now
        pendingUsageEventWrites.append(contentsOf: events)
        if pendingUsageEventWrites.count > maxPendingUsageEventWrites {
            pendingUsageEventWrites.removeFirst(pendingUsageEventWrites.count - maxPendingUsageEventWrites)
        }
        var succeeded = true
        do { try appendPendingUsageEvents() }
        catch { succeeded = false; markUsageEventPersistenceFailure("eventAppendFailed") }
        do { try saveUsageEventState() }
        catch { succeeded = false; markUsageEventPersistenceFailure("eventStateWriteFailed") }
        if succeeded {
            usageEventLastErrorCode = usageEventIntegrityErrorCode
            usageEventConsecutiveFailures = usageEventIntegrityErrorCode == nil ? 0 : 1
            usageEventLastSuccessAt = now
        }
    }

    private func appendPendingUsageEvents() throws {
        guard !pendingUsageEventWrites.isEmpty else { return }
        let url = support.appendingPathComponent("usage-events.jsonl")
        var data = Data()
        let encoder = JSONEncoder()
        for event in pendingUsageEventWrites {
            data.append(try encoder.encode(event))
            data.append(0x0A)
        }
        rotateUsageEventFileIfNeeded(url)
        if !FileManager.default.fileExists(atPath: url.path),
           !FileManager.default.createFile(atPath: url.path, contents: Data(), attributes: [.posixPermissions: 0o600]) {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let originalSize = try handle.seekToEnd()
        // Terminate a line left partial by an interrupted earlier write so the next event stays decodable.
        if originalSize > 0 {
            try handle.seek(toOffset: originalSize - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { data.insert(0x0A, at: 0) }
            try handle.seek(toOffset: originalSize)
        }
        do { try handle.write(contentsOf: data) }
        catch { try? handle.truncate(atOffset: originalSize); throw error }
        pendingUsageEventWrites.removeAll(keepingCapacity: true)
        try handle.synchronize()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Archives a large event log as `usage-events-<UTC time>.jsonl`; nothing is deleted.
    private func rotateUsageEventFileIfNeeded(_ url: URL) {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64,
              size >= usageEventFileRotationBytes else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let archive = support.appendingPathComponent("usage-events-\(formatter.string(from: Date())).jsonl")
        guard !FileManager.default.fileExists(atPath: archive.path) else { return }
        try? FileManager.default.moveItem(at: url, to: archive)
    }

    /// Archived event logs oldest first, followed by the active log.
    private func usageEventFiles() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: support.path)) ?? []
        let archives = names.filter { $0.hasPrefix("usage-events-") && $0.hasSuffix(".jsonl") }.sorted()
        return (archives + ["usage-events.jsonl"]).map { support.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func saveUsageEventState() throws {
        let url = support.appendingPathComponent("usage-event-state.json")
        let data = try JSONEncoder().encode(usageEventLedger.state)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func markUsageEventPersistenceFailure(_ code: String) {
        usageEventLastErrorCode = code
        usageEventConsecutiveFailures += 1
    }

    @objc private func toggleTask() {
        if taskLedger.activeTask == nil { startTask() } else { finishTask() }
    }

    private func startTask() {
        let alert = NSAlert()
        alert.messageText = l.text("startTaskTitle")
        alert.informativeText = l.text("startTaskInfo")
        alert.addButton(withTitle: l.text("startTask")); alert.addButton(withTitle: l.text("cancel"))
        let values = [("taskTitleField", true), ("taskProjectField", false), ("taskIssueField", false),
                      ("taskModelField", false), ("taskReasoningField", false)]
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 152))
        var fields: [NSTextField] = []
        for (index, value) in values.enumerated() {
            let field = NSTextField(string: "")
            field.placeholderString = l.text(value.0)
            field.setAccessibilityLabel(l.text(value.0))
            let y = CGFloat(values.count - index - 1) * 29 + 3
            field.frame = NSRect(x: 0, y: y, width: 360, height: 23)
            form.addSubview(field); fields.append(field)
        }
        alert.accessoryView = form
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let title = fields[0].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 500 else {
            showMessage(title: l.text("taskTitleRequired"), details: "")
            return
        }
        let snapshotID = appendBoundarySnapshot()
        do {
            try taskLedger.start(title: title, project: fields[1].stringValue, issue: fields[2].stringValue,
                                 model: fields[3].stringValue, reasoning: fields[4].stringValue,
                                 snapshotID: snapshotID, now: Date().timeIntervalSince1970)
            let saved = saveTaskData(); setupStatus(); writeStatus()
            if !saved { showMessage(title: l.text("taskSaveFailed"), details: "") }
        } catch {
            showMessage(title: l.text("taskTitleRequired"), details: "")
        }
    }

    private func finishTask() {
        guard taskLedger.activeTask != nil else {
            showMessage(title: l.text("taskNoActive"), details: "")
            return
        }
        let alert = NSAlert()
        alert.messageText = l.text("finishTaskTitle")
        alert.informativeText = l.text("finishTaskInfo")
        alert.addButton(withTitle: l.text("finishTask")); alert.addButton(withTitle: l.text("cancel"))
        let outcomes: [TaskOutcome] = [.accepted, .needsWork, .failed, .notRun, .interrupted, .abandoned]
        let form = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 91))
        let retries = NSTextField(string: "0")
        retries.placeholderString = l.text("taskRetriesField")
        retries.setAccessibilityLabel(l.text("taskRetriesField"))
        retries.frame = NSRect(x: 0, y: 64, width: 360, height: 23); form.addSubview(retries)
        let result = NSPopUpButton(frame: NSRect(x: 0, y: 34, width: 360, height: 24), pullsDown: false)
        result.addItems(withTitles: outcomes.map { outcomeTitle($0) })
        result.selectItem(at: outcomes.firstIndex(of: .notRun) ?? 0)
        result.setAccessibilityLabel(l.text("taskOutcomeField")); form.addSubview(result)
        let notes = NSTextField(string: "")
        notes.placeholderString = l.text("taskNotesField")
        notes.setAccessibilityLabel(l.text("taskNotesField"))
        notes.frame = NSRect(x: 0, y: 4, width: 360, height: 23); form.addSubview(notes)
        alert.accessoryView = form
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        guard let retryCount = Int(retries.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
              retryCount >= 0, retryCount <= 10_000 else {
            showMessage(title: l.text("taskRetriesField"), details: "0–10000")
            return
        }
        let snapshotID = appendBoundarySnapshot()
        do {
            try taskLedger.finish(retries: retryCount, outcome: outcomes[result.indexOfSelectedItem],
                                  validationNotes: notes.stringValue, snapshotID: snapshotID,
                                  now: Date().timeIntervalSince1970)
            let saved = saveTaskData(); setupStatus(); writeStatus()
            if !saved { showMessage(title: l.text("taskSaveFailed"), details: "") }
        } catch {
            showMessage(title: l.text("taskNoActive"), details: "")
        }
    }

    private func outcomeTitle(_ outcome: TaskOutcome) -> String {
        switch outcome {
        case .accepted: return l.text("outcomeAccepted")
        case .needsWork: return l.text("outcomeNeedsWork")
        case .failed: return l.text("outcomeFailed")
        case .notRun: return l.text("outcomeNotRun")
        case .interrupted: return l.text("outcomeInterrupted")
        case .abandoned: return l.text("outcomeAbandoned")
        }
    }

    private func taskDuration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return l.text("taskActiveLabel") }
        let whole = Int(seconds)
        if whole < 60 { return "\(whole)s" }
        if whole < 3600 { return "\(whole / 60)m \(whole % 60)s" }
        return "\(whole / 3600)h \(whole % 3600 / 60)m"
    }

    private func periodSnapshotSummary(for record: TaskRecord) -> String {
        let start = accountObservations.snapshot(id: record.startSnapshotID)
        let end = accountObservations.snapshot(id: record.endSnapshotID)
        guard end != nil else { return "\(l.text("periodAccountChange")): \(l.text("observationUnavailable"))" }
        if let start, let end, let first = start.accountKey, let last = end.accountKey, first != last {
            return "\(l.text("periodAccountChange")): \(l.text("accountChanged"))"
        }
        let ids = Set((start?.quotaWindows ?? []).map(\.id)).intersection((end?.quotaWindows ?? []).map(\.id)).sorted()
        let values = ids.compactMap { id -> String? in
            let title = end?.quotaWindows.first(where: { $0.id == id })?.name ?? id
            switch observedQuotaChange(from: start, to: end, windowID: id) {
            case .change(let delta):
                let sign = delta > 0 ? "+" : ""
                return "\(title) \(sign)\(l.number(delta)) pp"
            case .reset: return "\(title): \(l.text("windowResetDuringTask"))"
            case .accountChanged: return l.text("accountChanged")
            case .unavailable: return nil
            }
        }
        let quota = values.isEmpty ? l.text("observationUnavailable") : values.joined(separator: ", ")
        var lines = ["\(l.text("periodAccountChange")): \(quota)"]
        let reached = ids.filter { id in
            guard case .change = observedQuotaChange(from: start, to: end, windowID: id),
                  let first = start?.quotaWindows.first(where: { $0.id == id })?.usedPercent,
                  let last = end?.quotaWindows.first(where: { $0.id == id })?.usedPercent else { return false }
            return first < 100 && last >= 100
        }
        if !reached.isEmpty { lines.append("\(l.text("windowReachedDuringTask")): \(reached.joined(separator: ", "))") }
        switch observedTokenCounterChange(from: start, to: end) {
        case .change(let delta):
            let sign = delta > 0 ? "+" : ""
            lines.append("\(l.text("periodAccountTokenChange")): \(sign)\(l.compact(delta))")
        case .reset: lines.append("\(l.text("periodAccountTokenChange")): \(l.text("windowResetDuringTask"))")
        case .accountChanged: lines.append("\(l.text("periodAccountTokenChange")): \(l.text("accountChanged"))")
        case .unavailable: break
        }
        return lines.joined(separator: "\n")
    }

    @objc private func showTaskHistory() {
        guard !taskLedger.records.isEmpty else {
            showMessage(title: l.text("taskHistory"), details: l.text("taskHistoryEmpty")); return
        }
        let formatter = DateFormatter()
        formatter.locale = l.locale; formatter.dateStyle = .short; formatter.timeStyle = .short
        let now = Date().timeIntervalSince1970
        let recent = taskLedger.records.suffix(25).reversed()
        let blocks = recent.map { record -> String in
            let project = [record.project, record.issue].compactMap { $0 }.joined(separator: " · ")
            let model = [record.model, record.reasoning].compactMap { $0 }.joined(separator: " · ")
            let result = record.outcome.map(outcomeTitle) ?? l.text("taskActiveLabel")
            let elapsed = record.durationSeconds ?? max(0, now - record.startedAt)
            var parts = ["\(record.title)", "\(formatter.string(from: Date(timeIntervalSince1970: record.startedAt))) · \(l.text("taskDuration")): \(taskDuration(elapsed))",
                         "\(l.text("taskOutcomeLabel")): \(result) · \(l.text("taskRetriesLabel")): \(record.retries.map(String.init) ?? "—")"]
            if !project.isEmpty { parts.append(project) }
            if !model.isEmpty { parts.append(model) }
            if record.endedAt != nil { parts.append(periodSnapshotSummary(for: record)) }
            if let notes = record.validationNotes { parts.append(notes) }
            parts.append(record.attributedSessionTokens.map { l.text("taskSessionTokens") + ": " + l.compact($0) } ?? l.text("taskSessionUsageUnavailable"))
            return parts.joined(separator: "\n")
        }
        showMessage(title: l.text("taskHistory"), details: blocks.joined(separator: "\n\n──────────\n\n"))
    }

    private func eventValue(_ value: Double?, sourceID: String) -> String {
        guard let value, value.isFinite else { return l.text("unavailable") }
        return sourceID == "codex.accountTokens" ? l.compact(value) : l.number(value, decimals: 1) + "%"
    }

    private func usageEventDescription(_ event: UsageLedgerEvent) -> String {
        let subject = event.windowName.map { AgentCatalog.currentWindowName($0, windowID: event.windowID ?? "") } ?? event.windowID ?? sourceTitle(event.sourceID)
        let transition = "\(eventValue(event.previousValue, sourceID: event.sourceID)) → \(eventValue(event.currentValue, sourceID: event.sourceID))"
        switch event.kind {
        case .checkpoint:
            guard let observation = event.observation else { return l.text("eventCheckpoint") }
            var values = observation.quotaWindows.map { window in
                "\(window.name): \(eventValue(window.usedPercent, sourceID: "codex.quota"))"
            }
            if let previous = event.previousObservation,
               previous.accountKey == observation.accountKey,
               previous.quotaHealth == .fresh, observation.quotaHealth == .fresh {
                let oldWindows = Dictionary(previous.quotaWindows.map { ($0.id, $0) },
                                            uniquingKeysWith: { first, _ in first })
                let changes = observation.quotaWindows.compactMap { window -> String? in
                    guard let old = oldWindows[window.id],
                          let oldValue = old.usedPercent, let newValue = window.usedPercent,
                          old.windowDurationMins == window.windowDurationMins,
                          abs((old.resetsAt ?? 0) - (window.resetsAt ?? 0)) <= 60,
                          newValue >= oldValue else { return nil }
                    let delta = newValue - oldValue
                    let sign = delta > 0 ? "+" : ""
                    return "\(window.name) \(sign)\(l.number(delta)) pp"
                }
                if !changes.isEmpty {
                    values.append("\(l.text("eventSincePriorCheckpoint")): \(changes.joined(separator: ", "))")
                }
                if previous.tokenHealth == .fresh, observation.tokenHealth == .fresh,
                   let oldTotal = previous.accountTokenTotal, let newTotal = observation.accountTokenTotal,
                   newTotal >= oldTotal {
                    let delta = newTotal - oldTotal
                    let sign = delta > 0 ? "+" : ""
                    values.append("\(l.text("eventAccountTokens")): \(sign)\(l.compact(delta))")
                }
            }
            if let tokens = observation.accountTokenTotal {
                values.append("\(l.text("eventAccountTokenTotal")): \(l.compact(tokens))")
            }
            return l.text("eventCheckpoint") + " · " + (values.isEmpty ? l.text("unavailable") : values.joined(separator: ", "))
        case .dataGap:
            return "\(l.text("eventDataGap")) · \(taskDuration(event.gapSeconds))"
        case .accountSwitch:
            return l.text("eventAccountSwitch")
        case .windowReset:
            return "\(l.text("eventWindowReset")) · \(subject) · \(transition)"
        case .sourceCorrection:
            return "\(l.text("eventSourceCorrection")) · \(subject) · \(transition)"
        case .windowUnavailable:
            return "\(l.text("eventWindowUnavailable")) · \(subject)"
        case .windowRestored:
            return "\(l.text("eventWindowRestored")) · \(subject) · \(eventValue(event.currentValue, sourceID: event.sourceID))"
        case .sourceFailure:
            let code = event.detailCode.map { l.text($0) } ?? l.text("sourceError")
            return "\(l.text("eventSourceFailure")) · \(sourceTitle(event.sourceID)) · \(code)"
        case .sourceRecovered:
            return "\(l.text("eventSourceRecovered")) · \(sourceTitle(event.sourceID))"
        }
    }

    @objc private func showUsageEventHistory() {
        guard !usageEventLedger.recentEvents.isEmpty else {
            showMessage(title: l.text("usageEventHistory"), details: l.text("usageEventHistoryEmpty")); return
        }
        let formatter = DateFormatter()
        formatter.locale = l.locale; formatter.dateStyle = .short; formatter.timeStyle = .short
        let blocks = usageEventLedger.recentEvents.suffix(30).reversed().map { event in
            "\(formatter.string(from: Date(timeIntervalSince1970: event.timestamp))) · \(usageEventDescription(event))"
        }
        showMessage(title: l.text("usageEventHistory"), details: blocks.joined(separator: "\n\n──────────\n\n"))
    }

    @objc private func exportUsageEvents() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "codex-usage-events.jsonl"
        panel.message = l.text("usageEventExportPrompt")
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        persistUsageEventChanges([], now: Date().timeIntervalSince1970)
        let source = support.appendingPathComponent("usage-events.jsonl")
        let sources = usageEventFiles()
        var temporaryURL: URL?
        defer {
            if let temporaryURL, FileManager.default.fileExists(atPath: temporaryURL.path) {
                try? FileManager.default.removeItem(at: temporaryURL)
            }
        }
        do {
            if !FileManager.default.fileExists(atPath: source.path) {
                _ = FileManager.default.createFile(atPath: source.path, contents: Data(), attributes: [.posixPermissions: 0o600])
            }
            if source.standardizedFileURL != url.standardizedFileURL {
                let temporary = url.deletingLastPathComponent()
                    .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
                temporaryURL = temporary
                guard FileManager.default.createFile(atPath: temporary.path, contents: Data(), attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let output = try FileHandle(forWritingTo: temporary)
                defer { try? output.close() }
                for file in sources {
                    var data = try Data(contentsOf: file, options: .mappedIfSafe)
                    if let last = data.last, last != 0x0A { data.append(0x0A) }
                    try output.write(contentsOf: data)
                }
                try output.synchronize()
                if FileManager.default.fileExists(atPath: url.path) {
                    _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
                } else {
                    try FileManager.default.moveItem(at: temporary, to: url)
                }
            }
            showMessage(title: l.text("usageEventExported"), details: url.lastPathComponent)
        } catch {
            showMessage(title: l.text("usageEventExportFailed"), details: "")
        }
    }

    @objc private func exportTaskLedger() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "codex-task-ledger.json"
        panel.message = l.text("taskExportPrompt")
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let export = TaskLedgerExport(exportedAt: Date().timeIntervalSince1970,
                                      taskLedger: taskLedger, accountObservations: accountObservations)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(export).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            showMessage(title: l.text("taskExported"), details: url.lastPathComponent)
        } catch {
            showMessage(title: l.text("taskExportFailed"), details: "")
        }
    }

    @objc private func showSourceDiagnostics() {
        showMessage(title: l.text("sourceDiagnostics"), details: diagnosticsText())
    }

    private func showMessage(title: String, details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.addButton(withTitle: l.text("ok"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func writeStatus() {
        let now = Date().timeIntervalSince1970
        var data: [String: Any] = ["schemaVersion": 4, "stale": current.map { isStale($0, now: now) } ?? stale, "collapsed": collapsed, "pinned": pinned,
            "visible": panel?.isVisible ?? false, "pid": ProcessInfo.processInfo.processIdentifier,
            "selectedIsEstimate": current?.isEstimate ?? false,
            "windows": items.map { ["id": $0.id, "title": title(for: $0), "estimate": $0.isEstimate] as [String: Any] },
            "frame": NSStringFromRect(panel?.frame ?? .zero)]
        data["displayedWindows"] = ([current].compactMap { $0 } + extraGroups.flatMap { $0 }).map(\.id).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        data["energySaver"] = settings.options.energySaver
        data["enabledBridges"] = settings.options.bridges
        data["quotaAlerts"] = settings.quotaAlertsEnabled
        data["autoContinue"] = settings.autoContinueEnabled
        data["autoConnect"] = settings.autoConnectEnabled
        data["openAtLogin"] = LoginItem.isEnabled
        data["autoConnectResults"] = autoConnectResults
        if !systemFieldsSelected.isEmpty {
            data["system"] = ["cpuPercent": systemSnapshot.cpuPercent ?? NSNull(), "gpuPercent": systemSnapshot.gpuPercent ?? NSNull(),
                              "temperatureC": systemSnapshot.temperatureC ?? NSNull(), "memoryPercent": systemSnapshot.memoryPercent ?? NSNull(),
                              "diskPercent": systemSnapshot.diskPercent ?? NSNull(), "line": systemText] as [String: Any]
        }
        data["models"] = Dictionary(uniqueKeysWithValues: modelTracker.current.map { provider, current -> (String, Any) in
            (provider, ["model": ModelIdentity.outputName(current.model), "effort": ModelIdentity.outputEffort(current.effort) ?? NSNull(), "at": current.at] as [String: Any])
        })
        data["reroutes"] = modelTracker.reroutes.suffix(10).map { r -> [String: Any] in
            ["provider": Companion.agentName(windowID: r.provider + ":x").lowercased(), "at": r.timestamp, "from": r.fromModel.map { ModelIdentity.outputName($0) } ?? NSNull(), "to": ModelIdentity.outputName(r.model), "reason": ModelIdentity.outputReason(r.reason) ?? NSNull()]
        }
        let decision = AgentRouter.decide(preference: settings.routerPreference, items: items, now: now)
        let routerKnownNow = routerKnown(now: now)
        var router: [String: Any] = ["mode": settings.routerPreference.raw, "preference": settings.routerPreference.raw, "reason": decision.reason,
                                     "routable": AgentRouter.routableAgents(items: items, otherDetected: routerKnownNow).map {
                                         ["id": $0.id, "name": $0.name, "detected": $0.detected, "hasQuota": $0.hasQuota] as [String: Any] },
                                     "minimumHeadroom": AgentRouter.minimumHeadroom,
                                     "agents": decision.agents.map { a -> [String: Any] in
                                         var entry: [String: Any] = ["provider": a.provider, "headroom": a.headroom]
                                         entry["limitingWindow"] = a.limitingWindow; entry["resetsAt"] = a.resetsAt
                                         return entry }]
        router["agent"] = decision.agent ?? NSNull()
        router["byTask"] = Dictionary(uniqueKeysWithValues: TaskKind.allCases.map { kind -> (String, Any) in
            let pick = AgentRouter.assign(kind, rules: settings.taskAssignments, preference: settings.routerPreference, items: items, now: now, known: routerKnownNow)
            return (kind.rawValue, ["agent": pick.agent ?? NSNull(), "reason": pick.reason, "rule": settings.taskAssignments[kind] ?? "auto"] as [String: Any])
        })
        data["router"] = router
        if settings.apiUsageEnabled { data["apiUsage"] = apiSummaries.map { $0.jsonObject() } }
        data["suggestedAgent"] = decision.agent
        data["autoContinueBlocked"] = autoContinuePlanner.isBlocked
        if let last = lastAutoContinue {
            var entry: [String: Any] = ["at": last.at, "result": last.result]
            entry["session"] = last.session
            data["lastAutoContinue"] = entry
        }
        if settings.agentLogsEnabled, let scanned = agentLastScanAt {
            let since = now - settings.lookback
            let summary = agentLedger.summary(since: since, now: now)
            func encode(_ b: TokenBreakdown) -> [String: Double] {
                ["input": b.input, "cacheRead": b.cacheRead, "cacheWrite": b.cacheWrite, "output": b.output, "reasoning": b.reasoning, "total": b.total]
            }
            data["deepSeekBalances"] = deepSeekBalances.map { ["currency": $0.currency, "total": $0.total] }
            data["agentTokens"] = ["windowSeconds": settings.lookback, "scannedAt": scanned,
                                   "total": encode(agentLedger.total(since: since, now: now)),
                                   "providers": summary.mapValues(encode)] as [String: Any]
        }
        data["selectedWindow"] = current?.id
        data["usedPercent"] = current?.window.validUsedPercent
        data["resetsAt"] = current?.window.resetsAt
        data["lastUpdate"] = lastUpdate?.timeIntervalSince1970
        let sourceError = current.flatMap { providerFor($0) } == nil ? errorMessage : nil
        data["errorCode"] = sourceError
        data["error"] = sourceError.map { l.text($0) }
        data["codexErrorCode"] = errorMessage
        data["language"] = settings.language.rawValue
        data["observationSeconds"] = settings.lookback
        data["rateUnit"] = settings.rateUnit.rawValue
        data["planType"] = current?.planType
        if let current, let provider = providerFor(current) { data["lastUpdate"] = bridgeSnapshots[provider]?.updatedAt }
        let state = client.diagnostics
        data["lastAttemptAt"] = state.lastAttemptAt
        data["lastQuotaSuccessAt"] = state.lastQuotaSuccessAt
        data["lastTokenAttemptAt"] = state.lastTokenAttemptAt
        data["lastTokenSuccessAt"] = state.lastTokenSuccessAt
        data["tokenErrorCode"] = state.lastTokenErrorCode
        data["nextAttemptAt"] = state.nextAttemptAt
        data["consecutiveFailures"] = state.consecutiveFailures
        let sourceData = sourceDiagnostics(now: now).reduce(into: [String: [String: Any]]()) { result, source in
            var entry: [String: Any] = ["health": source.health.rawValue, "enabled": source.enabled,
                                        "staleAfterSeconds": source.staleAfterSeconds,
                                        "consecutiveFailures": source.consecutiveFailures]
            if let value = source.lastAttemptAt { entry["lastAttemptAt"] = value }
            if let value = source.lastSuccessAt { entry["lastSuccessAt"] = value }
            if let value = source.ageSeconds { entry["ageSeconds"] = value }
            if let value = source.lastErrorCode { entry["lastErrorCode"] = value }
            if let value = source.nextAttemptAt { entry["nextAttemptAt"] = value }
            result[source.id] = entry
        }
        data["sources"] = sourceData
        data["taskRecordCount"] = taskLedger.records.count
        data["usageEventCount"] = usageEventLedger.state.eventCount
        if let task = taskLedger.activeTask {
            var active: [String: Any] = ["id": task.id, "title": task.title, "startedAt": task.startedAt]
            active["project"] = task.project; active["issue"] = task.issue
            active["model"] = task.model; active["reasoning"] = task.reasoning
            data["activeTask"] = active
        } else { data["activeTask"] = NSNull() }
        let tokenIsStale = !tokenAvailable || state.lastTokenSuccessAt.map { now - $0 > client.pollInterval + 30 } ?? true
        data["tokenRatePerHour"] = tokenIsStale ? nil : tokenHistory.rate(now: Date().timeIntervalSince1970, lookback: settings.lookback)?.perHour
        data["tokenAvailable"] = tokenAvailable
        data["ratePerHour"] = current.flatMap { (isStale($0, now: now) || ($0.window.resetsAt.map { $0 <= now } ?? false)) ? nil : cachedRates[$0.id]?.perHour }
        data["planRatePerHour"] = data["ratePerHour"]
        let forecast = forecastQuota(used: current?.window.validUsedPercent, perHour: data["ratePerHour"] as? Double, resetsAt: current?.window.resetsAt, now: now)
        data["forecast"] = forecast.map { value -> [String: Any] in
            var entry: [String: Any] = ["outlook": value.outlook.rawValue, "projectedUsedAtReset": value.projectedUsedAtReset]
            if let exhaustsAt = value.exhaustsAt { entry["exhaustsAt"] = exhaustsAt }
            return entry
        } ?? NSNull()
        if let bytes = try? JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]) {
            writePrivate(bytes, to: support.appendingPathComponent("status.json"))
        }
    }
    @objc private func selectWindow() {
        let menu = NSMenu()
        for item in items {
            let entry = NSMenuItem(title: title(for: item), action: #selector(chosen(_:)), keyEquivalent: "")
            entry.target = self; entry.representedObject = item.id; entry.state = item.id == current?.id ? .on : .off; menu.addItem(entry)
        }
        if items.isEmpty { let entry = NSMenuItem(title: l.text("noQuota"), action: nil, keyEquivalent: ""); entry.isEnabled = false; menu.addItem(entry) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: 0), in: titleButton)
    }
    @objc private func chosen(_ sender: NSMenuItem) {
        selectedID = sender.representedObject as? String
        defaults.set(selectedID, forKey: "selectedWindow"); resize(); screensChanged(); render(); writeStatus()
    }
    @objc private func toggleCollapsed() {
        collapsed.toggle(); defaults.set(collapsed, forKey: "collapsed"); resize(); screensChanged(); render(); savePosition(); writeStatus()
    }
    @objc private func togglePinned(_ sender: NSMenuItem) {
        pinned.toggle(); defaults.set(pinned, forKey: "pinned"); panel.level = pinned ? .floating : .normal
        sender.state = pinned ? .on : .off; writeStatus()
    }
    @objc private func toggleVisible() {
        if panel.isVisible { panel.orderOut(nil); tick?.invalidate(); writeStatus() } else { showPanel() }
    }
    @objc private func showPanel() { screensChanged(); panel.orderFrontRegardless(); startUITimer(); render(); writeStatus() }
    @objc private func refresh() { client.refresh() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func uninstallApp() {
        AppUninstaller.present(l: l) { [weak self] in
            guard let self else { return }
            self.tick?.invalidate(); self.bridgeTick?.invalidate(); self.systemTick?.invalidate(); self.statsBackfill?.cancel()
            self.localService.stop(); self.client.stop()
        }
    }

    // MARK: Updates and sharing

    private func saveSettings() { defaults.set(try? JSONEncoder().encode(settings), forKey: "settings"); setupStatus() }

    @objc private func checkUpdatesNow() { checkForUpdates(manual: true) }

    // MARK: Update check (one request to the releases list; the channel decides which releases count)

    private var updateChecking = false
    private var updateFailed = false
    /// Set at launch when this run is a newer version than the last one; cleared by the next completed check.
    private var updatedNoticeVersion: String?
    /// The newest release on `updateReleaseChannel`, kept between launches so Settings can show it without a request.
    private lazy var updateRelease: ReleaseInfo? = {
        guard UpdateChannel(rawValue: defaults.string(forKey: "updateReleaseChannel") ?? "") == settings.updateChannelValue,
              let data = defaults.data(forKey: "updateRelease") else { return nil }
        return try? JSONDecoder().decode(ReleaseInfo.self, from: data)
    }()

    var updateSummary: UpdateSummary {
        let stamp = defaults.double(forKey: "lastUpdateCheck")
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x64"
        #endif
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path + "/Contents/MacOS/" + (Bundle.main.executableURL?.lastPathComponent ?? "QuotaPilot")
        return UpdateSummary(current: updater.currentVersion, channel: settings.updateChannelValue, latest: updateRelease,
                             lastChecked: stamp > 0 ? Date(timeIntervalSince1970: stamp) : nil, failed: updateFailed,
                             kind: UpdatePlan.detect(os: .macOS, executablePath: path, fileExists: { FileManager.default.fileExists(atPath: $0) }), arch: arch)
    }

    /// `announce`: the menu item answers with an alert; Settings shows the answer in its own Updates section.
    private func checkForUpdates(manual: Bool, announce: Bool = true) {
        let now = Date().timeIntervalSince1970
        if !manual {
            guard settings.updateChecksEnabled, now - defaults.double(forKey: "lastUpdateCheck") >= AppUpdate.checkInterval else { return }
        }
        guard !updateChecking else { return }
        updateChecking = true; settingsWindow?.refreshUpdates()
        let channel = settings.updateChannelValue
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = UpdateFetcher.fetch()
            DispatchQueue.main.async { self?.finishUpdateCheck(result, channel: channel, now: now, manual: manual, announce: announce) }
        }
    }

    private func finishUpdateCheck(_ result: Result<[ReleaseInfo], UpdateFetcher.Failure>, channel: UpdateChannel, now: Double, manual: Bool, announce: Bool) {
        updateChecking = false
        defer { settingsWindow?.refreshUpdates(); setupStatus() }
        guard channel == settings.updateChannelValue else { return }  // the channel changed while the request was out
        guard case .success(let releases) = result else {
            AppLog.shared.warn("update.check.failed", ["manual": String(manual)])
            updateFailed = true
            if manual && announce { inform(l.text("upd.failed"), "") }
            return
        }
        updateFailed = false; updatedNoticeVersion = nil
        AppLog.shared.info("update.check.ok", ["channel": channel.rawValue, "manual": String(manual)])
        defaults.set(now, forKey: "lastUpdateCheck")
        updateRelease = ReleaseFeed.newest(in: releases, channel: channel)
        defaults.set(channel.rawValue, forKey: "updateReleaseChannel")
        defaults.set(updateRelease.flatMap { try? JSONEncoder().encode($0) }, forKey: "updateRelease")
        // A signed download (never published so far): the downloader keeps its own state and menu items.
        if !AppUpdate.teamID.isEmpty { updater.check(prefetch: settings.updateChecksEnabled, channel: channel) { _ in } }
        let summary = updateSummary
        guard summary.isNewer, let release = updateRelease else {
            if manual && announce { inform(l.text("upd.upToDate"), updater.currentVersion) }
            return
        }
        if manual && announce { inform(String(format: l.text("updateAvailable"), release.version), summary.how(l) ?? "") }
        else if !manual, defaults.string(forKey: "updateNotified") != release.version {
            defaults.set(release.version, forKey: "updateNotified")
            // With "Install updates automatically" on, this app still never replaces itself: it says what to do instead.
            let decision = AutoUpdate.decide(enabled: settings.autoUpdateEnabled, newerAvailable: true, kind: summary.kind, idle: true, failedBefore: false)
            notifyUpdate(String(format: l.text("updateAvailable"), release.version), l.text(decision == .notifyOnly ? "upd.autoNotify" : "upd.notifyBody"))
        }
    }

    private func setUpdateChannel(_ channel: UpdateChannel) {
        guard channel != settings.updateChannelValue else { return }
        settings.updateChannelValue = channel; saveSettings()
        // A version found on the other channel must not stay on the page.
        updateRelease = nil; updateFailed = false
        defaults.removeObject(forKey: "updateRelease"); defaults.removeObject(forKey: "lastUpdateCheck"); defaults.removeObject(forKey: "updateNotified")
        settingsWindow?.refreshUpdates()
        checkForUpdates(manual: true, announce: false)
    }

    /// "Update now": what happens depends on the install (see `UpdatePlan`). Nothing is replaced without a verified signed download.
    @objc private func updateNow() {
        if updater.release != nil { installUpdate(); return }
        let summary = updateSummary
        guard summary.canUpdateNow, let release = updateRelease else { return }
        let alert = NSAlert()
        alert.messageText = String(format: l.text("updateAvailable"), release.version)
        var info = summary.how(l) ?? ""
        if let command = summary.command { info += "\n\n" + command }
        alert.informativeText = info
        let command = summary.command
        if command != nil, case .brew = summary.action { alert.addButton(withTitle: l.text("upd.copy")) }
        if let page = summary.page { alert.addButton(withTitle: l.text("upd.openPage")); _ = page }
        alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        let titles = alert.buttons.map(\.title)
        guard response.rawValue >= NSApplication.ModalResponse.alertFirstButtonReturn.rawValue else { return }
        let chosen = titles[response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue]
        if chosen == l.text("upd.copy"), let command { copyToPasteboard(command) }
        else if chosen == l.text("upd.openPage"), let page = summary.page { NSWorkspace.shared.open(page) }
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    private func notifyUpdate(_ title: String, _ body: String) {
        guard notificationsAvailable else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "update.\(title)", content: content, trigger: nil))
    }

    private func updaterChanged() {
        setupStatus()
        if case .failed(_, let reason) = updater.state, updaterInstallRequested {
            updaterInstallRequested = false
            inform(l.text("updateFailed"), reason)
        }
    }

    private var updaterInstallRequested = false

    private func inform(_ title: String, _ text: String) {
        let alert = NSAlert(); alert.messageText = title; alert.informativeText = text
        NSApp.activate(ignoringOtherApps: true); alert.runModal()
    }

    @objc private func installUpdate() {
        guard let release = updater.release else { return }
        if case .ready = updater.state { updater.swapAndRelaunch(); return }  // already downloaded and verified
        let alert = NSAlert()
        alert.messageText = String(format: l.text("updateAvailable"), release.version)
        alert.informativeText = String(format: l.text("updateConfirm"), updater.currentVersion, release.version)
        alert.addButton(withTitle: l.text("installNow")); alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        updaterInstallRequested = true
        updater.download(install: true)
    }

    @objc private func toggleUpdateChecks() {
        settings.updateChecksEnabled.toggle(); saveSettings()
        if settings.updateChecksEnabled { checkForUpdates(manual: false) }
    }

    @objc private func toggleAutoShare() {
        if settings.autoShareEnabled { settings.autoShareEnabled = false; saveSettings(); return }
        let alert = NSAlert()
        alert.messageText = l.text("autoShare")
        alert.informativeText = l.text("autoShareExplain")
        alert.addButton(withTitle: l.text("autoShareOn")); alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings.autoShareEnabled = true; saveSettings(); autoShareIfDue()
    }

    @objc private func toggleShareCategory(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let category = ShareCategory(rawValue: raw) else { return }
        flipShareCategory(category)
    }

    private func flipShareCategory(_ category: ShareCategory) {
        var kinds = settings.sharedCategories
        if kinds.contains(category) { kinds.remove(category) }
        else if category == .localRuns {
            // Local runs describe this Mac's hardware: the exact JSON is shown first, and they are added only after a yes. The engine
            // version probes (loopback requests) run off the main thread before the alert.
            refreshEngineVersions { [weak self] in
                guard let self, self.confirmLocalRuns() else { return }
                var next = self.settings.sharedCategories; next.insert(.localRuns)
                self.settings.sharedCategories = next; self.saveSettings(); self.setupStatus()
            }
            return
        } else { kinds.insert(category) }
        settings.sharedCategories = kinds; saveSettings(); setupStatus()
    }

    /// Engine versions are read from loopback servers, so this happens on a background queue; reports use the last result.
    private var engineVersionCache: (stamp: Double, values: [String: String]) = (0, [:])
    private func refreshEngineVersions(_ done: @escaping () -> Void) {
        let local = settings.localModels
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let found = local.isEnabled ? LocalEngineName.detectVersions(settings: local, backends: Set(LocalLLMBackend.allCases.map(\.rawValue))) : [:]
            DispatchQueue.main.async {
                self?.engineVersionCache = (Date().timeIntervalSince1970, found)
                done()
            }
        }
    }

    private func confirmLocalRuns() -> Bool {
        let now = Date().timeIntervalSince1970
        let reports = currentShareReports(now: now, include: [.localRuns]).filter { $0["type"] as? String == "localrun" }
        let preview: String
        if !reports.isEmpty, let data = try? JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys]) {
            preview = String(decoding: data, as: UTF8.self)   // the raw JSON, exactly as it would be sent
        } else if reports.isEmpty {
            let hardware = HardwareInfo.current()
            preview = String(format: l.text("localRunsNothing"), (hardware.sharedChip ?? "?") + " / \(hardware.sharedMemoryTier) GB / " + hardware.sharedOS.family + " \(hardware.sharedOS.major)")
        } else {
            preview = reports.map { LocalRuns.describe($0) }.joined(separator: "\n")
        }
        let alert = localRunsAlert(l: l, preview: preview)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Right to erasure: turns daily sharing off and asks the collector to delete everything this Mac sent.
    @objc private func forgetSharedData() {
        let alert = NSAlert()
        alert.messageText = l.text("forgetShared"); alert.informativeText = l.text("forgetExplain")
        alert.addButton(withTitle: l.text("forgetConfirm")); alert.addButton(withTitle: l.text("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if settings.autoShareEnabled { settings.autoShareEnabled = false; saveSettings() }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = ShareSubmitter.forgetAnonymous()
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success: self.inform(self.l.text("forgetDone"), self.l.text("forgetDoneBody"))
                case .failure(let error): self.inform(self.l.text("forgetFailed"), error.localizedDescription)
                }
            }
        }
    }

    /// Once a day, when the user turned it on: the same anonymous numbers `quotapilot share` previews,
    /// sent to the anonymous collector (no GitHub account involved).
    /// The numbers a share would send right now (also what the statistics window compares with the community).
    private func currentShareReports(now: Double, include: Set<ShareCategory>) -> [[String: Any]] {
        let ledger = agentLedger, tracker = modelTracker, seen = limitSightings
        let uses = ContributionReport.windowUses(items: items.filter { !$0.isEstimate }, tokensSince: { provider, start in
            ledger.summary(since: start, now: now)[provider] ?? TokenBreakdown()
        }, model: { tracker.current[$0]?.model }, limitSince: { id, reset in
            reset.flatMap { LimitSightings.lookup(seen, windowID: id, resetsAt: $0) }
        })
        var groups: [LocalRunGroup] = []
        if include.contains(.localRuns), settings.localModels.isEnabled {
            groups = LocalRuns.groups(events: localModelsModel.events.filter { $0.t >= now - 7 * 86400 }, settings: settings.localModels)
        }
        // Hardware is described only when local runs are part of the share.
        return ContributionReport.build(speed: recentSpeed, windows: uses, now: now, include: include,
                                        localRuns: groups, hardware: include.contains(.localRuns) ? HardwareInfo.current() : nil,
                                        engineVersions: engineVersionCache.values)
    }

    /// Fetches the public community statistics at most every 6 hours while the statistics window is used, and lines
    /// them up with this Mac's numbers. A download of a public file; nothing is sent.
    private var lastCommunityFetch: Double = 0
    private var lastCommunityPublished: CommunityComparison.Published?
    private func refreshCommunityComparison() {
        let now = Date().timeIntervalSince1970
        let mine = currentShareReports(now: now, include: [.speed, .quota])
        // Inside the 6 hours only the download is skipped; this Mac's side is recomputed from the numbers
        // already fetched, so reopening the window shows current usage rather than a stale result.
        guard now - lastCommunityFetch > 6 * 3600 else {
            if let published = lastCommunityPublished {
                statsModel.comparison = CommunityComparison.compare(mine: mine, with: published)
            }
            return
        }
        lastCommunityFetch = now
        statsModel.comparisonState = .loading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let published = CommunityComparison.fetch()
            DispatchQueue.main.async {
                guard let self else { return }
                guard let published else { self.statsModel.comparisonState = .failed; self.lastCommunityFetch = 0; return }
                self.lastCommunityPublished = published
                self.statsModel.comparison = CommunityComparison.compare(mine: mine, with: published)
                self.statsModel.communityPeople = published.people
                self.statsModel.communityMinPeople = published.minPeople
                self.statsModel.comparisonState = .loaded
            }
        }
    }

    private func autoShareIfDue() {
        let now = Date().timeIntervalSince1970
        guard settings.autoShareEnabled, AutoShareSchedule.isDue(lastAttempt: defaults.double(forKey: "lastAutoShare"), now: now) else { return }
        if settings.sharedCategories.contains(.localRuns), now - engineVersionCache.stamp > 3600 {
            refreshEngineVersions { [weak self] in self?.autoShareIfDue() }   // probes off the main thread, then the share goes on
            return
        }
        let reports = currentShareReports(now: now, include: settings.sharedCategories)
        guard !reports.isEmpty else { return }
        defaults.set(now, forKey: "lastAutoShare")  // one attempt a day, even if it fails
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = ShareSubmitter.postAnonymous(reports: reports)
            DispatchQueue.main.async {
                switch result {
                case .success(let count): self?.defaults.set(count, forKey: "lastAutoShareCount"); self?.defaults.removeObject(forKey: "lastAutoShareError")
                case .failure(let error):
                    self?.defaults.set(error.localizedDescription, forKey: "lastAutoShareError")
                    // A full collector or a network/server failure says nothing about this Mac's numbers: retry in about 3 hours, not tomorrow.
                    if let failure = error as? ShareFailure, AutoShareSchedule.isCollectorFull(failure) || AutoShareSchedule.shouldRetrySoon(failure) {
                        self?.defaults.set(AutoShareSchedule.retryStamp(after: now), forKey: "lastAutoShare")
                    }
                }
            }
        }
    }
    @objc private func willSleep() { sleeping = true; tick?.invalidate(); companionExpiry?.invalidate(); client.suspend(); errorMessage = "asleep"; writeStatus() }
    @objc private func didWake() { sleeping = false; client.resume(); startUITimer(); reloadBridges(); render() }
    @objc private func screensChanged() {
        guard let panel, !NSScreen.screens.isEmpty else { return }
        panel.setFrameOrigin(visibleOrigin(for: panel.frame, screens: NSScreen.screens.map(\.visibleFrame)))
        companion.screensChanged()
    }
    private func savePosition() {
        defaults.set(panel.frame.minX, forKey: "positionX"); defaults.set(panel.frame.minY, forKey: "positionY")
    }
    func windowDidMove(_ notification: Notification) { if !adjustingFrame { savePosition(); writeStatus() } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showPanel(); return false }
    func applicationWillTerminate(_ notification: Notification) {
        tick?.invalidate(); bridgeTick?.invalidate(); systemTick?.invalidate(); companionExpiry?.invalidate(); statsBackfill?.cancel()
        localService.stop()
        saveStats(now: Date().timeIntervalSince1970)
        persistUsageEventChanges([], now: Date().timeIntervalSince1970)
        client.stop(); flock(lockFD, LOCK_UN); close(lockFD)
    }
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
