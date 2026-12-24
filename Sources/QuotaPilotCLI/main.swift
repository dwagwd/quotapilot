import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import UsageCore
import UsageTransport

// quotapilot — cross-platform command-line companion to the QuotaPilot menu bar app.
// Reads Codex quota (Codex app server), Claude plan usage (Claude Code login), local agent token logs,
// and answers "which agent should take this task" for skills and scripts.

let version = "0.12.0"
let arguments = Array(CommandLine.arguments.dropFirst())
let wantsJSON = arguments.contains("--json")
func option(_ name: String) -> String? {
    guard let index = arguments.firstIndex(of: name), arguments.indices.contains(index + 1) else { return nil }
    return arguments[index + 1]
}
/// Hours as a short label: `24h`, `7d`, `30m`, `1.5h`.
func hoursLabel(_ hours: Double) -> String {
    if hours >= 24, hours.truncatingRemainder(dividingBy: 24) == 0 { return "\(Int(hours / 24))d" }
    if hours < 1 { return "\(Int((hours * 60).rounded()))m" }
    return hours == hours.rounded() ? "\(Int(hours))h" : l.number(hours, decimals: 1) + "h"
}
func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8)); exit(code)
}

// MARK: Configuration (shared with the macOS app when present)

let stateDirectory = Portable.stateDirectory()
let configURL = stateDirectory.appendingPathComponent("cli-config.json")

func loadSettings() -> WidgetSettings {
    #if os(macOS)
    // With QUOTAPILOT_HOME (tests, trials) the app's preferences are not read: they belong to the real user.
    if Portable.isolatedHome() == nil, let data = UserDefaults(suiteName: "io.github.dwagwd.quotapilot")?.data(forKey: "settings"),
       let settings = try? JSONDecoder().decode(WidgetSettings.self, from: data) { return settings }
    #endif
    if let data = try? Data(contentsOf: configURL), let settings = try? JSONDecoder().decode(WidgetSettings.self, from: data) { return settings }
    var settings = WidgetSettings()
    return settings
}

func saveCLISettings(_ settings: WidgetSettings) {
    let previousSettings = loadSettings()
    try? FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
    guard let data = try? JSONEncoder().encode(settings) else { fail("Could not encode settings") }
    #if os(macOS)
    // loadSettings prefers the app's settings, so changes must land there too or they would be ignored.
    if Portable.isolatedHome() == nil, let defaults = UserDefaults(suiteName: "io.github.dwagwd.quotapilot"), defaults.data(forKey: "settings") != nil {
        defaults.set(data, forKey: "settings")
        defaults.synchronize()
    }
    #endif
    do { try data.write(to: configURL, options: .atomic) } catch { fail("Could not write \(configURL.path): \(error.localizedDescription)") }
    // Names only, never values: a path or a key must not reach the log.
    let changed = settings.changedNames(from: previousSettings)
    if !changed.isEmpty { AppLog.shared.info("setting.changed", ["names": changed.joined(separator: ",")]) }
}

/// The log level comes from the stored setting (`quotapilot config log-level`) unless QUOTAPILOT_DEBUG is set.
let appLogSetup: Void = { AppLog.storedLevel = { loadSettings().logLevelValue } }()

// MARK: Data sources

/// Codex plan quota through the Codex app server (same path as the menu bar app).
/// A Codex app-server client with its latest result or failure. One-shot commands make one per fetch;
/// `watch` keeps one for the whole run, so the app server starts once instead of on every refresh.
final class CodexSession {
    let client: UsageClient
    var windows: [WindowItem]?
    var accountId: String?
    var failure: String?
    init(keepAlive: Bool) {
        client = UsageClient(requestTimeout: 20)
        client.overrides = loadSettings().agentOverrides
        // The session is refreshed explicitly each cycle; the client's own polling would only add requests.
        if keepAlive { client.pollInterval = 86400 }
        // The identity the transport delivers (a hash of the account id) is the one the menu bar app uses too, so both record the same account.
        client.onResult = { [weak self] response, identity in self?.windows = response.windows(); self?.accountId = identity }
        client.onFailure = { [weak self] code in self?.failure = code }
        if ProcessInfo.processInfo.environment["QUOTAPILOT_DEBUG"] != nil {
            client.onDiagnostics = { [weak self] d in FileHandle.standardError.write(Data("diag connected=\(d.connected) inflight=\(d.requestInFlight) fail=\(d.lastFailureCode ?? "-") exe=\(self?.client.executable ?? "-")\n".utf8)) }
        }
    }
}
var watchSession: CodexSession?
#if !os(Windows)
var watchSignalSources: [DispatchSourceSignal] = []
#endif

/// Error text for a one-shot command. The app's strings for these codes end with "retrying" or "reconnecting",
/// which is true for the menu bar app but not for a command that exits right after printing.
func cliText(_ code: String) -> String {
    let short: [String: [String: String]] = [
        "timeout": ["en": "Codex did not answer in time.", "zh-Hant": "Codex 未在時限內回應。", "zh-Hans": "Codex 未在时限内响应。"],
        "disconnected": ["en": "Codex disconnected.", "zh-Hant": "Codex 連線中斷。", "zh-Hans": "Codex 连接中断。"],
        "serviceStopped": ["en": "Codex service stopped.", "zh-Hant": "Codex 服務已停止。", "zh-Hans": "Codex 服务已停止。"]
    ]
    if let table = short[code] { return table[l.code] ?? table["en"] ?? code }
    return l.text(code)
}

/// The Codex account of the last successful fetch, for the usage history (hashed there).
var lastCodexAccount: String?

func fetchCodexWindows(timeout: Double = 30) -> (windows: [WindowItem], error: String?) {
    let session = watchSession ?? CodexSession(keepAlive: false)
    session.windows = nil; session.failure = nil; session.accountId = nil
    session.client.refresh()
    let deadline = Date().addingTimeInterval(timeout)
    var lastKick = Date()
    while session.windows == nil && Date() < deadline {
        if session.failure == "clientMissing" || session.failure == "clientUnusable" { break }
        // A long-lived session may have returned the previous cycle while its token read was still in flight; if
        // that read never completed, the client is idle and ignores nothing now, so ask again every few seconds.
        if watchSession != nil, Date().timeIntervalSince(lastKick) >= 2 {
            let d = session.client.diagnostics
            if !d.requestInFlight && !d.connected { session.client.refresh(); lastKick = Date() }
        }
        _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
    }
    if watchSession == nil { session.client.stop() }
    if let windows = session.windows { lastCodexAccount = session.accountId; return (windows, nil) }
    return ([], session.failure ?? "timeout")
}

/// Claude quota: only what Claude Code's own status line wrote (see `ClaudeStatusLine`). No login or token is read.
func fetchClaudeWindows() -> (windows: [WindowItem], error: String?, updatedAt: Double?) {
    guard let reading = ClaudeStatusLine.latest() else { return ([], nil, nil) }
    // Expired or too old windows are unknown: never shown as current, shared or routed on (see ClaudeStatusLine.currentWindows).
    let windows = ClaudeStatusLine.currentWindows(reading, now: Date().timeIntervalSince1970)
    return (windows, nil, windows.isEmpty ? nil : reading.updatedAt)
}

/// The supplementary Claude numbers from the Claude desktop app's own file (see `ClaudeDesktopUsage`). Estimates only: they are returned
/// separately from the exact windows, so the router, alerts and `share` never see them. Local logs are read only while the agent-log
/// setting is on.
let desktopEstimator = ClaudeDesktopEstimator(configuration: .init(logSources: nil))
/// The estimator's switches follow the settings of the moment: `config claude-desktop`, `config agent-logs` and the folders chosen by hand.
func desktopConfiguration() -> ClaudeDesktopEstimator.Configuration {
    let settings = loadSettings()
    let sources = settings.agentLogsEnabled
        ? AgentLogScanner.defaultSources(home: Portable.userHome(), overrides: settings.agentOverrides).filter { $0.provider == "claude" } : nil
    return .init(enabled: settings.claudeDesktopEnabled, logSources: sources)
}
func fetchClaudeEstimate() -> ClaudeDesktopUsage.Result? {
    desktopEstimator.configuration = desktopConfiguration()
    return desktopEstimator.current(status: ClaudeStatusLine.latest(), now: Date().timeIntervalSince1970)
}

var modelTracker = AgentModelTracker()
var speedSamples: [OutputSpeedSample] = []

/// Per-agent output speed: output tokens (with reasoning) over model-call time. A lower bound on decode tok/s.
func speedText() -> [String] {
    Dictionary(grouping: speedSamples, by: \.provider).sorted { $0.key < $1.key }.compactMap { provider, samples in
        guard let s = OutputSpeedSummary(samples) else { return nil }
        return "\(providerName(provider)) ≈\(l.number(s.tokensPerSecond, decimals: 0)) tok/s (median \(l.number(s.medianTokensPerSecond, decimals: 0)), \(s.calls) calls)"
    }
}

/// Log reading state kept across refreshes. A one-shot command reads once; `watch` keeps the scanner and ledger, so
/// every refresh after the first reads only the bytes appended since the last one.
final class TokenState {
    lazy var scanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: Portable.userHome(), overrides: loadSettings().agentOverrides))
    var ledger = AgentTokenLedger()
    var samples: [OutputSpeedSample] = []
    /// Events the scanner returned since the usage history last took them (see `recordHistory`).
    var pendingEvents: [AgentTokenEvent] = []
}
var tokenState = TokenState()

func tokenSummary(hours: Double) -> [String: TokenBreakdown] {
    let settings = loadSettings()
    let now = Date().timeIntervalSince1970, since = now - hours * 3600
    // Local model usage (Ollama, LM Studio, llama.cpp, oMLX) comes from the event file the meter writes; see docs/local-llm.md.
    if settings.localModels.isEnabled {
        for event in LocalLLMLog(url: LocalLLMLog.defaultURL(stateDirectory: stateDirectory)).events(since: since) { tokenState.ledger.add(event.tokenEvent) }
    }
    guard settings.agentLogsEnabled else {
        modelTracker = AgentModelTracker(); speedSamples = []
        let keep = tokenState.ledger
        tokenState = TokenState(); tokenState.ledger = keep
        return tokenState.ledger.summary(since: since, now: now)
    }
    let localRule = settings.localLLM
    for event in tokenState.scanner.scan(windowStart: since, now: now) where !LocalLLMIntegration.skipsAgentEvent(event, settings: localRule) {
        tokenState.ledger.add(event); tokenState.pendingEvents.append(event)
    }
    AgentScanHealth.record(tokenState.scanner.lastSourceReports, by: "cli", now: now, window: hours * 3600, directory: stateDirectory)
    tokenState.ledger.prune(now: now)
    for model in tokenState.scanner.lastModelEvents { modelTracker.observe(model) }
    tokenState.samples = (tokenState.samples + tokenState.scanner.lastSpeedSamples).filter { $0.timestamp >= since }
    speedSamples = tokenState.samples
    return tokenState.ledger.summary(since: since, now: now)
}

/// The logs of the last `hours` read afresh and grouped (`stats --by`).
func breakdownRows(_ grouping: UsageBreakdown.Grouping, hours: Double) -> (rows: [UsageBreakdown.Row], incomplete: [AgentLogScanner.SourceReport]) {
    var incomplete: [AgentLogScanner.SourceReport] = []
    let settings = loadSettings()
    let now = Date().timeIntervalSince1970, since = now - hours * 3600
    var events: [AgentTokenEvent] = []
    if settings.localModels.isEnabled {
        events += LocalLLMLog(url: LocalLLMLog.defaultURL(stateDirectory: stateDirectory)).events(since: since).map(\.tokenEvent)
    }
    if settings.agentLogsEnabled {
        let scanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: Portable.userHome(), overrides: settings.agentOverrides))
        events += scanner.scan(windowStart: since, now: now).filter { !LocalLLMIntegration.skipsAgentEvent($0, settings: settings.localLLM) }
        incomplete = UsageBreakdown.incompleteSources(scanner.lastSourceReports)
        // The warning sends the reader to `quotapilot doctor`, which shows the recorded result.
        AgentScanHealth.record(scanner.lastSourceReports, by: "cli", now: now, window: hours * 3600, directory: stateDirectory)
        for source in scanner.sources where source.provider == "claude" && grouping != .day { events = UsageBreakdown.resolvingClaudeProjects(events, root: source.root) }
    }
    return (UsageBreakdown.rows(events, by: grouping, since: since, until: now), incomplete)
}

/// Cost, cache and share statistics for the same window as `tokenSummary` (call that first).
func usageReport(hours: Double) -> UsageReport {
    let now = Date().timeIntervalSince1970
    return UsageReport(tokenState.ledger.statsInput(since: now - hours * 3600, now: now))
}

func reportJSON(_ report: UsageReport) -> [String: Any] {
    func line(_ l: UsageReport.Line) -> [String: Any] {
        ["id": l.id, "provider": l.provider, "model": l.model ?? NSNull(), "tokens": breakdownJSON(l.usage), "calls": l.calls,
         "priceStatus": l.status.rawValue, "costUSD": l.costUSD ?? NSNull(), "unpricedTokens": l.unpricedTokens, "share": l.share]
    }
    return ["equivalentApiCostUSD": report.costUSD, "unpricedTokens": report.unpricedTokens, "localTokens": report.localTokens,
            "calls": report.calls, "activeMinutes": report.activeMinutes, "activeMinutesIsApproximate": true,
            "cacheHitRate": report.cacheHitRate ?? NSNull(), "cacheSavingsUSD": report.cacheSavingsUSD,
            "categoryShares": Dictionary(uniqueKeysWithValues: report.categories.map { ($0.kind.rawValue, ["tokens": $0.tokens, "share": $0.share]) }),
            "byProvider": report.providers.map(line), "byModel": report.models.map(line),
            "note": "List-price equivalent for models with a known price; a subscription does not pay this.",
            "pricesChecked": ModelPrices.lastChecked, "pricesChanged": ModelPrices.lastChanged]
}

