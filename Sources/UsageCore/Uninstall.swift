import Foundation
#if canImport(Security)
import Security
#endif

/// Complete removal of everything QuotaPilot created, on macOS, Linux and Windows.
///
/// `Uninstaller.plan` lists what exists (nothing is touched); `Uninstaller.run` applies a plan step by step.
/// The same code backs `quotapilot uninstall`, the macOS "Uninstall QuotaPilot…" menu item and the Windows
/// uninstaller. Rules it keeps:
/// - Changes to other tools' configuration (Claude Code and Antigravity status line, Codex MCP entry, skills) are
///   reverted only where they are QuotaPilot's own entries. The file is copied to `<name>.quotapilot-uninstall-backup-<time>`
///   before it is edited, and nothing else in it is touched.
/// - A skill folder is removed only when its `SKILL.md` carries QuotaPilot's marker, and only the files QuotaPilot wrote.
/// - If a status-line revert fails, the bridge script that line points to is kept, so the other tool never ends up
///   pointing at a missing file.
public enum UninstallPlatform: String, Codable, Sendable {
    case macOS, linux, windows
    public static var current: UninstallPlatform {
        #if os(macOS)
        return .macOS
        #elseif os(Windows)
        return .windows
        #else
        return .linux
        #endif
    }
}

public struct UninstallStep: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Delete a file, folder or symbolic link (never a link's target).
        case removePath
        /// Put a status-line command back to what it was before the QuotaPilot bridge was installed.
        case revertStatusLine
        /// Delete a skill QuotaPilot generated (marker inside `SKILL.md`).
        case removeSkill
        /// Remove the `claude-tools` MCP server QuotaPilot added to Codex's `config.toml`.
        case removeCodexMCP
        /// macOS preferences domain.
        case removeDefaults
        /// macOS keychain items saved by the app (API keys).
        case removeKeychain
        /// Windows `HKCU\…\Run` value written by the tray app.
        case removeRunValue
        /// macOS "Open at login" login item (only the app itself can remove it).
        case removeLoginItem
        /// macOS LaunchAgent plist.
        case removeLaunchAgent
        /// Information only; nothing is changed.
        case note
    }
    /// What the user sees grouped under: `agents`, `autostart`, `links`, `data`, `notes`.
    public enum Category: String, Codable, Sendable { case agents, autostart, links, data, notes }

    public let kind: Kind
    public let category: Category
    public let title: String
    public let path: String?
    /// Extra identifier: provider for status lines, domain/service/value name for the rest.
    public let target: String?
    public init(kind: Kind, category: Category, title: String, path: String? = nil, target: String? = nil) {
        self.kind = kind; self.category = category; self.title = title; self.path = path; self.target = target
    }
}

public struct UninstallOutcome: Equatable, Codable, Sendable {
    public enum Status: String, Codable, Sendable { case done, failed, skipped }
    public let step: UninstallStep
    public let status: Status
    public let detail: String
    /// Backup copy of a configuration file that was edited.
    public let backup: String?
}

/// System services the uninstall needs. Tests replace it with a recorder; `DefaultUninstallSystem` is the real one.
public protocol UninstallSystem {
    func defaultsDomainExists(_ domain: String) -> Bool
    func removeDefaultsDomain(_ domain: String) -> Bool
    func keychainHasItems(service: String) -> Bool
    func removeKeychainItems(service: String) -> Bool
    func windowsRunValue(_ name: String) -> String?
    func removeWindowsRunValue(_ name: String) -> Bool
    func windowsInstallerEntryExists() -> Bool
    func loginItemEnabled() -> Bool
    func removeLoginItem() -> Bool
    func unloadLaunchAgent(_ plist: String)
}

public struct UninstallContext {
    public var home: URL
    public var environment: [String: String]
    public var platform: UninstallPlatform
    public var keepData: Bool
    public var system: UninstallSystem
    /// Path of the running executable, to recognise a Homebrew install.
    public var executablePath: String?
    public var clock: () -> Date

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                platform: UninstallPlatform = .current, keepData: Bool = false,
                system: UninstallSystem = DefaultUninstallSystem(), executablePath: String? = nil,
                clock: @escaping () -> Date = { Date() }) {
        self.home = home; self.environment = environment; self.platform = platform; self.keepData = keepData
        self.system = system; self.executablePath = executablePath; self.clock = clock
    }
}

