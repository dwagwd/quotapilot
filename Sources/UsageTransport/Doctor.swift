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
        var lines = ["QuotaPilot doctor · \(version) · \(platform)", ""]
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
        return text() + "\n\nLog (last \(lines.count) lines):\n" + (lines.isEmpty ? "(no log lines yet)" : lines.joined(separator: "\n"))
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
                                                      "newestAgeSeconds": $0.newestAgeSeconds ?? NSNull(), "calibration": $0.calibration] as [String: Any] } ?? NSNull(),
                "warnings": warnings,
                "overrides": ["codexHome": overrides.codexHome ?? NSNull(), "codexPath": overrides.codexPath ?? NSNull(), "claudeHome": overrides.claudeHome ?? NSNull()] as [String: Any]]
    }
}