func reportText(_ report: UsageReport) -> [String] {
    guard report.total.total > 0 else { return [] }
    var lines = ["≈ \(l.usd(report.costUSD)) equivalent API price (list price; subscription users don't pay this)"
                 + (report.hasUnpriced ? " + \(l.compact(report.unpricedTokens)) tokens not priced" : "")]
    lines.append(l.priceTableDates)
    lines.append("\(l.compact(Double(report.calls))) calls · active ≈ \(l.activeTime(minutes: report.activeMinutes)) (approx.: 5-minute slots with any call)")
    if let rate = report.cacheHitRate {
        lines.append("Cache hit rate \(l.percent(rate))" + (report.cacheSavingsUSD > 0 ? " · saves ≈ \(l.usd(report.cacheSavingsUSD)) versus no cache" : ""))
    }
    lines.append("Where the tokens went: " + report.categories.map { "\(l.categoryName($0.kind)) \(l.percent($0.share))" }.joined(separator: " · "))
    let agentNames = report.providers.map { ($0.provider == "local" ? "Local" : providerName($0.provider)) + ($0.hasUnpriced ? " +" : "") }
    let modelNames = report.models.map { l.modelName($0) + ($0.provider == "local" ? "" : " (" + providerName($0.provider) + ")") }
    let nameWidth = TextColumn.width(agentNames + modelNames, minimum: 34)
    func text(_ line: UsageReport.Line, _ name: String) -> String {
        "  " + TextColumn.pad(name, to: nameWidth) + l.percent(line.share).padding(toLength: 6, withPad: " ", startingAt: 0)
            + l.costText(line).padding(toLength: 11, withPad: " ", startingAt: 0) + "\(line.calls) calls"
    }
    lines.append("By agent")
    for (line, name) in zip(report.providers, agentNames) { lines.append(text(line, name)) }
    lines.append("By model")
    for (line, name) in zip(report.models, modelNames) { lines.append(text(line, name)) }
    return lines
}

// MARK: Formatting

let l = L10n(.english)
func providerName(_ id: String) -> String {
    AgentCatalog.displayName(id)
}
func shortWindow(_ minutes: Int?) -> String {
    guard let m = minutes, m > 0 else { return "?" }
    if m == 10080 { return "wk" }
    if m % 1440 == 0 { return "\(m / 1440)d" }
    if m % 60 == 0 { return "\(m / 60)h" }
    return "\(m)m"
}
func shortCountdown(_ reset: Double?, now: Double) -> String {
    guard let reset, reset > now else { return "" }
    let s = Int(reset - now)
    if s >= 86400 { return "↻\(s / 86400)d\(s % 86400 / 3600)h" }
    if s >= 3600 { return "↻\(s / 3600)h\(s % 3600 / 60)m" }
    return "↻\(max(1, s / 60))m"
}
func breakdownText(_ b: TokenBreakdown) -> String {
    "input \(l.compact(b.input)) · cache read \(l.compact(b.cacheRead)) · cache write \(l.compact(b.cacheWrite)) · output \(l.compact(b.output))"
        + (b.reasoning > 0 ? " (reasoning \(l.compact(b.reasoning)))" : "")
}
func breakdownJSON(_ b: TokenBreakdown) -> [String: Double] {
    ["input": b.input, "cacheRead": b.cacheRead, "cacheWrite": b.cacheWrite, "output": b.output, "reasoning": b.reasoning, "total": b.total]
}
func printJSON(_ object: Any) {
    guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { fail("Could not encode JSON") }
    print(String(decoding: data, as: UTF8.self))
}

struct Snapshot {
    let windows: [WindowItem]
    let errors: [String: String]
    /// When Claude Code's status line last wrote a reading; nil when it never did.
    let claudeUpdatedAt: Double?
    /// What to tell the person about Claude Code's status line (`ClaudeStatusAdvice`).
    let claudeState: ClaudeStatusAdvice.State
    /// Approximate Claude numbers that include Claude desktop app usage; display only, never routed on (`ClaudeDesktopUsage`).
    let claudeEstimate: ClaudeDesktopUsage.Result?
    let tokens: [String: TokenBreakdown]
    let tokenHours: Double
    let settings: WidgetSettings
    let now: Double
    /// The hashed Codex account of this poll (the one the history records), so a client can tell an account switch from a reset; nil when unknown.
    var codexAccount: String? = nil
}

/// `moodOnly` skips what only the full status needs: the Claude desktop estimate (a walk of the agent folders, minutes on a big home), the
/// Claude status-line advice and the tokens. History is still recorded.
func collect(tokenHours: Double, includeTokens: Bool = true, moodOnly: Bool = false) -> Snapshot {
    let settings = loadSettings()
    var errors: [String: String] = [:]
    let codex = fetchCodexWindows()
    if let error = codex.error { errors["codex"] = error }
    let claude = fetchClaudeWindows()
    // Antigravity and Grok Build (id `cursor`) windows come from their status-line bridges, and only while "Import other agents' usage" is on (as on macOS).
    let imported = settings.options.bridges ? BridgeSnapshots.windows(now: Date().timeIntervalSince1970).flatMap(\.windows) : []
    var snapshot = Snapshot(windows: codex.windows + claude.windows + imported, errors: errors, claudeUpdatedAt: claude.updatedAt,
                            claudeState: moodOnly ? .notInstalled : AgentDetectionCLI.claudeState(hasReading: claude.updatedAt != nil, settings: settings, now: Date().timeIntervalSince1970),
                            claudeEstimate: moodOnly ? nil : fetchClaudeEstimate(),
                            tokens: includeTokens ? tokenSummary(hours: tokenHours) : [:], tokenHours: tokenHours,
                            settings: settings, now: Date().timeIntervalSince1970)
    // Only a short prefix of the hash leaves the process: enough to see that the account changed.
    snapshot.codexAccount = codex.windows.isEmpty ? nil : lastCodexAccount.map { String($0.prefix(16)) }
    // Every status, watch cycle and tray poll (the Windows/Linux tray runs `status --json`) adds to the usage history.
    recordHistory(codexWindows: codex.windows, now: snapshot.now)
    return snapshot
}

var lastHistoryResult = HistoryRecordResult()

/// Adds the quota windows and token events of this poll to the local usage history (docs/usage-history.md). Never fails a command.
@discardableResult
func recordHistory(codexWindows: [WindowItem], now: Double) -> HistoryRecordResult {
    let events = tokenState.pendingEvents
    tokenState.pendingEvents = []
    var quota = HistoryQuotaObservation.from(codexWindows, time: now, account: lastCodexAccount)
    quota += HistoryQuotaObservation.fromBridges(directory: stateDirectory.appendingPathComponent("providers", isDirectory: true), now: now)
    // The Claude desktop app's anchors, tagged as estimates in the history (never mixed into the exact windows).
    quota += ClaudeDesktopUsage.historyObservations(desktopEstimator.lastAnchors.filter { $0.time >= now - historyRetentionSeconds }, now: now)
    // Codex token events are recorded under the account this poll confirmed (none when the poll read no Codex window).
    lastHistoryResult = UsageHistoryRecorder.record(quota: quota, tokenEvents: events, tokenAccount: codexWindows.isEmpty ? nil : lastCodexAccount,
                                                    now: now, files: UsageHistoryFiles(directory: stateDirectory),
                                                    lockTimeout: UsageHistoryRecorder.interactiveLockTimeout)
    return lastHistoryResult
}

enum AgentDetectionCLI {
    static var claudeInstalled: Bool {
        FileManager.default.fileExists(atPath: Portable.userHome().appendingPathComponent(".claude").path)
    }

    private static var recentSessionsCache: (at: Double, recent: Bool)?

    /// The state of Claude Code's status line on this computer. Reads file times of the session folder (kept for five minutes) and the
    /// `statusLine` field of Claude Code's settings file, nothing else.
    static func claudeState(hasReading: Bool, settings: WidgetSettings, now: Double) -> ClaudeStatusAdvice.State {
        let home = Portable.userHome().path
        let data = AgentLocator.claudeData(environment: ProcessInfo.processInfo.environment, home: home, overrides: settings.agentOverrides, countLimit: 1)
        guard let folder = data.chosen, folder.exists else { return .notInstalled }
        if hasReading { return .connected }
        if recentSessionsCache == nil || now - recentSessionsCache!.at > 300 {
            recentSessionsCache = (now, ClaudeStatusAdvice.hasRecentSessions(root: data.root, now: now))
        }
        let slot = ClaudeStatusAdvice.slot(settingsJSON: try? Data(contentsOf: URL(fileURLWithPath: folder.path).appendingPathComponent("settings.json")))
        return ClaudeStatusAdvice.state(installed: true, recentSessions: recentSessionsCache!.recent, slot: slot, hasReading: false)
    }

    /// The line `quotapilot status` prints for each state (see `ClaudeStatusAdvice.statusLine`).
    static func claudeLine(_ state: ClaudeStatusAdvice.State, hasEstimate: Bool) -> String? {
        ClaudeStatusAdvice.statusLine(for: state, hasEstimate: hasEstimate)
    }
}

func groups(_ windows: [WindowItem], settings: WidgetSettings, now: Double) -> [[WindowItem]] {
    var order: [String] = [], map: [String: [WindowItem]] = [:]
    for item in windows {
        let key = String(item.id.split(separator: ":").first ?? "")
        if map[key] == nil { order.append(key) }
        map[key, default: []].append(item)
    }
    var sorted = order.compactMap { map[$0]?.sorted { ($0.window.windowDurationMins ?? .max) < ($1.window.windowDurationMins ?? .max) } }
    // "Windows per agent: Tightest only" keeps the one window of each agent that is closest to running out.
    if settings.windowsPerAgentMode == .tightest {
        sorted = sorted.compactMap { group in QuotaWindowSelection.tightest(group, isStale: { $0.isBridgeStale(now: now) }).map { [$0] } }
    }
    return sortQuotaGroups(sorted, sort: settings.quotaSort ?? .detected, pinned: settings.pinnedProviders ?? [], now: now)
}

/// Detected agents without quota windows: installed (stable, no log lookback involved), logged tokens, or having windows.
/// Such agents are routable only when named by a rule or "first". Same rule as the macOS app.
func routerKnown(_ snapshot: Snapshot) -> Set<String> {
    Set(snapshot.tokens.keys).union(snapshot.windows.map { AgentRouter.agentID(windowID: $0.id) })
        .union(AgentCatalog.installedAgents(home: Portable.userHome().path))
}

func routerObject(_ snapshot: Snapshot) -> [String: Any] {
    let preference = snapshot.settings.routerPreference
    let rules = snapshot.settings.taskAssignments
    let known = routerKnown(snapshot)
    let decision = AgentRouter.decide(preference: preference, items: snapshot.windows, now: snapshot.now)
    let routable = AgentRouter.routableAgents(items: snapshot.windows, otherDetected: known)
    var byTask: [String: Any] = [:]
    for kind in TaskKind.allCases {
        let pick = AgentRouter.assign(kind, rules: rules, preference: preference, items: snapshot.windows, now: snapshot.now, known: known)
        byTask[kind.rawValue] = ["agent": pick.agent ?? NSNull(), "reason": pick.reason, "rule": rules[kind] ?? "auto"] as [String: Any]
    }
    return ["mode": preference.raw, "preference": preference.raw, "agent": decision.agent ?? NSNull(), "reason": decision.reason, "byTask": byTask,
            "minimumHeadroom": AgentRouter.minimumHeadroom,
            "routable": routable.map { ["id": $0.id, "name": $0.name, "detected": $0.detected, "hasQuota": $0.hasQuota] as [String: Any] },
            "agents": decision.agents.map { ["provider": $0.provider, "headroom": $0.headroom, "limitingWindow": $0.limitingWindow ?? NSNull(), "resetsAt": $0.resetsAt ?? NSNull()] as [String: Any] }]
}

// MARK: API usage (admin keys, off by default)

let apiUsageService = ApiUsageService(store: SecretStores.platform(), http: OfficialHostHTTP())
let apiUsageCache = ApiUsageCache(directory: stateDirectory)

/// `status --json`: numbers only, never a key; only when the person turned the feature on.
func apiUsageObject(_ settings: WidgetSettings) -> [String: Any]? {
    ApiUsageStatus.object(enabled: settings.apiUsageEnabled, cache: apiUsageCache, service: apiUsageService)
}

/// Reads the key from standard input. At a terminal the typed characters are not echoed.
func readSecretFromStandardInput() -> String {
    #if !os(Windows)
    var saved = termios()
    let isTerminal = isatty(0) != 0 && tcgetattr(0, &saved) == 0
    if isTerminal {
        var quiet = saved
        quiet.c_lflag &= ~tcflag_t(ECHO)
        tcsetattr(0, TCSANOW, &quiet)
        FileHandle.standardError.write(Data("Paste the key, then press Return (nothing is shown): ".utf8))
    }
    defer { if isTerminal { tcsetattr(0, TCSANOW, &saved); FileHandle.standardError.write(Data("\n".utf8)) } }
    if isTerminal { return readLine(strippingNewline: true) ?? "" }
    #endif
    return String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
}

