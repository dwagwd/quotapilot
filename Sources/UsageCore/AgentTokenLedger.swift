import Foundation

/// Token counts by purpose. `input` excludes cached input; `reasoning` is a subset of `output`
/// for providers that report it, so it is not added to the total again.
public struct TokenBreakdown: Codable, Equatable {
    public var input: Double = 0
    public var cacheRead: Double = 0
    public var cacheWrite: Double = 0
    public var output: Double = 0
    public var reasoning: Double = 0
    public init(input: Double = 0, cacheRead: Double = 0, cacheWrite: Double = 0, output: Double = 0, reasoning: Double = 0) {
        self.input = input; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.output = output; self.reasoning = reasoning
    }
    public var total: Double { input + cacheRead + cacheWrite + output }
    public var isEmpty: Bool { total <= 0 }
    public mutating func add(_ other: TokenBreakdown) {
        input += other.input; cacheRead += other.cacheRead; cacheWrite += other.cacheWrite
        output += other.output; reasoning += other.reasoning
    }
    /// Field-wise growth from `previous` to `self` (never negative), for logs that rewrite a call as it streams.
    public func growth(since previous: TokenBreakdown) -> TokenBreakdown {
        TokenBreakdown(input: max(0, input - previous.input), cacheRead: max(0, cacheRead - previous.cacheRead),
                       cacheWrite: max(0, cacheWrite - previous.cacheWrite), output: max(0, output - previous.output),
                       reasoning: max(0, reasoning - previous.reasoning))
    }
    /// Field-wise maximum.
    public func merged(with other: TokenBreakdown) -> TokenBreakdown {
        TokenBreakdown(input: max(input, other.input), cacheRead: max(cacheRead, other.cacheRead), cacheWrite: max(cacheWrite, other.cacheWrite),
                       output: max(output, other.output), reasoning: max(reasoning, other.reasoning))
    }
}

/// Remembers the usage already counted for each call, so a repeated log line adds nothing and a call rewritten
/// with larger numbers while it streams adds only the growth, in the bucket of its first sighting.
struct CountedCalls: Codable {
    private(set) var first: [String: Double] = [:]
    private(set) var usage: [String: TokenBreakdown] = [:]
    /// Returns the timestamp to book under and the usage not yet counted, or nil when nothing is new.
    mutating func uncounted(_ event: AgentTokenEvent) -> (timestamp: Double, usage: TokenBreakdown, isNew: Bool)? {
        guard let at = first[event.dedupeKey] else {
            first[event.dedupeKey] = event.timestamp; usage[event.dedupeKey] = event.usage
            return (event.timestamp, event.usage, true)
        }
        let previous = usage[event.dedupeKey] ?? TokenBreakdown()
        let growth = event.usage.growth(since: previous)
        guard !growth.isEmpty || growth.reasoning > 0 else { return nil }
        usage[event.dedupeKey] = previous.merged(with: event.usage)
        return (at, growth, false)
    }
    func contains(_ key: String) -> Bool { first[key] != nil }
    mutating func keep(where include: (Double) -> Bool) { keepEntries { _, first in include(first) } }
    /// Forgets the calls for which `include(key, firstSeen)` is false.
    mutating func keepEntries(_ include: (String, Double) -> Bool) {
        first = first.filter { include($0.key, $0.value) }
        usage = usage.filter { first[$0.key] != nil }
    }
    /// Renames every key (the history stores hashes). Two keys that become one keep the earlier time and the larger usage.
    mutating func rekey(_ transform: (String) -> String) {
        first = Dictionary(first.map { (transform($0.key), $0.value) }, uniquingKeysWith: min)
        usage = Dictionary(usage.map { (transform($0.key), $0.value) }, uniquingKeysWith: { $0.merged(with: $1) })
    }
}

public struct AgentTokenEvent: Equatable {
    public let provider: String
    public let timestamp: Double
    public var usage: TokenBreakdown
    /// Identifies the same API call when a session log is forked or replayed into another file.
    public let dedupeKey: String
    /// Normalized (lowercase) model id as found in the log; nil when the log does not name one (Grok) or it could
    /// not be attributed (Codex lines before any `turn_context`).
    public var model: String?
    /// Model calls this event stands for (1 for a log line; more for a summarized local-model event).
    public var calls: Int = 1
    /// The session this call belongs to (the log file's session id) and its project directory (Claude's folder name or the
    /// working directory a Codex rollout started in). Set by `AgentLogScanner`; the history hashes both before saving them.
    public var session: String?
    public var project: String?
    /// Codex service tier in force for the call (lowercase as logged: `default`, `fast`, `priority`, …); nil when the log did not
    /// say. Set by `AgentLogScanner` from the lines that carry it; used to weigh fast mode at its higher rate (`BudgetRates`).
    public var serviceTier: String?
    /// The call was made by a subagent (Claude keeps those logs inside the session's own folder). Set by `AgentLogScanner`.
    public var subagent = false
    /// The agent whose log the call was read from. `provider` follows the model, so one Claude Code session that calls a
    /// DeepSeek subagent holds two providers but one log source. Set by `AgentLogScanner`.
    public var logSource: String?
    public init(provider: String, timestamp: Double, usage: TokenBreakdown, dedupeKey: String, model: String? = nil, calls: Int = 1) {
        self.provider = provider; self.timestamp = timestamp; self.usage = usage; self.dedupeKey = dedupeKey; self.model = model
        self.calls = max(0, calls)
    }
}

/// Parses token usage from local agent session logs. Only numeric usage fields are read;
/// prompts, outputs and file contents are never kept.
public enum AgentLogParser {
    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let iso = ISO8601DateFormatter()

