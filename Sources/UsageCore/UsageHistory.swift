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
    /// Codex service tier of the calls in this bucket when it is not the standard one (`fast`, `priority`, …); nil means standard or
    /// unknown (`BudgetRates.normalizedTier`). Older versions ignore the field.
    public var tier: String? = nil
    /// The write that appended this record (see `UsageHistoryRecorder.record`): lets an interrupted write be told from an earlier one
    /// that happens to have identical numbers. Dropped when the history is compacted.
    public var bid: String? = nil
    /// Where a quota sample came from when it is not an exact reading: `claude-desktop-anchor` (the Claude desktop app's own file, an
    /// estimate). nil for exact readings. Older versions ignore the field.
    public var src: String? = nil
    /// Quota samples: the backend reported the window's limit as reached when it was read (independent of `used`). nil: not reported
    /// (older versions, other providers) and false are the same. Older versions ignore the field.
    public var lim: Bool? = nil

    public var limitReached: Bool { lim == true }
    public var isQuota: Bool { k == "q" }
    public var isTokens: Bool { k == "t" }
    public var tokens: TokenBreakdown {
        TokenBreakdown(input: inp ?? 0, cacheRead: cr ?? 0, cacheWrite: cw ?? 0, output: out ?? 0, reasoning: reason ?? 0)
    }

    public var isEstimate: Bool { src == ClaudeDesktopUsage.sourceTag }

    public static func quota(t: Double, agent: String, account: String?, window: String, name: String?, durationMins: Int?,
                             used: Double, resetsAt: Double?, source: String? = nil, limitReached: Bool = false) -> HistoryRecord {
        HistoryRecord(k: "q", t: t, agent: agent, acct: account, win: window, name: name, dur: durationMins, used: used, reset: resetsAt, src: source,
                      lim: limitReached ? true : nil)
    }
    public static func tokenBucket(t: Double, agent: String, session: String, directory: String?, model: String?,
                                   usage: TokenBreakdown, calls: Int, tier: String? = nil, account: String? = nil) -> HistoryRecord {
        HistoryRecord(k: "t", t: t, agent: agent, acct: account, sess: session, cwd: directory, model: model,
                      inp: usage.input, cr: usage.cacheRead, cw: usage.cacheWrite, out: usage.output,
                      reason: usage.reasoning > 0 ? usage.reasoning : nil, calls: calls, tier: tier)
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
    /// The key under which one model call is remembered in the dedupe state. The raw key can hold a provider's session id (Grok), so only
    /// a salted hash is saved; the `h1:` prefix tells it from a key written by 0.9.15 and older.
    public static let callKeyPrefix = "h1:"
    public static func call(_ raw: String, salt: String) -> String {
        callKeyPrefix + String(Portable.sha256Hex(salt + "|call|" + raw).prefix(24))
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

    /// The per-install salt for the hashes, created on first use. Call it outside the history lock. nil when there is no usable salt: the
    /// file is empty or short (another process is still writing it, or it was damaged) and stayed that way after a brief wait, or it cannot
    /// be created. Nothing is recorded or tagged without a stable salt, because identifiers made with a throwaway one never match again.
    public func salt() -> String? {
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
        return nil
    }
    /// Recording is on unless `quotapilot history off` created the marker or QUOTAPILOT_HISTORY is 0/off.
    public func isEnabled(environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if let value = environment["QUOTAPILOT_HISTORY"]?.lowercased(), ["0", "off", "false", "no"].contains(value) { return false }
        return !FileManager.default.fileExists(atPath: disabledMarker.path)
    }
    /// Turns recording on or off. True only when it holds: the marker is in the state asked for and, for `off`, no recorder is in the
    /// middle of a write any more (the recorder checks the marker again after it takes the lock, so once this has taken the lock a later
    /// recorder sees the marker). False when the marker cannot be written or removed, or a recorder kept the lock for too long.
    @discardableResult
    public func setEnabled(_ on: Bool, lockTimeout: Double = 10) -> Bool {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if on {
            try? FileManager.default.removeItem(at: disabledMarker)
            return !FileManager.default.fileExists(atPath: disabledMarker.path)
        }
        if !FileManager.default.fileExists(atPath: disabledMarker.path) {
            _ = FileManager.default.createFile(atPath: disabledMarker.path, contents: Data(), attributes: [.posixPermissions: 0o600])
        }
        guard FileManager.default.fileExists(atPath: disabledMarker.path) else { return false }
        // Checked again under the lock: an `on` that ran while this waited has removed the marker, and then recording is not off.
        return HistoryLock.with(lock, timeout: lockTimeout) { FileManager.default.fileExists(atPath: disabledMarker.path) } ?? false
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

    /// Longest line read; a longer one is not a record and is skipped without being held in memory.
    static let maxLineBytes = 1 << 20

    /// Reads the file line by line in small chunks. nil when the file exists but cannot be read to its end (the caller must then leave it
    /// alone); an empty array for a missing or empty file. A file bigger than `maxReadBytes` is read from its tail, because the oldest
    /// records are the ones the size ceiling drops first. A line that does not parse (a torn write, a future version) is skipped.
    static func readAll(_ files: UsageHistoryFiles, maxReadBytes: Int = 4 * HistoryRetention().maxBytes, since: Double? = nil) -> [HistoryRecord]? {
        guard FileManager.default.fileExists(atPath: files.records.path) else { return [] }
        guard let handle = try? FileHandle(forReadingFrom: files.records) else { return nil }
        defer { try? handle.close() }
        let decoder = JSONDecoder()
        var result: [HistoryRecord] = []
        func take(_ line: Data) {
            guard !line.isEmpty, let record = try? decoder.decode(HistoryRecord.self, from: line),
                  record.t.isFinite, record.v >= 1, ["q", "t"].contains(record.k) else { return }
            if let since, record.t < since { return }
            result.append(record)
        }
        do {
            let size = try handle.seekToEnd()
            let start: UInt64 = size > UInt64(maxReadBytes) ? size - UInt64(maxReadBytes) : 0
            try handle.seek(toOffset: start)
            var dropping = start > 0       // the first line of a tail read is cut off
            var line = Data()
            // A pool per chunk covers the read and what decoding leaves behind.
            var more = true
            while more {
                more = try Portable.drainingTemporaries { () throws -> Bool in
                    guard let chunk = try handle.read(upToCount: 1 << 16), !chunk.isEmpty else { return false }
                    var from = chunk.startIndex
                    while let newline = chunk[from...].firstIndex(of: 0x0A) {
                        if dropping { dropping = false } else if line.count + (newline - from) <= maxLineBytes {
                            line.append(chunk[from..<newline]); take(line)
                        }
                        line.removeAll(keepingCapacity: true)
                        from = newline + 1
                    }
                    if !dropping {
                        if line.count + (chunk.endIndex - from) > maxLineBytes { line.removeAll(); dropping = true }
                        else { line.append(chunk[from...]) }
                    }
                    return true
                }
            }
            if !dropping { take(line) }
        } catch { return nil }
        return result
    }

    /// Every readable record, oldest first (empty when the file is missing or cannot be read).
    public static func load(_ files: UsageHistoryFiles, since: Double? = nil) -> [HistoryRecord] {
        (readAll(files, since: since) ?? []).sorted { $0.t < $1.t }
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
    public static func compacted(_ records: [HistoryRecord], now: Double, retention: HistoryRetention = HistoryRetention(),
                                 tags: [HistoryTag] = []) -> [HistoryRecord] {
        let rawStart = now - retention.rawDays * 86400
        let expired = now - retention.keepDays * 86400
        var recent: [HistoryRecord] = [], oldQuota: [String: [HistoryRecord]] = [:], oldTokens: [HistoryRecord] = []
        for record in records where record.t >= expired {
            if record.t >= rawStart { recent.append(record); continue }
            if record.isQuota { oldQuota[record.win ?? "", default: []].append(record); continue }
            oldTokens.append(record)
        }
        // Attribution splits each quota step over the tokens inside it, so a quota sample may only be dropped when that changes no
        // answer: no token bucket of its agent falls in the stretch that dropping it would merge, and the merged stretch is no longer
        // than `thinSeconds` (so it is not newly "coarse"). Everything else keeps full resolution.
        var tokenMids: [String: [Double]] = [:]
        for record in records where record.isTokens { tokenMids[record.agent, default: []].append(record.t + UsageHistoryRecorder.tokenBucket / 2) }
        for agent in tokenMids.keys { tokenMids[agent]?.sort() }
        func hasTokens(_ agent: String, after: Double, upTo: Double) -> Bool {
            let list = tokenMids[agent] ?? []
            var low = 0, high = list.count
            while low < high { let m = (low + high) / 2; if list[m] <= after { low = m + 1 } else { high = m } }
            return low < list.count && list[low] <= upTo
        }
        var keptQuota: [HistoryRecord] = []
        for samples in oldQuota.values {
            let sorted = samples.sorted { $0.t < $1.t }
            var keep = Set<Int>(), lastKept = -Double.infinity
            for (i, sample) in sorted.enumerated() {
                let boundary = i > 0 && (!sameReset(sorted[i - 1].reset, sample.reset) || (sample.used ?? 0) < (sorted[i - 1].used ?? 0)
                                         || sorted[i - 1].dur != sample.dur || sorted[i - 1].acct != sample.acct)
                if boundary { keep.insert(i - 1); keep.insert(i); lastKept = sample.t; continue }
                let last = i == sorted.count - 1
                let next = last ? sample.t : sorted[i + 1].t
                let droppable = i > 0 && !last && sample.t - lastKept < retention.thinSeconds && next - lastKept <= retention.thinSeconds
                    && !hasTokens(sample.agent, after: lastKept, upTo: next)
                if !droppable { keep.insert(i); lastKept = sample.t }
            }
            keptQuota += keep.sorted().map { sorted[$0] }
        }
        // Tokens of one session are merged per hour only where attribution would give the merged record the same answer as the
        // parts: the same task label and the same stretch between two quota samples (or reset times) of that agent. Attribution places a
        // bucket by its midpoint, so a record that spans a task change or a quota step would move its tokens to the wrong place.
        var cuts: [String: [Double]] = [:]
        for sample in keptQuota + recent where sample.isQuota {
            cuts[sample.agent, default: []].append(sample.t)
            if let reset = sample.reset, reset.isFinite { cuts[sample.agent, default: []].append(reset) }
        }
        for agent in cuts.keys { cuts[agent]?.sort() }
        let half = UsageHistoryRecorder.tokenBucket / 2
        func slot(_ agent: String, _ mid: Double) -> Int {
            let list = cuts[agent] ?? []
            var low = 0, high = list.count
            while low < high { let m = (low + high) / 2; if list[m] < mid { low = m + 1 } else { high = m } }
            return low
        }
        func task(_ record: HistoryRecord, _ mid: Double) -> String {
            tags.isEmpty ? HistoryTags.untagged : HistoryTags.label(agent: record.agent, dir: record.cwd, at: mid, in: tags)
        }
        var merged: [String: (record: HistoryRecord, task: String)] = [:]
        for record in oldTokens.sorted(by: { $0.t < $1.t }) {
            let hour = (record.t / 3600).rounded(.down) * 3600
            let mid = record.t + half
            let label = task(record, mid)
            let key = [String(Int64(hour)), record.agent, record.sess ?? "", record.cwd ?? "", record.model ?? "", record.tier ?? "", record.acct ?? "",
                       label, String(slot(record.agent, mid))].joined(separator: "|")
            if var (group, _) = merged[key] {
                var sum = group.tokens; sum.add(record.tokens)
                group.inp = sum.input; group.cr = sum.cacheRead; group.cw = sum.cacheWrite; group.out = sum.output
                group.reason = sum.reasoning > 0 ? sum.reasoning : nil
                group.calls = (group.calls ?? 0) + (record.calls ?? 0)
                merged[key] = (group, label)
            } else { merged[key] = (record, label) }
        }
        // A merged record sits at the start of its hour when that point is still in the same stretch and task, else at its first bucket.
        var kept: [HistoryRecord] = merged.values.map { entry in
            var out = entry.record
            let hour = (out.t / 3600).rounded(.down) * 3600
            if hour < out.t, slot(out.agent, hour + half) == slot(out.agent, out.t + half), task(out, hour + half) == entry.task { out.t = hour }
            return out
        }
        kept += keptQuota
        var all = (kept + recent).sorted { $0.t < $1.t }
        for index in all.indices { all[index].bid = nil }
        let limit = Double(retention.maxBytes)
        var size = all.reduce(0.0) { $0 + Double(encode($1)?.utf8.count ?? 0) + 1 }
        if size > limit {
            var index = 0
            while size > limit * 0.8, index < all.count { size -= Double(encode(all[index])?.utf8.count ?? 0) + 1; index += 1 }
            all.removeFirst(index)
        }
        return all
    }

    /// Compacts the history file in place. The original is replaced only when it was read to its end and the replacement was written
    /// completely; a read error (or an unwritable replacement) leaves the file exactly as it was and returns false.
    static func compactFile(_ files: UsageHistoryFiles, now: Double, retention: HistoryRetention, tags: [HistoryTag]) -> Bool {
        guard let before = readAll(files, maxReadBytes: 4 * retention.maxBytes) else { return false }
        return rewrite(compacted(before, now: now, retention: retention, tags: tags), files: files)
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

/// A quota window reading to record. `time` is when the provider's own reading was taken (for the Claude, Antigravity and Grok Build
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
    /// Set for an estimate (`claude-desktop-anchor`), nil for an exact reading.
    public let source: String?
    /// The backend reported the limit of this window as reached (`WindowItem.limitReached`).
    public let limitReached: Bool
    public var agent: String { AgentRouter.agentID(windowID: windowID) }

    public init(time: Double, windowID: String, name: String?, durationMins: Int?, usedPercent: Double, resetsAt: Double?, account: String?,
                source: String? = nil, limitReached: Bool = false) {
        self.time = time; self.windowID = windowID; self.name = name; self.durationMins = durationMins
        self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.account = account; self.source = source; self.limitReached = limitReached
    }

    public static func from(_ items: [WindowItem], time: Double, account: String?) -> [HistoryQuotaObservation] {
        items.compactMap { item in
            guard let used = item.window.validUsedPercent else { return nil }
            return HistoryQuotaObservation(time: time, windowID: item.id, name: item.name, durationMins: item.window.windowDurationMins,
                                           usedPercent: used, resetsAt: item.window.resetsAt, account: account, limitReached: item.limitReached)
        }
    }

    /// The bridge snapshots (`providers/claude.json`, `antigravity.json`, `cursor.json`) other tools write into the state folder.
    public static func fromBridges(directory: URL, now: Double) -> [HistoryQuotaObservation] {
        ["claude", "antigravity", "cursor"].flatMap { provider -> [HistoryQuotaObservation] in
            let path = directory.appendingPathComponent(provider + ".json")
            guard ((try? FileManager.default.attributesOfItem(atPath: path.path))?[.size] as? NSNumber)?.intValue ?? Int.max <= 262144,
                  let data = try? Data(contentsOf: path),
                  let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: data),
                  snapshot.isValid(now: now, expectedProvider: provider), snapshot.routingVerified else { return [] }
            let items = snapshot.limits.windows().filter { $0.id.hasPrefix(provider + ":") }
            return from(items, time: snapshot.updatedAt, account: snapshot.account)
        }
    }
}

struct UsageHistoryState: Codable {
    struct Last: Codable { var t: Double; var used: Double; var reset: Double?; var dur: Int?; var acct: String?; var lim: Bool? }
    /// Records saved in the state before they are appended, so a failure between the two writes can be completed later (see `record`).
    struct Pending: Codable { var records: [HistoryRecord] }
    /// 2: dedupe keys are salted hashes (`HistoryKeys.call`); 1 (0.9.15 and older) kept the provider's raw keys.
    var v: Int = 2
    var lastQuota: [String: Last] = [:]
    /// Newest token event booked per agent. Older events (beyond `overlap`) are not accepted again; one quiet agent
    /// must not move another agent's floor.
    var tokenWatermarks: [String: Double] = [:]
    var counted = CountedCalls()
    /// The agent each remembered call belongs to, so a call is forgotten when its own agent's floor passes it, not before.
    var owner: [String: String] = [:]
    var pending: Pending?
    var lastCompactAt: Double?
    /// Last compaction attempt, successful or not, so a failing one is not retried on every call.
    var lastCompactAttemptAt: Double?
    /// The Codex account (salted hash) of the newest Codex quota reading and when its unbroken run of readings began. Token events at or after
    /// that time are recorded under the account (`acct`); earlier ones carry none and are placed by `CodexAccountTimeline`. nil: unknown.
    var codexAccount: String?
    var codexAccountSince: Double?
    var codexAccountAt: Double?
    /// The newest provider-wide Codex reading that confirmed its account but was not appended (unchanged inside the heartbeat). When the
    /// account changes it is appended first, so the persisted timeline still shows the previous account at that time (R2-3).
    struct HeldConfirmation: Codable {
        var t: Double; var agent: String; var window: String; var name: String?; var dur: Int?; var used: Double; var reset: Double?; var lim: Bool?; var acct: String
    }
    var heldConfirmation: HeldConfirmation?

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 1
        lastQuota = try c.decodeIfPresent([String: Last].self, forKey: .lastQuota) ?? [:]
        tokenWatermarks = try c.decodeIfPresent([String: Double].self, forKey: .tokenWatermarks) ?? [:]
        counted = try c.decodeIfPresent(CountedCalls.self, forKey: .counted) ?? CountedCalls()
        owner = try c.decodeIfPresent([String: String].self, forKey: .owner) ?? [:]
        pending = try c.decodeIfPresent(Pending.self, forKey: .pending)
        lastCompactAt = try c.decodeIfPresent(Double.self, forKey: .lastCompactAt)
        lastCompactAttemptAt = try c.decodeIfPresent(Double.self, forKey: .lastCompactAttemptAt)
        codexAccount = try c.decodeIfPresent(String.self, forKey: .codexAccount)
        codexAccountSince = try c.decodeIfPresent(Double.self, forKey: .codexAccountSince)
        codexAccountAt = try c.decodeIfPresent(Double.self, forKey: .codexAccountAt)
        heldConfirmation = try c.decodeIfPresent(HeldConfirmation.self, forKey: .heldConfirmation)
    }

    /// Replaces 0.9.15's raw dedupe keys with hashes. The owner is the provider the raw key starts with.
    mutating func migrateKeys(salt: String) {
        guard v < 2 else { return }
        var owners = owner
        counted.rekey { raw in
            if raw.hasPrefix(HistoryKeys.callKeyPrefix) { return raw }
            let hashed = HistoryKeys.call(raw, salt: salt)
            owners[hashed] = String(raw.prefix { $0 != "|" })
            return hashed
        }
        owner = owners
        v = 2
    }

    /// A state file that is missing starts fresh. One that exists but cannot be read is rebuilt from the history file (the newest quota
    /// reading per window; each agent's token floor just past its newest record, so nothing already recorded is booked again), never
    /// from nothing, which would book the last week of tokens a second time. nil when even the history cannot be read.
    static func load(_ files: UsageHistoryFiles) -> UsageHistoryState? {
        guard FileManager.default.fileExists(atPath: files.state.path) else { return UsageHistoryState() }
        if let data = try? Data(contentsOf: files.state), let state = try? JSONDecoder().decode(UsageHistoryState.self, from: data) { return state }
        guard let records = UsageHistoryStore.readAll(files) else { return nil }
        var state = UsageHistoryState()
        for record in records.sorted(by: { $0.t < $1.t }) {
            if record.isQuota, let window = record.win, let used = record.used {
                state.lastQuota[window] = .init(t: record.t, used: used, reset: record.reset, dur: record.dur, acct: record.acct, lim: record.lim)
                if record.agent == "codex" && !record.isEstimate { state.noteCodexAccount(record.acct, at: record.t) }
            } else if record.isTokens {
                state.tokenWatermarks[record.agent] = max(state.tokenWatermarks[record.agent] ?? 0,
                                                          record.t + UsageHistoryRecorder.tokenBucket + UsageHistoryRecorder.overlap)
            }
        }
        return state
    }

    /// Remembers which Codex account the newest Codex quota reading named (nil: it named none). A change starts a new run at `time`.
    mutating func noteCodexAccount(_ account: String?, at time: Double) {
        if let at = codexAccountAt, time < at { return }
        let clean = CodexAccountTimeline.clean(account)
        if codexAccountAt == nil || clean != codexAccount { codexAccount = clean; codexAccountSince = time }
        codexAccountAt = time
    }

    /// Writes the state through a temporary file, so a failed or interrupted write leaves the previous state in place.
    func save(_ files: UsageHistoryFiles) -> Bool {
        guard let data = try? JSONEncoder().encode(self) else { return false }
        let temp = files.directory.appendingPathComponent("usage-history-state.json.tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return false }
        if Portable.atomicReplace(files.state, with: temp) { return true }
        try? FileManager.default.removeItem(at: temp)
        return false
    }
}

public struct HistoryRecordResult: Equatable {
    public var quotaRecords = 0
    public var tokenRecords = 0
    public var compacted = false
    /// Nothing (more) was recorded: `disabled` (recording is off), `locked` (another process held the lock for too long),
    /// `salt-unavailable` (no stable salt for the hashes), `state-unreadable` (the dedupe state and the history cannot be read),
    /// `state-write-failed` (the dedupe state could not be saved, so nothing was appended) or `append-failed` (the records are kept in
    /// the state and are appended on the next run).
    public var skipped: String?
    public init() {}
}

extension AgentTokenEvent {
    /// The same event under another dedupe key (the history stores hashes of the keys, not the keys).
    func rekeyed(_ key: String) -> AgentTokenEvent {
        var copy = AgentTokenEvent(provider: provider, timestamp: timestamp, usage: usage, dedupeKey: key, model: model, calls: calls)
        copy.session = session; copy.project = project; copy.serviceTier = serviceTier
        return copy
    }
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
    /// Test hook: the number (1-based, per `record` call) of the state save that fails.
    nonisolated(unsafe) static var failStateSaveNumber: Int?
    /// How much of the end of the history file is searched for records of an interrupted write.
    static let recoveryTailBytes = 16 * 1024 * 1024

    /// Appends the records of an earlier run whose append did not finish, skipping the ones already in the file's tail.
    private static func replay(_ pending: UsageHistoryState.Pending, files: UsageHistoryFiles) -> Bool {
        var present = Set<String>()
        if let tail = UsageHistoryStore.readAll(files, maxReadBytes: recoveryTailBytes) {
            for record in tail { if let line = UsageHistoryStore.encode(record) { present.insert(line) } }
        } else { return false }
        return UsageHistoryStore.append(pending.records.filter { UsageHistoryStore.encode($0).map { !present.contains($0) } ?? false }, to: files)
    }

    /// How long a recorder waits for the history lock before it gives up (its samples are then not recorded). The lock is polled, not queued,
    /// and every hold ends in durable writes (on Windows `MOVEFILE_WRITE_THROUGH`, hundreds of milliseconds on a busy runner), so with several
    /// recorders at once one can lose the race for longer than the 5 seconds `HistoryLock` waits by default (CI saw 39 of 40 records, the run
    /// taking 10.7 s). Waiting is cheap: a holder only ever works for a moment, and its death releases the lock.
    public static let lockTimeout: Double = 30
    /// The wait for callers a person (or the tray, which gives `status` 60 s overall) is waiting on, such as the CLI's `status`/`record` path:
    /// a stuck lock then skips this sample after the pre-0.10 5 seconds instead of stalling the command.
    public static let interactiveLockTimeout: Double = 5

    @discardableResult
    public static func record(quota: [HistoryQuotaObservation], tokenEvents: [AgentTokenEvent], tokenAccount: String? = nil,
                              now: Double = Date().timeIntervalSince1970, files: UsageHistoryFiles = UsageHistoryFiles(), retention: HistoryRetention = HistoryRetention(),
                              environment: [String: String] = ProcessInfo.processInfo.environment,
                              lockTimeout: Double = UsageHistoryRecorder.lockTimeout) -> HistoryRecordResult {
        var result = HistoryRecordResult()
        guard files.isEnabled(environment: environment) else { result.skipped = "disabled"; return result }
        guard now.isFinite else { return result }
        try? FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let salt = files.salt() else { result.skipped = "salt-unavailable"; return result }
        var saves = 0
        func persist(_ state: UsageHistoryState) -> Bool {
            saves += 1
            if saves == failStateSaveNumber { return false }
            return state.save(files)
        }
        let outcome: HistoryRecordResult? = HistoryLock.with(files.lock, timeout: lockTimeout) {
            // `history off` takes this lock after it writes its marker, so a recorder that is past this check is finished before `off` returns.
            guard files.isEnabled(environment: environment) else { result.skipped = "disabled"; return result }
            guard var state = UsageHistoryState.load(files) else { result.skipped = "state-unreadable"; return result }
            state.migrateKeys(salt: salt)

            // An earlier run saved its records in the state and then did not finish appending them (or did not finish saving afterwards).
            if let pending = state.pending {
                guard replay(pending, files: files) else { result.skipped = "append-failed"; return result }
                state.pending = nil
                guard persist(state) else { result.skipped = "state-write-failed"; return result }
            }
            var out: [HistoryRecord] = []

            for obs in quota.sorted(by: { $0.time < $1.time }) {
                let account = HistoryKeys.account(obs.account, salt: salt)
                guard obs.time.isFinite, obs.time <= now + 5, obs.usedPercent.isFinite, (0...100).contains(obs.usedPercent) else { continue }
                var transitioned = false
                let providerWide = obs.agent == "codex" && obs.source == nil
                if providerWide {
                    let before = state.codexAccount
                    state.noteCodexAccount(obs.account == nil ? nil : account, at: obs.time)
                    transitioned = state.codexAccount != before
                    // The previous account's last confirmation was never appended (unchanged inside the heartbeat): persist it before the
                    // switch is recorded, or the history would show the new account alone at that time and the old one would be forgotten.
                    if transitioned, let held = state.heldConfirmation, held.acct == before, held.t <= obs.time, held.t > (state.lastQuota[held.window]?.t ?? -Double.infinity) {
                        out.append(.quota(t: held.t, agent: held.agent, account: held.acct, window: held.window, name: held.name, durationMins: held.dur,
                                          used: held.used, resetsAt: held.reset, source: nil, limitReached: held.lim ?? false))
                        state.lastQuota[held.window] = .init(t: held.t, used: held.used, reset: held.reset, dur: held.dur, acct: held.acct, lim: held.lim)
                        result.quotaRecords += 1
                    }
                    if transitioned { state.heldConfirmation = nil }
                }
                // A change of the provider-wide Codex account is always recorded, even if this window's own reading is unchanged (a returning
                // account within the heartbeat): the timeline needs the sample that shows the switch.
                let accountSwitch = obs.agent == "codex" && obs.source == nil && transitioned
                if let last = state.lastQuota[obs.windowID], !accountSwitch {
                    if obs.time < last.t { continue }
                    // An estimate (a desktop anchor) keeps its own time: the same anchor read again is never a new sample.
                    if obs.source != nil && obs.time <= last.t { continue }
                    let same = last.used == obs.usedPercent && sameReset(last.reset, obs.resetsAt) && last.dur == obs.durationMins && last.acct == account
                        && (last.lim ?? false) == obs.limitReached
                    if same && obs.time - last.t < heartbeat {
                        // Only a reading of the current provider-wide account that is not older than the newest confirmation may replace the held one.
                        if providerWide, obs.account != nil, !(obs.time < last.t), state.codexAccount == account,
                           obs.time >= (state.codexAccountAt ?? obs.time), obs.time >= (state.heldConfirmation?.t ?? -Double.infinity) {
                            state.heldConfirmation = .init(t: obs.time, agent: obs.agent, window: obs.windowID, name: obs.name, dur: obs.durationMins,
                                                           used: obs.usedPercent, reset: obs.resetsAt, lim: obs.limitReached ? true : nil, acct: account ?? "")
                        }
                        continue
                    }
                }
                if providerWide, let held = state.heldConfirmation, obs.time >= held.t { state.heldConfirmation = nil }
                out.append(.quota(t: obs.time, agent: obs.agent, account: account, window: obs.windowID, name: obs.name,
                                  durationMins: obs.durationMins, used: obs.usedPercent, resetsAt: obs.resetsAt, source: obs.source,
                                  limitReached: obs.limitReached))
                state.lastQuota[obs.windowID] = .init(t: obs.time, used: obs.usedPercent, reset: obs.resetsAt, dur: obs.durationMins, acct: account,
                                                      lim: obs.limitReached ? true : nil)
                result.quotaRecords += 1
            }

            // The confirmed account of this call (a blank identity is none). Codex token events at or after the start of its unbroken run of
            // quota readings are recorded under it; anything earlier, and every other agent's, carries none.
            let confirmed = HistoryKeys.account(tokenAccount, salt: salt)
            var buckets: [String: HistoryRecord] = [:]
            var newest: [String: Double] = [:]
            for raw in tokenEvents.sorted(by: { $0.timestamp < $1.timestamp }) {
                let floor = state.tokenWatermarks[raw.provider] ?? now - bootstrap
                let event = raw.rekeyed(HistoryKeys.call(raw.dedupeKey, salt: salt))
                guard event.timestamp.isFinite, event.timestamp > floor - overlap, event.timestamp <= now + 300,
                      let booked = state.counted.uncounted(event) else { continue }
                if booked.isNew { state.owner[event.dedupeKey] = event.provider }
                let start = (booked.timestamp / tokenBucket).rounded(.down) * tokenBucket
                let session = HistoryKeys.session(agent: event.provider, raw: event.session, salt: salt)
                let directory = HistoryKeys.directory(event.project, salt: salt)
                let tier = BudgetRates.normalizedTier(event.serviceTier)
                var owner: String?
                // Stamped only when a reading of this account was recorded at or after the event: an account switched to between two polls
                // must not inherit the stamp of the one before it. An event newer than the last confirming reading stays unstamped, and the
                // account timeline decides it from the readings around it.
                if event.provider == "codex", let confirmed, state.codexAccount == confirmed, let since = state.codexAccountSince,
                   let confirmedAt = state.codexAccountAt, event.timestamp >= since, event.timestamp <= confirmedAt { owner = confirmed }
                let key = [String(Int64(start)), event.provider, session, directory ?? "", event.model ?? "", tier ?? "", owner ?? ""].joined(separator: "|")
                var record = buckets[key] ?? .tokenBucket(t: start, agent: event.provider, session: session, directory: directory,
                                                          model: event.model, usage: TokenBreakdown(), calls: 0, tier: tier, account: owner)
                var sum = record.tokens; sum.add(booked.usage)
                record.inp = sum.input; record.cr = sum.cacheRead; record.cw = sum.cacheWrite; record.out = sum.output
                record.reason = sum.reasoning > 0 ? sum.reasoning : nil
                record.calls = (record.calls ?? 0) + (booked.isNew ? event.calls : 0)
                buckets[key] = record
                newest[event.provider] = max(newest[event.provider] ?? 0, event.timestamp)
            }
            if !buckets.isEmpty { out += buckets.values.sorted { $0.t < $1.t } }
            for (provider, time) in newest { state.tokenWatermarks[provider] = max(state.tokenWatermarks[provider] ?? 0, time) }
            // A call is remembered for as long as its own agent still accepts events that old (its floor is its newest event minus
            // `overlap`). One agent's silence therefore never forgets another's calls, nor its own.
            let marks = state.tokenWatermarks, owners = state.owner
            state.counted.keepEntries { key, first in first >= (owners[key].flatMap { marks[$0] }.map { $0 - overlap } ?? now - 86400) }
            let counted = state.counted
            state.owner = state.owner.filter { counted.contains($0.key) }

            // Write ahead: the new state carries the records it stands for. If the append then fails or is cut short, the next run appends
            // what is missing; if the state cannot be written, nothing was appended and the old state still matches the file.
            if !out.isEmpty {
                let batch = UUID().uuidString
                for index in out.indices { out[index].bid = batch }
                var ahead = state
                ahead.pending = .init(records: out)
                guard persist(ahead) else {
                    result.quotaRecords = 0; result.tokenRecords = 0; result.skipped = "state-write-failed"; return result
                }
                guard UsageHistoryStore.append(out, to: files) else {
                    result.quotaRecords = 0; result.tokenRecords = 0; result.skipped = "append-failed"; return result
                }
                result.tokenRecords = buckets.count
            }
            state.pending = nil
            // If this save fails the batch is still marked pending in the saved state; compacting now would drop the batch ids the next
            // run needs to recognise it, so stop here and let that run finish the job.
            guard persist(state) else { result.skipped = "state-write-failed"; return result }

            let size = UsageHistoryStore.fileSize(files)
            if state.lastCompactAt == nil { state.lastCompactAt = now }
            let since = state.lastCompactAt ?? now
            let due = size > retention.maxBytes || (size > retention.compactBytes && now - since >= retention.minCompactInterval) || now - since >= 86400
            if size > 0, due, now - (state.lastCompactAttemptAt ?? 0) >= compactRetryBackoff {
                state.lastCompactAttemptAt = now
                if UsageHistoryStore.compactFile(files, now: now, retention: retention, tags: HistoryTags.load(files)) {
                    state.lastCompactAt = now; result.compacted = true
                }
            }
            _ = persist(state)
            return result
        }
        guard let outcome else { result.skipped = "locked"; return result }
        return outcome
    }
}