func apiUsageCommand(_ args: [String], settings: WidgetSettings) -> Never {
    func provider(_ name: String?) -> ApiUsageProvider {
        guard let name, let p = ApiUsageProvider(rawValue: name.lowercased()) else { fail("Choose a provider: openai or anthropic.", code: 2) }
        return p
    }
    switch args.first {
    case "key":
        switch args.dropFirst().first {
        case "set":
            let p = provider(args.dropFirst(2).first)
            // A key on the command line would end up in shell history and process lists.
            guard args.count == 4, args[3] == "--stdin" else { fail("Give the key on standard input: quotapilot api-usage key set \(p.rawValue) --stdin  (a key is never accepted as an argument).", code: 2) }
            let input = readSecretFromStandardInput()
            switch apiUsageService.setKey(input, for: p) {
            case .stored: print("\(p.displayName) key stored in the system secret store (\(apiUsageService.maskedKey(for: p) ?? "")).")
            case .invalid: fail("That does not look like an API key (20 to 400 visible characters, no spaces). Nothing was stored.", code: 2)
            case .storeUnavailable: fail("No system secret store is available on this computer (macOS Keychain, Windows Credential Manager, or secret-tool on Linux), so the key was not stored.", code: 3)
            case .failed: fail("The system secret store refused the key. Nothing was stored.", code: 3)
            }
            exit(0)
        case "delete":
            let p = provider(args.dropFirst(2).first)
            let removed = apiUsageService.deleteKey(for: p)
            apiUsageCache.remove(provider: p)
            guard removed else { fail("The system secret store did not remove the \(p.displayName) key. Remove it there by hand (service quotapilot, account api-usage-\(p.rawValue)); its numbers were cleared.", code: 3) }
            print("\(p.displayName) key deleted."); exit(0)
        default:
            let rows = ApiUsageProvider.allCases.map { p -> [String: Any] in
                ["id": p.rawValue, "name": p.displayName, "hasKey": apiUsageService.hasKey(for: p), "masked": apiUsageService.maskedKey(for: p) ?? NSNull()]
            }
            let object: [String: Any] = ["enabled": settings.apiUsageEnabled, "storeAvailable": apiUsageService.store.isAvailable, "providers": rows]
            if wantsJSON { printJSON(object) } else {
                print("API usage: " + (settings.apiUsageEnabled ? "on" : "off") + " · secret store: " + (apiUsageService.store.isAvailable ? "available" : "NOT available (keys are refused)"))
                for p in ApiUsageProvider.allCases { print("  \(p.displayName): " + (apiUsageService.maskedKey(for: p) ?? "no key")) }
            }
            exit(0)
        }
    default:
        guard settings.apiUsageEnabled else {
            print("API usage is off. It reads usage and cost with an organization admin key, which is high-privilege (neither provider offers a read-only admin key): create a separate admin key that only Coderation uses and that you can revoke.\nTurn it on with: quotapilot config api-usage on")
            exit(0)
        }
        let summaries = apiUsageCache.refresh(service: apiUsageService, force: args.contains("--refresh"))
        if wantsJSON { printJSON(["enabled": true, "providers": summaries.map { $0.jsonObject() }]) }
        else if summaries.isEmpty { print("No key stored. Add one with: quotapilot api-usage key set <openai|anthropic> --stdin") }
        else { for s in summaries { print(s.line()) } }
        exit(0)
    }
}

// MARK: DeepSeek balance (official balance API only; the key is kept in the system secret store)

let deepSeekService = DeepSeekService(store: SecretStores.deepSeek(), http: OfficialHostHTTP())

func deepSeekCommand(_ args: [String]) -> Never {
    guard args.first == "key" else { fail("usage: quotapilot deepseek key <set --stdin | delete | status [--json]>", code: 2) }
    switch args.dropFirst().first {
    case "set":
        guard args.count == 3, args[2] == "--stdin" else { fail("Give the key on standard input: quotapilot deepseek key set --stdin  (a key is never accepted as an argument).", code: 2) }
        switch deepSeekService.setKey(readSecretFromStandardInput()) {
        case .stored: AppLog.shared.info("deepseek.key.stored"); print("DeepSeek key stored in the system secret store (\(deepSeekService.maskedKey ?? "")).")
        case .invalid: fail("That does not look like an API key (20 to 400 visible characters, no spaces). Nothing was stored.", code: 2)
        case .storeUnavailable: fail("No system secret store is available on this computer (macOS Keychain, Windows Credential Manager, or secret-tool on Linux), so the key was not stored.", code: 3)
        case .failed: fail("The system secret store refused the key. Nothing was stored.", code: 3)
        }
        exit(0)
    case "delete":
        let removed = deepSeekService.deleteKey()
        _ = deepSeekService.current(cacheDirectory: stateDirectory)   // no key left: removes the cached balance
        AppLog.shared.info("deepseek.key.deleted", ["ok": String(removed)])
        guard removed else { fail("The system secret store did not remove the DeepSeek key. Remove it there by hand (target QuotaPilot/deepseek).", code: 3) }
        print("DeepSeek key deleted."); exit(0)
    default:
        let reading = deepSeekService.hasKey ? deepSeekService.current(cacheDirectory: stateDirectory, force: args.contains("--refresh")) : nil
        let object = DeepSeekService.jsonObject(reading, store: deepSeekService.store)
        if wantsJSON { printJSON(object) } else {
            print("DeepSeek: " + (deepSeekService.maskedKey ?? "no key") + " · secret store: " + (deepSeekService.store.isAvailable ? "available" : "NOT available"))
            for b in reading?.balances ?? [] { print("  balance \(b.total) \(b.currency)") }
            if let e = reading?.error { print("  error: \(e)") }
        }
        exit(0)
    }
}

/// `status --json` -> `claudeEstimate`: null when there is none. Every value here is an estimate; `windows` never contains it.
func estimateObject(_ estimate: ClaudeDesktopUsage.Result?) -> Any {
    guard let estimate else { return NSNull() }
    return ["estimate": true, "source": ClaudeDesktopUsage.sourceTag, "asOf": estimate.asOf, "note": "includes Claude desktop app usage",
            "windows": estimate.readings.map { r -> [String: Any] in
                ["id": r.id, "name": r.name, "usedPercent": r.usedPercent, "windowDurationMins": r.windowDurationMins, "kind": r.kind.rawValue,
                 "anchorPercent": r.anchorPercent, "anchorAt": r.anchorAt]
            }] as [String: Any]
}

func companionState(_ snapshot: Snapshot) -> CompanionState {
    // The card's rule: ticked windows choose their agent, and the windows-per-agent mode applies. The CLI has no selected window.
    Companion.state(items: snapshot.windows, ticked: snapshot.settings.options.windowIDs, mode: snapshot.settings.windowsPerAgentMode, now: snapshot.now)
}

func statusObject(_ snapshot: Snapshot) -> [String: Any] {
    let total = snapshot.tokens.values.reduce(into: TokenBreakdown()) { $0.add($1) }
    return [
        "version": version, "generatedAt": snapshot.now, "errors": snapshot.errors,
        // How the person wants quota shown (used or remaining). The numbers below stay as read (used percent); clients choose what to draw.
        "quotaDisplay": snapshot.settings.quotaDisplayMode.rawValue,
        // "Windows per agent" (all or tightest): which of an agent's windows the card shows. `windows` always lists every window.
        "windowsPerAgent": snapshot.settings.windowsPerAgentMode.rawValue,
        // The quota companion's mood (additive). A one-shot command has not watched a reset happen, so it passes none; the app does.
        "companion": Companion.jsonObject(companionState(snapshot)),
        // A hash of the Codex account (never the id): lets the tray tell an account switch from a quota reset. Null when unknown.
        "codexAccount": snapshot.codexAccount ?? NSNull(),
        "windows": snapshot.windows.map { item -> [String: Any] in
            ["id": Companion.publicWindowID(item.id), "name": Companion.publicWindowName(item), "planType": PlanCatalog.recognizedID(provider: item.id.split(separator: ":").first.map(String.init), raw: item.planType) ?? NSNull(), "planName": PlanCatalog.displayName(provider: item.id.split(separator: ":").first.map(String.init), raw: item.planType) ?? NSNull(), "usedPercent": item.window.validUsedPercent ?? NSNull(),
             "windowDurationMins": item.window.windowDurationMins ?? NSNull(), "resetsAt": item.window.resetsAt ?? NSNull(),
             "limitReached": item.limitReached, "remainingAmount": item.window.validRemainingAmount ?? NSNull(),
             "observedAt": item.observedAt ?? NSNull(), "stale": item.isBridgeStale(now: snapshot.now) || !item.bridgeRoutingVerified]
        },
        "claude": ["source": "Claude Code status line", "updatedAt": snapshot.claudeUpdatedAt ?? NSNull(),
                   "stale": snapshot.claudeUpdatedAt.map { snapshot.now - $0 > ClaudeStatusLine.freshFor } ?? NSNull(),
                   "state": snapshot.claudeState.rawValue,
                   "hint": snapshot.claudeState == .available ? "connect the Claude Code status line" : NSNull()] as [String: Any],
        "claudeEstimate": estimateObject(snapshot.claudeEstimate),
        "tokens": ["hours": snapshot.tokenHours, "total": breakdownJSON(total), "known": TokenTotalDisplay.isKnown(total.total), "providers": snapshot.tokens.mapValues(breakdownJSON)] as [String: Any],
        "router": routerObject(snapshot),
        // Per-model budget of the Codex windows (`quotapilot budget --json`, schema quotapilot.budget/1): an estimate from the recorded history, additive.
        // It must belong to the live account: windows recorded for another account are dropped, and an unknown live account gives none.
        "budget": BudgetReport.statusBlock(files: UsageHistoryFiles(directory: stateDirectory), now: snapshot.now,
                                           scope: .live(snapshot.codexAccount == nil ? nil : lastCodexAccount), live: LiveWindowReading.from(snapshot.windows)),
        "apiUsage": apiUsageObject(snapshot.settings) ?? NSNull(),
        "deepSeek": deepSeekService.hasKey ? DeepSeekService.jsonObject(deepSeekService.current(cacheDirectory: stateDirectory), store: deepSeekService.store) as Any : NSNull(),
        "models": Dictionary(uniqueKeysWithValues: modelTracker.current.map { ($0.key, ["model": ModelIdentity.outputName($0.value.model), "effort": ModelIdentity.outputEffort($0.value.effort) ?? NSNull(), "at": $0.value.at] as [String: Any]) }),
        "reroutes": modelTracker.reroutes.map { ["provider": Companion.agentName(windowID: $0.provider + ":x").lowercased(), "at": $0.timestamp, "from": $0.fromModel.map { ModelIdentity.outputName($0) } ?? NSNull(), "to": ModelIdentity.outputName($0.model), "reason": ModelIdentity.outputReason($0.reason) ?? NSNull()] as [String: Any] }
    ]
}

func renderText(_ snapshot: Snapshot) -> String {
    var lines: [String] = []
    let formatter = DateFormatter(); formatter.dateFormat = "yyyy-MM-dd HH:mm"
    lines.append("Coderation · " + formatter.string(from: Date(timeIntervalSince1970: snapshot.now)))
    let shown = groups(snapshot.windows, settings: snapshot.settings, now: snapshot.now)
    let nameWidth = TextColumn.width(shown.map { $0.first?.name ?? "" }, minimum: 8)
    for group in shown {
        let name = TextColumn.pad(group.first?.name ?? "", to: nameWidth)
        lines.append(name + group.map { item in
            let value = item.valueText(l, display: snapshot.settings.quotaDisplayMode, long: true) ?? "—"
            let stale = item.isBridgeStale(now: snapshot.now) || !item.bridgeRoutingVerified
            return shortWindow(item.window.windowDurationMins) + " " + value + " "
                + shortCountdown(item.window.resetsAt, now: snapshot.now) + (stale ? " (" + l.text("stale") + ")" : "")
        }.joined(separator: "  "))
    }
    if let updated = snapshot.claudeUpdatedAt {
        let when = DateFormatter(); when.dateFormat = "MM-dd HH:mm"
        let old = snapshot.now - updated > ClaudeStatusLine.freshFor
        lines.append("Claude: from the Claude Code status line, " + (old ? "stale, last update " : "updated ") + when.string(from: Date(timeIntervalSince1970: updated)))
    } else if let line = AgentDetectionCLI.claudeLine(snapshot.claudeState, hasEstimate: snapshot.claudeEstimate != nil) {
        lines.append(line)
    }
    if let estimate = snapshot.claudeEstimate {
        let when = DateFormatter(); when.dateFormat = "HH:mm"
        lines.append("Claude ≈ estimate (includes Claude desktop app usage, as of " + when.string(from: Date(timeIntervalSince1970: estimate.asOf)) + "): "
                     + estimate.readings.map { shortWindow($0.windowDurationMins) + " " + snapshot.settings.quotaDisplayMode.percentText(used: $0.usedPercent, l, estimate: true, long: true) }.joined(separator: "  "))
    }
    for (agent, error) in snapshot.errors.sorted(by: { $0.key < $1.key }) { lines.append(providerName(agent) + ": " + cliText(error)) }
    if !snapshot.tokens.isEmpty {
        let total = snapshot.tokens.values.reduce(into: TokenBreakdown()) { $0.add($1) }
        lines.append("Tokens (\(hoursLabel(snapshot.tokenHours))): " + l.compact(total.total) + " · ≈" + l.compact(total.total / snapshot.tokenHours) + "/h · "
                     + snapshot.tokens.sorted { $0.value.total > $1.value.total }.map { providerName($0.key) + " " + l.compact($0.value.total) }.joined(separator: " · "))
        lines.append("  " + breakdownText(total))
    }
    let speeds = speedText()
    if !speeds.isEmpty { lines.append("Output speed: " + speeds.joined(separator: " · ") + "  (output ÷ call time, decode lower bound)") }
    if !modelTracker.current.isEmpty {
        lines.append("Models: " + modelTracker.current.sorted { $0.key < $1.key }.map { provider, current in
            providerName(provider) + " " + ModelIdentity.outputName(current.model) + (ModelIdentity.outputEffort(current.effort).map { " (\($0))" } ?? "")
        }.joined(separator: " · "))
    }
    for reroute in modelTracker.reroutes.suffix(3) {
        let formatter = DateFormatter(); formatter.dateFormat = "MM-dd HH:mm"
        lines.append("⚠ Rerouted \(formatter.string(from: Date(timeIntervalSince1970: reroute.timestamp))): \(reroute.fromModel.map { ModelIdentity.outputName($0) } ?? "?") → \(ModelIdentity.outputName(reroute.model))" + (ModelIdentity.outputReason(reroute.reason).map { " (\($0))" } ?? ""))
    }
    let preference = snapshot.settings.routerPreference
    let known = routerKnown(snapshot)
    lines.append("Route (\(preference.raw)): " + TaskKind.allCases.map { kind in
        let pick = AgentRouter.assign(kind, rules: snapshot.settings.taskAssignments, preference: preference, items: snapshot.windows, now: snapshot.now, known: known)
        return kind.rawValue + "→" + (pick.agent ?? "none") + (pick.reason == "ruleLowQuota" ? "*" : "")
    }.joined(separator: "  ") + "   (* quota fallback)")
    lines += ApiUsageStatus.lines(enabled: snapshot.settings.apiUsageEnabled, cache: apiUsageCache, service: apiUsageService)
    return lines.joined(separator: "\n")
}

