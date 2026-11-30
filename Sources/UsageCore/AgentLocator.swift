import Foundation

/// Folders and program the user chose by hand in Settings (or with `quotapilot config codex-home|codex-path|claude-home`).
/// Empty values mean "detect automatically".
public struct AgentOverrides: Equatable {
    public var codexHome: String?
    public var codexPath: String?
    public var claudeHome: String?
    public init(codexHome: String? = nil, codexPath: String? = nil, claudeHome: String? = nil) {
        func clean(_ s: String?) -> String? { let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""; return t.isEmpty ? nil : t }
        self.codexHome = clean(codexHome); self.codexPath = clean(codexPath); self.claudeHome = clean(claudeHome)
    }
    public static let none = AgentOverrides()
}

/// The file system as the locator sees it, so tests can describe a Windows machine on any system.
public struct LocatorFileSystem {
    public struct Entry: Equatable { public let name: String; public let isDirectory: Bool
        public init(_ name: String, _ isDirectory: Bool) { self.name = name; self.isDirectory = isDirectory } }
    public var exists: (String) -> Bool
    public var entries: (String) -> [Entry]
    /// Install locations of the Windows App packages whose name matches the pattern (`Get-AppxPackage -Name <pattern>`).
    public var appxInstallLocations: (String) -> [String]
    public init(exists: @escaping (String) -> Bool, entries: @escaping (String) -> [Entry], appxInstallLocations: @escaping (String) -> [String] = { _ in [] }) {
        self.exists = exists; self.entries = entries; self.appxInstallLocations = appxInstallLocations
    }

    public static let real = LocatorFileSystem(
        exists: { FileManager.default.fileExists(atPath: $0) },
        entries: { path in
            ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).map { name in
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: path + "/" + name, isDirectory: &isDir)
                return Entry(name, isDir.boolValue)
            }
        },
        appxInstallLocations: { AppxQuery.installLocations(pattern: $0) })
}

/// `Get-AppxPackage` through PowerShell, one pattern per call. Windows only; elsewhere (or when PowerShell fails) it finds nothing.
public enum AppxQuery {
    public static func installLocations(pattern: String) -> [String] {
        #if os(Windows)
        guard pattern.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "*" || $0 == "." || $0 == "_" || $0 == "-" }) else { return [] }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        process.arguments = ["-NoProfile", "-NonInteractive", "-Command", "Get-AppxPackage -Name '\(pattern)' | ForEach-Object { $_.InstallLocation }"]
        let out = Pipe()
        process.standardOutput = out; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let deadline = Date().addingTimeInterval(15)
        var data = Data()
        let reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global().async { data = out.fileHandleForReading.readDataToEndOfFile(); reader.leave() }
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { process.terminate() }
        _ = reader.wait(timeout: .now() + 2)
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        #else
        return []
        #endif
    }
}

public struct LocatedFolder: Equatable {
    public let path: String
    /// Where the candidate came from: `chosen`, `CODEX_HOME`, `home`, `AppData`, `LocalAppData`, `App package`...
    public let source: String
    public let exists: Bool
    /// Session/log files found below it (capped at `AgentLocator.fileCap`).
    public let files: Int
}

public struct DataLocation: Equatable {
    /// The folder the logs are read from (`root` below it): the first candidate that holds log files, else the first that exists.
    public let chosen: LocatedFolder?
    public let searched: [LocatedFolder]
    public let root: String
    public var hasFiles: Bool { (chosen?.files ?? 0) > 0 }
}

public struct ProgramCandidate: Equatable { public let path: String; public let source: String; public let exists: Bool
    public init(path: String, source: String, exists: Bool) { self.path = path; self.source = source; self.exists = exists } }

public struct ProgramLocation: Equatable {
    public let chosen: ProgramCandidate?
    public let searched: [ProgramCandidate]
    public init(chosen: ProgramCandidate?, searched: [ProgramCandidate]) { self.chosen = chosen; self.searched = searched }
}

/// Finds where Codex and Claude Code keep their data, on every system, without asking the user to run anything.
/// A candidate folder counts only when it really contains session logs, so an empty `~/.codex` next to the real data
/// folder of a packaged app is not chosen.
public enum AgentLocator {
    public static let fileCap = 1000

