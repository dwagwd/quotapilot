import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct QuotaWindow: Codable, Equatable {
    public let usedPercent: Double?
    public let windowDurationMins: Int?
    public let resetsAt: Double?
    public var remainingAmount: Double? = nil
    public var validRemainingAmount: Double? {
        guard let remainingAmount, remainingAmount.isFinite, remainingAmount >= 0 else { return nil }
        return remainingAmount
    }
    public var validUsedPercent: Double? {
        guard let usedPercent, usedPercent.isFinite, (0...100).contains(usedPercent) else { return nil }
        return usedPercent
    }
}
public struct Bucket: Codable {
    public let limitId: String?
    public let limitName: String?
    public let planType: String?
    public let primary: QuotaWindow?
    public let secondary: QuotaWindow?
    public var rateLimitReachedType: String? = nil
    public var disabled: Bool? = nil
}
public struct LimitsResponse: Codable {
    public let rateLimits: Bucket?
    public let rateLimitsByLimitId: [String: Bucket]?
    public let accountId: String?
    public func windows() -> [WindowItem] {
        let buckets: [String: Bucket]
        if let map = rateLimitsByLimitId, !map.isEmpty { buckets = map }
        else if let legacy = rateLimits { buckets = [legacy.limitId ?? "codex": legacy] }
        else { buckets = [:] }
        return buckets.keys.sorted { a, b in
            if a == "codex" { return b != "codex" }; if b == "codex" { return false }; return a < b
        }.flatMap { id -> [WindowItem] in
            let b = buckets[id]!
            guard b.disabled != true else { return [] }
            let name = id == "codex" ? "Codex" : (b.limitName ?? id).replacingOccurrences(of: "GPT-5.3-Codex-Spark", with: "Spark")
            return [("primary", b.primary), ("secondary", b.secondary)].compactMap { slot, window in
                guard let w = window else { return nil }
                return WindowItem(id: id + ":" + slot, name: name, window: w, planType: b.planType,
                                  limitReached: !(b.rateLimitReachedType ?? "").isEmpty)
            }
        }
    }
}
public struct WindowItem {
    public let id: String
    public let name: String
    public let window: QuotaWindow
    public var planType: String? = nil
    /// The backend reports this bucket as rate-limited, independently of `usedPercent`.
    public var limitReached: Bool = false
    /// An approximate value (the Claude desktop app's anchor plus a token-based estimate, see `ClaudeDesktopUsage`), never an exact
    /// reading. Shown with "≈" and greyed; the router and the alerts ignore it.
    public var isEstimate: Bool = false
    /// The observation time of a passive provider reading. Active Codex polling supplies its own diagnostics.
    public var observedAt: Double? = nil
    public var bridgeRoutingVerified: Bool = true

    public func isBridgeStale(now: Double) -> Bool {
        guard let observedAt else { return false }
        return !BridgeSnapshots.isFresh(observedAt: observedAt, now: now) || (window.resetsAt.map { $0 <= now } ?? false)
    }

    public var title: String { name + " · " + durationLabel(window.windowDurationMins) }