// MARK: Share (opt-in)

/// Kinds to share: `--only speed,quota` for this run, otherwise the app's "What to share" setting.
func shareKinds() -> Set<ShareCategory> {
    if let i = arguments.firstIndex(of: "--only"), i + 1 < arguments.count {
        let kinds = arguments[i + 1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let known = Set(kinds.compactMap(ShareCategory.init(rawValue:)))
        guard known.count == kinds.count, !known.isEmpty else {
            fail("--only takes a comma-separated list of: " + ShareCategory.allCases.map(\.rawValue).joined(separator: ", "), code: 2)
        }
        return known
    }
    return loadSettings().sharedCategories
}

/// Collects the anonymous numbers for `share`. Reads the same sources as `status`; sends nothing.
func shareReports(hours: Double) -> (reports: [[String: Any]], errors: [String: String]) {
    let settings = loadSettings()
    let now = Date().timeIntervalSince1970
    var errors: [String: String] = [:]
    let codex = fetchCodexWindows()
    if let error = codex.error { errors["codex"] = error }
    let claude = fetchClaudeWindows()
    let windows = (codex.windows + claude.windows).filter { ContributionReport.sharedProvider(windowID: $0.id) != nil }
    let starts = windows.compactMap { item -> Double? in
        guard let reset = item.window.resetsAt, let mins = item.window.windowDurationMins else { return nil }
        return reset - Double(mins) * 60
    }
    let earliest = min(now - hours * 3600, starts.min() ?? now)
    let scanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: Portable.userHome(), overrides: loadSettings().agentOverrides))
    let events = settings.agentLogsEnabled ? scanner.scan(windowStart: max(earliest, now - 8 * 86400), now: now) : []
    for model in scanner.lastModelEvents { modelTracker.observe(model) }
    let speed = scanner.lastSpeedSamples.filter { $0.timestamp >= now - hours * 3600 }
    // First-seen times of limits the menu bar app recorded (the CLI cannot see them itself).
    let seen = LimitSightings.load(from: LimitSightings.fileURL(in: stateDirectory))
    let uses = ContributionReport.windowUses(items: windows, now: now, tokensSince: { provider, start in
        events.filter { $0.provider == provider && $0.timestamp >= start }.reduce(into: TokenBreakdown()) { $0.add($1.usage) }
    }, model: { modelTracker.current[$0]?.model }, limitSince: { id, reset in
        reset.flatMap { LimitSightings.lookup(seen, windowID: id, resetsAt: $0) }
    })
    let kinds = shareKinds()
    // Local runs (opt-in): the speed of local models with a coarse description of this computer and the engine.
    var groups: [LocalRunGroup] = []
    var versions: [String: String] = [:]
    if kinds.contains(.localRuns), settings.localModels.isEnabled {
        groups = LocalRuns.groups(events: localLog.events(since: now - hours * 3600), settings: settings.localModels)
        if !groups.isEmpty { versions = LocalEngineName.detectVersions(settings: settings.localModels, backends: Set(groups.map { $0.backend })) }
    }
    return (ContributionReport.build(speed: speed, windows: uses, now: now, include: kinds, localRuns: groups, hardware: kinds.contains(.localRuns) ? HardwareInfo.current() : nil, engineVersions: versions), errors)
}

/// After a share, or for `quotapilot compare`: this computer's numbers next to the published community medians.
func printComparison(_ reports: [[String: Any]]) {
    guard let published = CommunityComparison.fetch() else { print("Could not load the community numbers right now."); return }
    let lines = CommunityComparison.compare(mine: reports, with: published)
    if lines.isEmpty {
        print("No community row for your models or plan yet: a row appears once \(published.minPeople) people share the same model or plan" +
              " (\(published.people) sharing in the last \(7) days).")
    } else {
        print("\nCompared with the community:")
        for line in lines { print("  " + CommunityComparison.describe(line)) }
    }
}

func describeReport(_ r: [String: Any]) -> String {
    func n(_ key: String) -> Double { (r[key] as? Double) ?? Double(r[key] as? Int ?? 0) }
    switch r["type"] as? String {
    case "speed":
        let calls = max(n("calls"), 1)
        return "speed   \(r["model"] ?? "?")" + ((r["effort"] as? String).map { " (\($0))" } ?? "")
            + ": \(l.number(n("outputTokens") / max(n("seconds"), 0.1), decimals: 1)) tok/s, \(l.compact(n("outputTokens") / calls)) output tokens/call"
            + " (\(l.number(n("reasoningTokens") / max(n("outputTokens"), 1) * 100, decimals: 0))% reasoning), \(Int(calls)) calls"
    case "quota":
        return "quota   \(r["provider"] ?? "?") \(r["plan"] ?? "?") \(r["window"] ?? "?"): \(l.number(n("percentUsed"), decimals: 1))% used, \(l.compact(n("tokensUsed"))) tokens"
    case "event":
        return "limit   \(r["provider"] ?? "?") \(r["plan"] ?? "?"): limit reached this hour"
    case "localrun":
        return LocalRuns.describe(r)
    default:
        return String(describing: r)
    }
}

func openURL(_ url: String) -> Bool {
    let process = Process()
    #if os(macOS)
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open"); process.arguments = [url]
    #elseif os(Windows)
    // Not cmd.exe: it would treat the "&" between query parameters as a command separator.
    process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\rundll32.exe"); process.arguments = ["url.dll,FileProtocolHandler", url]
    #else
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env"); process.arguments = ["xdg-open", url]
    #endif
    guard (try? process.run()) != nil else { return false }
    process.waitUntilExit()
    return process.terminationStatus == 0
}


// MARK: Local models (docs/local-llm.md)

let localLog = LocalLLMLog(url: LocalLLMLog.defaultURL(stateDirectory: stateDirectory))

/// Local model usage for the last `hours`, or nil when the feature is off or nothing was recorded.
func localReport(hours: Double) -> LocalLLMReport? {
    let settings = loadSettings().localModels
    guard settings.isEnabled else { return nil }
    let report = LocalLLMReport(events: localLog.events(since: Date().timeIntervalSince1970 - hours * 3600), reference: settings.referenceModel)
    return report.isEmpty ? nil : report
}

/// The events of the range and of the last 30 days, for the electricity figures.
func localEnergyEvents(hours: Double) -> (range: [LocalLLMEvent], month: [LocalLLMEvent]) {
    let now = Date().timeIntervalSince1970
    let month = localLog.events(since: now - 30 * 86400)
    return (month.filter { $0.t >= now - hours * 3600 }, month)
}

func localLineText(_ line: LocalLLMReport.Line) -> String {
    var parts = [line.requestsKnown ? "\(line.requests) requests" : "requests not reported",
                 "in \(l.compact(line.prompt)) · out \(l.compact(line.completion))"]
    if line.cached > 0 { parts.append("\(l.compact(line.cached)) cached") }
    if let speed = line.promptTokensPerSecond { parts.append("prompt \(l.number(speed, decimals: 0)) tok/s") }
    if let speed = line.generationTokensPerSecond { parts.append("generation \(l.number(speed, decimals: 0)) tok/s" + (line.proxyMeasuredSpeed ? " (proxy-measured)" : "")) }
    if line.activeSeconds >= 1 { parts.append("active " + l.activeTime(minutes: line.activeSeconds / 60)) }
    if line.unmetered > 0 { parts.append("\(line.unmetered) requests without token counts") }
    return "  " + (LocalLLMBackend(rawValue: line.backend)?.displayName ?? line.backend) + " · " + (line.model ?? "unknown model") + ": " + parts.joined(separator: " · ")
}

/// Number and currency formatting follow the system region (the text stays English).
let regional = L10n(.system)

/// Electricity cost of local runs: one line each for the range and the last 30 days, or a hint while no price is set.
func localEnergyLines(range events: [LocalLLMEvent], month: [LocalLLMEvent], reference: String?) -> [String] {
    let energy = loadSettings().localModels.energySettings
    guard energy.hasPrice else { return ["  Electricity: not set. Enter your price per kWh with `quotapilot local config electricity <price per kWh> [--currency CODE]` to see what these runs cost in power."] }
    let report = LocalEnergyReport(events: events, reference: reference, settings: energy)
    guard !report.isEmpty, let cost = report.cost else { return [] }
    var lines = ["  Electricity ≈ " + regional.money(cost, currency: report.currency) + " (\(l.inferenceTime(seconds: report.seconds)) of inference at \(l.number(report.watts, decimals: 0)) W = \(l.number(report.kWh, decimals: 3)) kWh)"]
    if let perMillion = report.costPerMillionTokens {
        var text = "  " + regional.money(perMillion, currency: report.currency) + " per 1M tokens of electricity"
        if let cloud = report.cloudCostPerMillionTokens { text += " (cloud on \(LocalLLMReference.resolve(reference).id): " + regional.money(cloud, currency: report.currency) + ")" }
        else { text += " (cloud: " + l.usd(report.cloudPerMillionTokensUSD ?? 0) + "; set `quotapilot local config rate <\(report.currency) per 1 USD>` to compare in one currency)" }
        lines.append(text)
    }
    let monthly = LocalEnergyReport(events: month, reference: reference, settings: energy)
    if let monthCost = monthly.cost, !monthly.isEmpty { lines.append("  Last 30 days ≈ " + regional.money(monthCost, currency: monthly.currency) + " of electricity") }
    lines.append("  Electricity adds up the measured time of every request, so requests that ran in parallel overstate the kWh.")
    if report.coverage < 0.95 { lines.append("  Only \(l.percent(report.coverage)) of the tokens have a measured time; the rest are not in the electricity figure.") }
    let hardware = HardwareInfo.current()
    if energy.watts == nil { lines.append("  Power is an estimate: \(l.number(report.watts, decimals: 0)) W is typical for \(DevicePower.estimate(for: hardware).basis); macOS cannot read real power without sudo. Change it with `quotapilot local config power <W>`.") }
    return lines
}

func localEnergyJSON(range events: [LocalLLMEvent], month: [LocalLLMEvent], reference: String?) -> [String: Any] {
    let energy = loadSettings().localModels.energySettings
    guard energy.hasPrice else { return ["configured": false, "note": "Set the electricity price with `quotapilot local config electricity <price per kWh>`."] }
    func object(_ report: LocalEnergyReport) -> [String: Any] {
        ["inferenceSeconds": report.seconds, "kWh": report.kWh, "cost": report.cost ?? NSNull(), "costPerMillionTokens": report.costPerMillionTokens ?? NSNull(),
         "cloudCostSameCurrency": report.cloudCost ?? NSNull(), "cloudCostPerMillionTokensSameCurrency": report.cloudCostPerMillionTokens ?? NSNull(),
         "cloudCostUSD": report.cloudCostUSD, "tokensMeasured": report.measuredTokens, "tokensTotal": report.totalTokens]
    }
    let range = LocalEnergyReport(events: events, reference: reference, settings: energy)
    return ["configured": true, "currency": range.currency, "pricePerKWh": energy.pricePerKWh ?? NSNull(), "watts": range.watts, "wattsIsEstimate": energy.watts == nil,
            "range": object(range), "last30Days": object(LocalEnergyReport(events: month, reference: reference, settings: energy)),
            "note": "Estimate: power is a typical value for this computer unless set; macOS cannot read real power without administrator rights."]
}

func localReportText(_ report: LocalLLMReport) -> [String] {
    var lines = ["Local models: \(report.requestsKnown ? "\(report.requests) requests · " : "")in \(l.compact(report.prompt)) · out \(l.compact(report.completion))"
                 + " · ≈ \(l.usd(report.costUSD)) if run on \(report.reference.id) (hypothetical: running locally costs nothing)"]
    lines += report.lines.map(localLineText)
    if report.unmetered > 0 { lines.append("  \(report.unmetered) requests had no token counts: enable stream_options.include_usage in the client.") }
    return lines
}

func localReportJSON(_ report: LocalLLMReport) -> [String: Any] {
    func line(_ x: LocalLLMReport.Line) -> [String: Any] {
        ["backend": x.backend, "model": x.model ?? NSNull(), "requests": x.requestsKnown ? x.requests as Any : NSNull(), "requestsWithoutTokenCounts": x.unmetered,
         "promptTokens": x.prompt, "cachedTokens": x.cached, "completionTokens": x.completion, "reasoningTokens": x.reasoning,
         "promptTokensPerSecond": x.promptTokensPerSecond ?? NSNull(), "generationTokensPerSecond": x.generationTokensPerSecond ?? NSNull(),
         "speedMeasuredByProxy": x.proxyMeasuredSpeed, "activeSeconds": x.activeSeconds, "hypotheticalCloudCostUSD": x.costUSD]
    }
    return ["referenceModel": report.reference.id, "hypotheticalCloudCostUSD": report.costUSD, "promptTokens": report.prompt, "cachedTokens": report.cached,
            "completionTokens": report.completion, "requests": report.requestsKnown ? report.requests as Any : NSNull(), "requestsWithoutTokenCounts": report.unmetered,
            "byModel": report.lines.map(line), "pricesChecked": ModelPrices.lastChecked, "pricesChanged": ModelPrices.lastChanged,
            "note": "Hypothetical: what the same tokens would cost on the reference cloud model. Running locally costs nothing."]
}

