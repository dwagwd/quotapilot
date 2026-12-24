import Foundation

// Usage broken down by project, session or local day.

/// Usage grouped by project, session or local day. Computed from the logs each time; nothing is saved or shared.
public enum UsageBreakdown {
    public enum Grouping: String, CaseIterable { case project, session, day }
    public struct Row: Equatable {
        public let key: String
        public let usage: TokenBreakdown
        public let costUSD: Double
        public let unpricedTokens: Double
        public let calls: Int
        public let lastAt: Double
        /// Prompt size of the latest main-thread call (session rows only).
        public let contextTokens: Double?
        /// Share of the tokens spent by subagents (session rows only).
        public let subagentShare: Double?
        public var cacheHitRate: Double? {
            let prompt = usage.input + usage.cacheRead + usage.cacheWrite
            return prompt > 0 ? usage.cacheRead / prompt : nil
        }
    }
    public static let defaultRows = 15

    /// The last folder of a Codex working directory, or of Claude's dash-encoded folder name (dashes inside a name cannot be told
    /// from separators there, so only the last part is shown).
    public static func projectName(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "(unknown)" }
        let parts = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        if isDashedFolder(raw) { return raw.split(separator: "-").last.map(String.init) ?? raw }
        return parts.last.map(String.init) ?? raw
    }

    /// Claude Code's folder name for a path: "-Users-me-app", or "C--Users-me-app" for a Windows drive.
    static func isDashedFolder(_ name: String) -> Bool {
        if name.hasPrefix("-") { return true }
        let head = Array(name.prefix(3))
        return head.count == 3 && head[0].isLetter && head[1] == "-" && head[2] == "-" && !name.contains("/")
    }

    /// Claude Code names a project folder after its path with every separator and space turned into "-", which cannot be undone
    /// ("animal hospital" would read "hospital"). The real folder is the `cwd` its logs record; only that field is read.
    public static func resolvingClaudeProjects(_ events: [AgentTokenEvent], root: URL) -> [AgentTokenEvent] {
        var known: [String: String?] = [:]
        return events.map { event in
            guard let folder = event.project, isDashedFolder(folder), let session = event.session else { return event }
            // Per session: two different paths can share one encoded folder name.
            let id = folder + "/" + session
            if known[id] == nil { known.updateValue(loggedDirectory(root.appendingPathComponent(folder, isDirectory: true), session: session), forKey: id) }
            guard let found = known[id], let path = found else { return event }
            var copy = event
            copy.project = path
            return copy
        }
    }

    private static func loggedDirectory(_ folder: URL, session: String) -> String? {
        var logs = [folder.appendingPathComponent(session + ".jsonl")]
        if !FileManager.default.fileExists(atPath: logs[0].path) {
            let inside = FileManager.default.enumerator(at: folder.appendingPathComponent(session, isDirectory: true), includingPropertiesForKeys: nil)
            logs = (inside?.compactMap { $0 as? URL } ?? []).filter { $0.pathExtension == "jsonl" }.sorted { $0.path < $1.path }
        }
        for log in logs.prefix(5) {
            guard let handle = try? FileHandle(forReadingFrom: log) else { continue }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 256 * 1024) else { continue }
            for line in data.split(separator: UInt8(ascii: "\n")) {
                if let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                   let cwd = object["cwd"] as? String, !cwd.isEmpty { return cwd }
            }
        }
        return nil
    }

    /// The same call seen twice (a forked or replayed log, or a streamed rewrite) counts once, with its largest numbers.
    static func deduplicated(_ events: [AgentTokenEvent]) -> [AgentTokenEvent] {
        var index: [String: Int] = [:], result: [AgentTokenEvent] = []
        result.reserveCapacity(events.count)
        for event in events {
            if let at = index[event.dedupeKey] { result[at].usage = result[at].usage.merged(with: event.usage) }
            else { index[event.dedupeKey] = result.count; result.append(event) }
        }
        return result
    }

    public static func rows(_ events: [AgentTokenEvent], by grouping: Grouping, since: Double, limit: Int = defaultRows,
                            timeZone: TimeZone = .current, until: Double = .infinity) -> [Row] {
        struct Sum { var usage = TokenBreakdown(), cost = 0.0, unpriced = 0.0, calls = 0, lastAt = 0.0, sub = 0.0, context = 0.0, contextAt = -1.0 }
        var sums: [String: Sum] = [:]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone; formatter.dateFormat = "yyyy-MM-dd"
        // Local days start on a quarter hour in every time zone, so each quarter is formatted once; formatting every call
        // cost about a gigabyte of memory on a long history.
        var days: [Int: String] = [:]
        // The range first: a rewrite dated outside it must not add to, or take away, a call inside it.
        for event in deduplicated(events.filter { $0.timestamp >= since && $0.timestamp <= until }) {
            // Full paths and full session ids here; they are shortened only for display, so nothing merges.
            let key: String
            switch grouping {
            case .project: key = [event.logSource ?? event.provider, event.project ?? ""].joined(separator: "\u{1}")
            case .session: key = [event.logSource ?? event.provider, event.project ?? "", event.session ?? "?"].joined(separator: "\u{1}")
            case .day:
                let quarter = Int(event.timestamp / 900)
                let day = days[quarter] ?? formatter.string(from: Date(timeIntervalSince1970: event.timestamp))
                days[quarter] = day
                key = day + "  " + (event.model ?? event.provider + " (unknown model)")
            }
            var sum = sums[key] ?? Sum()
            sum.usage.add(event.usage); sum.calls += event.calls; sum.lastAt = max(sum.lastAt, event.timestamp)
            if !ModelIdentity.isLocal(event.model) {
                if let price = ModelPrices.price(for: event.model, at: event.timestamp) { sum.cost += UsageReport.cost(event.usage, price) }
                else { sum.unpriced += event.usage.total }
            }
            if event.subagent { sum.sub += event.usage.total }
            else if event.timestamp >= sum.contextAt {
                sum.contextAt = event.timestamp
                sum.context = event.usage.input + event.usage.cacheRead + event.usage.cacheWrite
            }
            sums[key] = sum
        }
        func row(_ key: String, _ s: Sum) -> Row {
            let session = grouping == .session && s.contextAt >= 0
            return Row(key: key, usage: s.usage, costUSD: s.cost, unpricedTokens: s.unpriced, calls: s.calls, lastAt: s.lastAt,
                       contextTokens: session ? s.context : nil,
                       subagentShare: grouping == .session && s.usage.total > 0 ? s.sub / s.usage.total : nil)
        }
        func total(_ key: String) -> Double { sums[key]?.usage.total ?? 0 }
        // Days newest first, the biggest model first; the row limit is not applied to days.
        if grouping == .day {
            return sums.keys.sorted {
                let a = $0.prefix(10), b = $1.prefix(10)
                return a != b ? a > b : (total($0) != total($1) ? total($0) > total($1) : $0 < $1)
            }.map { row($0, sums[$0]!) }
        }
        var used: Set<String> = []
        var rows = sums.keys.sorted { total($0) != total($1) ? total($0) > total($1) : $0 < $1 }.map { key -> Row in
            let parts = key.components(separatedBy: "\u{1}")
            var name = parts[0] + "  " + projectName(parts[1])
            if grouping == .session { name += "  " + shortSession(parts[2], provider: parts[0]) }
            // A folder can itself be called "app (2)", so every name handed out is reserved.
            var shown = name, count = 1
            while !used.insert(shown).inserted { count += 1; shown = "\(name) (\(count))" }
            return row(shown, sums[key]!)
        }
        guard rows.count > limit, limit > 0 else { return rows }
        var other = Sum()
        for extra in rows[limit...] {
            other.usage.add(extra.usage); other.cost += extra.costUSD; other.unpriced += extra.unpricedTokens
            other.calls += extra.calls; other.lastAt = max(other.lastAt, extra.lastAt)
        }
        return rows[..<limit] + [Row(key: "other (\(rows.count - limit))", usage: other.usage, costUSD: other.cost, unpricedTokens: other.unpriced,
                                     calls: other.calls, lastAt: other.lastAt, contextTokens: nil, subagentShare: nil)]
    }

    /// Claude ids are UUIDs, told apart by their start; Codex and Gemini file names start alike, so their end is shown.
    static func shortSession(_ id: String, provider: String) -> String {
        provider == "claude" ? String(id.prefix(8)) : String(id.suffix(8))
    }

    public static func json(_ rows: [Row]) -> [[String: Any]] {
        rows.map { r in
            var object: [String: Any] = ["key": r.key, "tokens": r.usage.total, "input": r.usage.input, "cacheRead": r.usage.cacheRead,
                                         "cacheWrite": r.usage.cacheWrite, "output": r.usage.output, "costUSD": r.costUSD,
                                         "unpricedTokens": r.unpricedTokens, "calls": r.calls]
            if let v = r.cacheHitRate { object["cacheHitRate"] = v }
            if let v = r.contextTokens { object["contextTokens"] = v }
            if let v = r.subagentShare { object["subagentShare"] = v }
            return object
        }
    }

    /// Sources whose logs could not all be read, so totals may be short. A missing folder only means the agent is not installed.
    public static func incompleteSources(_ reports: [AgentLogScanner.SourceReport]) -> [AgentLogScanner.SourceReport] {
        reports.filter { $0.state == "denied" || $0.state == "unreadable" || $0.unreadableFiles > 0 || ($0.unlistedFolders ?? 0) > 0 }
    }

    /// The JSON form, the same in `stats` and `stats --by`: provider names, states and counts, no paths.
    public static func json(incomplete: [AgentLogScanner.SourceReport]) -> [[String: Any]] {
        incomplete.map { ["provider": $0.provider, "state": $0.state, "unreadableFiles": $0.unreadableFiles, "unlistedFolders": $0.unlistedFolders ?? 0] }
    }

    public static func warning(_ incomplete: [AgentLogScanner.SourceReport]) -> String {
        incomplete.map { "Warning: \($0.provider) logs are \(($0.unreadableFiles > 0 || ($0.unlistedFolders ?? 0) > 0) && ($0.state == "ok" || $0.state == "empty") ? "partly unreadable" : $0.state)"
            + ($0.unreadableFiles > 0 ? " (\($0.unreadableFiles) files)" : "")
            + (($0.unlistedFolders ?? 0) > 0 ? " (\($0.unlistedFolders ?? 0) folders)" : "") + "; totals may be incomplete. Run `quotapilot doctor`." }.joined(separator: "\n")
    }

    public static func text(_ rows: [Row], incomplete: Bool = false) -> String {
        if rows.isEmpty { return incomplete ? "No usage could be read in this range.\n" : "No usage in this range.\n" }
        func count(_ n: Double) -> String {
            n >= 1e9 ? String(format: "%.2fB", n / 1e9) : n >= 1e6 ? String(format: "%.1fM", n / 1e6) : n >= 1e3 ? String(format: "%.0fk", n / 1e3) : String(Int(n))
        }
        return rows.map { r in
            var line = "\(r.key)  \(count(r.usage.total)) tokens  " + String(format: "$%.2f", r.costUSD)
            if let v = r.cacheHitRate { line += String(format: "  cache %.0f%%", v * 100) }
            if let v = r.contextTokens { line += "  context \(count(v))" }
            if let v = r.subagentShare, v > 0 { line += String(format: "  subagents %.0f%%", v * 100) }
            if r.unpricedTokens > 0 { line += "  (\(count(r.unpricedTokens)) unpriced)" }
            return line
        }.joined(separator: "\n") + "\n"
    }
}