    public static func join(_ parts: String..., windows: Bool) -> String {
        let sep = windows ? "\\" : "/"
        return parts.filter { !$0.isEmpty }.enumerated().map { i, p in
            var s = p
            if i > 0 { while s.hasPrefix("/") || s.hasPrefix("\\") { s.removeFirst() } }
            while s.count > 1 && (s.hasSuffix("/") || s.hasSuffix("\\")) { s.removeLast() }
            return s
        }.joined(separator: sep)
    }

    /// Counts files matching `matches` below `root`, at most `depth` folders deep, stopping at `fileCap`.
    static func countFiles(under root: String, windows: Bool, fs: LocatorFileSystem, depth: Int, limit: Int = fileCap, matches: (String) -> Bool) -> Int {
        var count = 0
        func walk(_ dir: String, _ left: Int) {
            guard count < limit else { return }
            for entry in fs.entries(dir) {
                if count >= limit { return }
                if entry.isDirectory { if left > 0 { walk(join(dir, entry.name, windows: windows), left - 1) } }
                else if matches(entry.name) { count += 1 }
            }
        }
        walk(root, depth)
        return count
    }

    private static func env(_ env: [String: String], _ key: String) -> String? {
        if let v = env[key], !v.isEmpty { return v }
        return env.first { $0.key.caseInsensitiveCompare(key) == .orderedSame && !$0.value.isEmpty }?.value
    }

    /// Package folders of packaged (Store/MSIX) apps whose name mentions Codex, OpenAI or ChatGPT.
    static func packageFolders(localAppData: String, windows: Bool, fs: LocatorFileSystem) -> [String] {
        let root = join(localAppData, "Packages", windows: windows)
        return fs.entries(root).filter { e in
            let n = e.name.lowercased()
            return e.isDirectory && (n.contains("codex") || n.contains("openai") || n.contains("chatgpt"))
        }.map { join(root, $0.name, windows: windows) }
    }

    public static func codexData(environment e: [String: String], home: String, overrides: AgentOverrides = .none,
                                 fs: LocatorFileSystem = .real, windows: Bool = isWindowsHost, countLimit: Int = fileCap) -> DataLocation {
        var candidates: [(String, String)] = []
        if let chosen = overrides.codexHome { candidates.append((chosen, "chosen")) }
        if let custom = env(e, "CODEX_HOME") { candidates.append((custom, "CODEX_HOME")) }
        candidates.append((join(home, ".codex", windows: windows), "home"))
        if windows {
            let appData = env(e, "APPDATA") ?? join(home, "AppData", "Roaming", windows: true)
            let local = env(e, "LOCALAPPDATA") ?? join(home, "AppData", "Local", windows: true)
            candidates += [(join(appData, "Codex", windows: true), "AppData"), (join(local, "Codex", windows: true), "LocalAppData"),
                           (join(appData, "OpenAI", "Codex", windows: true), "AppData"), (join(local, "OpenAI", "Codex", windows: true), "LocalAppData")]
            for package in packageFolders(localAppData: local, windows: true, fs: fs) {
                for sub in ["LocalCache\\Roaming\\.codex", "LocalCache\\Roaming\\Codex", "LocalCache\\Local\\Codex", "LocalState\\.codex", "LocalState"] {
                    candidates.append((join(package, sub, windows: true), "App package"))
                }
            }
        }
        return resolve(candidates, subfolder: "sessions", windows: windows, fs: fs, depth: 4, limit: countLimit) { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }
    }

    public static func claudeData(environment e: [String: String], home: String, overrides: AgentOverrides = .none,
                                  fs: LocatorFileSystem = .real, windows: Bool = isWindowsHost, countLimit: Int = fileCap) -> DataLocation {
        var candidates: [(String, String)] = []
        if let chosen = overrides.claudeHome { candidates.append((chosen, "chosen")) }
        if let custom = env(e, "CLAUDE_CONFIG_DIR") { candidates.append((custom, "CLAUDE_CONFIG_DIR")) }
        candidates.append((join(home, ".claude", windows: windows), "home"))
        if windows {
            let appData = env(e, "APPDATA") ?? join(home, "AppData", "Roaming", windows: true)
            let local = env(e, "LOCALAPPDATA") ?? join(home, "AppData", "Local", windows: true)
            candidates += [(join(appData, "Claude", windows: true), "AppData"), (join(local, "Claude", windows: true), "LocalAppData")]
        }
        return resolve(candidates, subfolder: "projects", windows: windows, fs: fs, depth: 3, limit: countLimit) { $0.hasSuffix(".jsonl") }
    }

