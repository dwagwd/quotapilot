import Foundation
import UsageCore

/// Finds the Codex program. The usual places come first (the chosen path, `QUOTAPILOT_CODEX_PATH`, PATH, npm, winget, Scoop, the
/// macOS apps), then on Windows the App packages (`Get-AppxPackage`) and the App Execution Alias, so a Store install works without
/// the user touching PATH.
public enum ProgramLocator {
    public static func codex(environment: [String: String], home rawHome: String, overrides: AgentOverrides = .none,
                             fs: LocatorFileSystem = .real, windows: Bool = AgentLocator.isWindowsHost,
                             isRunnable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
                             listDirectory: ((String) -> [String])? = nil,
                             rejected: Set<String> = []) -> ProgramLocation {
        let home = AgentLocator.normalizeHome(rawHome, windows: windows)
        var candidates: [ProgramCandidate] = []
        if let chosen = overrides.codexPath { candidates.append(ProgramCandidate(path: chosen, source: "chosen", exists: isRunnable(chosen) || fs.exists(chosen))) }
        let list = listDirectory ?? { fs.entries($0).map(\.name) }
        let usual = windows ? UsageClient.windowsCandidates(environment: environment, home: home, listDirectory: list)
                            : UsageClient.executableCandidates(environment: environment, home: home, listDirectory: list)
        for path in usual where !(windows && AgentLocator.isPackagedGUI(path)) {
            let source = path == environment["QUOTAPILOT_CODEX_PATH"] || path == environment["CODEX_USAGE_CODEX_PATH"] ? "QUOTAPILOT_CODEX_PATH" : "PATH or default location"
            candidates.append(ProgramCandidate(path: path, source: source, exists: isRunnable(path) || (windows && fs.exists(path))))
        }
        if windows {
            // The alias comes first (it is how a Store install is started), and the packages, which need PowerShell, are searched
            // only when nothing before them is there to run.
            candidates.append(AgentLocator.windowsAliasCandidate(environment: environment, home: home, fs: fs))
            if !candidates.contains(where: { $0.exists && !rejected.contains($0.path) }) { candidates += AgentLocator.windowsPackageCandidates(fs: fs) }
        }
        var seen = Set<String>()
        let unique = candidates.filter { seen.insert(windows ? $0.path.lowercased() : $0.path).inserted }
        return ProgramLocation(chosen: unique.first { $0.exists }, searched: unique)
    }
}
