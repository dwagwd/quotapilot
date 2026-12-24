import Foundation
import UsageCore

/// What `quotapilot doctor` prints: where Codex and Claude Code were searched for and what was found. Paths and counts only:
/// no file contents, no credentials, no environment values other than the folders that were looked at.
public struct DoctorReport {
    public let version: String
    public let platform: String
    public let codexProgram: ProgramLocation
    public let codexData: DataLocation
    public let claudeData: DataLocation
    public let overrides: AgentOverrides
    public let home: String
    /// The Claude desktop app usage source (`ClaudeDesktopUsage`): resolved path, whether it exists, anchors, age, calibration. Set by the CLI.
    public var claudeDesktop: ClaudeDesktopUsage.Diagnostics?
    public var usageSources: [UsageSourceCheck] = []
    /// The last log scan's result per source, one entry for each program that has scanned (`app`, `cli`): they are kept apart because
    /// macOS lets one read a folder the other may not.
    public var scanStatuses: [AgentScanStatus] = []
    /// Newest Codex token the history has booked, and the newest Codex log file now (nil when unknown).
    public var codexRecordedAt: Double?
    public var codexNewestLogAt: Double?
    /// Whether reading the agent logs is on in the settings; with it off, a history that lags the logs is the person's choice, not a fault.
    public var agentLogsEnabled = true
    /// Whether the history is being recorded (`quotapilot history off` marker, QUOTAPILOT_HISTORY): with it off the history lags by choice.
    public var recordingEnabled = true
    /// Per-model budget calibration of each Codex window with a reading (`complete` fills it; nil elsewhere), and when it was checked.
    public var budgetCalibration: [BudgetReport.CalibrationStatus]?
    public var budgetCheckedAt: Double = Date().timeIntervalSince1970

    /// Codex logs are newer than the recorded tokens by more than this: recording is not keeping up.
    public static let tokenLagWarning: Double = 6 * 3600

    /// A line for the doctor text: nil when recording looks healthy or there is nothing to compare.
    public var tokenRecordingProblem: String? {
        guard agentLogsEnabled, recordingEnabled, let log = codexNewestLogAt else { return nil }
        let lag = log - (codexRecordedAt ?? 0)
        guard lag > Self.tokenLagWarning else { return nil }
        let days = lag / 86400
        let age = codexRecordedAt == nil ? "never" : (days >= 1 ? String(format: "%.1f days older", days) : String(format: "%.0f h older", lag / 3600))
        let denied = scanStatuses.contains { $0.sources.contains { $0.provider == "codex" && $0.state == "denied" } }
        return "Codex token history is behind the logs (newest recorded token: \(age) than the newest Codex log file). " + Self.recoveryGuidance(denied: denied)
    }

    /// What to try next: a denied folder is a permission matter (on macOS, System Settings); otherwise the history is simply not recorded yet
    /// (the app or `quotapilot status` records it as it scans), which no permission change fixes.
    static func recoveryGuidance(denied: Bool) -> String {
        if !denied { return "Run `quotapilot status` or open the app so it records the new logs; no permission change is needed unless the scan state above says denied." }
        #if os(macOS)
        return "The scan state above says denied: give Coderation access to that folder in System Settings → Privacy & Security → Files and Folders (Removable Volumes) or Full Disk Access."
        #elseif os(Windows)
        return "The scan state above says denied: check that your Windows account can read the Codex sessions folder (right-click it → Properties → Security) and that no antivirus or sync tool is blocking it."
        #else
        return "The scan state above says denied: check that your user can read the Codex sessions folder (ls -ld on it and its parents) and that the process is not confined by a sandbox."
        #endif
    }

    public struct UsageSourceCheck: Equatable {
        public let id: String
        public let kind: String
        public let state: String
        public let enabled: Bool
        public let executableOnPath: Bool
        public let fileExists: Bool
        public let observedAt: Double?
        public var lastWriteAt: Double? = nil

        func json() -> [String: Any] {
            ["kind": kind, "state": state, "enabled": enabled, "executableOnPath": executableOnPath,
             "fileExists": fileExists, "observedAt": observedAt ?? NSNull(), "lastWriteAt": lastWriteAt ?? NSNull()]
        }
    }