    /// The one display value of a window for compact rows and the terminal: a percentage, or an amount ("1.2K left") when only a
    /// remaining amount is known; nil when neither is usable.
    public func valueText(_ l: L10n, display: QuotaDisplay = .default, long: Bool = false) -> String? {
        window.validUsedPercent.map { display.percentText(used: $0, l, estimate: false, long: long) }
            ?? window.validRemainingAmount.map { display.amountText(remaining: $0, l) }
    }
}
public func durationLabel(_ minutes: Int?) -> String {
    guard let m = minutes, m > 0 else { return "週期未知" }
    if m % 10080 == 0 { return "\(m / 10080)週" }
    if m % 1440 == 0 { return "\(m / 1440)天" }
    if m % 60 == 0 { return "\(m / 60)小時" }
    return "\(m)分鐘"
}
public func countdown(_ reset: Double?, now: Double) -> String {
    guard let reset, reset.isFinite else { return "重置時間未知" }
    let delta = reset - now
    guard delta > 0 else { return "等待重置確認" }
    let s = Int(min(delta, 315360000))
    if s >= 86400 { return "\(s / 86400)天 \(s % 86400 / 3600)時 \(s % 3600 / 60)分" }
    return String(format: "%02d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
}
public struct Sample: Codable {
    public let timestamp: Double
    public let used: Double
    public let reset: Double?
    public let duration: Int?
    public var planType: String? = nil
}
public struct Rate {
    public let perHour: Double
    public let observedSeconds: Double
    public func value(per unit: TimeUnit) -> Double { perHour * unit.seconds / 3600 }
}
public struct History: Codable {
    public private(set) var account: String?
    public private(set) var series: [String: [Sample]] = [:]
    public init() {}
    public mutating func record(account newAccount: String, items: [WindowItem], now: Double) {
        if account != newAccount { series = [:]; account = newAccount }
        for key in Array(series.keys) {
            series[key] = series[key]?.filter { $0.timestamp >= now - historyRetentionSeconds && $0.timestamp <= now }
        }
        let present = Set(items.map(\.id))
        for key in Array(series.keys) where !present.contains(key) { series.removeValue(forKey: key) }
        for item in items {
            guard let used = item.window.usedPercent, used.isFinite, (0...100).contains(used) else {
                series.removeValue(forKey: item.id); continue
            }
            var samples = series[item.id] ?? []
            if let last = samples.last {
                let gap = now - last.timestamp
                if gap < 0 || gap > 300 || used < last.used || !sameReset(last.reset, item.window.resetsAt) || last.duration != item.window.windowDurationMins || last.planType != item.planType {
                    samples = []
                } else if gap == 0 { samples.removeLast() }
            }
            samples.append(Sample(timestamp: now, used: used, reset: item.window.resetsAt, duration: item.window.windowDurationMins, planType: item.planType))
            series[item.id] = samples
        }
    }
    public func rate(for id: String, now: Double, lookback: Double = 3600) -> Rate? {
        guard let samples = series[id], !samples.isEmpty, let last = samples.last,
              now >= last.timestamp, now - last.timestamp <= 300,
              last.reset.map({ $0 > now }) ?? true else { return nil }
        return observedRate(samples.map { ($0.timestamp, $0.used) }, lookback: lookback)
    }
}

// Keep the entire card visible after a monitor is removed or its resolution changes.
public func visibleOrigin(for frame: CGRect, screens: [CGRect]) -> CGPoint {
    guard let first = screens.first else { return frame.origin }
    let screen = screens.max { a, b in
        let ai = a.intersection(frame), bi = b.intersection(frame)
        return (ai.isNull ? 0 : ai.width*ai.height) < (bi.isNull ? 0 : bi.width*bi.height)
    } ?? first
    return CGPoint(x: max(screen.minX, min(frame.minX, screen.maxX-frame.width)),
                   y: max(screen.minY, min(frame.minY, screen.maxY-frame.height)))
}

/// The card's frame after a size change: the top-right corner stays where it was in both directions (collapse and expand return to the
/// same place), then the card is moved back onto the visible screen when it would stick out.
public func anchoredCardFrame(old: CGRect, size: CGSize, screens: [CGRect]) -> CGRect {
    var frame = CGRect(x: old.maxX - size.width, y: old.maxY - size.height, width: size.width, height: size.height)
    if !screens.isEmpty { frame.origin = visibleOrigin(for: frame, screens: screens) }
    return frame
}

public let historyRetentionSeconds: Double = 31 * 86400

/// Whether two reported reset times are the same reset. Claude's usage endpoint returns a slightly different
/// sub-second reset time on almost every request, so exact equality would treat each reading as a new cycle.
public func sameReset(_ first: Double?, _ second: Double?, tolerance: Double = 60) -> Bool {
    switch (first, second) {
    case (nil, nil): return true
    case let (a?, b?): return abs(a - b) <= tolerance
    default: return false
    }
}

public enum TimeUnit: String, Codable, CaseIterable {
    case minute, hour, day, second
    public var seconds: Double {
        switch self { case .second: return 1; case .minute: return 60; case .hour: return 3600; case .day: return 86400 }
    }
    /// Observation windows are whole minutes or longer; rates can also be shown per second.
    public static let intervalUnits: [TimeUnit] = [.minute, .hour, .day]
    public static let rateUnits: [TimeUnit] = [.second, .minute, .hour, .day]
}
public enum WidgetLanguage: String, Codable, CaseIterable {
    case system, zhHant = "zh-Hant", zhHans = "zh-Hans", english = "en"
    case japanese = "ja", korean = "ko", spanish = "es", french = "fr", german = "de", portuguese = "pt-BR", italian = "it"
    public var nativeName: String {
        switch self {
        case .system: return "System"
        case .zhHant: return "繁體中文"
        case .zhHans: return "简体中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .portuguese: return "Português (Brasil)"
        case .italian: return "Italiano"
        }
    }
}
public struct RGBColor: Codable, Equatable {
    public var red: Int; public var green: Int; public var blue: Int
    public init(_ red: Int, _ green: Int, _ blue: Int) { self.red = red; self.green = green; self.blue = blue }
    public var isValid: Bool { [red, green, blue].allSatisfy { (0...255).contains($0) } }
}
public struct Customization: Codable, Equatable {
    public var multiple = false
    public var windowIDs: [String] = []
    public var customColors = false
    public var foreground = RGBColor(240, 240, 245)
    public var background = RGBColor(28, 30, 36)
    public var energySaver = false
    public var bridges = false
    public init() {}
}
public struct WidgetSettings: Codable, Equatable {
    public var language: WidgetLanguage = .system
    public var intervalValue: Int = 1
    public var intervalUnit: TimeUnit = .hour
    public var rateUnit: TimeUnit = .hour
    public var customization: Customization? = nil
    public var quotaAlerts: Bool? = nil
    /// One notification when a quota window resets (`QuotaResetTracker`); on unless switched off.
    public var quotaResetNotify: Bool? = nil
    /// Daily check for a newer release (on unless turned off). Installing always asks first.
    public var updateChecks: Bool? = nil
    /// Which releases count as an update: `stable` (default) or `latest` (includes pre-releases). See `UpdateChannel`.
    public var updateChannel: String? = nil
    /// "Install updates automatically" (off unless turned on): Windows installer copies install a verified update when idle; everything else only notifies.
    public var autoUpdate: Bool? = nil
    /// Share anonymous numbers once a day with the AI Quota Watch collector (off unless turned on).
    public var autoShare: Bool? = nil
    /// Kinds of numbers that may be shared (`ShareCategory` raw values); nil means all of them.
    public var shareCategories: [String]? = nil
    public var autoContinue: Bool? = nil
    public var agentLogs: Bool? = nil
    /// Include the Claude desktop app's own usage file as an approximate Claude source (`ClaudeDesktopUsage`); on unless switched off.
    public var claudeDesktop: Bool? = nil
    /// Local log detail (`normal` or `debug`, see `AppLog`); nil means normal. `QUOTAPILOT_DEBUG=1` forces debug.
    public var logLevel: String? = nil
    public var logLevelValue: LogLevel {
        get { logLevel.flatMap(LogLevel.parse) ?? .normal }
        set { logLevel = newValue.rawValue }
    }
    /// Local model usage (Ollama, LM Studio, llama.cpp, oMLX); off unless turned on. See docs/local-llm.md.
    public var localLLM: LocalLLMSettings? = nil
    public var localModels: LocalLLMSettings {
        get { localLLM ?? LocalLLMSettings() }
        set { localLLM = newValue }
    }
    public var autoConnect: Bool? = nil
    /// "Show quota as" (`used` or `remaining`, see `QuotaDisplay`); nil means used. Read through `quotaDisplayMode`.
    public var quotaDisplay: String? = nil
    /// Retired: QuotaPilot no longer reads the Claude Code login. Old settings files may still carry it; it has no effect.
    public var claudePlan: Bool? = nil
    /// Router mode as 0.9.x stored it (`auto`, `preferCodex`, `preferClaude`); older apps keep reading this key.
    /// Folders/program chosen by hand when automatic detection misses them (see AgentLocator); nil = automatic.
    public var codexHome: String? = nil
    public var codexPath: String? = nil
    public var claudeHome: String? = nil
    public var agentOverrides: AgentOverrides {
        get { AgentOverrides(codexHome: codexHome, codexPath: codexPath, claudeHome: claudeHome) }
        set { codexHome = newValue.codexHome; codexPath = newValue.codexPath; claudeHome = newValue.claudeHome }
    }
    /// API usage and cost through admin keys (see ApiUsage.swift); off unless the user turned it on. Keys are never stored here.
    public var apiUsage: Bool? = nil
    public var apiUsageEnabled: Bool { get { apiUsage ?? false } set { apiUsage = newValue } }
    public var routerMode: RouterMode? = nil
    /// "<agent> first" for an agent other than Codex and Claude (e.g. `antigravity`). Older apps ignore this key and
    /// see `routerMode` = auto, so they never fail to read settings written by this version.
    public var routerPrefer: String? = nil
    public var routerPreference: RouterPreference {
        get {
            if let id = routerPrefer, RouterPreference.isValidAgentID(id) { return .prefer(id) }
            switch routerMode ?? .auto {
            case .auto: return .auto
            case .preferCodex: return .prefer("codex")
            case .preferClaude: return .prefer("claude")
            }
        }
        set {
            switch newValue {
            case .auto: routerMode = .auto; routerPrefer = nil
            case .prefer("codex"): routerMode = .preferCodex; routerPrefer = nil
            case .prefer("claude"): routerMode = .preferClaude; routerPrefer = nil
            case .prefer(let id): routerMode = .auto; routerPrefer = id
            }
        }
    }
    public var cardStyle: CardStyle? = nil
    public var taskRules: [String: String]? = nil
    public var quotaSort: QuotaSort? = nil
    /// "Windows per agent" (`all` or `tightest`, see `WindowsPerAgent`); nil means all. Read through `windowsPerAgentMode`.
    public var windowsPerAgent: String? = nil
    /// The floating companion "Pilot" (0.10.0): shown (nil = off), size (`small`/`medium`/`large`, nil = medium) and always on top
    /// (nil = on). Read through `companionEnabled`, `companionSizeValue` and `companionOnTopEnabled` (CompanionArt.swift).
    public var companion: Bool? = nil
    public var companionSize: String? = nil
    public var companionOnTop: Bool? = nil
    /// "Offer a share image on reset" (nil = on), read through `companionShareOnResetEnabled` (CompanionArt.swift).
    public var companionShare: Bool? = nil
    /// System readings shown on the card (none by default) and the temperature unit ("c" or "f").
    public var systemFields: [String]? = nil
    public var temperatureUnit: String? = nil
    public func showsSystem(_ field: SystemField) -> Bool { (systemFields ?? []).contains(field.rawValue) }
    public var usesFahrenheit: Bool { temperatureUnit == "f" }
    /// Card fields the user turned off (all are shown by default).
    public var hiddenFields: [String]? = nil
    public func shows(_ field: CardField) -> Bool { !(hiddenFields ?? []).contains(field.rawValue) }
    public mutating func set(_ field: CardField, visible: Bool) {
        var hidden = Set(hiddenFields ?? [])
        if visible { hidden.remove(field.rawValue) } else { hidden.insert(field.rawValue) }
        hiddenFields = hidden.isEmpty ? nil : hidden.sorted()
    }
    /// Providers shown first, in this order (e.g. ["claude"]).
    public var pinnedProviders: [String]? = nil
    public var taskRouting: [TaskKind: TaskAssignee] {
        get { Dictionary(uniqueKeysWithValues: TaskKind.allCases.map { ($0, TaskAssignee(rawValue: taskRules?[$0.rawValue] ?? "") ?? .auto) }) }
        set { taskRules = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value.rawValue) }) }
    }
    /// The rule for each kind of work: `auto` or an agent id. Unknown or malformed stored values read as `auto`
    /// in the router but are kept in storage, so an agent that comes back is used again.
    public var taskAssignments: [TaskKind: String] {
        get {
            Dictionary(uniqueKeysWithValues: TaskKind.allCases.map { kind in
                let stored = taskRules?[kind.rawValue] ?? "auto"
                return (kind, RouterPreference.isValidAgentID(stored) ? stored : "auto")
            })
        }
        set { taskRules = Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) }) }
    }
    /// Connect detected agents (status-line bridges, provider imports, DeepSeek balance) without a manual step.
    public var autoConnectEnabled: Bool {
        get { autoConnect ?? true }
        set { autoConnect = newValue }
    }
    /// Resume an interrupted Codex session with `codex exec resume` once a full quota window resets.
    public var autoContinueEnabled: Bool {
        get { autoContinue ?? false }
        set { autoContinue = newValue }
    }
    /// Read token counts from local Codex and Claude Code session logs.
    public var agentLogsEnabled: Bool {
        get { agentLogs ?? true }
        set { agentLogs = newValue }
    }
    public var claudeDesktopEnabled: Bool {
        get { claudeDesktop ?? true }
        set { claudeDesktop = newValue }
    }
    public var updateChecksEnabled: Bool {
        get { updateChecks ?? true }
        set { updateChecks = newValue }
    }
    public var autoUpdateEnabled: Bool {
        get { autoUpdate ?? false }
        set { autoUpdate = newValue }
    }
    public var updateChannelValue: UpdateChannel {
        get { UpdateChannel.parse(updateChannel) ?? .stable }
        set { updateChannel = newValue.rawValue }
    }
    public var autoShareEnabled: Bool {
        get { autoShare ?? false }
        set { autoShare = newValue }
    }
    public var sharedCategories: Set<ShareCategory> {
        get { shareCategories.map { Set($0.compactMap(ShareCategory.init(rawValue:))) } ?? ShareCategory.defaultOn }
        set { shareCategories = ShareCategory.allCases.filter(newValue.contains).map(\.rawValue) }
    }
    public var quotaAlertsEnabled: Bool {
        get { quotaAlerts ?? false }
        set { quotaAlerts = newValue }
    }
    public var quotaResetNotifyEnabled: Bool {
        get { quotaResetNotify ?? true }
        set { quotaResetNotify = newValue }
    }
    public var options: Customization {
        get { customization ?? Customization() }
        set { customization = newValue }
    }
    public init() {}
    public var lookback: Double { Double(intervalValue) * intervalUnit.seconds }
    public var isValid: Bool { intervalValue > 0 && (60...30*86400).contains(lookback) && options.foreground.isValid && options.background.isValid }
}