public enum Uninstaller {
    public static let appDomain = "io.github.dwagwd.quotapilot"
    public static let legacyDomain = "local.codex.usage-widget"
    public static let keychainServices = [appDomain, legacyDomain]
    public static let skillMarker = "<!-- installed by QuotaPilot -->"
    public static let runValueName = "QuotaPilot"
    public static let mcpName = "claude-tools"
    public static let backupInfix = ".quotapilot-uninstall-backup-"
    /// Where the bridge installer put its scripts, in the order status-line commands name them.
    static let bridgeMarkers = ["QuotaPilot/bridges/", "CodexUsageWidget/bridges/", "quotapilot/bridges/",
                                "QuotaPilot\\bridges\\", "CodexUsageWidget\\bridges\\"]

    // MARK: Locations

    /// Per-user state folder for `platform` (the same answer as `Portable.stateDirectory` on that platform).
    public static func stateDirectory(_ context: UninstallContext) -> URL {
        let home = context.home, env = context.environment
        switch context.platform {
        case .macOS:
            return home.appendingPathComponent("Library/Application Support/QuotaPilot", isDirectory: true)
        case .windows:
            let base = env["LOCALAPPDATA"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appendingPathComponent("AppData/Local", isDirectory: true)
            return base.appendingPathComponent("QuotaPilot", isDirectory: true)
        case .linux:
            let base = env["XDG_STATE_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
                ?? home.appendingPathComponent(".local/state", isDirectory: true)
            return base.appendingPathComponent("quotapilot", isDirectory: true)
        }
    }

    /// The tray app's own folder (`LocalApplicationData/QuotaPilot` in .NET): the same as the state folder on Windows,
    /// `~/.local/share/QuotaPilot` on Linux.
    static func trayDirectory(_ context: UninstallContext) -> URL? {
        switch context.platform {
        case .macOS: return nil
        case .windows: return stateDirectory(context)
        case .linux:
            let base = context.environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
                ?? context.home.appendingPathComponent(".local/share", isDirectory: true)
            return base.appendingPathComponent("QuotaPilot", isDirectory: true)
        }
    }

    static func claudeSettings(_ c: UninstallContext) -> URL { c.home.appendingPathComponent(".claude/settings.json") }
    static func antigravitySettings(_ c: UninstallContext) -> URL { c.home.appendingPathComponent(".gemini/antigravity-cli/settings.json") }
    static func codexHome(_ c: UninstallContext) -> URL {
        if let custom = c.environment["CODEX_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return c.home.appendingPathComponent(".codex", isDirectory: true)
    }
    static func autostartFile(_ c: UninstallContext) -> URL {
        let base = c.environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? c.home.appendingPathComponent(".config", isDirectory: true)
        return base.appendingPathComponent("autostart/quotapilot-tray.desktop")
    }
    /// Skill folders QuotaPilot's "agent collaboration" writes (the last one was written by an older version).
    /// The app always used `~/.codex/skills`; a custom CODEX_HOME is checked as well.
    static func skillDirectories(_ c: UninstallContext) -> [URL] {
        let claude = c.home.appendingPathComponent(".claude/skills", isDirectory: true)
        var result = [claude.appendingPathComponent("codex-review"), claude.appendingPathComponent("orchestrate-codex"),
                      claude.appendingPathComponent("codex-delegate")]
        for root in [c.home.appendingPathComponent(".codex/skills", isDirectory: true),
                     codexHome(c).appendingPathComponent("skills", isDirectory: true)] {
            result += [root.appendingPathComponent("claude-review"), root.appendingPathComponent("orchestrate-claude")]
        }
        return result
    }

    // MARK: Plan

    public static func plan(_ c: UninstallContext) -> [UninstallStep] {
        var steps: [UninstallStep] = []
        let fm = FileManager.default
        func exists(_ url: URL) -> Bool { (try? url.checkResourceIsReachable()) == true || isSymlink(url) }

        // 1. Changes made to other tools. These come first: the bridge scripts they point to are deleted later.
        for (provider, file) in [("claude", claudeSettings(c)), ("antigravity", antigravitySettings(c))] {
            if ourStatusLineCommand(in: file) != nil {
                let name = provider == "claude" ? "Claude Code" : "Antigravity"
                steps.append(UninstallStep(kind: .revertStatusLine, category: .agents,
                                           title: "\(name): put the status line back as it was (\(file.path))", path: file.path, target: provider))
            }
        }
        var seenSkills = Set<String>()
        for dir in skillDirectories(c) where seenSkills.insert(dir.path).inserted {
            if ownsSkill(dir) {
                steps.append(UninstallStep(kind: .removeSkill, category: .agents, title: "Skill made by QuotaPilot: \(dir.path)", path: dir.path))
            }
        }
        let codexConfig = codexHome(c).appendingPathComponent("config.toml")
        if codexConfigHasOurMCP(codexConfig) {
            steps.append(UninstallStep(kind: .removeCodexMCP, category: .agents,
                                       title: "Codex: remove the `\(mcpName)` MCP server QuotaPilot added (\(codexConfig.path))", path: codexConfig.path))
        }

        // 2. Start at login / autostart.
        switch c.platform {
        case .windows:
            if let value = c.system.windowsRunValue(runValueName) {
                steps.append(UninstallStep(kind: .removeRunValue, category: .autostart,
                                           title: "Start-with-Windows entry HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run\\\(runValueName) (\(value))", target: runValueName))
            }
        case .linux:
            let file = autostartFile(c)
            if exists(file), ((try? String(contentsOf: file, encoding: .utf8)) ?? "").contains("QuotaPilot") {
                steps.append(UninstallStep(kind: .removePath, category: .autostart, title: "Autostart entry \(file.path)", path: file.path))
            }
        case .macOS:
            if c.system.loginItemEnabled() {
                steps.append(UninstallStep(kind: .removeLoginItem, category: .autostart, title: "Open at login (macOS login item)"))
            }
            let agents = c.home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            for name in ((try? fm.contentsOfDirectory(atPath: agents.path)) ?? []).sorted()
            where name.hasSuffix(".plist") && (name.hasPrefix(appDomain) || name.hasPrefix(legacyDomain)) {
                let plist = agents.appendingPathComponent(name)
                steps.append(UninstallStep(kind: .removeLaunchAgent, category: .autostart, title: "LaunchAgent \(plist.path)", path: plist.path))
            }
            // `quotapilot open --link` puts a link in ~/Applications; remove the link, never an app someone installed there.
            let link = c.home.appendingPathComponent("Applications/QuotaPilot.app")
            if isSymlink(link) {
                steps.append(UninstallStep(kind: .removePath, category: .links, title: "Link \(link.path)", path: link.path))
            }
            // The command-line link people make to the tool inside the app: only when it points into a QuotaPilot app.
            let cli = c.home.appendingPathComponent(".local/bin/quotapilot")
            if let destination = try? fm.destinationOfSymbolicLink(atPath: cli.path), destination.contains("QuotaPilot.app/") {
                steps.append(UninstallStep(kind: .removePath, category: .links, title: "Link \(cli.path) (to \(destination))", path: cli.path))
            }
        }

        // 3. Bridge scripts. Not "data": they belong to the connections reverted above, so they go even with --keep-data.
        // The bridge installer always wrote under Library/Application Support, whatever the platform.
        let bridgeDirs = [stateDirectory(c).appendingPathComponent("bridges", isDirectory: true),
                          c.home.appendingPathComponent("Library/Application Support/QuotaPilot/bridges", isDirectory: true),
                          c.home.appendingPathComponent("Library/Application Support/CodexUsageWidget/bridges", isDirectory: true)]
        var seen = Set<String>()
        for dir in bridgeDirs where seen.insert(dir.path).inserted && exists(dir) {
            steps.append(UninstallStep(kind: .removePath, category: .agents, title: "Status-line bridge scripts \(dir.path)", path: dir.path, target: "bridges"))
        }

        // 4. Data and settings.
        if !c.keepData {
            var folders: [(URL, String)] = [(stateDirectory(c), "Settings, history and shared-stats id")]
            if let tray = trayDirectory(c), tray.path != stateDirectory(c).path { folders.append((tray, "Tray app settings")) }
            if c.platform == .macOS {
                let library = c.home.appendingPathComponent("Library", isDirectory: true)
                folders += [(library.appendingPathComponent("Application Support/CodexUsageWidget"), "Data from before the rename"),
                            (library.appendingPathComponent("Caches/QuotaPilot"), "Caches"),
                            (library.appendingPathComponent("Caches/\(appDomain)"), "Caches"),
                            (library.appendingPathComponent("Logs/QuotaPilot"), "Logs"),
                            (library.appendingPathComponent("HTTPStorages/\(appDomain)"), "Network storage"),
                            (library.appendingPathComponent("HTTPStorages/\(appDomain).binarycookies"), "Network storage"),
                            (library.appendingPathComponent("Saved Application State/\(appDomain).savedState"), "Window state"),
                            (library.appendingPathComponent("Preferences/\(appDomain).plist"), "Preferences file"),
                            (library.appendingPathComponent("Preferences/\(legacyDomain).plist"), "Preferences file")]
            }
            var seenFolders = Set<String>()
            for (url, label) in folders where seenFolders.insert(url.path).inserted && exists(url) {
                steps.append(UninstallStep(kind: .removePath, category: .data, title: "\(label): \(url.path)", path: url.path,
                                           target: url.path == stateDirectory(c).path ? "state" : nil))
            }
            if c.platform == .macOS {
                for domain in [appDomain, legacyDomain] where c.system.defaultsDomainExists(domain) {
                    steps.append(UninstallStep(kind: .removeDefaults, category: .data, title: "Preferences domain \(domain)", target: domain))
                }
                for service in keychainServices where c.system.keychainHasItems(service: service) {
                    steps.append(UninstallStep(kind: .removeKeychain, category: .data, title: "Keychain items saved by QuotaPilot (service \(service))", target: service))
                }
            }
        }

        // 5. Things only the user can finish.
        if let exe = c.executablePath, homebrewInstall(executable: exe) {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Installed by Homebrew: finish with `brew uninstall dwagwd/quotapilot/quotapilot` (this command never removes the program itself)."))
        }
        if c.platform == .windows, c.system.windowsInstallerEntryExists() {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Installed with the QuotaPilot installer: remove the program files in Settings > Apps > Installed apps > QuotaPilot > Uninstall."))
        }
        if c.platform == .macOS {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Drag QuotaPilot.app to the Trash (the app's own Uninstall command does this). If it was set to open at login, check System Settings > General > Login Items."))
        }
        return steps
    }

    // MARK: Run

    public static func run(_ steps: [UninstallStep], _ c: UninstallContext, progress: ((UninstallOutcome) -> Void)? = nil) -> [UninstallOutcome] {
        var outcomes: [UninstallOutcome] = []
        var revertFailed = false
        for step in steps {
            var outcome: UninstallOutcome
            switch step.kind {
            case .revertStatusLine:
                outcome = revertStatusLine(step, c)
                if outcome.status == .failed { revertFailed = true }
            case .removeCodexMCP: outcome = removeCodexMCP(step, c)
            case .removeSkill: outcome = removeSkill(step)
            case .removePath:
                if step.target == "bridges", revertFailed {
                    outcome = UninstallOutcome(step: step, status: .skipped, detail: "kept: a status line still points to these scripts", backup: nil)
                } else if step.target == "state", revertFailed {
                    outcome = removeStateKeepingBridges(step)
                } else { outcome = removePath(step, home: c.home) }
            case .removeLaunchAgent:
                if let path = step.path { c.system.unloadLaunchAgent(path) }
                outcome = removePath(step, home: c.home)
            case .removeDefaults:
                outcome = flag(step, c.system.removeDefaultsDomain(step.target ?? ""))
            case .removeKeychain:
                outcome = flag(step, c.system.removeKeychainItems(service: step.target ?? ""))
            case .removeRunValue:
                outcome = flag(step, c.system.removeWindowsRunValue(step.target ?? runValueName))
            case .removeLoginItem:
                outcome = flag(step, c.system.removeLoginItem())
            case .note:
                outcome = UninstallOutcome(step: step, status: .skipped, detail: "", backup: nil)
            }
            outcomes.append(outcome)
            progress?(outcome)
        }
        return outcomes
    }

    static func flag(_ step: UninstallStep, _ ok: Bool) -> UninstallOutcome {
        UninstallOutcome(step: step, status: ok ? .done : .failed, detail: ok ? "" : "could not remove", backup: nil)
    }

    // MARK: Removing paths

    static func isSymlink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// Never remove the home folder, a parent of it, or a top-level folder.
    public static func isSafeToRemove(_ path: String, home: URL) -> Bool {
        let standard = URL(fileURLWithPath: path).standardizedFileURL.path
        let homePath = home.standardizedFileURL.path
        if standard == homePath || homePath.hasPrefix(standard + "/") { return false }
        return URL(fileURLWithPath: standard).pathComponents.count >= 3
    }

    static func removePath(_ step: UninstallStep, home: URL) -> UninstallOutcome {
        guard let path = step.path else { return UninstallOutcome(step: step, status: .failed, detail: "no path", backup: nil) }
        guard isSafeToRemove(path, home: home) else {
            return UninstallOutcome(step: step, status: .failed, detail: "refused: unsafe path", backup: nil)
        }
        let url = URL(fileURLWithPath: path)
        guard (try? url.checkResourceIsReachable()) == true || isSymlink(url) else {
            return UninstallOutcome(step: step, status: .skipped, detail: "already gone", backup: nil)
        }
        do { try FileManager.default.removeItem(at: url); return UninstallOutcome(step: step, status: .done, detail: "", backup: nil) }
        catch { return UninstallOutcome(step: step, status: .failed, detail: error.localizedDescription, backup: nil) }
    }

    /// The state folder without its `bridges` folder, used when a status line still points at a bridge script.
    static func removeStateKeepingBridges(_ step: UninstallStep) -> UninstallOutcome {
        guard let path = step.path else { return UninstallOutcome(step: step, status: .failed, detail: "no path", backup: nil) }
        let fm = FileManager.default
        var failure: String?
        for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where name != "bridges" {
            do { try fm.removeItem(atPath: path + "/" + name) } catch { failure = error.localizedDescription }
        }
        return UninstallOutcome(step: step, status: failure == nil ? .done : .failed,
                                detail: failure ?? "kept the bridges folder", backup: nil)
    }

    // MARK: Skills

    static func ownsSkill(_ directory: URL) -> Bool {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("SKILL.md"), encoding: .utf8) else { return false }
        return text.contains(skillMarker)
    }

    static func removeSkill(_ step: UninstallStep) -> UninstallOutcome {
        guard let path = step.path else { return UninstallOutcome(step: step, status: .failed, detail: "no path", backup: nil) }
        let dir = URL(fileURLWithPath: path), fm = FileManager.default
        guard ownsSkill(dir) else { return UninstallOutcome(step: step, status: .skipped, detail: "not made by QuotaPilot", backup: nil) }
        do {
            try fm.removeItem(at: dir.appendingPathComponent("SKILL.md"))
            if ((try? fm.contentsOfDirectory(atPath: path)) ?? []).isEmpty { try fm.removeItem(at: dir); return UninstallOutcome(step: step, status: .done, detail: "", backup: nil) }
            return UninstallOutcome(step: step, status: .done, detail: "removed SKILL.md; kept other files you added in the folder", backup: nil)
        } catch { return UninstallOutcome(step: step, status: .failed, detail: error.localizedDescription, backup: nil) }
    }

    // MARK: Status line

    /// Splits a shell command the way `shlex.split` does for the cases the bridge installer produces
    /// (words quoted with single or double quotes, backslash escapes outside single quotes).
    public static func shellWords(_ text: String) -> [String] {
        var words: [String] = [], current = "", started = false
        var quote: Character?
        var escaped = false
        for ch in text {
            if escaped { current.append(ch); escaped = false; continue }
            if let q = quote {
                if ch == q { quote = nil }
                else if ch == "\\", q == "\"" { escaped = true }
                else { current.append(ch) }
                continue
            }
            switch ch {
            case "'", "\"": quote = ch; started = true
            case "\\": escaped = true; started = true
            case " ", "\t", "\n":
                if started { words.append(current); current = ""; started = false }
            default: current.append(ch); started = true
            }
        }
        if started { words.append(current) }
        return words
    }

    public enum PythonLiteral: Equatable { case none, string(String), unparseable }

    /// Reads the right-hand side of `ORIGINAL = …` in a bridge script: `None` or a Python string literal.
    public static func parsePythonLiteral(_ raw: String) -> PythonLiteral {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text == "None" { return .none }
        guard let quote = text.first, quote == "'" || quote == "\"" else { return .unparseable }
        let chars = Array(text.dropFirst())
        var out = "", i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == quote { return chars[(i + 1)...].allSatisfy({ $0 == " " }) ? .string(out) : .unparseable }
            guard ch == "\\" else { out.append(ch); i += 1; continue }
            i += 1
            guard i < chars.count else { return .unparseable }
            switch chars[i] {
            case "n": out.append("\n")
            case "t": out.append("\t")
            case "r": out.append("\r")
            case "\\": out.append("\\")
            case "'": out.append("'")
            case "\"": out.append("\"")
            case "x", "u", "U":
                let digits = chars[i] == "x" ? 2 : (chars[i] == "u" ? 4 : 8)
                guard i + digits < chars.count,
                      let value = UInt32(String(chars[(i + 1)...(i + digits)]), radix: 16),
                      let scalar = Unicode.Scalar(value) else { return .unparseable }
                out.unicodeScalars.append(scalar)
                i += digits
            default: return .unparseable
            }
            i += 1
        }
        return .unparseable
    }

    static func isBridgeCommand(_ command: String) -> Bool { bridgeMarkers.contains { command.contains($0) } }

    static func readJSONObject(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    /// The status-line command in `file` when it runs a QuotaPilot bridge.
    static func ourStatusLineCommand(in file: URL) -> String? {
        guard let object = readJSONObject(file), let status = object["statusLine"] as? [String: Any],
              let command = status["command"] as? String, isBridgeCommand(command) else { return nil }
        return command
    }

    /// The bridge script a status-line command runs, and the command it forwarded to.
    static func bridgeOriginal(command: String) -> (script: String?, original: PythonLiteral) {
        let words = shellWords(command)
        guard let script = words.first(where: { word in
            word.range(of: #"[/\\]bridges[/\\][a-z0-9_-]+-statusline\.py$"#, options: .regularExpression) != nil
        }) else { return (nil, .unparseable) }
        guard let text = try? String(contentsOfFile: script, encoding: .utf8) else { return (script, .unparseable) }
        // Current bridges store it as `ORIGINAL = …`; earlier ones inlined it as `if <literal>:`.
        for pattern in [#"(?m)^ORIGINAL = (.*)$"#, #"(?m)^if (.+):\s*$"#] {
            if let range = text.range(of: pattern, options: .regularExpression) {
                let line = String(text[range])
                let value = line.hasPrefix("ORIGINAL = ") ? String(line.dropFirst("ORIGINAL = ".count)) : String(line.dropFirst(3).dropLast(line.hasSuffix(":") ? 1 : 0))
                return (script, parsePythonLiteral(value))
            }
        }
        return (script, .unparseable)
    }

    static func backup(_ file: URL, _ c: UninstallContext) throws -> String {
        let stamp = Int(c.clock().timeIntervalSince1970 * 1000)
        let copy = URL(fileURLWithPath: file.path + backupInfix + String(stamp))
        try FileManager.default.copyItem(at: file, to: copy)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path)
        return copy.path
    }

    static func writePreservingPermissions(_ data: Data, to file: URL) throws {
        let permissions = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.posixPermissions]
        try data.write(to: file, options: .atomic)
        if let permissions { try? FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path) }
    }

    static func revertStatusLine(_ step: UninstallStep, _ c: UninstallContext) -> UninstallOutcome {
        func fail(_ message: String, backup: String? = nil) -> UninstallOutcome { UninstallOutcome(step: step, status: .failed, detail: message, backup: backup) }
        guard let path = step.path else { return fail("no path") }
        let file = URL(fileURLWithPath: path)
        guard var object = readJSONObject(file), var status = object["statusLine"] as? [String: Any],
              let command = status["command"] as? String, isBridgeCommand(command) else {
            return UninstallOutcome(step: step, status: .skipped, detail: "status line is not a QuotaPilot bridge (any more)", backup: nil)
        }
        let (_, literal) = bridgeOriginal(command: command)
        var note = ""
        var restored: String?
        switch literal {
        case .string(let original):
            // A forwarded command that is itself a bridge was never the user's own.
            restored = isBridgeCommand(original) ? nil : original
        case .none: restored = nil
        case .unparseable:
            // The bridge script is gone or unreadable: the line is broken as it stands. Remove only the line.
            restored = nil
            note = "original status line could not be recovered (bridge script missing or unreadable); removed the broken entry"
        }
        let copy: String
        do { copy = try backup(file, c) } catch { return fail("could not back up \(path): \(error.localizedDescription)") }
        if let restored {
            status["command"] = restored
            object["statusLine"] = status
        } else {
            object.removeValue(forKey: "statusLine")
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) + Data("\n".utf8)
            try writePreservingPermissions(data, to: file)
        } catch { return fail("could not write \(path): \(error.localizedDescription)", backup: copy) }
        let what = restored != nil ? "restored your earlier status line command" : (note.isEmpty ? "removed the status line QuotaPilot added" : note)
        return UninstallOutcome(step: step, status: .done, detail: what, backup: copy)
    }

