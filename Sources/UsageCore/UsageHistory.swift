import Foundation

// Local usage history (docs/usage-history.md): a bounded time series of quota windows and of tokens per agent session,
// recorded by the macOS app and by the command-line tool (the Windows/Linux tray triggers it through `status --json`).
// Nothing here keeps prompts, outputs or file contents; account, session and directory identifiers are one-way hashes.

/// One line of `usage-history.jsonl`. `k` is `q` (a quota window sample) or `t` (tokens booked in one minute for one session).
public struct HistoryRecord: Codable, Equatable {
    public var v: Int = 1
    public var k: String
    /// Quota: when the window was read. Tokens: start of the one-minute bucket (the tokens were used inside it).
    public var t: Double
    public var agent: String
    // Quota samples
    public var acct: String? = nil
    public var win: String? = nil
    public var name: String? = nil
    public var dur: Int? = nil
    public var used: Double? = nil
    public var reset: Double? = nil
    // Token buckets
    public var sess: String? = nil
    public var cwd: String? = nil
    public var model: String? = nil
    public var inp: Double? = nil
    public var cr: Double? = nil
    public var cw: Double? = nil
    public var out: Double? = nil
    public var reason: Double? = nil
    public var calls: Int? = nil

    public var isQuota: Bool { k == "q" }
    public var isTokens: Bool { k == "t" }
    public var tokens: TokenBreakdown {
        TokenBreakdown(input: inp ?? 0, cacheRead: cr ?? 0, cacheWrite: cw ?? 0, output: out ?? 0, reasoning: reason ?? 0)
    }

    public static func quota(t: Double, agent: String, account: String?, window: String, name: String?, durationMins: Int?,
                             used: Double, resetsAt: Double?) -> HistoryRecord {
        HistoryRecord(k: "q", t: t, agent: agent, acct: account, win: window, name: name, dur: durationMins, used: used, reset: resetsAt)
    }
    public static func tokenBucket(t: Double, agent: String, session: String, directory: String?, model: String?,
                                   usage: TokenBreakdown, calls: Int) -> HistoryRecord {
        HistoryRecord(k: "t", t: t, agent: agent, sess: session, cwd: directory, model: model,
                      inp: usage.input, cr: usage.cacheRead, cw: usage.cacheWrite, out: usage.output,
                      reason: usage.reasoning > 0 ? usage.reasoning : nil, calls: calls)
    }
}

/// Hashed identifiers. Each is a SHA-256 of the value with a random per-install salt (kept in the state folder, never exported),
/// truncated. A hash is stable on this computer, so rows can be joined, but it cannot be looked up or guessed from the original.
public enum HistoryKeys {
    public static func account(_ raw: String?, salt: String) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        return String(Portable.sha256Hex(salt + "|account|" + raw).prefix(12))
    }
    public static func session(agent: String, raw: String?, salt: String) -> String {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return "-" }
        return String(Portable.sha256Hex(salt + "|session|" + agent + "|" + raw).prefix(12))
    }
    /// Claude Code names a project's log folder after its directory with every non-alphanumeric character turned into `-`.
    /// Codex logs carry the real directory, so both are put in that form before hashing. Windows paths ignore case.
    public static func encodedDirectory(_ raw: String) -> String {
        let encoded = String(raw.unicodeScalars.map { scalar -> Character in
            let c = scalar.value
            let alnum = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
            return alnum ? Character(scalar) : "-"
        })
        #if os(Windows)
        return encoded.lowercased()
        #else
        return encoded
        #endif
    }
    public static func directory(_ raw: String?, salt: String) -> String? {
        guard var raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        while raw.count > 1, raw.hasSuffix("/") || raw.hasSuffix("\\") { raw.removeLast() }
        return String(Portable.sha256Hex(salt + "|dir|" + encodedDirectory(raw)).prefix(10))
    }
}