func pollStateText(_ state: LocalPollState) -> String {
    switch state {
    case .off: return "off"
    case .notRunning: return "not detected"
    case .metricsUnavailable: return "answers, but /metrics is unavailable (start llama-server with --metrics)"
    case .needsKey: return "needs the API key (QUOTAPILOT_OMLX_API_KEY)"
    case .unsupported: return "answers, but not with usage data"
    case .proxiedElsewhere: return "metered by a proxy running in another Coderation process"
    case .otherProcess: return "polled by another Coderation process (the app or `quotapilot local poll`)"
    case .ok(let port): return "reading usage from port \(port)"
    }
}

func runLocalCommand(_ rest: [String]) -> Never {
    var settings = loadSettings()
    func save(_ change: (inout LocalLLMSettings) -> Void) {
        var local = settings.localModels
        change(&local)
        if let problem = local.validate() { fail(problem) }
        settings.localModels = local
        saveCLISettings(settings)
    }
    func backend(_ name: String?) -> LocalLLMBackend {
        guard let name, let value = LocalLLMBackend(rawValue: name) else {
            fail("backend must be one of: " + LocalLLMBackend.allCases.map(\.rawValue).joined(separator: ", "), code: 2)
        }
        return value
    }
    func runLoopForever(_ stop: @escaping () -> Void) -> Never {
        #if !os(Windows)
        let queue = DispatchQueue(label: "quotapilot.local.signals")
        for number in [SIGINT, SIGTERM] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: queue)
            source.setEventHandler { stop(); exit(0) }
            source.resume()
            watchSignalSources.append(source)
        }
        #endif
        while true { RunLoop.main.run(until: Date().addingTimeInterval(3600)) }
    }
    if !LocalLLMLog.isSupported {
        if wantsJSON { printJSON(["supported": false, "message": LocalLLMLog.unsupportedMessage]) } else { print(LocalLLMLog.unsupportedMessage) }
        exit(["poll", "proxy"].contains(rest.first ?? "status") ? 1 : 0)
    }
    switch rest.first ?? "status" {
    case "status":
        let local = settings.localModels
        // Report only: no proxy is started and no lock is taken.
        let service = LocalLLMService(log: localLog)
        let probed = service.probe(settings: local)
        func pollText(_ b: LocalLLMBackend) -> String { local.isEnabled && b.hasPoller && !local.proxyEnabled(b) ? pollStateText(probed[b] ?? .off) : "off" }
        if wantsJSON {
            var backends: [String: Any] = [:]
            for b in LocalLLMBackend.allCases {
                backends[b.rawValue] = ["proxy": local.proxyEnabled(b), "proxyURL": local.proxyURL(b), "poll": pollText(b)]
            }
            printJSON(["enabled": local.isEnabled, "referenceModel": local.reference, "backends": backends])
        } else {
            print("Local models: " + (local.isEnabled ? "on" : "off (quotapilot local config on)") + " · reference cloud model: \(local.reference) (hypothetical cost)")
            for b in LocalLLMBackend.allCases {
                var text = b.displayName.padding(toLength: 10, withPad: " ", startingAt: 0)
                if b.hasPoller { text += "poll: " + pollText(b) + " · " }
                else { text += "needs the proxy · " }
                text += "proxy " + (local.proxyEnabled(b) ? "on \(local.proxyURL(b)) → \(local.upstreamHost(b)):\(local.upstreamPort(b))" : "off")
                print(text)
            }
        }
        exit(0)
    case "stats":
        let range = hours
        let events = localLog.events(since: Date().timeIntervalSince1970 - range * 3600)
        let report = LocalLLMReport(events: events, reference: settings.localModels.referenceModel)
        let month = localLog.events(since: Date().timeIntervalSince1970 - 30 * 86400)
        if wantsJSON {
            var json = localReportJSON(report)
            json["electricity"] = localEnergyJSON(range: events, month: month, reference: settings.localModels.referenceModel)
            printJSON(json)
        }
        else if report.isEmpty { print("No local model usage recorded in the last \(hoursLabel(range)). " + (settings.localModels.isEnabled ? "" : "Turn it on with `quotapilot local config on`.")) }
        else {
            for line in localReportText(report) { print(line) }
            for line in localEnergyLines(range: events, month: month, reference: settings.localModels.referenceModel) { print(line) }
            print(l.priceTableDates)
        }
        exit(0)
    case "hardware":
        let hardware = HardwareInfo.current()
        let estimate = DevicePower.estimate(for: hardware)
        let energy = settings.localModels.energySettings
        if wantsJSON {
            printJSON(["os": hardware.sharedOS.family, "osMajor": hardware.sharedOS.major, "cpu": hardware.cpuName ?? NSNull(), "chip": hardware.sharedChip ?? NSNull(),
                       "memoryGiB": hardware.memoryGiB, "memoryTier": hardware.sharedMemoryTier, "gpuCores": hardware.gpuCores ?? NSNull(),
                       "typicalWatts": estimate.watts, "wattsUsed": energy.resolvedWatts(hardware), "currency": energy.resolvedCurrency(), "pricePerKWh": energy.pricePerKWh ?? NSNull()])
        } else {
            print("This computer: " + (hardware.cpuName ?? "unknown CPU") + " · \(l.number(hardware.memoryGiB, decimals: 0)) GB memory" + (hardware.gpuCores.map { " · \($0) GPU cores" } ?? "") + " · " + hardware.os)
            print("Typical power under local inference: \(l.number(estimate.watts, decimals: 0)) W (estimate for \(estimate.basis); not measured)")
            print("Electricity: " + (energy.hasPrice ? "\(energy.pricePerKWh ?? 0) \(energy.resolvedCurrency()) per kWh, \(l.number(energy.resolvedWatts(hardware), decimals: 0)) W" : "price not set"))
        }
        exit(0)
    case "config":
        let args = Array(rest.dropFirst())
        switch args.first ?? "show" {
        case "on", "off": save { $0.enabled = args[0] == "on" }; print("local models = \(args[0])")
        case "reference":
            guard args.count == 2, ModelPrices.price(for: args[1]) != nil else {
                fail("usage: quotapilot local config reference <model id from the price table, e.g. \(LocalLLMReference.defaultModel)>", code: 2)
            }
            save { $0.referenceModel = args[1] }; print("reference = \(args[1])")
        case "electricity":
            // `electricity 0.25 [--currency EUR]` sets the price per kWh; `electricity clear` removes it.
            guard args.count >= 2 else { fail("usage: quotapilot local config electricity <price per kWh | clear> [--currency CODE]", code: 2) }
            if args[1] == "clear" { save { $0.energySettings.pricePerKWh = nil }; print("electricity price cleared"); break }
            guard let price = Double(args[1].replacingOccurrences(of: ",", with: ".")), price > 0, EnergySettings.validate(price: price) == nil else {
                fail("the price per kWh must be a positive number (for example 0.25)", code: 2)
            }
            if let code = option("--currency") {
                if let bad = EnergySettings.validate(currency: code) { fail(bad, code: 2) }
                save { $0.energySettings.currency = code.uppercased() }
            }
            save { $0.energySettings.pricePerKWh = price }
            print("electricity = \(price) \(settings.localModels.energySettings.resolvedCurrency()) per kWh")
        case "currency":
            guard args.count == 2, EnergySettings.validate(currency: args[1]) == nil else { fail("usage: quotapilot local config currency <ISO code, e.g. USD, EUR, JPY>", code: 2) }
            save { $0.energySettings.currency = args[1].uppercased() }; print("currency = \(args[1].uppercased())")
        case "power":
            if args.count == 2, args[1] == "auto" { save { $0.energySettings.watts = nil }; print("power = typical value for this computer"); break }
            guard args.count == 2, let watts = Double(args[1]), EnergySettings.validate(watts: watts) == nil else { fail("usage: quotapilot local config power <watts 1-5000 | auto>", code: 2) }
            save { $0.energySettings.watts = watts }; print("power = \(watts) W")
        case "rate":
            if args.count == 2, args[1] == "clear" { save { $0.energySettings.usdRate = nil }; print("exchange rate cleared"); break }
            guard args.count == 2, let rate = Double(args[1].replacingOccurrences(of: ",", with: ".")), EnergySettings.validate(rate: rate) == nil else { fail("usage: quotapilot local config rate <units of your currency per 1 USD | clear>", code: 2) }
            save { $0.energySettings.usdRate = rate }; print("1 USD = \(rate) \(settings.localModels.energySettings.resolvedCurrency())")
        case "proxy":
            guard args.count == 3, ["on", "off"].contains(args[2]) else { fail("usage: quotapilot local config proxy <backend> <on|off> [--listen N] [--upstream N] [--upstream-host H]", code: 2) }
            let b = backend(args[1])
            save { local in
                local.update(b) { config in
                    config.proxy = args[2] == "on"
                    if let text = option("--listen"), let port = Int(text) { config.listenPort = port }
                    if let text = option("--upstream"), let port = Int(text) { config.upstreamPort = port }
                    if let host = option("--upstream-host") { config.upstreamHost = host }
                }
            }
            print("\(b.displayName) proxy = \(args[2]) (\(settings.localModels.proxyURL(b)))")
        default:
            print("local models: " + (settings.localModels.isEnabled ? "on" : "off"))
            print("reference: " + settings.localModels.reference)
            let energy = settings.localModels.energySettings
            print("electricity: " + (energy.hasPrice ? "\(energy.pricePerKWh ?? 0) \(energy.resolvedCurrency()) per kWh" : "not set") + " · power: " + (energy.watts.map { "\($0) W" } ?? "typical (\(energy.resolvedWatts()) W)"))
            for b in LocalLLMBackend.allCases { print("\(b.rawValue) proxy: " + (settings.localModels.proxyEnabled(b) ? "on" : "off")) }
        }
        exit(0)
    case "poll":
        let service = LocalLLMService(log: localLog, lockDirectory: stateDirectory)
        guard service.acquirePollLock() else { fail("Another Coderation process (the app or another `quotapilot local poll`) is already polling.") }
        var local = settings.localModels
        local.enabled = true   // the command is the opt-in
        for b in LocalLLMBackend.allCases where local.proxyEnabled(b) { local.update(b) { $0.proxy = false } }
        service.apply(local)
        localLog.compact(now: Date().timeIntervalSince1970)
        let once = arguments.contains("--once")
        while true {
            let events = service.pollOnce()
            for event in events { print("\(event.backend) \(event.model ?? "?"): +\(l.compact(event.prompt)) in, +\(l.compact(event.completion)) out") }
            if once {
                for b in LocalLLMBackend.allCases where b.hasPoller { print("\(b.displayName): " + pollStateText(service.pollState(b))) }
                exit(0)
            }
            fflush(stdout)
            RunLoop.main.run(until: Date().addingTimeInterval(60))
        }
    case "proxy":
        guard LocalSockets.isSupported else { fail("The metering proxy is not available on this platform (macOS and Linux only).") }
        var local = settings.localModels
        var wanted: [LocalLLMBackend] = []
        if let name = option("--backend") {
            let b = backend(name)
            local.update(b) { config in
                config.proxy = true
                if let text = option("--listen"), let port = Int(text) { config.listenPort = port }
                if let text = option("--upstream"), let port = Int(text) { config.upstreamPort = port }
                if let host = option("--upstream-host") { config.upstreamHost = host }
            }
            wanted = [b]
        } else {
            wanted = LocalLLMBackend.allCases.filter(local.proxyEnabled)
        }
        guard !wanted.isEmpty else { fail("No proxy is configured. Use `quotapilot local proxy --backend ollama` or `quotapilot local config proxy ollama on`.", code: 2) }
        if let problem = local.validate() { fail(problem) }
        local.enabled = true   // running the proxy is the opt-in; polling stays off because every backend named here is proxied
        let service = LocalLLMService(log: localLog, lockDirectory: stateDirectory)
        localLog.compact(now: Date().timeIntervalSince1970)
        service.apply(local)
        for b in wanted {
            if let error = service.proxyError(b) { fail("\(b.displayName): \(error)") }
            print("\(b.displayName): point your client at \(local.proxyURL(b)) (forwarding to \(local.upstreamHost(b)):\(local.upstreamPort(b)))")
        }
        print("Only token counts, model ids and timings are recorded, in \(localLog.url.path). Ctrl-C to stop.")
        fflush(stdout)
        runLoopForever { service.stop() }
    default:
        fail("usage: quotapilot local <status|stats|hardware|poll|proxy|config>", code: 2)
    }
}

// MARK: Commands