    // MARK: Codex MCP

    /// Line range of `[mcp_servers.claude-tools]` and its sub-tables in a TOML file.
    static func mcpSection(in lines: [String]) -> Range<Int>? {
        func header(_ line: String) -> String? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("["), !t.hasPrefix("[["), let end = t.firstIndex(of: "]") else { return nil }
            return String(t[t.index(after: t.startIndex)..<end]).replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: " ", with: "")
        }
        let name = "mcp_servers." + mcpName
        guard let start = lines.firstIndex(where: { header($0) == name }) else { return nil }
        var end = start + 1
        while end < lines.count {
            let t = lines[end].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") {
                guard let h = header(lines[end]), h.hasPrefix(name + ".") else { break }
            }
            end += 1
        }
        return start..<end
    }

    static func codexConfigHasOurMCP(_ file: URL) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        let lines = text.components(separatedBy: "\n")
        guard let range = mcpSection(in: lines) else { return false }
        let body = lines[range].joined(separator: "\n")
        // `codex mcp add claude-tools -- <claude> mcp serve`: only that entry is ours.
        return body.contains("\"mcp\"") && body.contains("\"serve\"")
    }

    static func removeCodexMCP(_ step: UninstallStep, _ c: UninstallContext) -> UninstallOutcome {
        func fail(_ message: String, backup: String? = nil) -> UninstallOutcome { UninstallOutcome(step: step, status: .failed, detail: message, backup: backup) }
        guard let path = step.path else { return fail("no path") }
        let file = URL(fileURLWithPath: path)
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return fail("could not read \(path)") }
        var lines = text.components(separatedBy: "\n")
        guard codexConfigHasOurMCP(file), var range = mcpSection(in: lines) else {
            return UninstallOutcome(step: step, status: .skipped, detail: "no QuotaPilot MCP entry", backup: nil)
        }
        // Take one blank separator line with it so the file does not grow gaps.
        if range.upperBound < lines.count, lines[range.upperBound].trimmingCharacters(in: .whitespaces).isEmpty { range = range.lowerBound..<(range.upperBound + 1) }
        let copy: String
        do { copy = try backup(file, c) } catch { return fail("could not back up \(path): \(error.localizedDescription)") }
        lines.removeSubrange(range)
        do { try writePreservingPermissions(Data(lines.joined(separator: "\n").utf8), to: file) }
        catch { return fail("could not write \(path): \(error.localizedDescription)", backup: copy) }
        return UninstallOutcome(step: step, status: .done, detail: "removed [mcp_servers.\(mcpName)]", backup: copy)
    }

    // MARK: Install kind

    /// True when `path` lives in Homebrew's Cellar for quotapilot, or behind its stable `opt` link.
    public static func homebrewInstall(executable path: String) -> Bool {
        path.contains("/Cellar/quotapilot/") || ["/homebrew/opt/quotapilot/", "/usr/local/opt/quotapilot/", "/.linuxbrew/opt/quotapilot/"].contains { path.contains($0) }
    }
}

