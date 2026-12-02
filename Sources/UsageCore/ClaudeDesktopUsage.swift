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
    public static let pathEnvironmentKey = "QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE"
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
    public static func pathString(environment: [String: String] = ProcessInfo.processInfo.environment,
                                  home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                                  platform: Platform = .current) -> String {
        if let custom = environment[pathEnvironmentKey], !custom.isEmpty { return custom }
        func join(_ base: String, _ parts: [String], _ separator: String) -> String {
            var result = base
            for part in parts { result += (result.hasSuffix(separator) ? "" : separator) + part }
            return result
        }
        switch platform {
        case .macOS:
            return join(home, ["Library", "Application Support", "Claude", fileName], "/")
        case .windows:
            let appData = environment["APPDATA"].flatMap { $0.isEmpty ? nil : $0 } ?? join(home, ["AppData", "Roaming"], "\\")
            return join(appData, ["Claude", fileName], "\\")
        case .linux:
            let config = environment["XDG_CONFIG_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? join(home, [".config"], "/")
            return join(config, ["Claude", fileName], "/")
        }
    }
    public static func path(environment: [String: String] = ProcessInfo.processInfo.environment,
                            home: String = FileManager.default.homeDirectoryForCurrentUser.path,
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

    /// The samples of the organization that wrote the newest sample, oldest first. Version 2 only: any other version, a damaged file or
    /// one without usable samples gives an empty list (nothing is guessed). `now` rejects samples dated in the future.
    public static func parse(_ data: Data, now: Double = Date().timeIntervalSince1970) -> [Anchor] {
        guard data.count <= maxFileBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["version"] as? Int == 2,
              let samples = object["samples"] as? [Any] else { return [] }
        var anchors: [Anchor] = []
        for case let sample as [String: Any] in samples.suffix(maxSamples) {
            guard let millis = (sample["t"] as? NSNumber)?.doubleValue, millis.isFinite, millis > 0,
                  let org = sample["org"] as? String, !org.isEmpty,
                  let usage = sample["u"] as? [String: Any] else { continue }
            let time = millis / 1000
            guard time <= now + 300 else { continue }
            func percent(_ key: String) -> Double? {
                guard let n = usage[key] as? NSNumber else { return nil }
                let v = n.doubleValue
                return v.isFinite && (0...100).contains(v) ? v : nil
            }
            let five = percent("fh"), seven = percent("sd")
            guard five != nil || seven != nil else { continue }
            anchors.append(Anchor(time: time, fiveHour: five, sevenDay: seven, organization: hashOrganization(org)))
        }
        guard let newest = anchors.max(by: { $0.time < $1.time }) else { return [] }
        return anchors.filter { $0.organization == newest.organization }.sorted { $0.time < $1.time }
    }

    /// Reads and parses the file; an empty list when it is missing, unreadable, too large or not version 2.
    public static func load(at url: URL = path(), now: Double = Date().timeIntervalSince1970) -> [Anchor] {
        guard let status = Portable.status(url.path), status.isRegular, status.size <= UInt64(maxFileBytes),
              let data = try? Data(contentsOf: url) else { return [] }
        return parse(data, now: now)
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
    /// Anchors used for calibration reach this far back, and so do the token logs read for it.
    public static let calibrationLookback: Double = 8 * 86400
    /// Pairs of anchors (consecutive, same window, a rise of at least `minimumRise` points) needed before tokens are turned into percent.
    static let minimumPairs = 2
    static let minimumRise: Double = 2
    static let maxPairs = 6

    /// Tokens per percentage point from consecutive anchors: for each pair inside one window cycle whose percentage rose, the weighted
    /// tokens logged between the two anchors divided by the rise. The median of the newest pairs, or nil when fewer than
    /// `minimumPairs` exist (the estimate then shows the anchor alone).
    static func tokensPerPercent(anchors: [Anchor], value: (Anchor) -> Double?, maxGap: Double, tokens: [WeightedTokens]) -> Double? {
        let dated = anchors.compactMap { anchor in value(anchor).map { (time: anchor.time, percent: $0) } }
        var ratios: [Double] = []
        for (first, second) in zip(dated, dated.dropFirst()) {
            let rise = second.percent - first.percent
            guard rise >= minimumRise, second.time - first.time <= maxGap, second.time > first.time else { continue }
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
        var readings: [Reading] = []
        func reading(id: String, name: String, minutes: Int, maxAge: Double, prefix: String, calibration: Double?,
                     pick: (Anchor) -> Double?) {
            guard let anchor = anchors.last(where: { pick($0) != nil }), let anchored = pick(anchor) else { return }
            let age = now - anchor.time
            guard age >= 0, age <= maxAge, !statusWins(prefix: prefix, anchorTime: anchor.time),
                  !resetSince(prefix: prefix, anchorTime: anchor.time) else { return }
            var value = anchored, kind = Kind.anchor
            if let calibration, calibration > 0 {
                let used = tokensSince(anchor.time)
                if used > 0 { value = min(100, anchored + used / calibration); kind = .estimate }
            }
            readings.append(Reading(id: id, name: name, windowDurationMins: minutes, usedPercent: value, anchorPercent: anchored,
                                    anchorAt: anchor.time, kind: kind))
        }
        reading(id: fiveHourID, name: "Claude Code", minutes: 300, maxAge: fiveHourSeconds, prefix: "claude:five_hour",
                calibration: calibration.fiveHour) { $0.fiveHour }
        reading(id: sevenDayID, name: "Claude Code", minutes: 10080, maxAge: sevenDaySeconds, prefix: "claude:seven_day",
                calibration: calibration.sevenDay) { $0.sevenDay }
        return readings.isEmpty ? nil : Result(readings: readings)
    }

    /// The anchors as usage-history observations (source `claude-desktop-anchor`), so the trend can show them next to the exact readings.
    /// The window ids end in `:desktop`, which keeps them apart from the status line's own windows.
    public static func historyObservations(_ anchors: [Anchor], now: Double) -> [HistoryQuotaObservation] {
        anchors.flatMap { anchor -> [HistoryQuotaObservation] in
            var list: [HistoryQuotaObservation] = []
            if let v = anchor.fiveHour {
                list.append(HistoryQuotaObservation(time: anchor.time, windowID: fiveHourID, name: "Claude desktop app (estimate)", durationMins: 300,
                                                    usedPercent: v, resetsAt: nil, account: anchor.organization, source: sourceTag))
            }
            if let v = anchor.sevenDay {
                list.append(HistoryQuotaObservation(time: anchor.time, windowID: sevenDayID, name: "Claude desktop app (estimate)", durationMins: 10080,
                                                    usedPercent: v, resetsAt: nil, account: anchor.organization, source: sourceTag))
            }
            return list
        }
    }
}

/// Reads the anchors and the Claude Code logs and answers "what is Claude's usage now, as an estimate". One instance per process; the
/// macOS app keeps it so the log scanner reads only appended bytes. Calibration is saved next to the history (`claude-desktop-calibration.json`)
/// and recomputed only when a new anchor appears, so the many short-lived `status --json` runs of the tray read just the logs
/// written since the newest anchor.
public final class ClaudeDesktopEstimator {
    struct Cache: Codable { var anchorAt: Double; var fiveHour: Double?; var sevenDay: Double?; var computedAt: Double }

    private let anchorsURL: URL
    private let cacheURL: URL
    private let makeScanner: () -> AgentLogScanner
    private var scanner: AgentLogScanner?
    private var scannedFrom: Double = .infinity
    private var tokens: [ClaudeDesktopUsage.WeightedTokens] = []
    private var seen = Set<String>()
    public private(set) var lastAnchors: [ClaudeDesktopUsage.Anchor] = []

    public init(anchorsURL: URL = ClaudeDesktopUsage.path(), stateDirectory: URL = Portable.stateDirectory(),
                scanner makeScanner: @escaping () -> AgentLogScanner) {
        self.anchorsURL = anchorsURL
        self.cacheURL = stateDirectory.appendingPathComponent("claude-desktop-calibration.json")
        self.makeScanner = makeScanner
    }

    /// Adds the Claude events logged since `from` (never reads earlier ones twice).
    private func ensureTokens(from: Double, now: Double) {
        if scanner == nil || from < scannedFrom {
            scanner = makeScanner(); scannedFrom = from; tokens = []; seen = []
        }
        guard let scanner else { return }
        for event in scanner.scan(windowStart: scannedFrom, now: now) where event.provider == "claude" {
            guard seen.insert(event.dedupeKey).inserted else { continue }
            tokens.append(.init(time: event.timestamp, weight: ClaudeDesktopUsage.weight(event.usage)))
        }
    }

    private func loadCache() -> Cache? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }
    private func saveCache(_ cache: Cache) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = cacheURL.appendingPathExtension("tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if !Portable.atomicReplace(cacheURL, with: temp) { try? FileManager.default.removeItem(at: temp) }
    }

    /// The current estimate. `status` is the Claude Code status-line reading; it wins whenever it is fresh or newer than the anchor.
    public func current(status: ClaudeStatusLine.Reading?, now: Double = Date().timeIntervalSince1970) -> ClaudeDesktopUsage.Result? {
        let anchors = ClaudeDesktopUsage.load(at: anchorsURL, now: now)
        lastAnchors = anchors
        guard let newest = anchors.last else { return nil }
        // Nothing is needed when the status line already covers both windows and is fresh: no log is read at all.
        if let status, !status.isStale(now: now) {
            let ids = ClaudeStatusLine.currentWindows(status, now: now).map(\.id)
            if ids.contains(where: { $0.hasPrefix("claude:five_hour") }) && ids.contains(where: { $0.hasPrefix("claude:seven_day") }) { return nil }
        }
        var calibration: (fiveHour: Double?, sevenDay: Double?) = (nil, nil)
        if let cache = loadCache(), cache.anchorAt == newest.time {
            calibration = (cache.fiveHour, cache.sevenDay)
            ensureTokens(from: max(newest.time, now - ClaudeDesktopUsage.calibrationLookback), now: now)
        } else {
            let from = now - ClaudeDesktopUsage.calibrationLookback
            ensureTokens(from: from, now: now)
            let recent = anchors.filter { $0.time >= from - ClaudeDesktopUsage.fiveHourSeconds }
            calibration = (ClaudeDesktopUsage.tokensPerPercent(anchors: recent, value: { $0.fiveHour }, maxGap: ClaudeDesktopUsage.fiveHourSeconds, tokens: tokens),
                           ClaudeDesktopUsage.tokensPerPercent(anchors: recent, value: { $0.sevenDay }, maxGap: ClaudeDesktopUsage.sevenDaySeconds, tokens: tokens))
            saveCache(Cache(anchorAt: newest.time, fiveHour: calibration.fiveHour, sevenDay: calibration.sevenDay, computedAt: now))
        }
        return ClaudeDesktopUsage.estimate(anchors: anchors, status: status, now: now, tokensSince: { [tokens] since in
            tokens.filter { $0.time > since }.reduce(0) { $0 + $1.weight }
        }, calibration: calibration)
    }
}