let usage = """
quotapilot \(version) — plan quota, token usage and agent routing for Codex and Claude Code

USAGE
  quotapilot [status] [--json] [--hours N]   Quota, tokens (default last 24 h) and routing
  quotapilot companion [--json]              The quota companion's mood (cruising, alert, worried, grounded, celebrating, unknown)
  quotapilot companion --share FILE.png [--square] [--light|--dark] [--force]
                                             Write the share image of the tightest quota (macOS only; nothing is uploaded; refuses an
                                             existing file without --force and a symlinked file name; exit 3: nothing to share)
  quotapilot watch [--interval SECONDS]      Refresh status in the terminal (default 60 s)
  quotapilot route <web|review|plan|implement> [--json]
                                             Print the agent for a kind of task (exit 3 if none)
  quotapilot stats [--hours N] [--json]      Token totals, equivalent API cost, cache hit rate and shares by agent and model from local logs
  quotapilot stats --by project|session|day [--hours N] [--json]
                                             The same usage split by project, session (context size, subagent share) or day and model
  quotapilot value [--json]                  Estimate what 100% of each plan window costs at API list prices, from the last 14 days
  quotapilot history [--agent A] [--window 5h|wk] [--since 24h] [--by window|session|task|hour] [--json|--csv]
                                             Quota burn, pace and forecast per window, and which sessions or tasks used it (local history)
  quotapilot history export --format csv|json [--out FILE]
                                             The full attributed history (schema in docs/usage-history.md)
  quotapilot history on|off|status           Turn recording on or off (default on; status, watch and the tray record)
  quotapilot budget [--window 5h|weekly] [--json]
                                             Codex budget by model: used % split by model, what is left, and about how many more
                                             turns per model (estimates from the local history and OpenAI's rate card; docs/providers.md)
  quotapilot record [--hours N]              Record the current quota and recent token use now (also done by status and watch)
  quotapilot tag LABEL [--agent A] [--here]  Label the work that follows (QUOTAPILOT_TASK is the default label);
  quotapilot tag stop [LABEL] | list | run LABEL [--agent A] [--here] -- COMMAND...
  quotapilot local <status|stats|hardware|poll|proxy|config>
                                             Local model usage (Ollama, LM Studio, llama.cpp, oMLX); see docs/local-llm.md
  quotapilot config [show]                   Show router mode and task rules
  quotapilot config <claude-plan|agent-logs|claude-desktop> <on|off>
                                             Choose credential access and local log collection
  quotapilot config mode <auto|preferCodex|preferClaude|prefer:AGENT>
  quotapilot config rule <web|review|plan|implement> <auto|AGENT>
  quotapilot config quota-display <remaining|used>  Show each quota as what is left or what is used (default used)
  quotapilot config reset-notify <on|off>   Notify when a quota window resets (app and tray; on by default)
  quotapilot config companion <on|off>      macOS app: show Pilot, the floating quota companion (off by default)
  quotapilot config companion-size <small|medium|large>   ... its size (default medium)
  quotapilot config companion-on-top <on|off>             ... keep it above other windows (on by default)
  quotapilot config companion-share <on|off>              ... offer a share image after a reset (on by default)
  quotapilot config update-channel <stable|latest>
                                             Which releases count as an update: stable (default) or latest (also pre-releases)
  quotapilot config auto-update <on|off>    The command line and the macOS app: notify only (off by default). The Windows tray
                                             has its own switch, Settings, General, Install updates automatically
  quotapilot config <codex-home|codex-path|claude-home> <PATH|auto>
                                             Tell Coderation where Codex / Claude Code keep their data, or where codex is, when
                                             automatic detection misses it (Settings → Agents has buttons for this)
  quotapilot api-usage [--json] [--refresh]  OpenAI / Anthropic API usage and cost (admin key; off until you turn it on)
  quotapilot api-usage key <set <openai|anthropic> --stdin | delete <provider> | status [--json]>
                                             The key goes to the system secret store only, never to a file
  quotapilot config api-usage <on|off>
  quotapilot deepseek key <set --stdin | delete | status [--json]>
                                             DeepSeek balance from DeepSeek's own balance API; the key goes to the system secret store only
  quotapilot config <bridges|auto-connect> <on|off>
                                             Import Antigravity/Grok Build usage from their status-line bridges; connect detected agents by itself
  quotapilot update check [--channel stable|latest] [--json]
                                             Is there a newer release? One request to the GitHub releases API; prints how to
                                             update this install (nothing is downloaded or changed). Exit 1 if the check failed.
  quotapilot doctor [--json]                 Where Codex and Claude Code were searched for and what was found (paths only)
  quotapilot logs [--tail N]                 The latest lines of Coderation's own log (default 50; keys and ids are never logged)
  quotapilot config log-level <normal|debug> More detail in the log (QUOTAPILOT_DEBUG=1 does the same for one run)
  quotapilot share [--hours N] [--only speed,promptCache,quota,limitEvents,localRuns] [--json] [--yes] | --forget
                                             Preview anonymous speed and quota numbers and, only if
                                             you confirm, send them anonymously to AI Quota Watch.
                                             `share --yes` in cron shares daily.
                                             `share --forget` deletes everything this computer sent.
  quotapilot compare [--hours N]             Your speed and plan quota next to the community medians (sends nothing)
  quotapilot open [--link]                   macOS: start the menu bar app (--link also adds it to ~/Applications)
  quotapilot uninstall [--keep-data] [--dry-run] [--yes] [--json]
                                             Remove everything Coderation created: settings and history, start-at-login
                                             entries, and the changes it made to Claude Code, Codex and Antigravity
                                             (status line, skills, MCP entry; each edited file is backed up first).
                                             Lists the plan and asks first; --dry-run only lists; --keep-data keeps
                                             settings and history. Exit codes: 0 done (or nothing to do), 1 some step
                                             failed, 2 not confirmed (no --yes and no
                                             terminal or answer), 3 the Coderation app is running (macOS), 4 you answered no.
  quotapilot version

On macOS the router mode and rules come from the Coderation app when it is installed;
elsewhere they are stored in \(configURL.path).
"""

// Option values such as `--hours 6` or `--only speed` are not words.
let words = CLIArguments.positional(arguments)
let command: String = {
    if arguments.contains("--help") { return "help" }
    if arguments.contains("--version") { return "version" }
    return words.first ?? "status"
}()
let hours: Double = {
    guard let text = option("--hours") else { return 24 }
    guard let value = Double(text), value.isFinite, value > 0, value <= 744 else { fail("--hours must be a number between 0 and 744") }
    return value
}()

_ = appLogSetup
AppLog.shared.debug("command", ["name": command])
switch command {
case "help", "-h":
    print(usage)
case "version":
    print("quotapilot " + version)
case "open":
    // Starts the menu bar app this tool ships inside (Homebrew keeps it in the Cellar).
    // `open --link` also puts a link in ~/Applications so the app is listed there (Finder, Dock).
    #if os(macOS)
    let tool = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
    guard let app = ProjectLinks.appBundle(containing: tool) else {
        fail("This quotapilot is not inside QuotaPilot.app. Install the app with Homebrew, or open it from where you built it.")
    }
    if arguments.contains("--link") {
        let folder = Portable.userHome().appendingPathComponent("Applications", isDirectory: true)
        let link = folder.appendingPathComponent("QuotaPilot.app")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `brew upgrade` removes the versioned Cellar folder, so link the stable opt path when there is one.
        let target = ProjectLinks.stableHomebrewApp(for: app) ?? app
        // Replace only an earlier link; never a real app someone installed there.
        if let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) {
            if existing != target.path { try? FileManager.default.removeItem(at: link) }
        } else if FileManager.default.fileExists(atPath: link.path) {
            fail(link.path + " is already an app, not a link; it was left alone.")
        }
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil {
            do { try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target) }
            catch { fail("Could not create " + link.path + ": " + error.localizedDescription) }
        }
        print("Linked " + link.path)
    }
    let launcher = Process()
    launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launcher.arguments = [app.path]
    do { try launcher.run(); launcher.waitUntilExit() } catch { fail("Could not open " + app.path + ": " + error.localizedDescription) }
    if launcher.terminationStatus != 0 { fail("Could not open " + app.path) }
    print("Opened " + app.path + ". Look for the gauge icon in the menu bar.")
    #else
    fail("The menu bar app is for macOS. On this system use `quotapilot status` or `quotapilot watch`.", code: 2)
    #endif
case "status":
    let snapshot = collect(tokenHours: hours)
    if wantsJSON { printJSON(statusObject(snapshot)) } else { print(renderText(snapshot)) }
case "companion":
    // --share is checked before anything is read or drawn: conflicting flags and an unsafe target are usage errors.
    var sharePath: String?
    if arguments.contains("--share") {
        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
        guard let out = option("--share"), !out.hasPrefix("-"), !out.isEmpty else { fail("usage: quotapilot companion --share FILE.png [--square] [--light|--dark] [--force]", code: 2) }
        if wantsJSON { fail("--share writes an image; it cannot be combined with --json.", code: 2) }
        if arguments.contains("--light") && arguments.contains("--dark") { fail("Choose either --light or --dark, not both.", code: 2) }
        let resolved = (out as NSString).expandingTildeInPath
        guard (resolved as NSString).pathExtension.lowercased() == "png" else { fail("The file name must end in .png: " + resolved, code: 2) }
        sharePath = resolved
        #else
        fail("--share draws the image with macOS graphics and is available on macOS only.", code: 2)
        #endif
    }
    let snapshot = collect(tokenHours: hours, includeTokens: false, moodOnly: true)
    let state = companionState(snapshot)
    let language = L10n(snapshot.settings.language)
    // Why there is no reading (a failed Codex poll) goes to standard error, as `status` shows it, so the output stays one line / clean JSON.
    if state.mood == .unknown, let error = snapshot.errors["codex"] { FileHandle.standardError.write(Data((providerName("codex") + ": " + cliText(error) + "\n").utf8)) }
    if let resolved = sharePath {
        // The share image of what the companion shows now: a PNG file, nothing uploaded (macOS only).
        #if canImport(CoreGraphics) && canImport(CoreText) && canImport(ImageIO)
        guard let shared = Companion.shareState(items: snapshot.windows, ticked: snapshot.settings.options.windowIDs, mode: snapshot.settings.windowsPerAgentMode, now: snapshot.now),
              let content = CompanionShareContent.make(shared, language: language) else {
            // A fresh reading exists but it is only a model-only limit: say so, instead of claiming there is no reading.
            if state.mood != .unknown { fail(language.text("share.nothingModel"), code: 3) }
            fail("No fresh quota reading, so there is nothing to share.", code: 3)
        }
        let dark = arguments.contains("--dark") || (!arguments.contains("--light") && UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark")
        guard let png = CompanionShareRenderer.pngData(content, appearance: dark ? .dark : .light, format: arguments.contains("--square") ? .square : .wide) else {
            fail("The image could not be drawn.")
        }
        // The target is checked only now, right before the file is put in place (collecting the quota can take seconds).
        do { try CompanionShareFile.write(png, to: resolved, force: arguments.contains("--force")) }
        catch CompanionShareFile.Failure.isSymlink { fail("Refusing to replace a symbolic link: " + resolved, code: 2) }
        catch CompanionShareFile.Failure.notRegular { fail("Not a regular file: " + resolved, code: 2) }
        catch CompanionShareFile.Failure.exists { fail(resolved + " already exists. Use --force to replace it.", code: 2) }
        catch { fail("Could not write \(resolved): \(error)") }
        print(content.headline)
        print("Wrote " + resolved)
        #endif
    } else if wantsJSON {
        var object = Companion.jsonObject(state)
        if !snapshot.errors.isEmpty { object["errors"] = snapshot.errors }
        printJSON(object)
    } else { print(language.companionLine(state, now: snapshot.now)) }
case "watch":
    let interval = max(15, Double(option("--interval") ?? "") ?? 60)
    let session = CodexSession(keepAlive: true)
    watchSession = session
    #if !os(Windows)
    // Ctrl-C, kill and a closed terminal would otherwise leave the Codex app server this session started running.
    // The handlers run on their own queue: the main thread may be blocked inside a refresh.
    let signalQueue = DispatchQueue(label: "quotapilot.signals")
    for (number, code) in [(SIGINT, Int32(130)), (SIGTERM, Int32(143)), (SIGHUP, Int32(129))] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: signalQueue)
        source.setEventHandler {
            if let pid = session.client.childProcessID { kill(pid, SIGTERM) }
            exit(code)
        }
        source.resume()
        watchSignalSources.append(source)
    }
    #endif
    while true {
        let snapshot = collect(tokenHours: hours)
        print("\u{1B}[2J\u{1B}[H" + renderText(snapshot) + "\n\nRefreshing every \(Int(interval)) s · Ctrl-C to stop")
        // Keep the run loop going (not Thread.sleep): the client's pipes and timers live on it.
        RunLoop.main.run(until: Date().addingTimeInterval(interval))
    }
case "route":
    guard let raw = words.dropFirst().first,
          let kind = TaskKind(rawValue: raw) else { fail("usage: quotapilot route <web|review|plan|implement>", code: 2) }
    let storedSettings = loadSettings()
    // Token logs tell which agents without quota windows are detected; read them only when a rule or mode names such an agent.
    let namesOther = Set(storedSettings.taskAssignments.values).union([storedSettings.routerPreference.agent ?? "auto"]).contains { !["auto", "codex", "claude"].contains($0) }
    let snapshot = collect(tokenHours: hours, includeTokens: namesOther)
    let pick = AgentRouter.assign(kind, rules: snapshot.settings.taskAssignments, preference: snapshot.settings.routerPreference,
                                  items: snapshot.windows, now: snapshot.now, known: routerKnown(snapshot))
    if wantsJSON {
        printJSON(["task": kind.rawValue, "agent": pick.agent ?? NSNull(), "reason": pick.reason, "router": routerObject(snapshot)])
    } else {
        print(pick.agent ?? "none")
    }
    exit(pick.agent == nil ? 3 : 0)
case "record":
    let snapshot = collect(tokenHours: hours)
    let r = lastHistoryResult
    if let why = r.skipped { print("Nothing recorded: " + (why == "disabled" ? "history is off (`quotapilot history on`)" : (why == "locked" ? "another process was writing the history, try again" : "the history could not be written (" + why + "); see docs/usage-history.md"))) }
    else if wantsJSON { printJSON(["quotaSamples": r.quotaRecords, "tokenBuckets": r.tokenRecords, "compacted": r.compacted, "recordedAt": snapshot.now]) }
    else { print("Recorded \(r.quotaRecords) quota sample\(r.quotaRecords == 1 ? "" : "s") and \(r.tokenRecords) token bucket\(r.tokenRecords == 1 ? "" : "s").") }
case "history":
    let rest = Array(arguments.drop { $0 != "history" }.dropFirst())
    let output = HistoryCommand.run(rest, files: UsageHistoryFiles(directory: stateDirectory))
    FileHandle.standardOutput.write(Data(output.stdout.utf8)); FileHandle.standardError.write(Data(output.stderr.utf8))
    exit(output.code)
case "budget":
    var rest = Array(arguments.drop { $0 != "budget" }.dropFirst())
    // `quotapilot --json budget` means the same as `quotapilot budget --json`.
    if wantsJSON && !rest.contains("--json") { rest.append("--json") }
    let output = BudgetCommand.run(rest, files: UsageHistoryFiles(directory: stateDirectory))
    FileHandle.standardOutput.write(Data(output.stdout.utf8)); FileHandle.standardError.write(Data(output.stderr.utf8))
    exit(output.code)