/// Where the history lives, inside the per-OS state folder.
public struct UsageHistoryFiles {
    public let directory: URL
    public init(directory: URL = Portable.stateDirectory()) { self.directory = directory }
    public var records: URL { directory.appendingPathComponent("usage-history.jsonl") }
    public var state: URL { directory.appendingPathComponent("usage-history-state.json") }
    public var tags: URL { directory.appendingPathComponent("usage-tags.json") }
    public var lock: URL { directory.appendingPathComponent("usage-history.lock") }
    public var disabledMarker: URL { directory.appendingPathComponent("usage-history.disabled") }
    public var saltFile: URL { directory.appendingPathComponent("usage-history-salt") }

    /// The per-install salt for the hashes, created on first use. Call it outside the history lock. A salt file that is empty or short
    /// (another process is still writing it, or it was damaged) is not used: after a brief wait the run uses a throwaway in-memory
    /// salt and writes nothing, so a good file is never overwritten.
    public func salt() -> String {
        func read() -> String? {
            guard let text = try? String(contentsOf: saltFile, encoding: .utf8) else { return nil }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 32 ? trimmed : nil
        }
        if let good = read() { return good }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fresh = UUID().uuidString + UUID().uuidString
        _ = HistoryIO.createExclusive(Data(fresh.utf8), at: saltFile)
        for _ in 0..<5 {
            if let good = read() { return good }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return fresh
    }
    /// Recording is on unless `quotapilot history off` created the marker or QUOTAPILOT_HISTORY is 0/off.
    public func isEnabled(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if let value = environment["QUOTAPILOT_HISTORY"]?.lowercased(), ["0", "off", "false", "no"].contains(value) { return false }
        return !FileManager.default.fileExists(atPath: disabledMarker.path)
    }
    public func setEnabled(_ on: Bool) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if on { try? FileManager.default.removeItem(at: disabledMarker) }
        else { FileManager.default.createFile(atPath: disabledMarker.path, contents: Data(), attributes: [.posixPermissions: 0o600]) }
    }
}

public struct HistoryRetention: Equatable {
    /// Records newer than this keep full resolution.
    public var rawDays: Double = 14
    /// Records older than this are deleted.
    public var keepDays: Double = 180
    /// Above this size the file is compacted (when at least `minCompactInterval` passed since the last time).
    public var compactBytes: Int = 8 * 1024 * 1024
    /// Hard ceiling: the oldest records go first until the file is at 80% of this.
    public var maxBytes: Int = 24 * 1024 * 1024
    public var minCompactInterval: Double = 3600
    /// Older quota samples are thinned to one per this many seconds; older token buckets are merged per hour.
    public var thinSeconds: Double = 1800
    public init() {}
}

