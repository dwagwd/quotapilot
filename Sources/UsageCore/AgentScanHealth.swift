import Foundation

// A scan of the agents' log folders that finds nothing looks the same whether there is nothing to read or the system refused the folder
// (macOS asks before an app reads an external volume or a protected folder, and a refused or unanswered request reads as "empty").
// This file keeps the last scan's result in the state folder, writes a line to the app log when it changes, and lets `quotapilot doctor`
// compare what the logs hold with what the history has recorded.

public struct AgentScanStatus: Codable, Equatable {
    public var v = 1
    /// When the status was written.
    public var at: Double
    /// Which program scanned (`app` or `cli`): they can differ in what the system lets them read.
    public var by: String
    public var sources: [AgentLogScanner.SourceReport]
}

public enum AgentScanHealth {
    /// One status file per program (`app`, `cli`): macOS grants file access per program, so a scan by one must not hide what the other saw.
    public static func statusFile(_ directory: URL, by component: String) -> URL {
        directory.appendingPathComponent("agent-scan-\(component.filter { $0.isLetter || $0.isNumber }).json")
    }
    public static let components = ["app", "cli"]

    /// The most a status file may hold: a handful of sources, a few hundred bytes each.
    static let maxStatusBytes: UInt64 = 64 * 1024
    private static let states: Set<String> = ["ok", "empty", "missing", "denied", "unreadable"]

    /// The status `component` wrote, or nil when the file is missing, not a small regular file, of another schema, written by another
    /// program (a file copied over the other's) or holds a value out of range (QP-A-11). Never traps.
    public static func load(_ directory: URL, by component: String) -> AgentScanStatus? {
        let file = statusFile(directory, by: component)
        guard let status = Portable.status(file.path), status.isRegular, status.size <= maxStatusBytes,
              let data = try? Data(contentsOf: file), let decoded = try? JSONDecoder().decode(AgentScanStatus.self, from: data),
              valid(decoded, by: component) else { return nil }
        return decoded
    }