case "tag":
    let rest = Array(arguments.drop { $0 != "tag" }.dropFirst())
    let files = UsageHistoryFiles(directory: stateDirectory)
    if rest.first == "run" {
        #if os(Windows)
        fail("tag run is not available on Windows; use `quotapilot tag LABEL`, run the work, then `quotapilot tag stop`.", code: 2)
        #else
        guard let split = rest.firstIndex(of: "--"), split > 1, split + 1 < rest.count,
              let rawLabel = TagCommand.labelArgument(Array(rest[1..<split])) else { fail("usage: quotapilot tag run LABEL [--agent A] [--here] -- COMMAND...", code: 2) }
        let started = TagCommand.run(Array(rest[1..<split]), files: files)
        FileHandle.standardError.write(Data(started.stderr.utf8))
        guard started.code == 0 else { exit(started.code) }
        let label = HistoryTags.cleanLabel(rawLabel) ?? rawLabel
        // End exactly the tag this run started; another job's tag with the same label (another directory, another agent) stays open.
        let tagID = started.tagID
        // Ctrl-C reaches the child through the terminal; this process must outlive it to end the tag, so it ignores SIGINT and
        // passes SIGTERM and SIGHUP on. The tag always ends, however the command did.
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        child.arguments = Array(rest[(split + 1)...])
        var environment = ProcessInfo.processInfo.environment
        environment["QUOTAPILOT_TASK"] = label
        child.environment = environment
        func endTag() {
            guard let tagID else { return }
            for _ in 0..<5 where HistoryTags.stop(id: tagID, now: Date().timeIntervalSince1970, files: files) == nil { Thread.sleep(forTimeInterval: 0.5) }
        }
        signal(SIGINT, SIG_IGN)
        let forwarders = [SIGTERM, SIGHUP].map { number -> DispatchSourceSignal in
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { if child.isRunning { kill(child.processIdentifier, number) } }
            source.resume()
            return source
        }
        do { try child.run() } catch { endTag(); fail("Could not start the command: " + error.localizedDescription) }
        child.waitUntilExit()
        forwarders.forEach { $0.cancel() }
        endTag()
        exit(child.terminationStatus)
        #endif
    }
    let output = TagCommand.run(rest, files: files)
    FileHandle.standardOutput.write(Data(output.stdout.utf8)); FileHandle.standardError.write(Data(output.stderr.utf8))
    exit(output.code)
case "value":
    let now = Date().timeIntervalSince1970
    let history = UsageHistoryStore.load(UsageHistoryFiles(directory: stateDirectory), since: now - QuotaValue.historyDays * 86400)
    let values = QuotaValue.windows(history: history, now: now, desktop: ClaudeDesktopUsage.loadFile(now: now))
    if wantsJSON { printJSON(QuotaValue.json(values)) } else { print(QuotaValue.text(values), terminator: ""); if !values.isEmpty { print(l.priceTableDates) } }
case "stats":
    if let by = option("--by") {
        guard let grouping = UsageBreakdown.Grouping(rawValue: by) else { fail("--by must be project, session or day", code: 2) }
        let (rows, incomplete) = breakdownRows(grouping, hours: hours)
        if !incomplete.isEmpty { FileHandle.standardError.write(Data((UsageBreakdown.warning(incomplete) + "\n").utf8)) }
        if wantsJSON { printJSON(["hours": hours, "by": grouping.rawValue, "rows": UsageBreakdown.json(rows),
                                  "pricesChecked": ModelPrices.lastChecked, "pricesChanged": ModelPrices.lastChanged,
                                  "incompleteSources": UsageBreakdown.json(incomplete: incomplete)]) }
        else {
            print("Last \(hoursLabel(hours)) by \(grouping.rawValue) (cost = API list price; names stay on this computer)")
            print(UsageBreakdown.text(rows, incomplete: !incomplete.isEmpty), terminator: "")
            print(l.priceTableDates)
        }
        break
    }
    if arguments.contains("--by") { fail("--by must be project, session or day", code: 2) }
    let summary = tokenSummary(hours: hours)
    let incomplete = UsageBreakdown.incompleteSources(tokenState.scanner.lastSourceReports)
    if !incomplete.isEmpty { FileHandle.standardError.write(Data((UsageBreakdown.warning(incomplete) + "\n").utf8)) }
    let total = summary.values.reduce(into: TokenBreakdown()) { $0.add($1) }
    let report = usageReport(hours: hours)
    if wantsJSON {
        let speed = Dictionary(grouping: speedSamples, by: \.provider).compactMapValues { samples -> [String: Any]? in
            guard let s = OutputSpeedSummary(samples) else { return nil }
            return ["tokensPerSecond": s.tokensPerSecond, "medianTokensPerSecond": s.medianTokensPerSecond, "calls": s.calls, "outputTokens": s.outputTokens, "seconds": s.seconds]
        }
        var object: [String: Any] = ["hours": hours, "total": breakdownJSON(total), "providers": summary.mapValues(breakdownJSON), "outputSpeed": speed,
                                     "usage": reportJSON(report), "incompleteSources": UsageBreakdown.json(incomplete: incomplete)]
        if let local = localReport(hours: hours) {
            var json = localReportJSON(local)
            let events = localEnergyEvents(hours: hours)
            json["electricity"] = localEnergyJSON(range: events.range, month: events.month, reference: loadSettings().localModels.referenceModel)
            object["local"] = json
        }
        printJSON(object)
    } else {
        print("Tokens in the last \(hoursLabel(hours)): \(l.compact(total.total)) · ≈\(l.compact(total.total / hours))/h · ≈\(l.compact(total.total / hours / 3600))/s")
        print("  " + breakdownText(total))
        let nameWidth = TextColumn.width(summary.keys.map(providerName), minimum: 9)
        for (provider, usage) in summary.sorted(by: { $0.value.total > $1.value.total }) {
            print(TextColumn.pad(providerName(provider), to: nameWidth) + l.compact(usage.total) + "  " + breakdownText(usage))
        }
        for line in reportText(report) { print(line) }
        for line in speedText() { print("Output speed  " + line) }
        print("  Output speed = output tokens (incl. reasoning) ÷ model-call time. The time includes prefill and time to first token, so it is a lower bound on decode (TG) tok/s.")
        if let local = localReport(hours: hours) {
            for line in localReportText(local) { print(line) }
            let events = localEnergyEvents(hours: hours)
            for line in localEnergyLines(range: events.range, month: events.month, reference: loadSettings().localModels.referenceModel) { print(line) }
            // `reportText` prints the dates, but not when there are no agent tokens and only the local equivalent has a price.
            if reportText(report).isEmpty { print(l.priceTableDates) }
        }
    }