public enum UsageHistoryStore {
    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return e }()

    public static func encode(_ record: HistoryRecord) -> String? {
        guard let data = try? encoder.encode(record) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Every readable record, oldest first. A line that does not parse (a torn write, a future version) is skipped.
    public static func load(_ files: UsageHistoryFiles, since: Double? = nil) -> [HistoryRecord] {
        guard let data = try? Data(contentsOf: files.records) else { return [] }
        let decoder = JSONDecoder()
        var result: [HistoryRecord] = []
        for line in data.split(separator: 0x0A, omittingEmptySubsequences: true) {
            guard let record = try? decoder.decode(HistoryRecord.self, from: Data(line)),
                  record.t.isFinite, record.v >= 1, ["q", "t"].contains(record.k) else { continue }
            if let since, record.t < since { continue }
            result.append(record)
        }
        return result.sorted { $0.t < $1.t }
    }

    static func append(_ records: [HistoryRecord], to files: UsageHistoryFiles) -> Bool {
        guard !records.isEmpty else { return true }
        try? FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var text = records.compactMap(encode).joined(separator: "\n") + "\n"
        // A torn earlier write must not glue its partial line to the first new record.
        if Portable.status(files.records.path)?.size ?? 0 > 0, let handle = try? FileHandle(forReadingFrom: files.records) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size > 0, (try? handle.seek(toOffset: size - 1)) != nil,
               let last = try? handle.read(upToCount: 1), last != Data([0x0A]) { text = "\n" + text }
        }
        return HistoryIO.append(Data(text.utf8), to: files.records)
    }

    public static func fileSize(_ files: UsageHistoryFiles) -> Int {
        Int(Portable.status(files.records.path)?.size ?? 0)
    }

    /// Thins old records and drops expired ones, then enforces the size ceiling. Newer records are never touched.
    /// Quota samples keep their reset boundaries (a sample before and after each change of reset time or drop in use),
    /// so attribution across a reset still works on compacted data.
    public static func compacted(_ records: [HistoryRecord], now: Double, retention: HistoryRetention = HistoryRetention()) -> [HistoryRecord] {
        let rawStart = now - retention.rawDays * 86400
        let expired = now - retention.keepDays * 86400
        var recent: [HistoryRecord] = [], oldQuota: [String: [HistoryRecord]] = [:], oldTokens: [String: HistoryRecord] = [:]
        for record in records where record.t >= expired {
            if record.t >= rawStart { recent.append(record); continue }
            if record.isQuota { oldQuota[record.win ?? "", default: []].append(record); continue }
            let hour = (record.t / 3600).rounded(.down) * 3600
            let key = [String(Int64(hour)), record.agent, record.sess ?? "", record.cwd ?? "", record.model ?? ""].joined(separator: "|")
            if var merged = oldTokens[key] {
                var sum = merged.tokens; sum.add(record.tokens)
                merged.inp = sum.input; merged.cr = sum.cacheRead; merged.cw = sum.cacheWrite; merged.out = sum.output
                merged.reason = sum.reasoning > 0 ? sum.reasoning : nil
                merged.calls = (merged.calls ?? 0) + (record.calls ?? 0)
                oldTokens[key] = merged
            } else {
                var first = record; first.t = hour; oldTokens[key] = first
            }
        }
        var kept: [HistoryRecord] = Array(oldTokens.values)
        for samples in oldQuota.values {
            let sorted = samples.sorted { $0.t < $1.t }
            var keep = Set<Int>(), lastKept = -Double.infinity
            for (i, sample) in sorted.enumerated() {
                let boundary = i > 0 && (!sameReset(sorted[i - 1].reset, sample.reset) || (sample.used ?? 0) < (sorted[i - 1].used ?? 0)
                                         || sorted[i - 1].dur != sample.dur || sorted[i - 1].acct != sample.acct)
                if boundary { keep.insert(i - 1); keep.insert(i) }
                if i == 0 || sample.t - lastKept >= retention.thinSeconds || i == sorted.count - 1 { keep.insert(i) }
                if keep.contains(i) { lastKept = sample.t }
            }
            kept += keep.sorted().map { sorted[$0] }
        }
        var all = (kept + recent).sorted { $0.t < $1.t }
        let limit = Double(retention.maxBytes)
        var size = all.reduce(0.0) { $0 + Double(encode($1)?.utf8.count ?? 0) + 1 }
        if size > limit {
            var index = 0
            while size > limit * 0.8, index < all.count { size -= Double(encode(all[index])?.utf8.count ?? 0) + 1; index += 1 }
            all.removeFirst(index)
        }
        return all
    }

    static func rewrite(_ records: [HistoryRecord], files: UsageHistoryFiles) -> Bool {
        let text = records.compactMap(encode).map { $0 + "\n" }.joined()
        let temp = files.directory.appendingPathComponent("usage-history.jsonl.tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]) else { return false }
        if Portable.atomicReplace(files.records, with: temp) { return true }
        try? FileManager.default.removeItem(at: temp)
        return false
    }
}

/// A quota window reading to record. `time` is when the provider's own reading was taken (for the Claude, Antigravity and Cursor
/// bridge files that is the snapshot time, not now), so re-reading an old snapshot adds nothing.
public struct HistoryQuotaObservation: Equatable {
    public let time: Double
    public let windowID: String
    public let name: String?
    public let durationMins: Int?
    public let usedPercent: Double
    public let resetsAt: Double?
    /// The account identity as the transport reports it (already a hash of the Codex account id); hashed again with the salt when recorded.
    public let account: String?
    public var agent: String { AgentRouter.agentID(windowID: windowID) }