func observedRate(_ samples: [(Double, Double)], lookback: Double) -> Rate? {
    guard lookback.isFinite, (60...30*86400).contains(lookback),
          let first = samples.first, let last = samples.last else { return nil }
    let start = max(first.0, last.0-lookback)
    let span = last.0-start
    guard span >= min(300, lookback) else { return nil }
    var baseline = first.1
    for i in 1..<samples.count {
        let a = samples[i-1], b = samples[i]
        if a.0 <= start && b.0 >= start && b.0 > a.0 {
            baseline = a.1 + (b.1-a.1) * (start-a.0)/(b.0-a.0)
            break
        }
    }
    return Rate(perHour: max(0, (last.1-baseline)*3600/span), observedSeconds: span)
}

public struct TokenSummary: Decodable { public let lifetimeTokens: Double? }
public struct TokenUsageResponse: Decodable { public let summary: TokenSummary? }
public struct TokenSample: Codable { public let timestamp: Double; public let total: Double }
public struct TokenHistory: Codable {
    public private(set) var account: String?
    public private(set) var samples: [TokenSample] = []
    public init() {}
    public mutating func record(account identity: String, total: Double?, now: Double) {
        if account != identity { samples = []; account = identity }
        guard let total, total.isFinite, total >= 0 else { samples = []; return }
        samples = samples.filter { $0.timestamp >= now-historyRetentionSeconds && $0.timestamp <= now }
        if let last = samples.last {
            let gap = now-last.timestamp
            if gap < 0 || gap > 300 || total < last.total { samples = [] }
            else if gap == 0 { samples.removeLast() }
        }
        samples.append(TokenSample(timestamp: now, total: total))
    }
    public func rate(now: Double, lookback: Double = 3600) -> Rate? {
        guard let last = samples.last, now >= last.timestamp, now-last.timestamp <= 300 else { return nil }
        return observedRate(samples.map { ($0.timestamp, $0.total) }, lookback: lookback)
    }
}
