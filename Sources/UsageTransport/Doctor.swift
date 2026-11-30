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
        DoctorReport(version: version, platform: platform,
                     codexProgram: ProgramLocator.codex(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows, isRunnable: isRunnable),
                     codexData: AgentLocator.codexData(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows),
                     claudeData: AgentLocator.claudeData(environment: environment, home: home, overrides: overrides, fs: fs, windows: windows),
                     overrides: overrides)
    }

    static func count(_ n: Int) -> String { n >= AgentLocator.fileCap ? "\(AgentLocator.fileCap)+" : String(n) }

    public func text() -> String {
        var lines = ["QuotaPilot doctor · \(version) · \(platform)", ""]
        lines.append("Codex program: " + (codexProgram.chosen.map { "\($0.path) (\($0.source))" } ?? "NOT FOUND"))
        // Only places that exist are listed one by one; the full list of missing places is in `doctor --json`.
        for c in codexProgram.searched where c.exists { lines.append("  found   \(c.path)  [\(c.source)]") }
        let missing = codexProgram.searched.filter { !$0.exists }
        if !missing.isEmpty { lines.append("  \(missing.count) other places were checked and the program is not there (--json lists them)") }
        lines.append("")
        func data(_ title: String, _ d: DataLocation) {
            if let chosen = d.chosen {
                lines.append("\(title): \(chosen.path) (\(chosen.source)) · \(DoctorReport.count(chosen.files)) log files" + (chosen.files == 0 ? " (none yet)" : ""))
            } else { lines.append("\(title): NOT FOUND") }
            for f in d.searched { lines.append("  \(f.exists ? "found  " : "missing") \(f.path)  [\(f.source)] \(f.exists ? DoctorReport.count(f.files) + " log files" : "")") }
            lines.append("")
        }
        data("Codex data", codexData)
        data("Claude Code data", claudeData)
        lines.append("Chosen by you: codex-home=\(overrides.codexHome ?? "auto") codex-path=\(overrides.codexPath ?? "auto") claude-home=\(overrides.claudeHome ?? "auto")")
        lines.append("Change with: quotapilot config codex-home|codex-path|claude-home <path|auto>  (or Settings → Agents → Choose folder…)")
        return lines.joined(separator: "\n")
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
                "overrides": ["codexHome": overrides.codexHome ?? NSNull(), "codexPath": overrides.codexPath ?? NSNull(), "claudeHome": overrides.claudeHome ?? NSNull()] as [String: Any]]
    }
}