    /// Detect only executables on PATH and the named usage files. Scripts and providers are never started by this check.
    public mutating func inspectUsageSources(settings: WidgetSettings, stateDirectory: URL,
                                             environment: [String: String] = ProcessInfo.processInfo.environment,
                                             now: Double = Date().timeIntervalSince1970,
                                             isRunnable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) {
        let windows = AgentLocator.isWindowsHost
        let directories = (environment["PATH"] ?? environment["Path"] ?? "")
            .split(separator: windows ? ";" : ":")
        func onPath(_ command: String) -> Bool {
            let names = windows ? [command + ".exe", command + ".cmd", command + ".bat"] : [command]
            return directories.contains { directory in
                let root = URL(fileURLWithPath: String(directory), isDirectory: true)
                return names.contains { isRunnable(root.appendingPathComponent($0).path) }
            }
        }
        let snapshots = stateDirectory.appendingPathComponent("providers", isDirectory: true)
        let manager = FileManager.default
        let bridgeEnabled = settings.options.bridges
        // The Antigravity desktop app (and its Agy Hub) keeps data in ~/.gemini/antigravity and has no status-line hook; only the
        // Antigravity CLI (settings in ~/.gemini/antigravity-cli) can run the bridge.
        let geminiHome = URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(".gemini", isDirectory: true)
        let antigravityCLIHome = geminiHome.appendingPathComponent("antigravity-cli", isDirectory: true)
        let antigravityDesktopData = geminiHome.appendingPathComponent("antigravity", isDirectory: true)
        // `bridges` ("Import other agents' usage") switches the Antigravity and Grok Build imports; Claude Code's status-line reading is
        // always collected, so its source is never "disabled" by that setting.
        func bridge(_ provider: String, _ binary: String, snapshot: ProviderSnapshot?, enabled bridgeEnabled: Bool, agentHome: URL) -> UsageSourceCheck {
            let hasFile = manager.fileExists(atPath: snapshots.appendingPathComponent(provider + ".json").path)
            let hasProgram = onPath(binary)
            let state: String
            if !bridgeEnabled { state = "disabled" }
            else if let snapshot {
                let current = snapshot.windows().filter { !$0.isBridgeStale(now: now) }
                if !snapshot.routingVerified { state = "bridgeUpdateRequired" }
                else if snapshot.windows().isEmpty { state = "noUsableQuota" }
                else if !BridgeSnapshots.isFresh(observedAt: snapshot.updatedAt, now: now) { state = "stale" }
                else if current.contains(where: { $0.window.validUsedPercent != nil }) { state = "freshQuota" }
                else if current.contains(where: { $0.window.validRemainingAmount != nil }) { state = "amountOnly" }
                else { state = "noUsableQuota" }
            } else if hasFile { state = "invalidSnapshot" }
            else if hasProgram || manager.fileExists(atPath: agentHome.path) { state = "waitingForSnapshot" }
            else if provider == "antigravity", manager.fileExists(atPath: antigravityDesktopData.path) { state = "desktopOnly" }
            else { state = "cliNotOnPath" }
            return UsageSourceCheck(id: provider, kind: "planQuota", state: state, enabled: bridgeEnabled,
                                    executableOnPath: hasProgram, fileExists: hasFile, observedAt: snapshot.flatMap { $0.windows().isEmpty ? nil : $0.updatedAt })
        }
        // The Grok Build TUI's own log (`$GROK_HOME`, else `~/.grok`): the `shell.turn.inference_done` lines hold the token counts. Presence checks only.
        let grokLog = AgentLogScanner.grokHome(home: URL(fileURLWithPath: home, isDirectory: true), environment: environment)
            .appendingPathComponent("logs/unified.jsonl")
        let grokFile = Portable.status(grokLog.path)?.isRegular == true
        let grokProgram = onPath("grok")
        let grokWrite = grokFile ? (try? manager.attributesOfItem(atPath: grokLog.path)[.modificationDate] as? Date) : nil
        usageSources = [
            bridge("claude", "claude", snapshot: ClaudeStatusLine.latest(directory: snapshots, now: now, includeEmpty: true)?.snapshot, enabled: true,
                   agentHome: URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent(".claude", isDirectory: true)),
            bridge("antigravity", "agy", snapshot: bridgeEnabled ? BridgeSnapshots.latest(provider: "antigravity", directory: snapshots, now: now) : nil,
                   enabled: bridgeEnabled, agentHome: antigravityCLIHome),
            UsageSourceCheck(id: "grok", kind: "sessionTokens",
                             state: !settings.agentLogsEnabled ? "disabled" : grokFile ? "logFound" : grokProgram ? "waitingForLog" : "cliNotOnPath",
                             enabled: settings.agentLogsEnabled, executableOnPath: grokProgram, fileExists: grokFile,
                             observedAt: nil, lastWriteAt: grokWrite?.timeIntervalSince1970),
        ]
    }

