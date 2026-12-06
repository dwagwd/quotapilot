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

/// `Get-AppxPackage` through PowerShell, queried once for all the names we care about (Codex, OpenAI, ChatGPT). The answer is kept
/// for the rest of the process and on disk for an hour, so connecting to Codex never starts PowerShell more than rarely.
/// Windows only; elsewhere (or when PowerShell fails) it finds nothing.
public enum AppxQuery {
    static let cacheLifetime: TimeInterval = 3600
    private static let lock = NSLock()
    private static var memory: [(name: String, location: String)]?

    /// Parses `Name|InstallLocation` lines.
    static func parse(_ text: String) -> [(name: String, location: String)] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return (parts[0], parts[1])
        }
    }

    /// Install folders of packages whose name matches `pattern` (`*Codex*` style, case-insensitive).
    public static func installLocations(pattern: String) -> [String] {
        let needle = pattern.replacingOccurrences(of: "*", with: "").lowercased()
        return packages().filter { needle.isEmpty || $0.name.lowercased().contains(needle) }.map(\.location)
    }

    private static func packages() -> [(name: String, location: String)] {
        lock.lock(); defer { lock.unlock() }
        if let memory { return memory }
        let loaded = diskCache() ?? query()
        memory = loaded
        return loaded
    }

    private static var cacheURL: URL? {
        #if os(Windows)
        guard let local = ProcessInfo.processInfo.environment["LOCALAPPDATA"], !local.isEmpty else { return nil }
        return URL(fileURLWithPath: local + "\\QuotaPilot\\appx-cache.txt")
        #else
        return nil
        #endif
    }

    private static func diskCache() -> [(name: String, location: String)]? {
        guard let url = cacheURL, let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date, Date().timeIntervalSince(modified) < cacheLifetime,
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(text)
    }

    private static func query() -> [(name: String, location: String)] {
        #if os(Windows)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows") + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
        process.arguments = ["-NoProfile", "-NonInteractive", "-Command",
                             "Get-AppxPackage | Where-Object { $_.Name -match 'Codex|OpenAI|ChatGPT' } | ForEach-Object { $_.Name + '|' + $_.InstallLocation }"]
        let out = Pipe()
        process.standardOutput = out; process.standardError = FileHandle.nullDevice; process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        // The reader owns its buffer behind a lock: after a timeout nothing reads it unsynchronised.
        final class Box: @unchecked Sendable { let lock = NSLock(); var data = Data(); var finished = false }
        let box = Box(), reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global().async {
            let data = out.fileHandleForReading.readDataToEndOfFile()
            box.lock.lock(); box.data = data; box.finished = true; box.lock.unlock()
            reader.leave()
        }
        let deadline = Date().addingTimeInterval(15)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        let timedOut = process.isRunning
        if timedOut { process.terminate() }
        _ = reader.wait(timeout: .now() + 2)
        box.lock.lock(); let data = box.finished ? box.data : Data(); box.lock.unlock()
        let text = String(decoding: data, as: UTF8.self)
        // A timed-out or empty answer is not cached on disk, so the next start tries again.
        if !timedOut, let url = cacheURL {   // an empty answer is cached too: a machine without Codex must not start PowerShell on every run
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        return parse(text)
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
    /// Holds at least one of the agent's own files (`auth.json`, `config.toml`, the sessions folder; for Claude `settings.json`,
    /// the projects folder), so an empty or mistyped folder is told apart from a real one.
    public let looksValid: Bool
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

    /// A Windows home reported as `/C:/Users/dan` (a URL-style path) becomes `C:\\Users\\dan`; other values pass through.
    public static func normalizeHome(_ path: String, windows: Bool) -> String {
        guard windows else { return path }
        var p = path
        let scalars = Array(p.unicodeScalars)
        if scalars.count >= 3, scalars[0] == "/" || scalars[0] == "\\", scalars[2] == ":", CharacterSet.letters.contains(scalars[1]) { p.removeFirst() }
        return p.replacingOccurrences(of: "/", with: "\\")
    }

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

    public static func codexData(environment e: [String: String], home rawHome: String, overrides: AgentOverrides = .none,
                                 fs: LocatorFileSystem = .real, windows: Bool = isWindowsHost, countLimit: Int = fileCap) -> DataLocation {
        let home = normalizeHome(rawHome, windows: windows)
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
        return resolve(candidates, subfolder: "sessions", markers: ["auth.json", "config.toml"], windows: windows, fs: fs, depth: 4, limit: countLimit) { $0.hasPrefix("rollout-") && $0.hasSuffix(".jsonl") }
    }

    public static func claudeData(environment e: [String: String], home rawHome: String, overrides: AgentOverrides = .none,
                                  fs: LocatorFileSystem = .real, windows: Bool = isWindowsHost, countLimit: Int = fileCap) -> DataLocation {
        let home = normalizeHome(rawHome, windows: windows)
        var candidates: [(String, String)] = []
        if let chosen = overrides.claudeHome { candidates.append((chosen, "chosen")) }
        if let custom = env(e, "CLAUDE_CONFIG_DIR") { candidates.append((custom, "CLAUDE_CONFIG_DIR")) }
        candidates.append((join(home, ".claude", windows: windows), "home"))
        if windows {
            let appData = env(e, "APPDATA") ?? join(home, "AppData", "Roaming", windows: true)
            let local = env(e, "LOCALAPPDATA") ?? join(home, "AppData", "Local", windows: true)
            candidates += [(join(appData, "Claude", windows: true), "AppData"), (join(local, "Claude", windows: true), "LocalAppData")]
        }
        return resolve(candidates, subfolder: "projects", markers: ["settings.json", ".claude.json"], windows: windows, fs: fs, depth: 3, limit: countLimit) { $0.hasSuffix(".jsonl") }
    }

    private static func resolve(_ candidates: [(String, String)], subfolder: String, markers: [String], windows: Bool, fs: LocatorFileSystem, depth: Int, limit: Int,
                                matches: (String) -> Bool) -> DataLocation {
        var seen = Set<String>(), searched: [LocatedFolder] = []
        for (path, source) in candidates where seen.insert(windows ? path.lowercased() : path).inserted {
            let exists = fs.exists(path)
            let files = exists ? countFiles(under: join(path, subfolder, windows: windows), windows: windows, fs: fs, depth: depth, limit: limit, matches: matches) : 0
            let valid = exists && (files > 0 || fs.exists(join(path, subfolder, windows: windows)) || markers.contains { fs.exists(join(path, $0, windows: windows)) })
            searched.append(LocatedFolder(path: path, source: source, exists: exists, files: files, looksValid: valid))
        }
        // The folder the user chose wins, then the one the agent's own environment variable names (`CODEX_HOME`,
        // `CLAUDE_CONFIG_DIR`), as long as they exist, even empty; otherwise the first one with logs, then the first that exists.
        let chosen = searched.first { $0.source == "chosen" && $0.exists } ?? searched.first { ($0.source == "CODEX_HOME" || $0.source == "CLAUDE_CONFIG_DIR") && $0.exists }
            ?? searched.first { $0.files > 0 } ?? searched.first { $0.exists }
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

    /// The App Execution Alias (`%LOCALAPPDATA%\\Microsoft\\WindowsApps\\codex.exe`): cheap to check and the way a Store install is started.
    public static func windowsAliasCandidate(environment e: [String: String], home rawHome: String, fs: LocatorFileSystem) -> ProgramCandidate {
        let home = normalizeHome(rawHome, windows: true)
        let local = env(e, "LOCALAPPDATA") ?? join(home, "AppData", "Local", windows: true)
        let alias = join(local, "Microsoft", "WindowsApps", "codex.exe", windows: true)
        // The alias is a reparse point: stat-style checks fail, but the folder listing shows it.
        let listed = fs.entries(join(local, "Microsoft", "WindowsApps", windows: true)).contains { $0.name.caseInsensitiveCompare("codex.exe") == .orderedSame }
        return ProgramCandidate(path: alias, source: "App Execution Alias", exists: listed || fs.exists(alias))
    }

    /// A program inside a Windows App package (`...\WindowsApps\...`) that is not `resources\\codex.exe` is the desktop app or one of its
    /// helpers, whatever way it was reached (PATH, an alias target): it never speaks `app-server` and is never offered.
    public static func isPackagedGUI(_ path: String) -> Bool {
        let parts = path.replacingOccurrences(of: "/", with: "\\").lowercased().split(separator: "\\").map(String.init)
        guard parts.contains("windowsapps"), let name = parts.last else { return false }
        let parent = parts.dropLast().last
        return !(name == "codex.exe" && parent == "resources")
    }

    /// Codex command-line programs inside the Windows App packages. Only called when nothing else was found, because it runs
    /// PowerShell. The package's own `Codex.exe` at its root is the desktop app (a GUI, not the command line) and is never offered:
    /// only an exact `codex.exe` below a `resources` folder counts, never `codex-*-host.exe` or `codex-command-runner.exe`.
    public static func windowsPackageCandidates(fs: LocatorFileSystem) -> [ProgramCandidate] {
        var result: [ProgramCandidate] = []
        func search(_ dir: String, depth: Int) -> [String] {
            var preferred: [String] = []
            func walk(_ d: String, _ left: Int, inResources: Bool) {
                for entry in fs.entries(d) {
                    let lower = entry.name.lowercased()
                    if entry.isDirectory { if left > 0 { walk(join(d, entry.name, windows: true), left - 1, inResources: lower == "resources") } }
                    else if d.caseInsensitiveCompare(dir) == .orderedSame { continue }   // package root: the GUI app
                    else if lower == "codex.exe" {
                        // Only an exact `codex.exe` under `resources` is the command line. The other programs there (codex-code-mode-host.exe,
                        // codex-command-runner.exe, codex-windows-sandbox-setup.exe) are helpers of the desktop app that do not speak app-server.
                        if inResources { preferred.append(join(d, entry.name, windows: true)) }
                    }
                }
            }
            walk(dir, depth, inResources: false)
            return preferred
        }
        for pattern in ["*Codex*", "*OpenAI*", "*ChatGPT*"] {
            for location in fs.appxInstallLocations(pattern) where !location.isEmpty {
                for path in search(location, depth: 4) { result.append(ProgramCandidate(path: path, source: "App package", exists: true)) }
            }
        }
        return result
    }
}

extension AgentLogScanner {
    /// The log sources with the folders the locator finds (or the user chose) in place of the fixed `~/.codex` and `~/.claude`.
    public static func defaultSources(home: URL, overrides: AgentOverrides, environment: [String: String] = ProcessInfo.processInfo.environment,
                                      fs: LocatorFileSystem = .real) -> [Source] {
        let codex = AgentLocator.codexData(environment: environment, home: home.path, overrides: overrides, fs: fs, countLimit: 1)
        let claude = AgentLocator.claudeData(environment: environment, home: home.path, overrides: overrides, fs: fs, countLimit: 1)
        var sources = defaultSources(home: home, environment: environment)
        sources[0] = Source(provider: "codex", root: URL(fileURLWithPath: codex.root, isDirectory: true), parse: AgentLogParser.codexEvent,
                            parseModel: AgentLogParser.codexModelEvent)
        sources[1] = Source(provider: "claude", root: URL(fileURLWithPath: claude.root, isDirectory: true), parse: AgentLogParser.claudeEvent,
                            parseModel: AgentLogParser.claudeModelEvent)
        return sources
    }
}