    public init(time: Double, windowID: String, name: String?, durationMins: Int?, usedPercent: Double, resetsAt: Double?, account: String?) {
        self.time = time; self.windowID = windowID; self.name = name; self.durationMins = durationMins
        self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.account = account
    }

    public static func from(_ items: [WindowItem], time: Double, account: String?) -> [HistoryQuotaObservation] {
        items.compactMap { item in
            guard let used = item.window.validUsedPercent else { return nil }
            return HistoryQuotaObservation(time: time, windowID: item.id, name: item.name, durationMins: item.window.windowDurationMins,
                                           usedPercent: used, resetsAt: item.window.resetsAt, account: account)
        }
    }

    /// The bridge snapshots (`providers/claude.json`, `antigravity.json`, `cursor.json`) other tools write into the state folder.
    public static func fromBridges(directory: URL, now: Double) -> [HistoryQuotaObservation] {
        ["claude", "antigravity", "cursor"].flatMap { provider -> [HistoryQuotaObservation] in
            let path = directory.appendingPathComponent(provider + ".json")
            guard ((try? FileManager.default.attributesOfItem(atPath: path.path))?[.size] as? NSNumber)?.intValue ?? Int.max <= 262144,
                  let data = try? Data(contentsOf: path),
                  let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: data),
                  snapshot.isValid(now: now, expectedProvider: provider) else { return [] }
            let items = snapshot.limits.windows().filter { $0.id.hasPrefix(provider + ":") }
            return from(items, time: snapshot.updatedAt, account: snapshot.account)
        }
    }
}

struct UsageHistoryState: Codable {
    struct Last: Codable { var t: Double; var used: Double; var reset: Double?; var dur: Int?; var acct: String? }
    var v: Int = 1
    var lastQuota: [String: Last] = [:]
    /// Newest token event booked per agent. Older events (beyond `overlap`) are not accepted again; one quiet agent
    /// must not move another agent's floor.
    var tokenWatermarks: [String: Double] = [:]
    var counted = CountedCalls()
    var lastCompactAt: Double?
    /// Last compaction attempt, successful or not, so a failing one is not retried on every call.
    var lastCompactAttemptAt: Double?
}

public struct HistoryRecordResult: Equatable {
    public var quotaRecords = 0
    public var tokenRecords = 0
    public var compacted = false
    /// Recording is turned off, or another process held the lock for too long.
    public var skipped: String?
    public init() {}
}

public enum UsageHistoryRecorder {
    /// An unchanged quota reading is written again after this long, so every interval between two samples is short.
    public static let heartbeat: Double = 600
    /// Token events are booked into buckets of this many seconds.
    public static let tokenBucket: Double = 60
    /// Events up to this much older than the newest booked one are still accepted (log files are flushed late, scans overlap).
    public static let overlap: Double = 900
    /// The first run books at most this much token history from the logs.
    public static let bootstrap: Double = 7 * 86400
    /// A compaction attempt (successful or not) is not repeated sooner than this.
    public static let compactRetryBackoff: Double = 3600