    /// The report with every source filled in. The command line and the macOS app's Copy diagnostics both use this one builder, so the
    /// two never differ in what they inspect.
    public static func complete(version: String, home: String, overrides: AgentOverrides, settings: WidgetSettings,
                                stateDirectory: URL = Portable.stateDirectory()) -> DoctorReport {
        var report = make(version: version, home: home, overrides: overrides)
        report.claudeDesktop = ClaudeDesktopUsage.diagnostics(enabled: settings.claudeDesktopEnabled)
        report.inspectUsageSources(settings: settings, stateDirectory: stateDirectory)
        report.scanStatuses = AgentScanHealth.loadAll(stateDirectory)
        report.agentLogsEnabled = settings.agentLogsEnabled
        report.recordingEnabled = UsageHistoryFiles(directory: stateDirectory).isEnabled()
        report.codexRecordedAt = AgentScanHealth.newestRecordedTokens(agent: "codex", directory: stateDirectory)
        report.codexNewestLogAt = report.codexData.hasFiles ? AgentScanHealth.newestCodexLog(root: report.codexData.root) : nil
        report.budgetCheckedAt = Date().timeIntervalSince1970
        report.budgetCalibration = BudgetReport.calibrationStatuses(files: UsageHistoryFiles(directory: stateDirectory), now: report.budgetCheckedAt)
        return report
    }

    private var claudeAccountMatchUnknown: Bool {
        (claudeDesktop?.anchors ?? 0) > 0 && usageSources.contains { $0.id == "claude" && $0.observedAt != nil }
    }

    public static var platformName: String {
        #if os(Windows)
        return "Windows"
        #elseif os(macOS)
        return "macOS"
        #else
        return "Linux"
        #endif
    }