    /// Schema 1, written by `component`, a finite time, at most 16 sources with known provider names, states and non-negative bounded counts.
    static func valid(_ status: AgentScanStatus, by component: String) -> Bool {
        guard status.v == 1, status.by == component, status.at.isFinite, status.at >= 0, status.sources.count <= 16 else { return false }
        var seen = Set<String>()
        for source in status.sources {
            guard source.provider.count <= 32, !source.provider.isEmpty, source.provider.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }),
                  seen.insert(source.provider).inserted, states.contains(source.state),
                  (0...10_000_000).contains(source.files), (0...10_000_000).contains(source.unreadableFiles),
                  (0...10_000_000).contains(source.unlistedFolders ?? 0),
                  (source.detail?.count ?? 0) <= 120, !(source.detail?.unicodeScalars.contains { $0.value < 32 || $0.value == 127 } ?? false) else { return false }
            // Both or neither: a count is only as good as the span and the time it was taken with.
            guard (source.window == nil) == (source.countedAt == nil), source.window.map({ $0.isFinite && $0 >= 0 }) ?? true,
                  source.countedAt.map({ $0.isFinite && $0 >= 0 }) ?? true else { return false }
        }
        return true
    }

    /// How long the counts of a longer scan stand against those of shorter ones.
    static let countsKept: Double = 86400

    /// The report to save. A scan of a shorter span reads fewer files, so its lower counts do not show that the rest became readable:
    /// the counts of a longer scan stay until one as long replaces them, or for a day. A shorter scan can only add to them, each count for
    /// itself; what it adds starts the day anew for both, so that nothing found is forgotten early. A source whose files were all unreadable
    /// stays so when the shorter scan opened none of them: not opening them is no recovery.
    static func merged(_ report: AgentLogScanner.SourceReport, over old: AgentLogScanner.SourceReport?, now: Double, window: Double?) -> AgentLogScanner.SourceReport {
        var result = report
        result.window = window
        result.countedAt = window == nil ? nil : now
        // A minute of tolerance: the app's span is measured, not fixed.
        if report.hasOwnCounts, let old, old.hasOwnCounts, old.countsAnything, let window, let oldWindow = old.window, let countedAt = old.countedAt,
           window < oldWindow - 60, now >= countedAt, now - countedAt < countsKept {
            result.unreadableFiles = max(report.unreadableFiles, old.unreadableFiles)
            let unlisted = max(report.unlistedFolders ?? 0, old.unlistedFolders ?? 0)
            result.unlistedFolders = unlisted > 0 ? unlisted : nil
            let added = result.unreadableFiles > old.unreadableFiles || unlisted > (old.unlistedFolders ?? 0)
            result.window = oldWindow; result.countedAt = added ? now : countedAt
            if old.state == "unreadable", report.state == "ok", result.unreadableFiles >= report.files { result.state = "unreadable" }
        }
        result.partialLogged = result.isPartial ? true : nil
        return result
    }

    /// The last status of each program that has written one.
    public static func loadAll(_ directory: URL) -> [AgentScanStatus] { components.compactMap { load(directory, by: $0) } }

    /// Notes the result of a scan: one app-log line per source whose state changed (WARN for a problem or an empty folder that used to
    /// hold logs, INFO when it recovered), and the status file, rewritten when something changed or after `refresh` seconds.
    /// Returns the log events written, for tests.
    @discardableResult
    public static func record(_ reports: [AgentLogScanner.SourceReport], by component: String, now: Double, window: Double? = nil, directory: URL,
                              log: AppLog = AppLog.shared, refresh: Double = 900) -> [String] {
        guard !reports.isEmpty else { return [] }
        let previous = load(directory, by: component)
        // The first status file of this program: the one an older version wrote for both is not read any more.
        // Only a plain file is removed: a folder or a link under that name is somebody's and is left alone.
        if previous == nil {
            let legacy = directory.appendingPathComponent("agent-scan.json")
            if Portable.status(legacy.path)?.isRegular == true, (try? legacy.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true {
                try? FileManager.default.removeItem(at: legacy)
            }
        }
        var events: [String] = []
        var changed = previous == nil
        var saved: [AgentLogScanner.SourceReport] = []
        for scanned in reports {
            let old = previous?.sources.first { $0.provider == scanned.provider }
            let report = merged(scanned, over: old, now: now, window: window)
            saved.append(report)
            let unlisted = report.unlistedFolders ?? 0, wasUnlisted = old?.unlistedFolders ?? 0
            // The counts too: `quotapilot doctor` reads this file right after a command warned about unreadable files or folders.
            if old?.state != report.state || old?.unreadableFiles != report.unreadableFiles || wasUnlisted != unlisted || old?.partialLogged != report.partialLogged { changed = true }
            // The same counts from a longer scan: saved at once, or the next short scan would clear them.
            if report.countsAnything, (report.window ?? 0) > (old?.window ?? 0) + 60 { changed = true }
            // The same counts found again: their day starts anew. Saved at most once per `refresh`, so it can end that much early.
            if report.countsAnything, let counted = report.countedAt, counted - (old?.countedAt ?? counted) >= refresh { changed = true }
            // Source, state, counts and the system's error code only: no paths.
            let fields = ["provider": report.provider, "by": component, "state": report.state, "linked": String(report.linked),
                          "external": String(report.external), "files": String(report.files), "unreadable": String(report.unreadableFiles),
                          "unlisted": String(unlisted), "error": report.detail ?? "-"]
            if report.isProblem, old?.state != report.state {
                log.warn("agent.scan.problem", fields); events.append("problem:" + report.provider)
            } else if report.state == "empty", old.map({ $0.state == "ok" && $0.files > 0 }) ?? false
                        || (old == nil && newestRecordedTokens(agent: report.provider, directory: directory) != nil) {
                // Empty now although it held logs: either this program saw them before, or (first scan of this program) the history
                // has booked tokens from this source, so logs existed and are not visible to this program.
                log.warn("agent.scan.empty", fields); events.append("empty:" + report.provider)
            } else if let old, old.state != report.state, old.isProblem || old.state == "empty", !report.isProblem, report.state != "empty" {
                log.info("agent.scan.recovered", fields); events.append("recovered:" + report.provider)
            }
            // Readable as a whole, but some folders or files below it are not: the totals are short although the state is `ok`.
            // Once per spell, and once for a source that an older version saved as partial without logging it.
            if report.isPartial, old?.partialLogged != true {
                log.warn("agent.scan.partial", fields); events.append("partial:" + report.provider)
            }
        }
        if changed || now - (previous?.at ?? 0) >= refresh {
            let status = AgentScanStatus(at: now, by: component, sources: saved)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if let data = try? JSONEncoder().encode(status) {
                Portable.writePrivate(data, to: statusFile(directory, by: component))   // owner-only, same-folder temporary file, atomic replace
            }
        }
        return events
    }

    /// Newest token event the history has booked for `agent` (the recorder's per-agent watermark), nil when none.
    public static func newestRecordedTokens(agent: String, directory: URL) -> Double? {
        let files = UsageHistoryFiles(directory: directory)
        guard let data = try? Data(contentsOf: files.state), let state = try? JSONDecoder().decode(UsageHistoryState.self, from: data) else { return nil }
        return state.tokenWatermarks[agent]
    }

    /// Modification time of the newest `.jsonl` file under a Codex `sessions` folder (`YYYY/MM/DD/…`), looking at the newest day folders
    /// only. nil when the folder cannot be listed or has none.
    public static func newestCodexLog(root: String) -> Double? {
        let manager = FileManager.default
        let top = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()
        func names(_ url: URL) -> [String] { ((try? manager.contentsOfDirectory(atPath: url.path)) ?? []).filter { Int($0) != nil }.sorted(by: >) }
        // The newest modification time among the files of the newest day folders (a resumed older session can be newer than every file of
        // the latest dated folder), bounded: at most `dayFolders` folders and `filesPerFolder` files each.
        var best: Double?
        var checked = 0
        let dayFolders = 8, filesPerFolder = 2000
        for year in names(top) {
            for month in names(top.appendingPathComponent(year)) {
                for day in names(top.appendingPathComponent(year).appendingPathComponent(month)) {
                    let folder = top.appendingPathComponent(year).appendingPathComponent(month).appendingPathComponent(day)
                    let files = ((try? manager.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.prefix(filesPerFolder)
                    for name in files {
                        if let time = Portable.status(folder.appendingPathComponent(name).path)?.modified, time > (best ?? 0) { best = time }
                    }
                    checked += 1
                    if checked >= dayFolders { return best }
                }
            }
        }
        return best
    }
}