case "share":
    if arguments.contains("--forget") {
        // Right to erasure: the collector deletes everything this computer's anonymous id sent.
        // Like the menu bar app, stop daily sharing first: otherwise the next scheduled run would send new reports.
        var forgetSettings = loadSettings()
        let wasSharing = forgetSettings.autoShareEnabled
        if wasSharing { forgetSettings.autoShareEnabled = false; saveCLISettings(forgetSettings) }
        switch ShareSubmitter.forgetAnonymous() {
        case .success(let n):
            print("Deleted \(n) stored report batches from the AI Quota Watch collector. Public stats drop them at the next rebuild (within 6 hours).")
            if wasSharing { print("Daily sharing was turned off. Scripts or schedules that run `quotapilot share --yes` still send new reports until you remove them.") }
            exit(0)
        case .failure(let error): fail("Could not delete: " + error.localizedDescription)
        }
    }
    let (reports, errors) = shareReports(hours: hours)
    let data = (try? JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    let json = String(decoding: data, as: UTF8.self)
    if wantsJSON { print(json); exit(0) }  // preview only, never sends
    for (agent, error) in errors.sorted(by: { $0.key < $1.key }) { print(providerName(agent) + ": " + cliText(error)) }
    guard !reports.isEmpty else {
        print("Nothing to share yet. Speed needs 3 calls per model and effort in the last \(hoursLabel(hours)); quota needs at least 1% of a 5-hour or weekly window used; local runs (--only localRuns) need local models switched on and 3 timed requests per model.")
        exit(0)
    }
    print("Coderation can share these anonymous numbers with AI Quota Watch:\n")
    for report in reports { print("  " + describeReport(report)) }
    print("\nExactly what would be sent:\n\(json)\n")
    if reports.contains(where: { $0["type"] as? String == "localrun" }) {
        print("Local runs (you chose to include them) add this computer's chip, memory size, operating system and the inference engine, in coarse buckets, so the website can rank local models by hardware.")
    }
    print("No paths, project names, prompts or account ids are included. Times are rounded to the hour.")
    print("This sends the numbers anonymously to the AI Quota Watch collector: no account, and it keeps only a hashed id of this computer.")
    if arguments.contains("--github") || arguments.contains("--submit") {
        fail("Sharing is anonymous only; reports are no longer filed as GitHub issues.", code: 2)
    }
    if !arguments.contains("--yes") {
        print("\nShare these numbers? [y/N] ", terminator: "")
        guard let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased(), answer == "y" || answer == "yes" else {
            print("Nothing was shared."); exit(0)
        }
    }
    switch ShareSubmitter.postAnonymous(reports: reports) {
    case .success(let n): print("Shared \(n) data points anonymously. Thank you.")
        print("See the community numbers: " + ProjectLinks.community.absoluteString)
        printComparison(reports)
    case .failure(let error): fail("Could not share: " + error.localizedDescription)
    }
case "compare":
    // Downloads the public community statistics and compares; sends nothing.
    let (reports, errors) = shareReports(hours: hours)
    for (agent, error) in errors.sorted(by: { $0.key < $1.key }) { print(providerName(agent) + ": " + cliText(error)) }
    if reports.isEmpty { print("Nothing to compare yet: speed needs 3 calls per model in the last \(hoursLabel(hours)).") }
    else { printComparison(reports) }
    print("\nThe community numbers come only from people who share. `quotapilot share` previews what you would send.")

case "local":
    runLocalCommand(Array(words.dropFirst()))
case "config":
    var settings = loadSettings()
    let rest = Array(arguments.drop { $0 != "config" }.dropFirst())
    switch rest.first ?? "show" {
    case "claude-plan", "agent-logs", "claude-desktop":
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else {
            fail("usage: quotapilot config <claude-plan|agent-logs|claude-desktop> <on|off>", code: 2)
        }
        if rest[0] == "claude-desktop" {
            settings.claudeDesktopEnabled = rest[1] == "on"
            saveCLISettings(settings); print("claude-desktop = \(rest[1])")
            exit(0)
        }
        if rest[0] == "claude-plan" {
            // Retired: QuotaPilot no longer reads the Claude Code login, so there is nothing to switch.
            print("claude-plan was retired and has no effect: Coderation never uses your Claude login or token. Claude quota comes from the Claude Code status line (connect it in the Coderation app or tray).")
            exit(0)
        }
        settings.agentLogsEnabled = rest[1] == "on"
        saveCLISettings(settings); print("\(rest[0]) = \(rest[1])")
    case "bridges", "auto-connect":
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else { fail("usage: quotapilot config <bridges|auto-connect> <on|off>", code: 2) }
        if rest[0] == "bridges" { var o = settings.options; o.bridges = rest[1] == "on"; settings.options = o } else { settings.autoConnectEnabled = rest[1] == "on" }
        saveCLISettings(settings); print("\(rest[0]) = \(rest[1])")
    case "quota-display":
        guard rest.count == 2, let mode = QuotaDisplay.parse(rest[1]) else { fail("usage: quotapilot config quota-display <remaining|used>", code: 2) }
        settings.quotaDisplayMode = mode; saveCLISettings(settings); print("quota-display = \(mode.rawValue)")
    case "windows-per-agent":
        guard rest.count == 2, let mode = WindowsPerAgent.parse(rest[1]) else { fail("usage: quotapilot config windows-per-agent <all|tightest>", code: 2) }
        settings.windowsPerAgentMode = mode; saveCLISettings(settings); print("windows-per-agent = \(mode.rawValue)")
    case "companion", "companion-on-top", "companion-share":
        // The macOS app's floating companion (Pilot): shown (off by default), on top and the share-image offer (on by default).
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else { fail("usage: quotapilot config <companion|companion-on-top|companion-share> <on|off>", code: 2) }
        switch rest[0] {
        case "companion": settings.companionEnabled = rest[1] == "on"
        case "companion-share": settings.companionShareOnResetEnabled = rest[1] == "on"
        default: settings.companionOnTopEnabled = rest[1] == "on"
        }
        saveCLISettings(settings); print("\(rest[0]) = \(rest[1])")
    case "companion-size":
        guard rest.count == 2, let size = CompanionSize.parse(rest[1]) else { fail("usage: quotapilot config companion-size <small|medium|large>", code: 2) }
        settings.companionSizeValue = size; saveCLISettings(settings); print("companion-size = \(size.rawValue)")
    case "reset-notify":
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else { fail("usage: quotapilot config reset-notify <on|off>", code: 2) }
        settings.quotaResetNotifyEnabled = rest[1] == "on"
        saveCLISettings(settings); print("reset-notify = \(rest[1])")
    case "log-level":
        guard rest.count == 2, let level = LogLevel.parse(rest[1]) else { fail("usage: quotapilot config log-level <normal|debug>", code: 2) }
        settings.logLevelValue = level; saveCLISettings(settings); print("log-level = \(level.rawValue)")
    case "update-channel":
        guard rest.count == 2, let channel = UpdateChannel.parse(rest[1]) else { fail("usage: quotapilot config update-channel <stable|latest>", code: 2) }
        settings.updateChannelValue = channel; saveCLISettings(settings); print("update-channel = \(channel.rawValue)")
    case "auto-update":
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else { fail("usage: quotapilot config auto-update <on|off>", code: 2) }
        settings.autoUpdateEnabled = rest[1] == "on"; saveCLISettings(settings); print("auto-update = \(rest[1])")
    case "api-usage":
        guard rest.count == 2, ["on", "off"].contains(rest[1]) else { fail("usage: quotapilot config api-usage <on|off>", code: 2) }
        settings.apiUsageEnabled = rest[1] == "on"; saveCLISettings(settings); print("api-usage = \(rest[1])")
    case "codex-home", "codex-path", "claude-home":
        guard rest.count >= 2 else { fail("usage: quotapilot config \(rest[0]) <PATH|auto>", code: 2) }
        // The path may contain spaces: everything after the key.
        let value = rest.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let automatic = value.lowercased() == "auto" || value.isEmpty
        if !automatic {
            var isDirectory: ObjCBool = false
            // A relative path would mean something else in every folder the command runs from.
            let scalars = Array(value.unicodeScalars)
            let absolute = value.hasPrefix("/") || value.hasPrefix("\\") || (scalars.count >= 3 && scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/"))
            guard absolute else { fail("Give the full path, starting with / or a drive letter (got \(value)).", code: 2) }
            let exists = FileManager.default.fileExists(atPath: value, isDirectory: &isDirectory)
            if rest[0] == "codex-path" {
                guard exists && !isDirectory.boolValue else { fail("No file at \(value). Choose the codex program itself (for example codex.exe).", code: 2) }
                #if !os(Windows)
                guard FileManager.default.isExecutableFile(atPath: value) else { fail("\(value) is not an executable program.", code: 2) }
                #endif
            }
            else { guard exists && isDirectory.boolValue else { fail("No folder at \(value).", code: 2) } }
        }
        let stored: String? = automatic ? nil : value
        switch rest[0] { case "codex-home": settings.codexHome = stored; case "codex-path": settings.codexPath = stored; default: settings.claudeHome = stored }
        saveCLISettings(settings); print("\(rest[0]) = \(stored ?? "auto")")
    case "mode":
        let modeUsage = "usage: quotapilot config mode <auto|preferCodex|preferClaude|prefer:AGENT>  (AGENT: " + AgentCatalog.quotaAgents.joined(separator: ", ") + ")"
        guard rest.count >= 2 else { fail(modeUsage, code: 2) }
        guard let preference = RouterPreference(raw: rest[1]) else { fail("Unknown router mode '\(rest[1])'.\n" + modeUsage, code: 2) }
        if let agent = preference.agent {
            guard AgentCatalog.isKnown(agent) else {
                fail("Unknown agent '\(agent)'. Known agents: " + AgentCatalog.knownIDs.joined(separator: ", "), code: 2)
            }
            // Automatic cannot rank an agent without quota numbers, so it can only be named in a rule.
            guard AgentCatalog.isQuotaAgent(agent) else {
                fail("\(AgentCatalog.displayName(agent)) has no quota numbers to rank, so it cannot be a router mode. Use `quotapilot config rule <task> \(agent)` instead. Modes: " + AgentCatalog.quotaAgents.joined(separator: ", "), code: 2)
            }
        }
        settings.routerPreference = preference; saveCLISettings(settings); print("mode = \(preference.raw)")
    case "rule":
        let ruleUsage = "usage: quotapilot config rule <web|review|plan|implement> <auto|AGENT>  (AGENT: " + AgentCatalog.knownIDs.joined(separator: ", ") + ")"
        guard rest.count >= 3 else { fail(ruleUsage, code: 2) }
        guard let kind = TaskKind(rawValue: rest[1]) else { fail("Unknown kind of work '\(rest[1])'.\n" + ruleUsage, code: 2) }
        let who = rest[2].lowercased()
        guard who == "auto" || AgentCatalog.isKnown(who) else {
            fail("Unknown agent '\(rest[2])'. Use auto or one of: " + AgentCatalog.knownIDs.joined(separator: ", "), code: 2)
        }
        var rules = settings.taskAssignments; rules[kind] = who; settings.taskAssignments = rules
        saveCLISettings(settings); print("\(kind.rawValue) → \(who)")
    default:
        print("agent-logs: " + (settings.agentLogsEnabled ? "on" : "off"))
        print("claude-desktop: " + (settings.claudeDesktopEnabled ? "on" : "off"))
        print("reset-notify: " + (settings.quotaResetNotifyEnabled ? "on" : "off"))
        print("quota-display: " + settings.quotaDisplayMode.rawValue)
        print("windows-per-agent: " + settings.windowsPerAgentMode.rawValue)
        print("companion: " + (settings.companionEnabled ? "on" : "off") + " (size " + settings.companionSizeValue.rawValue
              + ", on top " + (settings.companionOnTopEnabled ? "on" : "off") + ", share image on reset " + (settings.companionShareOnResetEnabled ? "on" : "off") + ")")
        print("api-usage: " + (settings.apiUsageEnabled ? "on" : "off"))
        print("update-channel: " + settings.updateChannelValue.rawValue)
        print("auto-update: " + (settings.autoUpdateEnabled ? "on" : "off"))
        print("log-level: " + settings.logLevelValue.rawValue)
        print("bridges: " + (settings.options.bridges ? "on" : "off"))
        print("auto-connect: " + (settings.autoConnectEnabled ? "on" : "off"))
        print("mode: " + settings.routerPreference.raw)
        print("codex-home: " + (settings.agentOverrides.codexHome ?? "auto"))
        print("codex-path: " + (settings.agentOverrides.codexPath ?? "auto"))
        print("claude-home: " + (settings.agentOverrides.claudeHome ?? "auto"))
        for kind in TaskKind.allCases { print("rule \(kind.rawValue): " + (settings.taskAssignments[kind] ?? "auto")) }
        #if os(macOS)
        print("(macOS: the Coderation app's settings take precedence when it is installed)")
        #endif
    }
case "update":
    guard words.count == 2, words[1] == "check" else { fail("usage: quotapilot update check [--channel stable|latest] [--json]", code: 2) }
    for argument in arguments where argument.hasPrefix("-") && !["--channel", "--json"].contains(argument) { fail("Unknown option \(argument) for update check", code: 2) }
    var channel = loadSettings().updateChannelValue
    if arguments.contains("--channel") {
        guard let given = UpdateChannel.parse(option("--channel")) else { fail("--channel must be stable or latest", code: 2) }
        channel = given
    }
    let executable = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().path
    #if os(macOS)
    let updateOS = UpdateOS.macOS
    #elseif os(Windows)
    let updateOS = UpdateOS.windows
    #else
    let updateOS = UpdateOS.linux
    #endif
    #if arch(arm64)
    let updateArch = "arm64"
    #else
    let updateArch = "x64"
    #endif
    switch UpdateFetcher.fetch() {
    case .failure(let failure):
        AppLog.shared.warn("update.check.failed", ["error": String(describing: failure)])
        if wantsJSON { printJSON(["current": version, "channel": channel.rawValue, "error": String(describing: failure)]) }
        fail("Could not check for updates (\(failure)). Nothing was changed.")
    case .success(let releases):
        let kind = UpdatePlan.detect(os: updateOS, executablePath: executable, fileExists: { FileManager.default.fileExists(atPath: $0) })
        let result = UpdateCheckResult(current: version, channel: channel, latest: ReleaseFeed.newest(in: releases, channel: channel), kind: kind, arch: updateArch)
        AppLog.shared.info("update.check.ok", ["channel": channel.rawValue, "kind": String(describing: kind)])
        if wantsJSON { printJSON(result.json()) } else { print(result.text()) }
    }
case "deepseek":
    deepSeekCommand(Array(arguments.drop { $0 != "deepseek" }.dropFirst()))
case "api-usage":
    apiUsageCommand(Array(arguments.drop { $0 != "api-usage" }.dropFirst()), settings: loadSettings())
case "logs":
    let count = option("--tail").flatMap { Int($0) } ?? 50
    guard count > 0, count <= 5000 else { fail("--tail must be a number between 1 and 5000", code: 2) }
    let lines = AppLog.tail(count)
    if lines.isEmpty { print("No log lines yet. The log folder is " + AppLog.directory().path) } else { print(lines.joined(separator: "\n")) }
case "doctor":
    let settings = loadSettings()
    let report = DoctorReport.complete(version: version, home: Portable.userHome().path, overrides: settings.agentOverrides,
                                       settings: settings, stateDirectory: stateDirectory)
    // --diagnostics: the whole report redacted (e-mail addresses or ids inside paths), as "Report a problem" and Copy diagnostics use it.
    if wantsJSON { printJSON(report.json()) } else if arguments.contains("--diagnostics") { print(report.diagnosticsText()) } else { print(report.text()) }
case "uninstall":
    let keepData = arguments.contains("--keep-data"), dryRun = arguments.contains("--dry-run"), assumeYes = arguments.contains("--yes")
    for argument in arguments where argument.hasPrefix("-") && !["--keep-data", "--dry-run", "--yes", "--json"].contains(argument) {
        fail("Unknown option \(argument) for uninstall\n\n" + usage, code: 2)
    }
    if words.count > 1 { fail("uninstall takes no arguments, only options\n\n" + usage, code: 2) }
    // QUOTAPILOT_HOME (tests, trials) works on another home folder only: no inherited XDG/LOCALAPPDATA/CODEX_HOME/CLAUDE_CONFIG_DIR
    // and no preferences, keychain or registry access.
    let uninstallContext: UninstallContext = {
        let executable = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath().path
        if let other = ProcessInfo.processInfo.environment["QUOTAPILOT_HOME"], !other.isEmpty {
            return UninstallContext.isolated(home: URL(fileURLWithPath: other, isDirectory: true), keepData: keepData, executablePath: executable)
        }
        return UninstallContext(keepData: keepData, executablePath: executable)
    }()
    let steps = Uninstaller.plan(uninstallContext)
    let changes = steps.filter { $0.kind != .note }
    func stepObject(_ step: UninstallStep, _ outcome: UninstallOutcome?) -> [String: Any] {
        var object: [String: Any] = ["kind": step.kind.rawValue, "category": step.category.rawValue, "title": step.title]
        if let path = step.path { object["path"] = path }
        if let outcome { object["status"] = outcome.status.rawValue; object["detail"] = outcome.detail; if let backup = outcome.backup { object["backup"] = backup } }
        return object
    }
    func printPlan() {
        let titles: [(UninstallStep.Category, String)] = [(.agents, "Changes made to other tools (reverted; edited files are backed up first)"),
                                                          (.autostart, "Start at login"), (.links, "Links to the app"), (.data, "Settings and data"), (.notes, "Also")]
        for (category, heading) in titles {
            let group = steps.filter { $0.category == category }
            if group.isEmpty { continue }
            print(heading + ":")
            for step in group { print("  - " + step.title) }
        }
    }
    if dryRun {
        if wantsJSON { printJSON(["dryRun": true, "keepData": keepData, "steps": steps.map { stepObject($0, nil) }]) }
        else if steps.isEmpty { print("Nothing to remove.") }
        else { print("quotapilot uninstall would remove:\n"); printPlan(); print("\nDry run: nothing was changed.") }
        exit(0)
    }
    if changes.isEmpty {
        if wantsJSON { printJSON(["dryRun": false, "keepData": keepData, "steps": steps.map { stepObject($0, nil) }, "failed": 0]) }
        else { print("Nothing to remove."); for step in steps { print("Note: " + step.title) } }
        exit(0)
    }
    // The running app would write its settings again right after they are removed.
    if uninstallContext.system.appIsRunning() {
        fail("The Coderation app is running. Quit it first, or use its menu item \"Uninstall Coderation…\", which does the same and also removes the app.", code: 3)
    }
    if !assumeYes {
        #if !os(Windows)
        let interactive = isatty(0) != 0
        #else
        let interactive = true
        #endif
        guard interactive else { fail("Not confirmed: there is no terminal to ask on. Run `quotapilot uninstall --dry-run` to see the plan and add --yes to apply it.", code: 2) }
        // The question and the plan go to stderr when --json owns stdout.
        let note: (String) -> Void = { text in if wantsJSON { FileHandle.standardError.write(Data((text + "\n").utf8)) } else { print(text) } }
        note("quotapilot uninstall will remove:\n"); if !wantsJSON { printPlan() } else { for step in steps { note("  - " + step.title) } }
        FileHandle.standardError.write(Data("\nRemove all of this? [y/N] ".utf8))
        // No input at all (end of file: a pipe, or a console that is not interactive) counts as "not confirmed", not as "no".
        guard let reply = readLine() else {
            FileHandle.standardError.write(Data("\nNot confirmed: no answer could be read. Nothing was changed; add --yes to apply the plan.\n".utf8)); exit(2)
        }
        guard ["y", "yes"].contains(reply.trimmingCharacters(in: .whitespaces).lowercased()) else {
            FileHandle.standardError.write(Data("Nothing was changed.\n".utf8)); exit(4)
        }
    }
    let outcomes = Uninstaller.run(steps, uninstallContext) { outcome in
        guard !wantsJSON, outcome.step.kind != .note else { return }
        switch outcome.status {
        case .done: print((outcome.step.kind == .revertStatusLine ? "reverted " : "removed  ") + outcome.step.title + (outcome.detail.isEmpty ? "" : " (" + outcome.detail + ")"))
        case .skipped: print("skipped  " + outcome.step.title + " (" + outcome.detail + ")")
        case .failed: FileHandle.standardError.write(Data(("FAILED   " + outcome.step.title + ": " + outcome.detail + "\n").utf8))
        }
        if let backup = outcome.backup { print("         backup: " + backup) }
    }
    let failedCount = outcomes.filter { $0.status == .failed }.count
    if wantsJSON {
        printJSON(["dryRun": false, "keepData": keepData, "failed": failedCount, "steps": outcomes.map { stepObject($0.step, $0) }])
    } else {
        for outcome in outcomes where outcome.step.kind == .note { print("Note: " + outcome.step.title) }
        print(failedCount == 0 ? "\nCoderation's settings and connections are removed." : "\n\(failedCount) step(s) failed; see above. Nothing else was touched.")
    }
    exit(failedCount == 0 ? 0 : 1)
default:
    fail("Unknown command \(command)\n\n" + usage, code: 2)
}