    private static func resolve(_ candidates: [(String, String)], subfolder: String, windows: Bool, fs: LocatorFileSystem, depth: Int, limit: Int,
                                matches: (String) -> Bool) -> DataLocation {
        var seen = Set<String>(), searched: [LocatedFolder] = []
        for (path, source) in candidates where seen.insert(windows ? path.lowercased() : path).inserted {
            let exists = fs.exists(path)
            let files = exists ? countFiles(under: join(path, subfolder, windows: windows), windows: windows, fs: fs, depth: depth, limit: limit, matches: matches) : 0
            searched.append(LocatedFolder(path: path, source: source, exists: exists, files: files))
        }
        // A folder the user chose is trusted even before it has logs; otherwise the first one with logs, then the first that exists.
        let chosen = searched.first { $0.source == "chosen" && $0.exists } ?? searched.first { $0.files > 0 } ?? searched.first { $0.exists }
        let base = chosen?.path ?? searched.first?.path ?? ""
        return DataLocation(chosen: chosen, searched: searched, root: join(base, subfolder, windows: windows))
    }

    public static var isWindowsHost: Bool {
        #if os(Windows)
        return true
        #else
        return false
        #endif
    }

    /// Program candidates other than the usual ones: the Windows App packages and the App Execution Alias.
    public static func windowsAppCandidates(environment e: [String: String], home: String, fs: LocatorFileSystem) -> [ProgramCandidate] {
        var result: [ProgramCandidate] = []
        let skip = ["sandbox", "setup", "update", "uninstall", "install"]
        func search(_ dir: String, depth: Int) -> [String] {
            var exact: [String] = [], other: [String] = []
            func walk(_ d: String, _ left: Int) {
                for entry in fs.entries(d) {
                    let lower = entry.name.lowercased()
                    if entry.isDirectory { if left > 0 { walk(join(d, entry.name, windows: true), left - 1) } }
                    else if lower == "codex.exe" { exact.append(join(d, entry.name, windows: true)) }
                    else if lower.hasPrefix("codex") && lower.hasSuffix(".exe") && !skip.contains(where: lower.contains) { other.append(join(d, entry.name, windows: true)) }
                }
            }
            walk(dir, depth)
            return exact + other
        }
        for pattern in ["*Codex*", "*OpenAI*", "*ChatGPT*"] {
            for location in fs.appxInstallLocations(pattern) where !location.isEmpty {
                for path in search(location, depth: 4) { result.append(ProgramCandidate(path: path, source: "App package", exists: true)) }
            }
        }
        let local = env(e, "LOCALAPPDATA") ?? join(home, "AppData", "Local", windows: true)
        let alias = join(local, "Microsoft", "WindowsApps", "codex.exe", windows: true)
        // The alias is a reparse point: stat-style checks fail, but the folder listing shows it.
        let listed = fs.entries(join(local, "Microsoft", "WindowsApps", windows: true)).contains { $0.name.caseInsensitiveCompare("codex.exe") == .orderedSame }
        result.append(ProgramCandidate(path: alias, source: "App Execution Alias", exists: listed || fs.exists(alias)))
        return result
    }
}

extension AgentLogScanner {
    /// The log sources with the folders the locator finds (or the user chose) in place of the fixed `~/.codex` and `~/.claude`.
    public static func defaultSources(home: URL, overrides: AgentOverrides, environment: [String: String] = ProcessInfo.processInfo.environment,
                                      fs: LocatorFileSystem = .real) -> [Source] {
        let codex = AgentLocator.codexData(environment: environment, home: home.path, overrides: overrides, fs: fs, countLimit: 1)
        let claude = AgentLocator.claudeData(environment: environment, home: home.path, overrides: overrides, fs: fs, countLimit: 1)
        var sources = defaultSources(home: home)
        sources[0] = Source(provider: "codex", root: URL(fileURLWithPath: codex.root, isDirectory: true), parse: AgentLogParser.codexEvent,
                            parseModel: AgentLogParser.codexModelEvent)
        sources[1] = Source(provider: "claude", root: URL(fileURLWithPath: claude.root, isDirectory: true), parse: AgentLogParser.claudeEvent,
                            parseModel: AgentLogParser.claudeModelEvent)
        return sources
    }
}
