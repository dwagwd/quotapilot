import Foundation

/// Supplementary, approximate Claude numbers from the Claude desktop app's own local file `plan-usage-history.json`.
///
/// Most people now use Claude Code inside the Claude desktop app, which never runs the status line, so the status line goes quiet.
/// The desktop app keeps a small history of the plan usage it was shown (version 2: `{"version":2,"samples":[{"t":<ms>,"org":"<id>",
/// "u":{"fh":<five-hour %>,"sd":<seven-day %>}}]}`). It is written mostly when the app starts, so a sample is an anchor, not live data.
/// Between anchors the current percentage is estimated from the Claude Code token logs written since the anchor, scaled by the tokens
/// per percentage point seen between recent anchors.
///
/// Rules this file keeps (docs/providers.md, PRIVACY.md):
/// - Only this one file is read, and only the timestamp and the two percentages of each sample. The organization id is used to tell
///   organizations apart inside one run and is kept only as a hash made with a random value that is never saved. No credential, cookie,
///   token or other Claude app file is read; no network is used.
/// - The Claude Code status line stays the authoritative source: whenever it has a reading for a window that is fresh, or newer than the
///   anchor, no estimate for that window exists at all.
/// - Every value from here is an estimate (`WindowItem.isEstimate`, shown with "≈" and greyed). The router and alerts never use one.
public enum ClaudeDesktopUsage {
    /// Source tag of the anchors in the usage history.
    public static let sourceTag = "claude-desktop-anchor"
    public static let fiveHourID = "claude:five_hour:desktop"
    public static let sevenDayID = "claude:seven_day:desktop"
    /// Names the file for tests and for people whose app keeps it elsewhere.
    /// The override is honoured only when it names the history file itself (`plan-usage-history.json`, in any folder): the override
    /// moves the file, it never makes QuotaPilot read some other file.
    static func customPath(_ environment: [String: String], platform: Platform = .current) -> String? {
        guard let custom = environment[pathEnvironmentKey], !custom.isEmpty else { return nil }
        // A backslash separates path parts on Windows only; on POSIX it is an ordinary file-name character.
        let normalized = platform == .windows ? custom.replacingOccurrences(of: "\\", with: "/") : custom
        let name = normalized.split(separator: "/").last.map(String.init) ?? ""
        return name.caseInsensitiveCompare(fileName) == .orderedSame ? custom : nil
    }
    public static let pathEnvironmentKey = "QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE"
    /// `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE=off` (or 0, false, none) switches the source off, like `quotapilot config claude-desktop off`.
    public static func disabledByEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        guard let value = environment[pathEnvironmentKey]?.lowercased() else { return false }
        return ["off", "0", "false", "no", "none"].contains(value)
    }
    /// The file is a few KB; anything larger is not the file we expect.
    static let maxFileBytes = 8 * 1_048_576
    static let maxSamples = 4000

    public enum Platform { case macOS, windows, linux
        public static var current: Platform {
            #if os(Windows)
            return .windows
            #elseif os(macOS)
            return .macOS
            #else
            return .linux
            #endif
        }
    }

    /// Where the Claude desktop app keeps the file: macOS `~/Library/Application Support/Claude/`, Windows `%APPDATA%\Claude\`,
    /// Linux `$XDG_CONFIG_HOME/Claude/` (`~/.config/Claude/`). `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE` overrides all of them.
    /// On Windows the app may be installed as an MSIX or Squirrel package, which keeps its data elsewhere, so the other known homes
    /// are tried too (see `candidates`). The first that holds the file wins; none of them is ever searched for any other file.
    public static func pathString(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  home: String = Portable.userHome().path,
                                  platform: Platform = .current,
                                  exists: (String) -> Bool = { Portable.status($0)?.isRegular ?? false },
                                  listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> String {
        if let custom = customPath(environment, platform: platform) { return custom }
        let all = candidates(environment: environment, home: home, platform: platform, listDirectory: listDirectory)
        return all.first(where: exists) ?? all[0]
    }

    /// Every place the file is looked for, the expected one first. Only the exact file name `plan-usage-history.json` is ever used.
    public static func candidates(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  home: String = Portable.userHome().path,
                                  platform: Platform = .current,
                                  listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> [String] {
        func join(_ base: String, _ parts: [String], _ separator: String) -> String {
            var result = base
            for part in parts { result += (result.hasSuffix(separator) ? "" : separator) + part }
            return result
        }
        switch platform {
        case .macOS:
            return [join(home, ["Library", "Application Support", "Claude", fileName], "/")]
        case .windows:
            let appData = environment["APPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? join(home, ["AppData", "Roaming"], "\\")
            let local = environment["LOCALAPPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? join(home, ["AppData", "Local"], "\\")
            var result = [join(appData, ["Claude", fileName], "\\"),
                          join(local, ["Claude", fileName], "\\"),
                          join(local, ["AnthropicClaude", fileName], "\\")]
            let packages = join(local, ["Packages"], "\\")
            for name in listDirectory(packages).sorted() where name.lowercased().hasPrefix("claude_") {
                result.append(join(packages, [name, "LocalCache", "Roaming", "Claude", fileName], "\\"))
                result.append(join(packages, [name, "LocalCache", "Local", "Claude", fileName], "\\"))
            }
            // Last resort for an install layout not known yet: look for that exact file name, a few levels down, inside the Claude and
            // Anthropic folders of the two app-data homes. Nothing else is listed and no other file is ever opened.
            for found in discoverWindows(appData: appData, local: local, listDirectory: listDirectory) where !result.contains(found) { result.append(found) }
            return result
        case .linux:
            let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? join(home, [".config"], "/")
            return [join(config, ["Claude", fileName], "/")]
        }
    }
    /// How deep and how wide the search for `plan-usage-history.json` goes inside a Claude or Anthropic folder.
    static let discoveryDepth = 3
    static let discoveryEntryLimit = 200

    /// Finds `plan-usage-history.json` below `Claude*` and `Anthropic*` folders of `%LOCALAPPDATA%` and `%APPDATA%` (depth-limited, exact
    /// file name only). `listDirectory` answers with names; a file or a missing folder lists as empty, so no separate type check is needed.
    static func discoverWindows(appData: String, local: String, listDirectory: (String) -> [String]) -> [String] {
        var found: [String] = []
        func join(_ base: String, _ name: String) -> String { base + (base.hasSuffix("\\") ? "" : "\\") + name }
        func walk(_ dir: String, _ left: Int) {
            let names = Array(listDirectory(dir).sorted().prefix(discoveryEntryLimit))
            for name in names where name.caseInsensitiveCompare(fileName) == .orderedSame { found.append(join(dir, name)) }
            guard left > 0 else { return }
            for name in names where name.caseInsensitiveCompare(fileName) != .orderedSame && !name.contains(".") { walk(join(dir, name), left - 1) }
        }
        var roots: [String] = []
        for base in [local, appData] {
            for name in listDirectory(base).sorted() {
                let lower = name.lowercased()
                if lower.hasPrefix("claude") || lower.hasPrefix("anthropic") { roots.append(join(base, name)) }
            }
        }
        for root in roots { walk(root, discoveryDepth) }
        return found
    }

    public static func path(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = Portable.userHome().path,
                            platform: Platform = .current) -> URL {
        URL(fileURLWithPath: pathString(environment: environment, home: home, platform: platform))
    }
    public static let fileName = "plan-usage-history.json"

    /// One sample of the file: when the desktop app recorded it and the two percentages (nil when a field is missing or out of range).
    public struct Anchor: Equatable {
        /// Seconds since 1970 (the file has milliseconds).
        public let time: Double
        public let fiveHour: Double?
        public let sevenDay: Double?
        /// Distinguishes organizations inside one run. A hash with a value made at process start: it never matches across runs, is never
        /// written anywhere and cannot be turned back into the organization id.
        let organization: String
    }

    private static let processSalt = UUID().uuidString
    private static func hashOrganization(_ raw: String) -> String { String(Portable.sha256Hex(processSalt + "|desktop-org|" + raw).prefix(16)) }

    /// What the file holds for the organization that wrote the newest sample.
    public struct File: Equatable {
        /// That organization's samples, oldest first.
        public var anchors: [Anchor] = []
        /// When samples were recorded that name another organization, or none. Times only: nothing about the other organization leaves here.
        public var otherOrganizations: [Double] = []
        /// The oldest sample read, of any organization. Nothing can be said about earlier times.
        public var oldest: Double?
        public init() {}
    }

    /// The samples of the organization that wrote the newest sample, oldest first. Version 2 only: any other version, a damaged file or
    /// one without usable samples gives an empty list (nothing is guessed). `now` rejects samples dated in the future.
    public static func parse(_ data: Data, now: Double = Date().timeIntervalSince1970) -> [Anchor] { parseFile(data, now: now).anchors }

    static func parseFile(_ data: Data, now: Double = Date().timeIntervalSince1970) -> File {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["version"] as? Int == 2,
              let samples = object["samples"] as? [Any] else { return File() }
        var anchors: [Anchor] = []
        var seen: [(time: Double, organization: String?)] = []
        // Newest samples win when the file is over the cap, whatever order it is written in.
        let dictionaries = samples.compactMap { $0 as? [String: Any] }
            .sorted { (($0["t"] as? NSNumber)?.doubleValue ?? 0) < (($1["t"] as? NSNumber)?.doubleValue ?? 0) }
        for sample in dictionaries.suffix(maxSamples) {
            guard let millis = (sample["t"] as? NSNumber)?.doubleValue, millis.isFinite, millis > 0 else { continue }
            let time = millis / 1000
            guard time <= now + 300 else { continue }
            let organization = (sample["org"] as? String).flatMap { $0.isEmpty ? nil : hashOrganization($0) }
            seen.append((time, organization))
            guard let organization, let usage = sample["u"] as? [String: Any] else { continue }
            func percent(_ key: String) -> Double? {
                guard let n = usage[key] as? NSNumber else { return nil }
                let v = n.doubleValue
                return v.isFinite && (0...100).contains(v) ? v : nil
            }
            let five = percent("fh"), seven = percent("sd")
            guard five != nil || seven != nil else { continue }
            anchors.append(Anchor(time: time, fiveHour: five, sevenDay: seven, organization: organization))
        }
        guard let newest = anchors.max(by: { $0.time < $1.time }) else { return File() }
        var file = File()
        file.anchors = anchors.filter { $0.organization == newest.organization }.sorted { $0.time < $1.time }
        file.otherOrganizations = seen.filter { $0.organization != newest.organization }.map(\.time)
        file.oldest = seen.map(\.time).min()
        return file
    }

    /// Reads and parses the file; an empty list when it is missing, unreadable, too large or not version 2.
    public static func load(at url: URL = path(), now: Double = Date().timeIntervalSince1970) -> [Anchor] { loadFile(at: url, now: now).anchors }

    public static func loadFile(at url: URL = path(), now: Double = Date().timeIntervalSince1970) -> File {
        guard let status = Portable.status(url.path), status.isRegular, status.size <= UInt64(maxFileBytes),
              let data = try? Data(contentsOf: url) else { return File() }
        return parseFile(data, now: now)
    }

    // MARK: Estimate

    public enum Kind: String { case anchor, estimate }

    public struct Reading: Equatable {
        public let id: String
        public let name: String
        public let windowDurationMins: Int
        /// The value to show: the anchor itself, or the anchor plus the token-based estimate (never above 100).
        public let usedPercent: Double
        public let anchorPercent: Double
        public let anchorAt: Double
        public let kind: Kind
    }

    public struct Result: Equatable {
        public let readings: [Reading]
        /// Time of the newest anchor behind any reading: "as of".
        public var asOf: Double { readings.map(\.anchorAt).max() ?? 0 }
        /// Estimate windows for display only. Flagged `isEstimate`, so the router never counts them.
        public func windowItems() -> [WindowItem] {
            readings.map { reading in
                WindowItem(id: reading.id, name: reading.name,
                           window: QuotaWindow(usedPercent: reading.usedPercent, windowDurationMins: reading.windowDurationMins, resetsAt: nil),
                           isEstimate: true)
            }
        }
    }

    static let fiveHourSeconds: Double = 5 * 3600
    static let sevenDaySeconds: Double = 7 * 86400
    /// Without a known weekly reset time, a seven-day anchor is trusted for this long only (a reset it cannot see would make it wrong).
    public static let sevenDayCapWithoutCadence: Double = 24 * 3600
    /// Anchors used for calibration reach this far back, and so do the token logs read for it.
    public static let calibrationLookback: Double = 8 * 86400
    /// Pairs of anchors (consecutive, same window, a rise of at least `minimumRise` points) needed before tokens are turned into percent.
    static let minimumPairs = 2
    static let minimumRise: Double = 2
    static let maxPairs = 6

    /// When the weekly window resets, as far as it is known. Seven-day windows reset on a fixed weekly rhythm, so one observed reset
    /// predicts all the others: the reset happened somewhere in `lo ... hi`, and again every 7 days after and before.
    public struct Cadence: Equatable {
        public let lo: Double, hi: Double
        /// Whether a reset may fall in `(from, to]`.
        public func resetPossible(from: Double, to: Double) -> Bool {
            guard to > from else { return false }
            if hi - lo >= ClaudeDesktopUsage.sevenDaySeconds { return true }
            let week = ClaudeDesktopUsage.sevenDaySeconds
            let k = ((to - lo) / week).rounded(.down)
            return hi + k * week > from
        }
    }

    /// The weekly cadence: the status line's own seven-day `resetsAt` when it has one (exact), otherwise the newest drop of `sd` between two
    /// anchors (the reset fell between them). nil when neither exists.
    public static func weeklyCadence(anchors: [Anchor], status: ClaudeStatusLine.Reading?) -> Cadence? {
        if let reset = status?.snapshot.limits.windows().first(where: { $0.id.hasPrefix("claude:seven_day") })?.window.resetsAt, reset.isFinite {
            return Cadence(lo: reset, hi: reset)
        }
        let seven = anchors.filter { $0.sevenDay != nil }
        for (first, second) in zip(seven, seven.dropFirst()).reversed() where second.sevenDay! < first.sevenDay! - 1 {
            return Cadence(lo: first.time, hi: second.time)
        }
        return nil
    }

    /// Tokens per percentage point from consecutive anchors: for each pair inside one window cycle whose percentage rose, the weighted
    /// tokens logged between the two anchors divided by the rise. The median of the newest pairs, or nil when fewer than
    /// `minimumPairs` exist (the estimate then shows the anchor alone). `spansReset` rejects a pair a reset may fall inside.
    static func tokensPerPercent(anchors: [Anchor], value: (Anchor) -> Double?, maxGap: Double, tokens: [WeightedTokens],
                                 spansReset: (Double, Double) -> Bool = { _, _ in false }) -> Double? {
        let dated = anchors.compactMap { anchor in value(anchor).map { (time: anchor.time, percent: $0) } }
        var ratios: [Double] = []
        for (first, second) in zip(dated, dated.dropFirst()) {
            let rise = second.percent - first.percent
            guard rise >= minimumRise, second.time - first.time <= maxGap, second.time > first.time, !spansReset(first.time, second.time) else { continue }
            let used = tokens.filter { $0.time > first.time && $0.time <= second.time }.reduce(0) { $0 + $1.weight }
            if used > 0 { ratios.append(used / rise) }
        }
        let recent = Array(ratios.suffix(maxPairs))
        guard recent.count >= minimumPairs else { return nil }
        let sorted = recent.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    public struct WeightedTokens: Equatable { public let time: Double; public let weight: Double
        public init(time: Double, weight: Double) { self.time = time; self.weight = weight } }

    /// Tokens that count toward the plan: input, cache writes and output. Cache reads are left out (they are cheap and swamp the rest).
    public static func weight(_ usage: TokenBreakdown) -> Double { usage.input + usage.cacheWrite + usage.output }

    /// The estimate for each window, or nil when there is nothing to show. `status` is the Claude Code status-line reading (the
    /// authoritative source): a window it has a current reading for that is fresh, or newer than the anchor, gets no estimate.
    /// `tokensSince(t)` returns the weighted Claude Code tokens logged after `t`; `calibration` the tokens per percent for each window.
    /// Known limitation: a five-hour window can reset at any time (it starts with the first message), so a five-hour anchor can describe
    /// a window that already ended; that is why it expires after five hours. A seven-day anchor is refused when a weekly reset may have
    /// fallen after it (see `Cadence`), and without any known weekly reset it is trusted for 24 hours only.
    public static func estimate(anchors: [Anchor], status: ClaudeStatusLine.Reading?, now: Double,
                                tokensSince: (Double) -> Double, calibration: (fiveHour: Double?, sevenDay: Double?)) -> Result? {
        let current = status.map { ClaudeStatusLine.currentWindows($0, now: now) } ?? []
        func statusWins(prefix: String, anchorTime: Double) -> Bool {
            guard let status, current.contains(where: { $0.id.hasPrefix(prefix) }) else { return false }
            let fresh = !status.isStale(now: now)
            return fresh || status.updatedAt >= anchorTime
        }
        // The status line saw this window reset after the anchor was written: the anchor describes the previous window.
        func resetSince(prefix: String, anchorTime: Double) -> Bool {
            status?.snapshot.limits.windows().contains { item in
                guard item.id.hasPrefix(prefix), let reset = item.window.resetsAt else { return false }
                return reset > anchorTime && reset <= now
            } ?? false
        }
        let cadence = weeklyCadence(anchors: anchors, status: status)
        var readings: [Reading] = []
        func reading(id: String, name: String, minutes: Int, maxAge: Double, prefix: String, calibration: Double?, weekly: Bool,
                     pick: (Anchor) -> Double?) {
            // A sample a few seconds in the future (clock skew) is skipped in favour of the newest one that is not.
            guard let anchor = anchors.last(where: { $0.time <= now && pick($0) != nil }), let anchored = pick(anchor) else { return }
            let age = now - anchor.time
            var limit = maxAge
            if weekly {
                if let cadence { if cadence.resetPossible(from: anchor.time, to: now) { return } }
                else { limit = min(limit, sevenDayCapWithoutCadence) }
            }
            guard age <= limit, !statusWins(prefix: prefix, anchorTime: anchor.time), !resetSince(prefix: prefix, anchorTime: anchor.time) else { return }
            var value = anchored, kind = Kind.anchor
            if let calibration, calibration > 0 {
                let used = tokensSince(anchor.time)
                if used > 0 { value = min(100, anchored + used / calibration); kind = .estimate }
            }
            readings.append(Reading(id: id, name: name, windowDurationMins: minutes, usedPercent: value, anchorPercent: anchored,
                                    anchorAt: anchor.time, kind: kind))
        }
        reading(id: fiveHourID, name: "Claude Code", minutes: 300, maxAge: fiveHourSeconds, prefix: "claude:five_hour",
                calibration: calibration.fiveHour, weekly: false) { $0.fiveHour }
        reading(id: sevenDayID, name: "Claude Code", minutes: 10080, maxAge: sevenDaySeconds, prefix: "claude:seven_day",
                calibration: calibration.sevenDay, weekly: true) { $0.sevenDay }
        return readings.isEmpty ? nil : Result(readings: readings)
    }

    /// The anchors as usage-history observations (source `claude-desktop-anchor`), so the trend can show them next to the exact readings.
    /// The window ids end in `:desktop`, which keeps them apart from the status line's own windows. No account is attached: `parse` already
    /// separates organizations, and a per-run value would make every run look like a new account (and record the same anchor again).
    public static func historyObservations(_ anchors: [Anchor], now: Double) -> [HistoryQuotaObservation] {
        anchors.flatMap { anchor -> [HistoryQuotaObservation] in
            var list: [HistoryQuotaObservation] = []
            if let v = anchor.fiveHour {
                list.append(HistoryQuotaObservation(time: anchor.time, windowID: fiveHourID, name: "Claude desktop app (estimate)", durationMins: 300,
                                                    usedPercent: v, resetsAt: nil, account: nil, source: sourceTag))
            }
            if let v = anchor.sevenDay {
                list.append(HistoryQuotaObservation(time: anchor.time, windowID: sevenDayID, name: "Claude desktop app (estimate)", durationMins: 10080,
                                                    usedPercent: v, resetsAt: nil, account: nil, source: sourceTag))
            }
            return list
        }
    }

    // MARK: Diagnostics (`quotapilot doctor`)

    public struct Diagnostics: Equatable {
        public let enabled: Bool
        public let path: String
        public let exists: Bool
        public let anchors: Int
        public let newestAgeSeconds: Double?
        /// `none`, or the windows that have a tokens-per-percent calibration (`five_hour`, `seven_day`).
        public let calibration: String
        /// Every place that was checked, in order, with whether the file is there (shown by `doctor`).
        public var searched: [Candidate] = []
    }
    public struct Candidate: Equatable { public let path: String; public let exists: Bool
        public init(path: String, exists: Bool) { self.path = path; self.exists = exists } }

    /// What `doctor` reports: the resolved path, whether it exists, how many usable anchors it holds, how old the newest is and the saved
    /// calibration. Never the organization id.
    public static func diagnostics(enabled: Bool, environment: [String: String] = ProcessInfo.processInfo.environment,
                                   home: String = Portable.userHome().path, platform: Platform = .current,
                                   stateDirectory: URL = Portable.stateDirectory(), now: Double = Date().timeIntervalSince1970,
                                   exists existsAt: (String) -> Bool = { Portable.status($0)?.isRegular ?? false },
                                   listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }) -> Diagnostics {
        let on = enabled && !disabledByEnvironment(environment)
        let path = pathString(environment: environment, home: home, platform: platform, exists: existsAt, listDirectory: listDirectory)
        let searchedPaths: [String]
        if let custom = customPath(environment, platform: platform) { searchedPaths = [custom] }
        else { searchedPaths = candidates(environment: environment, home: home, platform: platform, listDirectory: listDirectory) }
        // Turned off (setting or environment): nothing is read, so doctor reads no samples or calibration either.
        guard on else {
            return Diagnostics(enabled: false, path: path, exists: false, anchors: 0, newestAgeSeconds: nil, calibration: "none",
                               searched: searchedPaths.map { Candidate(path: $0, exists: false) })
        }
        let searched = searchedPaths.map { Candidate(path: $0, exists: existsAt($0)) }
        let exists = existsAt(path)
        let anchors = exists ? load(at: URL(fileURLWithPath: path), now: now) : []
        var calibration = "none"
        if let data = try? Data(contentsOf: stateDirectory.appendingPathComponent("claude-desktop-calibration.json")),
           let cache = try? JSONDecoder().decode(ClaudeDesktopEstimator.Cache.self, from: data) {
            let names = [cache.fiveHour != nil ? "five_hour" : nil, cache.sevenDay != nil ? "seven_day" : nil].compactMap { $0 }
            if !names.isEmpty { calibration = names.joined(separator: ",") }
        }
        return Diagnostics(enabled: on, path: path, exists: exists, anchors: anchors.count,
                           newestAgeSeconds: anchors.last.map { max(0, now - $0.time) }, calibration: calibration, searched: searched)
    }
}

/// Reads the anchors and the Claude Code logs and answers "what is Claude's usage now, as an estimate". One instance per process; the
/// macOS app keeps it so the log scanner reads only appended bytes. Calibration is saved next to the history (`claude-desktop-calibration.json`)
/// and recomputed only when a new anchor appears (or the log sources change), so the many short-lived `status --json` runs of the tray
/// read just the logs written since the newest anchor, and nothing at all when no reading is possible.
public final class ClaudeDesktopEstimator {
    struct Cache: Codable { var anchorAt: Double; var fiveHour: Double?; var sevenDay: Double?; var computedAt: Double; var key: String? }

    /// What the estimator may do right now. Set it before each `current` call from the person's settings: nothing is cached across a change.
    public struct Configuration {
        /// `quotapilot config claude-desktop off` (or the environment switch): no file is read, no estimate exists.
        public var enabled = true
        /// The Claude Code log sources, or nil while the agent-log setting is off (then only the anchors are shown, no log is read).
        public var logSources: [AgentLogScanner.Source]?
        public init(enabled: Bool = true, logSources: [AgentLogScanner.Source]?) { self.enabled = enabled; self.logSources = logSources }
        var key: String? { logSources.map { $0.map(\.root.path).sorted().joined(separator: "|") } }
    }

    public var configuration: Configuration
    private let anchorsURL: URL
    private let cacheURL: URL
    private let environment: [String: String]
    private var scanner: AgentLogScanner?
    private var scannerKey: String?
    private var scannedFrom: Double = .infinity
    private var tokens: [ClaudeDesktopUsage.WeightedTokens] = []
    private var seen: [String: Double] = [:]
    public private(set) var lastAnchors: [ClaudeDesktopUsage.Anchor] = []

    public init(anchorsURL: URL = ClaudeDesktopUsage.path(), stateDirectory: URL = Portable.stateDirectory(), configuration: Configuration,
                environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.anchorsURL = anchorsURL
        self.cacheURL = stateDirectory.appendingPathComponent("claude-desktop-calibration.json")
        self.configuration = configuration
        self.environment = environment
    }

    /// Adds the Claude events logged since `from` (never reads earlier ones twice) and forgets those older than the calibration lookback.
    private func ensureTokens(from: Double, now: Double, sources: [AgentLogScanner.Source]) {
        let key = configuration.key
        if scanner == nil || from < scannedFrom || scannerKey != key {
            scanner = AgentLogScanner(sources: sources.filter { $0.provider == "claude" }); scannerKey = key
            scannedFrom = from; tokens = []; seen = [:]
        }
        guard let scanner else { return }
        for event in scanner.scan(windowStart: scannedFrom, now: now) where event.provider == "claude" {
            guard seen.updateValue(event.timestamp, forKey: event.dedupeKey) == nil else { continue }
            tokens.append(.init(time: event.timestamp, weight: ClaudeDesktopUsage.weight(event.usage)))
        }
        let floor = now - ClaudeDesktopUsage.calibrationLookback
        tokens.removeAll { $0.time < floor }
        seen = seen.filter { $0.value >= floor }
    }

    private func dropScanner() { scanner = nil; scannerKey = nil; scannedFrom = .infinity; tokens = []; seen = [:] }

    private func loadCache() -> Cache? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }
    private func saveCache(_ cache: Cache) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The app and short-lived tray polls can write at the same time.
        let temp = cacheURL.appendingPathExtension(UUID().uuidString + ".tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if !Portable.atomicReplace(cacheURL, with: temp) { try? FileManager.default.removeItem(at: temp) }
    }

    /// The current estimate. `status` is the Claude Code status-line reading; it wins whenever it is fresh or newer than the anchor.
    public func current(status: ClaudeStatusLine.Reading?, now: Double = Date().timeIntervalSince1970) -> ClaudeDesktopUsage.Result? {
        guard configuration.enabled, !ClaudeDesktopUsage.disabledByEnvironment(environment) else { dropScanner(); lastAnchors = []; return nil }
        let anchors = ClaudeDesktopUsage.load(at: anchorsURL, now: now)
        lastAnchors = anchors
        let none: (fiveHour: Double?, sevenDay: Double?) = (nil, nil)
        // Nothing to compute (the anchors are too old, or the status line covers every window): no log is read.
        guard let newest = anchors.last, now - newest.time <= ClaudeDesktopUsage.sevenDaySeconds,
              let anchorOnly = ClaudeDesktopUsage.estimate(anchors: anchors, status: status, now: now, tokensSince: { _ in 0 }, calibration: none) else { return nil }
        // Agent logs off: the anchors alone, and the scanner of an earlier run is gone.
        guard let sources = configuration.logSources else { dropScanner(); return anchorOnly }
        let key = configuration.key
        let cadence = ClaudeDesktopUsage.weeklyCadence(anchors: anchors, status: status)
        var calibration = none
        if let cache = loadCache(), cache.anchorAt == newest.time, cache.key == key {
            calibration = (cache.fiveHour, cache.sevenDay)
            let calibratedAnchors = anchorOnly.readings.compactMap { reading -> Double? in
                let rate = reading.id == ClaudeDesktopUsage.fiveHourID ? calibration.fiveHour : calibration.sevenDay
                return rate.map { _ in reading.anchorAt }
            }
            guard let oldest = calibratedAnchors.min() else { return anchorOnly }
            ensureTokens(from: max(oldest, now - ClaudeDesktopUsage.calibrationLookback), now: now, sources: sources)
        } else {
            let from = now - ClaudeDesktopUsage.calibrationLookback
            ensureTokens(from: from, now: now, sources: sources)
            // Only anchors whose whole interval is inside the scanned range: a pair that straddles `from` would count too few tokens.
            let recent = anchors.filter { $0.time >= from }
            let weekly: (Double, Double) -> Bool = { a, b in cadence?.resetPossible(from: a, to: b) ?? false }
            calibration = (ClaudeDesktopUsage.tokensPerPercent(anchors: recent, value: { $0.fiveHour }, maxGap: ClaudeDesktopUsage.fiveHourSeconds, tokens: tokens),
                           ClaudeDesktopUsage.tokensPerPercent(anchors: recent, value: { $0.sevenDay }, maxGap: ClaudeDesktopUsage.sevenDaySeconds, tokens: tokens,
                                                               spansReset: weekly))
            saveCache(Cache(anchorAt: newest.time, fiveHour: calibration.fiveHour, sevenDay: calibration.sevenDay, computedAt: now, key: key))
        }
        return ClaudeDesktopUsage.estimate(anchors: anchors, status: status, now: now, tokensSince: { [tokens] since in
            tokens.filter { $0.time > since }.reduce(0) { $0 + $1.weight }
        }, calibration: calibration) ?? anchorOnly
    }
}