    static func timestamp(_ value: Any?) -> Double? {
        guard let text = value as? String else { return nil }
        return (isoFractional.date(from: text) ?? iso.date(from: text))?.timeIntervalSince1970
    }

    private static func number(_ value: Any?) -> Double {
        guard let n = value as? NSNumber else { return 0 }
        let d = n.doubleValue
        return d.isFinite && d > 0 ? d : 0
    }

    /// Codex rollout JSONL: `event_msg` lines whose payload is a `token_count` with `info.last_token_usage`.
    public static func codexEvent(_ line: String) -> AgentTokenEvent? {
        guard line.hasBytes("\"token_count\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              let payload = object["payload"] as? [String: Any], payload["type"] as? String == "token_count",
              let info = payload["info"] as? [String: Any],
              let last = info["last_token_usage"] as? [String: Any],
              let time = timestamp(object["timestamp"]) else { return nil }
        let input = number(last["input_tokens"]), cached = number(last["cached_input_tokens"])
        let written = number(last["cache_write_input_tokens"]), output = number(last["output_tokens"])
        let usage = TokenBreakdown(input: max(0, input - cached - written), cacheRead: cached, cacheWrite: written,
                                   output: output, reasoning: min(output, number(last["reasoning_output_tokens"])))
        guard !usage.isEmpty else { return nil }
        let cumulative = (info["total_token_usage"] as? [String: Any]).map { number($0["total_tokens"]) } ?? 0
        return AgentTokenEvent(provider: "codex", timestamp: time, usage: usage,
                               dedupeKey: "codex|\(object["timestamp"] as? String ?? "")|\(Int64(cumulative))|\(Int64(usage.total))")
    }

    /// Claude Code project JSONL: `assistant` lines with `message.usage`. Streaming writes the same
    /// message more than once, so the message and request ids identify one call.
    public static func claudeEvent(_ line: String) -> AgentTokenEvent? {
        guard line.hasBytes("\"usage\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any],
              let time = timestamp(object["timestamp"]) else { return nil }
        let breakdown = TokenBreakdown(input: number(usage["input_tokens"]), cacheRead: number(usage["cache_read_input_tokens"]),
                                       cacheWrite: number(usage["cache_creation_input_tokens"]), output: number(usage["output_tokens"]))
        guard !breakdown.isEmpty else { return nil }
        let id = (message["id"] as? String) ?? (object["uuid"] as? String) ?? "\(time)"
        return AgentTokenEvent(provider: providerForModel(message["model"] as? String), timestamp: time, usage: breakdown,
                               dedupeKey: "claude|\(id)|\(object["requestId"] as? String ?? "")",
                               model: ModelIdentity.normalize(message["model"] as? String))
    }
}

extension AgentLogParser {
    /// Gemini CLI chat recordings (`~/.gemini/tmp/<project>/chats/*.jsonl`): `gemini` messages carry
    /// `tokens` {input (includes cached), cached, output, thoughts, tool}. Messages can be written more
    /// than once with the same id, so the id identifies one call.
    public static func geminiEvent(_ line: String) -> AgentTokenEvent? {
        guard line.hasBytes("\"tokens\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["type"] as? String == "gemini", let tokens = object["tokens"] as? [String: Any],
              let time = timestamp(object["timestamp"]) else { return nil }
        let cached = number(tokens["cached"]), thoughts = number(tokens["thoughts"])
        let usage = TokenBreakdown(input: max(0, number(tokens["input"]) - cached) + number(tokens["tool"]), cacheRead: cached,
                                   cacheWrite: 0, output: number(tokens["output"]) + thoughts, reasoning: thoughts)
        guard !usage.isEmpty else { return nil }
        return AgentTokenEvent(provider: "gemini", timestamp: time, usage: usage,
                               dedupeKey: "gemini|\(object["id"] as? String ?? "\(time)")",
                               model: ModelIdentity.normalize(object["model"] as? String))
    }

    /// Grok Build TUI unified log (`~/.grok/logs/unified.jsonl`): `shell.turn.inference_done` lines with
    /// `ctx` {prompt_tokens (includes cached), cached_prompt_tokens, completion_tokens, reasoning_tokens}.
    public static func grokEvent(_ line: String) -> AgentTokenEvent? {
        guard line.hasBytes("inference_done"),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
              object["msg"] as? String == "shell.turn.inference_done", let ctx = object["ctx"] as? [String: Any],
              let time = timestamp(object["ts"]) else { return nil }
        let cached = number(ctx["cached_prompt_tokens"]), output = number(ctx["completion_tokens"])
        let usage = TokenBreakdown(input: max(0, number(ctx["prompt_tokens"]) - cached), cacheRead: cached, cacheWrite: 0,
                                   output: output, reasoning: min(output, number(ctx["reasoning_tokens"])))
        guard !usage.isEmpty else { return nil }
        let loop = (ctx["loop_index"] as? NSNumber)?.intValue ?? -1
        var event = AgentTokenEvent(provider: "grok", timestamp: time, usage: usage,
                                    dedupeKey: "grok|\(object["sid"] as? String ?? "")|\(loop)|\(object["ts"] as? String ?? "")")
        event.session = object["sid"] as? String
        return event
    }

    /// Claude Code can be pointed at other Anthropic-compatible APIs (DeepSeek, Kimi, GLM, Qwen…).
    /// Attribute usage by the model family that actually answered.
    public static func providerForModel(_ model: String?) -> String {
        guard let model = model?.lowercased(), !model.isEmpty, !model.hasPrefix("claude"), !model.hasPrefix("<") else { return "claude" }
        for family in ["deepseek", "kimi", "moonshot", "glm", "qwen", "minimax", "gemini", "gpt"] where model.contains(family) {
            return family == "moonshot" ? "kimi" : family
        }
        return "claude"
    }
}

/// Five-minute buckets per provider, deduplicated, kept for at most `retention` seconds.
public struct AgentTokenLedger {
    public static let bucketSeconds: Double = 300
    public let retention: Double
    private var buckets: [String: [Double: TokenBreakdown]] = [:]
    /// Per "provider|model" usage and call count per bucket (see `ModelKey`).
    private var modelBuckets: [String: [Double: ModelSlice]] = [:]
    private var seen = CountedCalls()
    public init(retention: Double = 31 * 86400) { self.retention = retention }

    /// Counts a call once; a later line for the same call with larger numbers adds only the difference.
    @discardableResult
    public mutating func add(_ event: AgentTokenEvent) -> Bool {
        guard let (timestamp, usage, isNew) = seen.uncounted(event) else { return false }
        let start = (timestamp / Self.bucketSeconds).rounded(.down) * Self.bucketSeconds
        buckets[event.provider, default: [:]][start, default: TokenBreakdown()].add(usage)
        let key = ModelKey.key(provider: event.provider, model: event.model, existing: modelBuckets)
        modelBuckets[key, default: [:]][start, default: ModelSlice()].add(usage, calls: isNew ? event.calls : 0)
        return true
    }

    public mutating func prune(now: Double) {
        let cutoff = now - retention
        seen.keep { $0 >= cutoff }
        for provider in Array(buckets.keys) {
            buckets[provider] = buckets[provider]?.filter { $0.key + Self.bucketSeconds > cutoff }
            if buckets[provider]?.isEmpty == true { buckets.removeValue(forKey: provider) }
        }
        for key in Array(modelBuckets.keys) {
            modelBuckets[key] = modelBuckets[key]?.filter { $0.key + Self.bucketSeconds > cutoff }
            if modelBuckets[key]?.isEmpty == true { modelBuckets.removeValue(forKey: key) }
        }
    }

    /// Per-model usage and calls plus active time for `[since, now]`; usage not attributed to a model
    /// (events recorded before models were tracked) comes back as a row without a model.
    public func statsInput(since: Double, now: Double) -> UsageStatsInput {
        var rows: [PricedKey: ModelSlice] = [:], periods = PricePeriods()
        var active = Set<Double>()
        for (key, series) in modelBuckets {
            for (start, slice) in series where start + Self.bucketSeconds > since && start <= now {
                rows[periods.key(key, at: start), default: ModelSlice()].add(slice.usage, calls: slice.calls)
                active.insert(start)
            }
        }
        for series in buckets.values {
            for start in series.keys where start + Self.bucketSeconds > since && start <= now { active.insert(start) }
        }
        return UsageStatsInput.make(modelTotals: rows, providerTotals: summary(since: since, now: now), activeSlots: active.count)
    }

    /// Usage per provider for buckets that overlap `[since, now]`.
    public func summary(since: Double, now: Double) -> [String: TokenBreakdown] {
        var result: [String: TokenBreakdown] = [:]
        for (provider, series) in buckets {
            for (start, usage) in series where start + Self.bucketSeconds > since && start <= now {
                result[provider, default: TokenBreakdown()].add(usage)
            }
        }
        return result
    }

    public func total(since: Double, now: Double) -> TokenBreakdown {
        summary(since: since, now: now).values.reduce(into: TokenBreakdown()) { $0.add($1) }
    }
}

/// Incrementally reads agent JSONL logs. New files are read backwards from the end only as far as the
/// requested window, so a multi-gigabyte session log does not have to be read in full.
public final class AgentLogScanner {
    public struct Source {
        public let provider: String
        public let root: URL
        public let parse: (String) -> AgentTokenEvent?
        public let parseModel: ((String) -> AgentModelEvent?)?
        public init(provider: String, root: URL, parse: @escaping (String) -> AgentTokenEvent?,
                    parseModel: ((String) -> AgentModelEvent?)? = nil) {
            self.provider = provider; self.root = root; self.parse = parse; self.parseModel = parseModel
        }
    }
    public let sources: [Source]
    private var offsets: [String: UInt64] = [:]
    /// Bytes read by the last `scan`, for diagnostics.
    public private(set) var lastScanBytes: UInt64 = 0
    private let chunkSize = 4 * 1_048_576

    private let isCancelled: () -> Bool
    public init(sources: [Source], isCancelled: @escaping () -> Bool = { false }) {
        self.sources = sources; self.isCancelled = isCancelled
    }

    /// The Grok Build TUI keeps its data in `$GROK_HOME` when that is set and not empty (documented override), else in `~/.grok`.
    public static func grokHome(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let custom = environment["GROK_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return home.appendingPathComponent(".grok", isDirectory: true)
    }

    /// Gemini CLI puts its `.gemini` folder in `$GEMINI_CLI_HOME` when that is set and not empty, else in the home folder (`homedir()` in its `utils/paths.ts`).
    public static func geminiHome(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let custom = environment["GEMINI_CLI_HOME"] ?? ""
        return (custom.isEmpty ? home : URL(fileURLWithPath: custom, isDirectory: true)).appendingPathComponent(".gemini", isDirectory: true)
    }

    public static func defaultSources(home: URL, environment: [String: String] = ProcessInfo.processInfo.environment) -> [Source] {
        [Source(provider: "codex", root: home.appendingPathComponent(".codex/sessions", isDirectory: true), parse: AgentLogParser.codexEvent,
                parseModel: AgentLogParser.codexModelEvent),
         Source(provider: "claude", root: home.appendingPathComponent(".claude/projects", isDirectory: true), parse: AgentLogParser.claudeEvent,
                parseModel: AgentLogParser.claudeModelEvent),
         Source(provider: "gemini", root: geminiHome(home: home, environment: environment).appendingPathComponent("tmp", isDirectory: true), parse: AgentLogParser.geminiEvent,
                parseModel: AgentLogParser.geminiModelEvent),
         Source(provider: "grok", root: grokHome(home: home, environment: environment).appendingPathComponent("logs", isDirectory: true), parse: AgentLogParser.grokEvent)]
    }

    /// What one scan found at a source's folder. A folder the program may not read (macOS asks before an app reads an external volume or
    /// a protected folder, and a refused or unanswered request looks like an empty folder) is told apart from one that is missing or
    /// simply has no logs yet, so the app log and `quotapilot doctor` can say so.
    public struct SourceReport: Equatable, Codable {
        /// `ok`, `empty` (readable, no log files), `missing`, `denied` (the system refused the folder) or `unreadable` (listed, but files cannot be opened).
        public var state: String
        public var provider: String
        /// The folder is a link to somewhere else, and that place is on another volume (`/Volumes/...`). Paths are never stored: they can
        /// hold names (volumes, projects) that belong in no log or status file.
        public var linked: Bool
        public var external: Bool
        public var files: Int
        public var unreadableFiles: Int
        /// Folders below the source that could not be listed, so their logs are missing from the totals. Absent in older status files.
        public var unlistedFolders: Int? = nil
        /// The system's error for the folder, when it gave one (code names only).
        public var detail: String?
        /// In the status file only: the span in seconds and the time of the scan that counted the unreadable files and unlisted folders,
        /// and whether the log already says that this source is partial. Absent in older status files.
        public var window: Double? = nil
        public var countedAt: Double? = nil
        public var partialLogged: Bool? = nil
        var countsAnything: Bool { unreadableFiles + (unlistedFolders ?? 0) > 0 }
        var isPartial: Bool { !isProblem && countsAnything }
        /// The folder itself could be read, so the counts are about the files and folders in it (`unreadable` without a system error: every
        /// file was refused).
        var hasOwnCounts: Bool { !isProblem || (state == "unreadable" && detail == nil) }
        public var isProblem: Bool { state != "ok" && state != "empty" }
    }
    /// One report per source, from the last `scan`.
    public private(set) var lastSourceReports: [SourceReport] = []
    private var unreadableCount = 0
    private var unlistedCount = 0
    /// Per source, from the last full walk: quick scans list only recent folders.
    private var unlistedByIndex: [Int: Int] = [:]

    /// Whether `url` leads somewhere else once its links are followed (the system's own /var and /tmp links do not count).
    static func isLinked(_ url: URL, resolved: URL) -> Bool {
        func plain(_ path: String) -> String { path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path }
        return plain(resolved.path) != plain(url.standardizedFileURL.path)
    }

    /// Whether `url` can be listed, and why not.
    static func probe(_ url: URL) -> (state: String, detail: String?) {
        do { _ = try FileManager.default.contentsOfDirectory(atPath: url.path); return ("ok", nil) } catch {
            let ns = error as NSError
            let underlying = (ns.userInfo[NSUnderlyingErrorKey] as? NSError)
            let posix = ns.domain == NSPOSIXErrorDomain ? Int32(ns.code) : (underlying?.domain == NSPOSIXErrorDomain ? Int32(underlying!.code) : nil)
            let cocoa = ns.domain == NSCocoaErrorDomain ? ns.code : nil
            if cocoa == 257 || cocoa == 513 || posix == EPERM || posix == EACCES { return ("denied", "\(ns.domain) \(ns.code)") }
            if cocoa == 260 || cocoa == 4 || posix == ENOENT { return ("missing", nil) }
            return ("unreadable", "\(ns.domain) \(ns.code)")
        }
    }

    private var knownFiles: [String: Int] = [:]  // path -> source index
    private var lastFullEnumeration: Double = -.infinity
    /// Directory walks are slow on large or external volumes, so between full walks only known files and
    /// today's date folders (Codex stores rollouts under YYYY/MM/DD) are checked.
    public var fullEnumerationInterval: Double = 1800

    /// Returns events newer than `windowStart` that were not returned before.
    public func scan(windowStart: Double, now: Double = Date().timeIntervalSince1970) -> [AgentTokenEvent] {
        var events: [AgentTokenEvent] = []
        lastScanBytes = 0
        lastModelEvents = []
        lastSpeedSamples = []
        lastSourceReports = []
        let full = now - lastFullEnumeration >= fullEnumerationInterval
        if full { lastFullEnumeration = now }
        for (index, source) in sources.enumerated() {
            if isCancelled() { break }
            let root = source.root.resolvingSymlinksInPath()
            let probed = Self.probe(root)
            unreadableCount = 0
            unlistedCount = 0
            var candidates = Set(knownFiles.filter { $0.value == index }.map(\.key))
            let roots = full ? [root] : recentDayFolders(root: root, now: now)
            for folder in roots { candidates.formUnion(jsonlFiles(in: folder, isRoot: folder.path == root.path)) }
            for path in candidates.sorted() {
                if isCancelled() { break }
                knownFiles[path] = index
                events += scanFile(URL(fileURLWithPath: path), source: source, windowStart: windowStart)
            }
            if !full { unlistedCount = max(unlistedCount, unlistedByIndex[index] ?? 0) }
            unlistedByIndex[index] = unlistedCount
            var state = probed.state
            if state == "ok" { state = candidates.isEmpty ? "empty" : (unreadableCount >= candidates.count ? "unreadable" : "ok") }
            lastSourceReports.append(SourceReport(state: state, provider: source.provider, linked: Self.isLinked(source.root, resolved: root),
                                                  external: root.path.hasPrefix("/Volumes/"), files: candidates.count, unreadableFiles: unreadableCount,
                                                  unlistedFolders: unlistedCount > 0 ? unlistedCount : nil, detail: probed.detail))
        }
        if isCancelled() {
            // Discarding this batch must also rewind files completed earlier in the same scan.
            offsets.removeAll(); timers.removeAll(); currentModels.removeAll(); currentTiers.removeAll(); lastFullEnumeration = -.infinity
            lastModelEvents = []; lastSpeedSamples = []
            return []
        }
        return events
    }

    /// Lists every log file modified since `windowStart`, oldest first, for a resumable backfill.
    public func backfillCandidates(windowStart: Double) -> [(path: String, source: Int)] {
        var result: [(String, Int, Double)] = []
        for (index, source) in sources.enumerated() {
            if isCancelled() { break }
            for path in jsonlFiles(in: source.root.resolvingSymlinksInPath()) {
                if isCancelled() { break }
                guard let modified = Portable.status(path)?.modified else { continue }
                if modified >= windowStart { result.append((path, index, modified)) }
            }
        }
        return result.sorted { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    /// Reads one file's events since `windowStart` without remembering an offset (backfill only).
    public func backfillFile(_ path: String, source index: Int, windowStart: Double) -> [AgentTokenEvent] {
        guard sources.indices.contains(index) else { return [] }
        let events = scanFile(URL(fileURLWithPath: path), source: sources[index], windowStart: windowStart)
        offsets.removeValue(forKey: path); forgetContext(path)
        return events
    }

    private func recentDayFolders(root: URL, now: Double) -> [URL] {
        let calendar = Calendar(identifier: .gregorian)
        let days = [0, -86400].flatMap { offset -> [URL] in
            let date = Date(timeIntervalSince1970: now + offset)
            return [TimeZone.current, TimeZone(identifier: "UTC")!].map { zone in
                let parts = calendar.dateComponents(in: zone, from: date)
                return root.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0), isDirectory: true)
            }
        }
        let existing = Array(Set(days.filter { FileManager.default.fileExists(atPath: $0.path) }))
        // Layouts without date folders (Claude Code projects) are small enough to list each time.
        return existing.isEmpty && !FileManager.default.fileExists(atPath: root.appendingPathComponent(String(format: "%04d", calendar.component(.year, from: Date(timeIntervalSince1970: now)))).path) ? [root] : existing
    }

    private func jsonlFiles(in folder: URL, isRoot: Bool = true) -> [String] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [],
                                                              options: [.skipsHiddenFiles],
                                                              errorHandler: { [weak self] url, _ in
                                                                  // The source's own folder is judged by `probe`; a day folder of a quick scan is not.
                                                                  if !isRoot || url.standardizedFileURL.path != folder.standardizedFileURL.path { self?.unlistedCount += 1 }
                                                                  return true
                                                              }) else { return [] }
        var result: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "jsonl" {
            if isCancelled() { break }
            result.append(url.path)
        }
        return result
    }

    private func scanFile(_ url: URL, source: Source, windowStart: Double) -> [AgentTokenEvent] {
        let events = scanFileEvents(url, source: source, windowStart: windowStart)
        guard !events.isEmpty else { return events }
        let meta = sessionMeta(url, source: source)
        return events.map { event in
            var stamped = event
            stamped.logSource = source.provider
            if stamped.session == nil { stamped.session = meta.session }
            if stamped.project == nil { stamped.project = meta.project }
            if source.provider == "claude" && url.pathComponents.contains("subagents") || meta.subagent { stamped.subagent = true }
            return stamped
        }
    }

    private var codexDirectories: [String: String?] = [:]

    /// The session id and project directory a log file stands for. Only the file name and folder names are used, plus the
    /// `cwd` field of a Codex rollout's first line; no conversation text is read.
    func sessionMeta(_ url: URL, source: Source) -> (session: String?, project: String?, subagent: Bool) {
        let root = source.root.resolvingSymlinksInPath().pathComponents
        let parts = Array(url.resolvingSymlinksInPath().pathComponents.dropFirst(root.count))
        let stem = url.deletingPathExtension().lastPathComponent
        switch source.provider {
        case "claude":
            guard parts.count >= 2 else { return (stem, nil, false) }
            return (parts.count >= 3 ? parts[1] : stem, parts[0], false)
        case "codex":
            if let known = codexDirectories[url.path] { return (stem, known, false) }
            let cwd = Self.codexWorkingDirectory(url)
            codexDirectories[url.path] = cwd
            return (stem, cwd, false)
        case "gemini":
            // A subagent's recording is `<project>/chats/<parent session id>/<id>.jsonl` (`chatRecordingService.ts`): it belongs to its parent.
            if parts.count == 4, parts[1] == "chats" {
                return (Self.geminiParentSession(folder: url.deletingLastPathComponent()), parts[0], true)
            }
            return (stem, parts.count >= 2 ? parts[0] : nil, false)
        default:
            return (nil, nil, false)
        }
    }

    /// The session name of the recording a Gemini CLI subagent folder belongs to. The folder is named with the parent's whole id and the
    /// parent's file (`session-<time>-<id>.jsonl`) ends with its first eight characters. Without exactly one match the id itself is used.
    private static func geminiParentSession(folder: URL) -> String {
        let id = folder.lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path)) ?? []
        let matches = names.filter { $0.hasPrefix("session-") && $0.hasSuffix("-\(id.prefix(8)).jsonl") }
        return matches.count == 1 ? String(matches[0].dropLast(".jsonl".count)) : id
    }