// MARK: Real system services

/// Touches nothing outside the files under `home`: no preferences, keychain, registry or login item.
/// `quotapilot uninstall` uses it when `QUOTAPILOT_HOME` points at another home folder (tests and dry trials).
public struct IsolatedUninstallSystem: UninstallSystem {
    public init() {}
    public func defaultsDomainExists(_ domain: String) -> Bool { false }
    public func removeDefaultsDomain(_ domain: String) -> Bool { true }
    public func keychainHasItems(service: String) -> Bool { false }
    public func removeKeychainItems(service: String) -> Bool { true }
    public func windowsRunValue(_ name: String) -> String? { nil }
    public func removeWindowsRunValue(_ name: String) -> Bool { true }
    public func windowsInstallerEntryExists() -> Bool { false }
    public func loginItemEnabled() -> Bool { false }
    public func removeLoginItem() -> Bool { true }
    public func unloadLaunchAgent(_ plist: String) {}
}

public struct DefaultUninstallSystem: UninstallSystem {
    /// The macOS app sets these two: only it can read and change its own login item.
    public var loginItemEnabledProvider: () -> Bool = { false }
    public var loginItemRemover: () -> Bool = { true }
    public init() {}

    public func defaultsDomainExists(_ domain: String) -> Bool {
        #if os(macOS)
        return UserDefaults.standard.persistentDomain(forName: domain) != nil
        #else
        return false
        #endif
    }