    @discardableResult
    public static func record(quota: [HistoryQuotaObservation], tokenEvents: [AgentTokenEvent], now: Double = Date().timeIntervalSince1970,
                              files: UsageHistoryFiles = UsageHistoryFiles(), retention: HistoryRetention = HistoryRetention(),
                              environment: [String: String] = ProcessInfo.processInfo.environment) -> HistoryRecordResult {
        var result = HistoryRecordResult()
        guard files.isEnabled(environment: environment) else { result.skipped = "disabled"; return result }
        guard now.isFinite else { return result }
        try? FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let salt = files.salt()
        let outcome: HistoryRecordResult? = HistoryLock.with(files.lock) {
            var state = (try? JSONDecoder().decode(UsageHistoryState.self, from: Data(contentsOf: files.state))) ?? UsageHistoryState()
            var out: [HistoryRecord] = []

            for obs in quota.sorted(by: { $0.time < $1.time }) {
                let account = HistoryKeys.account(obs.account, salt: salt)
                guard obs.time.isFinite, obs.time <= now + 5, obs.usedPercent.isFinite, (0...100).contains(obs.usedPercent) else { continue }
                if let last = state.lastQuota[obs.windowID] {
                    if obs.time < last.t { continue }
                    let same = last.used == obs.usedPercent && sameReset(last.reset, obs.resetsAt) && last.dur == obs.durationMins && last.acct == account
                    if same && obs.time - last.t < heartbeat { continue }
                }
                out.append(.quota(t: obs.time, agent: obs.agent, account: account, window: obs.windowID, name: obs.name,
                                  durationMins: obs.durationMins, used: obs.usedPercent, resetsAt: obs.resetsAt))
                state.lastQuota[obs.windowID] = .init(t: obs.time, used: obs.usedPercent, reset: obs.resetsAt, dur: obs.durationMins, acct: account)
                result.quotaRecords += 1
            }

            var buckets: [String: HistoryRecord] = [:]
            var newest: [String: Double] = [:]
            for event in tokenEvents.sorted(by: { $0.timestamp < $1.timestamp }) {
                let floor = state.tokenWatermarks[event.provider] ?? now - bootstrap
                guard event.timestamp.isFinite, event.timestamp > floor - overlap, event.timestamp <= now + 300,
                      let booked = state.counted.uncounted(event) else { continue }
                let start = (booked.timestamp / tokenBucket).rounded(.down) * tokenBucket
                let session = HistoryKeys.session(agent: event.provider, raw: event.session, salt: salt)
                let directory = HistoryKeys.directory(event.project, salt: salt)
                let key = [String(Int64(start)), event.provider, session, directory ?? "", event.model ?? ""].joined(separator: "|")
                var record = buckets[key] ?? .tokenBucket(t: start, agent: event.provider, session: session, directory: directory,
                                                          model: event.model, usage: TokenBreakdown(), calls: 0)
                var sum = record.tokens; sum.add(booked.usage)
                record.inp = sum.input; record.cr = sum.cacheRead; record.cw = sum.cacheWrite; record.out = sum.output
                record.reason = sum.reasoning > 0 ? sum.reasoning : nil
                record.calls = (record.calls ?? 0) + (booked.isNew ? event.calls : 0)
                buckets[key] = record
                newest[event.provider] = max(newest[event.provider] ?? 0, event.timestamp)
            }
            if !buckets.isEmpty {
                out += buckets.values.sorted { $0.t < $1.t }
                result.tokenRecords = buckets.count
            }
            for (provider, time) in newest { state.tokenWatermarks[provider] = max(state.tokenWatermarks[provider] ?? 0, time) }
            if let mark = state.tokenWatermarks.values.min() { state.counted.keep { $0 >= max(mark - overlap, now - 86400) } }

            // State first: a crash between the two writes then loses a few records instead of recording them twice.
            let saveState = {
                if let data = try? JSONEncoder().encode(state) {
                    FileManager.default.createFile(atPath: files.state.path, contents: data, attributes: [.posixPermissions: 0o600])
                }
            }
            saveState()
            if !UsageHistoryStore.append(out, to: files) { result.quotaRecords = 0; result.tokenRecords = 0 }
            let size = UsageHistoryStore.fileSize(files)
            if state.lastCompactAt == nil { state.lastCompactAt = now }
            let since = state.lastCompactAt ?? now
            let due = size > retention.maxBytes || (size > retention.compactBytes && now - since >= retention.minCompactInterval) || now - since >= 86400
            if size > 0, due, now - (state.lastCompactAttemptAt ?? 0) >= compactRetryBackoff {
                state.lastCompactAttemptAt = now
                let before = UsageHistoryStore.load(files)
                if UsageHistoryStore.rewrite(UsageHistoryStore.compacted(before, now: now, retention: retention), files: files) {
                    state.lastCompactAt = now; result.compacted = true
                }
            }
            saveState()
            return result
        }
        guard let outcome else { result.skipped = "locked"; return result }
        return outcome
    }
}