    /// `cwd` of the `session_meta` line at the start of a Codex rollout file.
    static func codexWorkingDirectory(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var data = Data()
        while data.count < 512 * 1024, let chunk = Self.read(handle, 64 * 1024), !chunk.isEmpty {
            data.append(chunk)
            if data.contains(0x0A) { break }
        }
        let line = data.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: true).first.map { Data($0) } ?? data
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return nil }
        return payload["cwd"] as? String
    }

    private func scanFileEvents(_ url: URL, source: Source, windowStart: Double) -> [AgentTokenEvent] {
        let key = url.path
        // POSIX stat: FileManager.attributesOfItem can take ~100 ms per file on some external volumes.
        guard let info = Portable.status(key), info.isRegular else {
            unreadableCount += 1
            knownFiles.removeValue(forKey: key); offsets.removeValue(forKey: key); forgetContext(key); return []
        }
        let size = info.size, modified = info.modified
        guard modified >= windowStart else { return [] }
        let events: [AgentTokenEvent]
        if let offset = offsets[key] {
            if size < offset {
                offsets[key] = 0; forgetContext(key)
                events = readForward(url, from: 0, size: size, source: source, windowStart: windowStart)
            } else {
                events = size > offset ? readForward(url, from: offset, size: size, source: source, windowStart: windowStart) : []
            }
        } else {
            events = readBackward(url, size: size, source: source, windowStart: windowStart)
        }
        guard !isCancelled() else {
            // A partially read file is retried in full; never persist an offset past unprocessed usage.
            offsets.removeValue(forKey: key); timers.removeValue(forKey: key); forgetContext(key)
            return []
        }
        return events
    }

    private func readForward(_ url: URL, from offset: UInt64, size: UInt64, source: Source, windowStart: Double) -> [AgentTokenEvent] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { unreadableCount += 1; return [] }
        defer { try? handle.close() }
        var events: [AgentTokenEvent] = []
        var position = offset
        var carry = Data()
        var discarding = oversized.contains(url.path)
        var model = currentModels[url.path], tier = currentTiers[url.path]
        defer { currentModels[url.path] = model; currentTiers[url.path] = tier }
        while position < size && !isCancelled() {
            guard (try? handle.seek(toOffset: position)) != nil,
                  let chunk = Self.read(handle, Int(min(UInt64(chunkSize), size - position))), !chunk.isEmpty else { break }
            position += UInt64(chunk.count)
            lastScanBytes += UInt64(chunk.count)
            if discarding {
                // The tail of an over-long line: dropped up to its newline, then the next record is read normally.
                guard let newline = chunk.firstIndex(of: 0x0A) else { continue }
                discarding = false
                carry = Data(chunk[chunk.index(after: newline)...])
            } else {
                carry.append(chunk)
            }
            guard let lastNewline = carry.lastIndex(of: 0x0A) else {
                if UInt64(carry.count) > Self.maxLineBytes { carry = Data(); discarding = true }   // too long to be a record: stop collecting it
                continue
            }
            let complete = carry[carry.startIndex...lastNewline]
            events += parseLines(complete, source: source, path: url.path, model: &model, tier: &tier).filter { $0.timestamp >= windowStart }
            carry = Data(carry[carry.index(after: lastNewline)...])
        }
        // A Gemini reply without a model before any named one: the scan that first read this file stopped before it met a model, or did not
        // read the file at all. The model is looked for in what lies before this read, as a scan of the whole file would.
        if source.provider == "gemini", events.contains(where: { $0.model == nil }), let earlier = earlierModel(handle, before: offset, source: source) {
            for index in events.indices where events[index].model == nil { events[index].model = earlier }
            if model == nil { model = earlier }
        }
        // Keep a trailing partial line for the next scan (an over-long one is not kept: it is skipped to its newline, wherever it ends).
        if discarding { oversized.insert(url.path) } else { oversized.remove(url.path) }
        offsets[url.path] = position - UInt64(carry.count)
        return events
    }

    /// How far back past the window a Codex or Gemini file is read for the model (Codex: and service tier) of its in-window events.
    static let contextSearchBytes: UInt64 = 8 * 1024 * 1024
    /// The longest line kept while reading backwards; a longer one is skipped (its events are lost, the lines around it are not).
    nonisolated(unsafe) static var maxLineBytes: UInt64 = 8 * 1024 * 1024   // a variable only so that tests can use a small limit
    /// The most bytes read only to get past one over-long line before the file's backward read is given up.
    static let maxSkipBytes: UInt64 = 64 * 1024 * 1024

    /// The last model named before `offset`, looked for up to `contextSearchBytes` back.
    private func earlierModel(_ handle: FileHandle, before offset: UInt64, source: Source) -> String? {
        let limit = offset > Self.contextSearchBytes ? offset - Self.contextSearchBytes : 0
        var cursor = offset
        var tail = Data()
        while cursor > limit && !isCancelled() {
            let start = max(limit, cursor > UInt64(chunkSize) ? cursor - UInt64(chunkSize) : 0)
            guard (try? handle.seek(toOffset: start)) != nil, var chunk = Self.read(handle, Int(cursor - start)), !chunk.isEmpty else { return nil }
            lastScanBytes += UInt64(chunk.count)
            cursor = start
            chunk.append(tail)
            var body = chunk
            if start > 0 {
                // The text before the first newline ends a line that starts in the previous chunk.
                guard let newline = chunk.firstIndex(of: 0x0A) else { tail = chunk; continue }
                tail = Data(chunk[chunk.startIndex..<newline])
                body = Data(chunk[chunk.index(after: newline)...])
            }
            for line in body.split(separator: 0x0A, omittingEmptySubsequences: true).reversed() {
                let found: String? = Portable.drainingTemporaries {
                    guard let event = source.parseModel?(String(decoding: line, as: UTF8.self)), Self.carriesModel(event, source: source) else { return nil }
                    return ModelIdentity.normalize(event.model)
                }
                if let found { return found }
            }
        }
        return nil
    }

    private func readBackward(_ url: URL, size: UInt64, source: Source, windowStart: Double) -> [AgentTokenEvent] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { unreadableCount += 1; return [] }
        defer { try? handle.close() }
        var events: [AgentTokenEvent] = []
        var end = size
        var oversizedTail = false
        var tail = Data()
        // Bytes after the final newline belong to a line that is still being written.
        if size > 0, (try? handle.seek(toOffset: size - 1)) != nil, let last = Self.read(handle, 1), last != Data([0x0A]) {
            var probe = size
            while probe > 0 && !isCancelled() {
                let start = probe > UInt64(chunkSize) ? probe - UInt64(chunkSize) : 0
                guard (try? handle.seek(toOffset: start)) != nil, let chunk = Self.read(handle, Int(probe - start)) else { break }
                lastScanBytes += UInt64(chunk.count)   // the probe's own reads are scan I/O too
                if let newline = chunk.lastIndex(of: 0x0A) { end = start + UInt64(chunk.distance(from: chunk.startIndex, to: newline)) + 1; break }
                probe = start
                if start == 0 { end = 0 }
                // No newline within the longest line a record may have: the tail is not a record that is still being written but junk or a runaway line.
                // It is not searched any further; it is skipped as it grows (see `oversized`), and the complete lines before it are not read for it.
                if size - probe > Self.maxLineBytes { end = size; oversizedTail = true; break }
            }
        }
        // The unterminated tail is longer than any record: it is skipped (not re-read on every scan) and its end is found as it grows.
        // The complete lines before it are still read: `tail` is where they end.
        let readEnd = end
        if size - end > Self.maxLineBytes { oversizedTail = true }
        offsets[url.path] = oversizedTail ? size : end
        if oversizedTail { oversized.insert(url.path) } else { oversized.remove(url.path) }
        // Codex names the model only on `turn_context` lines, so token lines read before one (newer chunks) wait
        // for the model found in an older chunk. `newest` is what later incremental reads continue with.
        var pending: [Int] = [], pendingTier: [Int] = []
        var newest: String?, newestTier: String?
        defer {
            if let newest { currentModels[url.path] = newest } else { currentModels.removeValue(forKey: url.path) }
            if let newestTier { currentTiers[url.path] = newestTier } else { currentTiers.removeValue(forKey: url.path) }
        }
        func parseChunk(_ data: Data) {
            var model: String?, tier: String?
            let parsed = parseLines(data, source: source, model: &model, tier: &tier)
            if let model {
                for index in pending { events[index].model = model }
                pending = []
                if newest == nil { newest = model }
            }
            if let tier {
                for index in pendingTier { events[index].serviceTier = tier }
                pendingTier = []
                if newestTier == nil { newestTier = tier }
            }
            for event in parsed {
                if event.model == nil { pending.append(events.count) }
                if event.serviceTier == nil && source.provider == "codex" { pendingTier.append(events.count) }
                events.append(event)
            }
        }
        // Codex context (model, service tier) can sit in a chunk older than the first one that holds an in-window event: the search then
        // goes on, reading earlier chunks for context lines only, up to `contextSearchBytes`.
        func unresolved() -> Bool {
            pending.contains { events[$0].timestamp >= windowStart } || pendingTier.contains { events[$0].timestamp >= windowStart }
        }
        func findContext(_ data: Data) {
            var model: String?, tier: String?
            for line in data.split(separator: 0x0A, omittingEmptySubsequences: true).reversed() {
                let string = String(decoding: line, as: UTF8.self)
                if tier == nil, let found = AgentLogParser.codexServiceTier(string) { tier = found }
                if model == nil, let found = source.parseModel?(string), Self.carriesModel(found, source: source) { model = ModelIdentity.normalize(found.model) }
                if (tier != nil || pendingTier.isEmpty) && (model != nil || pending.isEmpty) { break }
            }
            if let model {
                for index in pending { events[index].model = model }
                pending = []
                if newest == nil { newest = model }
            }
            if let tier {
                for index in pendingTier { events[index].serviceTier = tier }
                pendingTier = []
                if newestTier == nil { newestTier = tier }
            }
        }
        var cursor = readEnd
        var contextOnly = false, contextRead: UInt64 = 0
        // A line longer than `maxLineBytes` is given up (only its end has been read: the rest is skipped up to the previous newline) and the
        // read stops when that skipping alone passes `maxSkipBytes`, so one newline-free record cannot make the scan read or hold a whole file.
        var skipping = false, skipped: UInt64 = 0
        while cursor > 0 && !isCancelled() {
            // The context search never reads more than its allowance: each read is cut to what is left of it.
            var span = UInt64(chunkSize)
            if contextOnly {
                guard contextRead < Self.contextSearchBytes else { break }
                span = min(span, Self.contextSearchBytes - contextRead)
            }
            let start = cursor > span ? cursor - span : 0
            guard (try? handle.seek(toOffset: start)) != nil, var chunk = Self.read(handle, Int(cursor - start)), !chunk.isEmpty else { break }
            lastScanBytes += UInt64(chunk.count)
            if contextOnly { contextRead += UInt64(chunk.count) }
            if skipping {
                // What follows the last newline here is the start of the line being skipped; the rest is read as usual.
                guard let lastNewline = chunk.lastIndex(of: 0x0A) else {
                    skipped += UInt64(chunk.count); cursor = start
                    if skipped > Self.maxSkipBytes { break }
                    continue
                }
                chunk = Data(chunk[chunk.startIndex...lastNewline])
                skipping = false; skipped = 0
            } else { chunk.append(tail) }
            var body = chunk
            if start > 0 {
                // The text before the first newline ends a line that starts in the previous chunk.
                if let firstNewline = chunk.firstIndex(of: 0x0A) {
                    tail = Data(chunk[chunk.startIndex...firstNewline].dropLast())
                    body = Data(chunk[chunk.index(after: firstNewline)...])
                } else { tail = chunk; body = Data() }
                if UInt64(tail.count) > Self.maxLineBytes {
                    skipped = UInt64(tail.count); tail = Data(); skipping = true
                    if skipped > Self.maxSkipBytes { break }
                }
            } else { tail = Data() }
            if contextOnly {
                findContext(body)
                cursor = start
                if !unresolved() { break }
                continue
            }
            let before = events.count
            parseChunk(body)
            cursor = start
            if let oldest = events[before...].map(\.timestamp).min(), oldest < windowStart {
                if source.provider == "codex" || source.provider == "gemini", unresolved() { contextOnly = true } else { break }
            }
        }
        if contextOnly, cursor == 0, !tail.isEmpty, unresolved() { findContext(tail); tail = Data() }
        if cursor == 0, !tail.isEmpty { parseChunk(tail) }
        return events.filter { $0.timestamp >= windowStart }
    }

    /// Model observations found by the last scan (requested/served models and reroutes).
    public private(set) var lastModelEvents: [AgentModelEvent] = []
    /// Per-call output speed found by the last scan. Calls that span a read boundary are skipped.
    public private(set) var lastSpeedSamples: [OutputSpeedSample] = []

    /// Returns and clears samples collected outside `scan` (backfill reads).
    public func takeSpeedSamples() -> [OutputSpeedSample] {
        defer { lastSpeedSamples = [] }
        return lastSpeedSamples
    }

    /// Call timers carried across incremental reads, so a request and its response written in different
    /// scans are still paired.
    private var timers: [String: CallTimer] = [:]

    /// Model last named by a Codex `turn_context` per file, carried across incremental reads.
    private var currentModels: [String: String] = [:]
    /// Service tier last named by a Codex `turn_context` / `thread_settings_applied` per file (raw, lowercase; "default" is kept
    /// so a return from fast is not missed).
    private var currentTiers: [String: String] = [:]

    private func forgetContext(_ path: String) { currentModels.removeValue(forKey: path); currentTiers.removeValue(forKey: path); oversized.remove(path) }
    /// Files whose current line has grown past `maxLineBytes` without a newline: the rest of that line is discarded as it arrives (nothing is kept
    /// or read twice) and reading resumes after its newline (QP-A-18).
    private var oversized = Set<String>()

    /// One read, with what Foundation autoreleases for it freed at once: a command-line run never drains its pool, so the
    /// chunks of every log read would otherwise stay in memory until it exits.
    private static func read(_ handle: FileHandle, _ count: Int) -> Data? {
        Portable.drainingTemporaries { try? handle.read(upToCount: count) }
    }

    /// Whether a model line also names the model of later calls that carry none. Codex says so on its context lines. Gemini CLI records an
    /// empty reply with its tokens but without a model (`geminiChat.ts`), so there the last named model stands in.
    private static func carriesModel(_ event: AgentModelEvent, source: Source) -> Bool {
        event.kind != .served || source.provider == "gemini"
    }

    private func parseLines(_ data: Data, source: Source, path: String? = nil, model current: inout String?, tier currentTier: inout String?) -> [AgentTokenEvent] {
        var events: [AgentTokenEvent] = []
        var timer = path.flatMap { timers[$0] } ?? CallTimer(provider: source.provider)
        defer { if let path { timers[path] = timer } }
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            if isCancelled() { break }
            // JSON parsing leaves temporary objects in the current autorelease pool, which a command-line run never
            // drains: free them per line, or a large log keeps hundreds of MB alive until the process exits.
            Portable.drainingTemporaries {
                let string = String(decoding: line, as: UTF8.self)
                if var event = source.parse(string) {
                    if event.model == nil { event.model = current }
                    if event.serviceTier == nil, source.provider == "codex" { event.serviceTier = currentTier }
                    events.append(event)
                } else if source.provider == "codex", let tier = AgentLogParser.codexServiceTier(string) { currentTier = tier }
                if let parseModel = source.parseModel, let model = parseModel(string) {
                    lastModelEvents.append(model)
                    if Self.carriesModel(model, source: source) { current = ModelIdentity.normalize(model.model) ?? current }
                }
                lastSpeedSamples += timer.feed(string)
            }
        }
        // Claude responses finish with their last block; keep them open while the file is still being written.
        if path == nil { lastSpeedSamples += timer.flush() }
        return events
    }
}