    public func removeDefaultsDomain(_ domain: String) -> Bool {
        #if os(macOS)
        UserDefaults.standard.removePersistentDomain(forName: domain)
        UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
        return true
        #else
        return false
        #endif
    }

    public func keychainHasItems(service: String) -> Bool {
        #if canImport(Security) && os(macOS)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecMatchLimit as String: kSecMatchLimitOne, kSecReturnAttributes as String: true]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
        #else
        return false
        #endif
    }

    public func removeKeychainItems(service: String) -> Bool {
        #if canImport(Security) && os(macOS)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
        #else
        return false
        #endif
    }

    #if os(Windows)
    private static let runKey = #"HKCU\Software\Microsoft\Windows\CurrentVersion\Run"#
    private static let uninstallKey = #"HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}_is1"#
    private func reg(_ arguments: [String]) -> (code: Int32, output: String) {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["SystemRoot"] ?? #"C:\Windows"#) + #"\System32\reg.exe"#)
        process.arguments = arguments
        process.standardOutput = pipe; process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    #endif

    public func windowsRunValue(_ name: String) -> String? {
        #if os(Windows)
        let result = reg(["query", Self.runKey, "/v", name])
        guard result.code == 0 else { return nil }
        // "    QuotaPilot    REG_SZ    "C:\...\QuotaPilot.exe""
        for line in result.output.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) where line.contains(name) {
            let parts = line.components(separatedBy: "REG_SZ")
            if parts.count > 1 { return parts[1].trimmingCharacters(in: .whitespaces) }
            return ""
        }
        return ""
        #else
        return nil
        #endif
    }

    public func removeWindowsRunValue(_ name: String) -> Bool {
        #if os(Windows)
        return reg(["delete", Self.runKey, "/v", name, "/f"]).code == 0
        #else
        return false
        #endif
    }

    public func windowsInstallerEntryExists() -> Bool {
        #if os(Windows)
        return reg(["query", Self.uninstallKey]).code == 0
        #else
        return false
        #endif
    }

    public func loginItemEnabled() -> Bool { loginItemEnabledProvider() }
    public func removeLoginItem() -> Bool { loginItemRemover() }

    public func unloadLaunchAgent(_ plist: String) {
        #if os(macOS)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())", plist]
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
        #endif
    }
}