    public static func make(version: String, environment: [String: String] = ProcessInfo.processInfo.environment, home: String,
                            overrides: AgentOverrides, fs: LocatorFileSystem = .real, windows: Bool = AgentLocator.isWindowsHost,
                            platform: String = DoctorReport.platformName,
                            isRunnable: @escaping (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> DoctorReport {
        let home = AgentLocator.normalizeHome(home, windows: windows)
        return DoctorReport(version: version, platform: platform,
                     codexProgram: ProgramLocator.codex(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows, isRunnable: isRunnable),
                     codexData: AgentLocator.codexData(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows),
                     claudeData: AgentLocator.claudeData(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows),
                     overrides: overrides, home: home)
    }

    /// Problems with a folder the person chose by hand: it is missing, or holds none of the agent's own files. In both cases the
    /// agent is started without it, so the login is not lost to a typo.
    public var warnings: [String] {
        var result: [String] = []
        func check(_ name: String, _ data: DataLocation) {
            for f in data.searched where f.source == "chosen" {
                if !f.exists { result.append("The \(name) folder you chose does not exist: \(shown(f.path)). It is ignored until it is fixed (Settings → Agents → Choose folder…).") }
                else if !f.looksValid { result.append("The \(name) folder you chose holds none of \(name)'s own files: \(shown(f.path)). Check that it is the right folder.") }
            }
        }
        check("Codex", codexData); check("Claude Code", claudeData)
        return result
    }

    /// A path for display and for copied diagnostics: the home folder shows as `~`, so no user name leaks.
    func shown(_ path: String) -> String {
        guard !home.isEmpty, path.count >= home.count else { return path }
        let prefix = String(path.prefix(home.count))
        let same = AgentLocator.isWindowsHost || platform == "Windows" ? prefix.lowercased() == home.lowercased() : prefix == home
        guard same else { return path }
        let rest = path.dropFirst(home.count)
        return rest.isEmpty || rest.hasPrefix("/") || rest.hasPrefix("\\") ? "~" + rest : path
    }

    static func count(_ n: Int) -> String { n >= AgentLocator.fileCap ? "\(AgentLocator.fileCap)+" : String(n) }

    public func text() -> String {
        var lines = ["Coderation doctor · \(version) · \(platform)", ""]
        lines.append("Codex program: " + (codexProgram.chosen.map { "\(shown($0.path)) (\($0.source))" } ?? "NOT FOUND"))
        // Only places that exist are listed one by one; the full list of missing places is in `doctor --json`.
        for c in codexProgram.searched where c.exists { lines.append("  found   \(shown(c.path))  [\(c.source)]") }
        let missing = codexProgram.searched.filter { !$0.exists }
        if !missing.isEmpty { lines.append("  \(missing.count) other places were checked and the program is not there (--json lists them)") }
        lines.append("")
        func data(_ title: String, _ d: DataLocation) {
            if let chosen = d.chosen {
                lines.append("\(title): \(shown(chosen.path)) (\(chosen.source)) · \(DoctorReport.count(chosen.files)) log files" + (chosen.files == 0 ? " (none yet)" : ""))
            } else { lines.append("\(title): NOT FOUND") }
            for f in d.searched { lines.append("  \(f.exists ? "found  " : "missing") \(shown(f.path))  [\(f.source)] \(f.exists ? DoctorReport.count(f.files) + " log files" : "")") }
            lines.append("")
        }
        data("Codex data", codexData)
        data("Claude Code data", claudeData)
        if let desktop = claudeDesktop {
            lines.append("Claude desktop app usage (estimate): " + (desktop.enabled ? "on" : "OFF (quotapilot config claude-desktop on)"))
            lines.append("  file: \(shown(desktop.path)) · " + (desktop.exists ? "found" : "not found") + " · \(desktop.anchors) usable samples"
                         + (desktop.newestAgeSeconds.map { " · newest \(Int($0 / 60)) min old" } ?? "") + " · calibration: " + desktop.calibration)
            for c in desktop.searched { lines.append("  \(c.exists ? "found  " : "missing") \(shown(c.path))") }
            lines.append("")
        }
        let titles = ["claude": "Claude Code plan quota", "antigravity": "Antigravity CLI plan quota", "grok": "Grok Build TUI session tokens"]
        let states = ["disabled": "off", "bridgeUpdateRequired": "reconnect to update the bridge",
                      "stale": "stale observation", "freshQuota": "fresh quota", "amountOnly": "remaining amount only",
                      "noUsableQuota": "no active quota windows", "invalidSnapshot": "snapshot unreadable or invalid",
                      "waitingForSnapshot": "waiting for the first status-line reading", "desktopOnly": "desktop app found, but it has no status-line usage hook; install the Antigravity CLI to connect", "cliNotOnPath": "CLI not found on PATH",
                      "logFound": "local token log found", "waitingForLog": "waiting for the first local token log"]
        for source in usageSources {
            var line = "\(titles[source.id] ?? source.id): \(states[source.state] ?? source.state)"
            if let time = source.observedAt ?? source.lastWriteAt {
                let date = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: time))
                line += source.observedAt == nil ? " · file last changed " + date : " · observed " + date
            }
            lines.append(line)
        }
        if claudeAccountMatchUnknown {
            lines.append("  Claude Code and Claude Desktop account match: unverified.")
        }
        if usageSources.contains(where: { $0.id == "grok" }) {
            lines.append("  Grok Build TUI account allowance and resets: see /usage or the Grok dashboard.")
        }
        if !usageSources.isEmpty { lines.append("") }
        for status in scanStatuses {
            let when = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: status.at))
            lines.append("Log scan (last by the \(status.by), \(when)):")
            for source in status.sources {
                var line = "  \(source.provider): \(source.state) · \(source.files) files"
                if source.unreadableFiles > 0 { line += " · \(source.unreadableFiles) unreadable" }
                if let folders = source.unlistedFolders, folders > 0 { line += " · \(folders) folders not listable" }
                if source.linked { line += " · folder is a link" + (source.external ? " to another volume" : "") }
                else if source.external { line += " · on another volume" }
                if let detail = source.detail { line += " · error \(detail)" }
                lines.append(line)
            }
        }
        if scanStatuses.isEmpty { lines.append("Log scan: no result yet (the app or `quotapilot status` writes it after a scan)") }
        if let recorded = codexRecordedAt {
            lines.append("Codex token history: newest recorded " + ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: recorded))
                         + (codexNewestLogAt.map { " · newest Codex log file " + ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0)) } ?? ""))
        }
        if let problem = tokenRecordingProblem { lines.append("WARNING: " + problem) }
        if let budget = budgetCalibration {
            if budget.isEmpty { lines.append("Budget calibration (Codex): no Codex window reading in the usage history yet") }
            for item in budget { lines.append(item.line(now: budgetCheckedAt)) }
        }
        lines.append("")
        lines.append("Log folder: \(shown(AppLog.directory().path))  (quotapilot logs --tail 50 · level: " + AppLog.level(stored: AppLog.storedLevel()).rawValue + ")")
        lines.append("")
        lines.append("Chosen by you: codex-home=\(overrides.codexHome.map(shown) ?? "auto") codex-path=\(overrides.codexPath.map(shown) ?? "auto") claude-home=\(overrides.claudeHome.map(shown) ?? "auto")")
        for warning in warnings { lines.append("WARNING: " + warning) }
        lines.append("Change with: quotapilot config codex-home|codex-path|claude-home <path|auto>  (or Settings → Agents → Choose folder…)")
        return lines.joined(separator: "\n")
    }

    /// What "Copy diagnostics" puts on the clipboard: the report and the last 200 log lines (redacted, paths shown with `~`).
    public func diagnosticsText(logLines: Int = 200) -> String {
        let lines = AppLog.tail(logLines, home: home)
        let report = text() + "\n\nLog (last \(lines.count) lines):\n" + (lines.isEmpty ? "(no log lines yet)" : lines.joined(separator: "\n"))
        // The whole clipboard text is redacted once more: paths inside the report can hold e-mail addresses or ids.
        return LogRedactor.redact(report, home: home)
    }

    public func json() -> [String: Any] {
        func program(_ c: ProgramCandidate) -> [String: Any] { ["path": c.path, "source": c.source, "exists": c.exists] }
        func folder(_ f: LocatedFolder) -> [String: Any] { ["path": f.path, "source": f.source, "exists": f.exists, "files": f.files] }
        func data(_ d: DataLocation) -> [String: Any] {
            ["found": d.chosen.map(folder) ?? NSNull(), "hasFiles": d.hasFiles, "root": d.root, "searched": d.searched.map(folder)]
        }
        return ["version": version, "platform": platform,
                "codex": ["program": ["found": codexProgram.chosen.map(program) ?? NSNull(), "searched": codexProgram.searched.map(program)] as [String: Any],
                          "data": data(codexData)] as [String: Any],
                "claude": ["data": data(claudeData)] as [String: Any],
                "logs": ["path": shown(AppLog.directory().path), "level": AppLog.level(stored: AppLog.storedLevel()).rawValue] as [String: Any],
                "claudeDesktop": claudeDesktop.map { ["enabled": $0.enabled, "path": shown($0.path), "exists": $0.exists, "anchors": $0.anchors,
                                                      "searched": $0.searched.map { ["path": shown($0.path), "exists": $0.exists] as [String: Any] },
                                                       "newestAgeSeconds": $0.newestAgeSeconds ?? NSNull(), "calibration": $0.calibration,
                                                      "codeAccountMatch": claudeAccountMatchUnknown ? "unknown" : NSNull()] as [String: Any] } ?? NSNull(),
                "logScan": Dictionary(scanStatuses.map { status in
                    (status.by, ["at": status.at,
                                 "sources": status.sources.map { ["provider": $0.provider, "state": $0.state, "files": $0.files, "unreadableFiles": $0.unreadableFiles,
                                                                  "unlistedFolders": $0.unlistedFolders ?? 0,
                                                                  "linked": $0.linked, "external": $0.external, "error": $0.detail ?? NSNull()] as [String: Any] }] as [String: Any])
                }, uniquingKeysWith: { first, _ in first }),
                "codexTokenRecording": ["newestRecordedAt": codexRecordedAt ?? NSNull(), "newestLogAt": codexNewestLogAt ?? NSNull(),
                                        "behind": tokenRecordingProblem != nil] as [String: Any],
                "budgetCalibration": budgetCalibration.map { list in
                    Dictionary(list.map { ($0.windowID, $0.json(now: budgetCheckedAt)) }, uniquingKeysWith: { first, _ in first }) as [String: Any]
                } ?? NSNull(),
                "usageSources": Dictionary(usageSources.map { ($0.id, $0.json()) }, uniquingKeysWith: { first, _ in first }),
                "warnings": warnings,
                "overrides": ["codexHome": overrides.codexHome ?? NSNull(), "codexPath": overrides.codexPath ?? NSNull(), "claudeHome": overrides.claudeHome ?? NSNull()] as [String: Any]]
    }
}
