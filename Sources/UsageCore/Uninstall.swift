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
        /// Windows Credential Manager entries and Linux Secret Service items holding API usage admin keys (macOS uses `removeKeychain`).
        case removeApiKeys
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
    /// Admin keys for the API usage feature in the Credential Manager (Windows) or Secret Service (Linux). macOS keys are keychain items.
    func apiKeysStored() -> Bool
    func removeApiKeys() -> Bool
    func windowsRunValue(_ name: String) -> String?
    func removeWindowsRunValue(_ name: String) -> Bool
    func windowsInstallerEntryExists() -> Bool
    func loginItemEnabled() -> Bool
    func removeLoginItem() -> Bool
    func unloadLaunchAgent(_ plist: String)
    /// macOS: the menu bar app is running (the command-line tool then refuses: the app would write its files again).
    func appIsRunning() -> Bool
}

extension UninstallSystem {
    /// Every account QuotaPilot keeps in the system secret store off macOS: the two API-usage keys and the DeepSeek key.
    public static var secretAccounts: [String] { ApiUsageProvider.allCases.map(\.secretAccount) + [DeepSeekService.account] }

    public func apiKeysStored() -> Bool { false }
    public func removeApiKeys() -> Bool { true }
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

extension UninstallContext {
    /// A context confined to `home`: no inherited XDG, LOCALAPPDATA, APPDATA, CODEX_HOME or CLAUDE_CONFIG_DIR, and no preferences,
    /// keychain, registry or login item. `quotapilot uninstall` uses it when `QUOTAPILOT_HOME` is set.
    public static func isolated(home: URL, keepData: Bool = false, executablePath: String? = nil) -> UninstallContext {
        UninstallContext(home: home, environment: [:], platform: .current, keepData: keepData, system: IsolatedUninstallSystem(), executablePath: executablePath)
    }
}

public enum Uninstaller {
    public static let appDomain = "io.github.dwagwd.quotapilot"
    public static let legacyDomain = "local.codex.usage-widget"
    public static let keychainServices = [appDomain, legacyDomain, ApiUsageProvider.keychainService]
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

    static func claudeConfigDirectories(_ c: UninstallContext) -> [URL] {
        var dirs = [c.home.appendingPathComponent(".claude", isDirectory: true)]
        if let custom = c.environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty { dirs.append(URL(fileURLWithPath: custom, isDirectory: true)) }
        return dirs
    }
    /// Files whose `statusLine` the bridge installer may have written: Claude Code's user settings (also `settings.local.json`
    /// and `CLAUDE_CONFIG_DIR`) and Antigravity's.
    static func statusLineFiles(_ c: UninstallContext) -> [(provider: String, file: URL)] {
        var result: [(String, URL)] = []
        for dir in claudeConfigDirectories(c) {
            for name in ["settings.json", "settings.local.json"] { result.append(("claude", dir.appendingPathComponent(name))) }
        }
        let antigravity = c.home.appendingPathComponent(".gemini/antigravity-cli", isDirectory: true)
        for name in ["settings.json", "settings.local.json"] { result.append(("antigravity", antigravity.appendingPathComponent(name))) }
        var seen = Set<String>()
        return result.filter { seen.insert($0.1.path).inserted }.map { (provider: $0.0, file: $0.1) }
    }
    /// Every folder the bridge installer has ever put scripts in (the legacy one is from before the rename).
    static func bridgeDirectories(_ c: UninstallContext) -> [URL] {
        [stateDirectory(c).appendingPathComponent("bridges", isDirectory: true),
         c.home.appendingPathComponent("Library/Application Support/QuotaPilot/bridges", isDirectory: true),
         c.home.appendingPathComponent("Library/Application Support/CodexUsageWidget/bridges", isDirectory: true)]
    }
    static func caseInsensitive(_ c: UninstallContext) -> Bool { c.platform != .linux }
    static func normalized(_ path: String, _ insensitive: Bool) -> String {
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        let text = url.path.replacingOccurrences(of: "\\", with: "/")
        return insensitive ? text.lowercased() : text
    }
    static func samePath(_ a: String, _ b: String, _ c: UninstallContext) -> Bool { normalized(a, caseInsensitive(c)) == normalized(b, caseInsensitive(c)) }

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

    /// A desktop entry the tray wrote (Autostart.cs): its name line is exactly QuotaPilot (up to 0.10) or Coderation (since 0.11.0) and it
    /// starts the tray program. An entry that only mentions a name in a comment, a description or another command is not ours.
    static func isTrayAutostartEntry(_ text: String) -> Bool {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let names = lines.filter { $0.hasPrefix("Name=") }, execs = lines.filter { $0.hasPrefix("Exec=") }
        guard lines.first == "[Desktop Entry]", names == ["Name=QuotaPilot"] || names == ["Name=Coderation"], execs.count == 1,
              let path = quotedProgram(String(execs[0].dropFirst("Exec=".count))), path.hasPrefix("/") else { return false }
        let program = path.split(separator: "/").last.map(String.init) ?? ""
        return program == "QuotaPilot" || program == "QuotaPilotTray"
    }

    /// The path in an Exec value that is one quoted word and nothing else, written the way the tray writes it: `"`, `` ` ``, `$` and `\`
    /// follow a backslash and `%` is doubled. Nil for anything else, such as a second word or an argument.
    private static func quotedProgram(_ command: String) -> String? {
        var rest = Substring(command), path = ""
        guard rest.popFirst() == "\"" else { return nil }
        while let c = rest.popFirst() {
            switch c {
            case "\"": return rest.isEmpty ? path : nil
            case "\\":
                guard let escaped = rest.popFirst(), "\"`$\\".contains(escaped) else { return nil }
                path.append(escaped)
            case "%":
                guard rest.popFirst() == "%" else { return nil }
                path.append("%")
            case "`", "$": return nil
            default: path.append(c)
            }
        }
        return nil
    }

    public static func plan(_ c: UninstallContext) -> [UninstallStep] {
        var steps: [UninstallStep] = []
        let fm = FileManager.default
        func exists(_ url: URL) -> Bool { (try? url.checkResourceIsReachable()) == true || isSymlink(url) }

        // 1. Changes made to other tools. These come first: the bridge scripts they point to are deleted later.
        for (provider, file) in statusLineFiles(c) {
            let name = provider == "claude" ? "Claude Code" : "Antigravity"
            switch statusLineOwnership(file, c) {
            case .ours:
                steps.append(UninstallStep(kind: .revertStatusLine, category: .agents,
                                           title: "\(name): put the status line back as it was (\(file.path))", path: file.path, target: provider))
            case .lookalike:
                steps.append(UninstallStep(kind: .note, category: .notes,
                                           title: "\(file.path): the status line mentions a bridge folder but is not a script Coderation installed; left as it is."))
            case .none: break
            }
        }
        var seenSkills = Set<String>()
        for dir in skillDirectories(c) where seenSkills.insert(dir.path).inserted {
            guard ownsSkill(dir) else { continue }
            if isSymlink(dir) || isSymlink(dir.appendingPathComponent("SKILL.md")) {
                steps.append(UninstallStep(kind: .note, category: .notes, title: "\(dir.path) is a symbolic link to a skill with Coderation's marker; left alone, delete it yourself if you want it gone."))
            } else {
                steps.append(UninstallStep(kind: .removeSkill, category: .agents, title: "Skill made by Coderation: \(dir.path)", path: dir.path))
            }
        }
        let codexConfig = codexHome(c).appendingPathComponent("config.toml")
        switch codexMCPState(codexConfig) {
        case .ours:
            steps.append(UninstallStep(kind: .removeCodexMCP, category: .agents,
                                       title: "Codex: remove the `\(mcpName)` MCP server Coderation added (\(codexConfig.path))", path: codexConfig.path))
        case .unrecognized:
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "\(codexConfig.path) has a `\(mcpName)` entry in a form Coderation did not write; left as it is (remove it with `codex mcp remove \(mcpName)`)."))
        case .absent: break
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
            if exists(file), isTrayAutostartEntry((try? String(contentsOf: file, encoding: .utf8)) ?? "") {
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
        var seen = Set<String>()
        var hasBridges = false
        for dir in bridgeDirectories(c) where seen.insert(dir.path).inserted && exists(dir) {
            hasBridges = true
            steps.append(UninstallStep(kind: .removePath, category: .agents, title: "Status-line bridge scripts \(dir.path)", path: dir.path, target: "bridges"))
        }
        if hasBridges {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Per-project .claude/settings*.json files in your repositories may still point at the removed bridge scripts (look for `bridges/claude-statusline.py`)."))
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
                    steps.append(UninstallStep(kind: .removeKeychain, category: .data, title: "Keychain items saved by Coderation (service \(service))", target: service))
                }
            }
            if c.platform != .macOS, c.system.apiKeysStored() {
                steps.append(UninstallStep(kind: .removeApiKeys, category: .data,
                                           title: c.platform == .windows ? "API usage admin keys in Windows Credential Manager (QuotaPilot/api-usage-*)"
                                                                         : "API usage admin keys in the Secret Service (service quotapilot)"))
            }
        }

        // 5. Things only the user can finish.
        if let exe = c.executablePath, homebrewInstall(executable: exe) {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Installed by Homebrew: finish with `brew uninstall dwagwd/quotapilot/quotapilot` (this command never removes the program itself)."))
        }
        if c.platform == .windows, c.system.windowsInstallerEntryExists() {
            steps.append(UninstallStep(kind: .note, category: .notes,
                                       title: "Installed with the Coderation installer: remove the program files in Settings > Apps > Installed apps > Coderation > Uninstall."))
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
        var protectBridges = false
        for step in steps {
            var outcome: UninstallOutcome
            switch step.kind {
            case .revertStatusLine:
                outcome = revertStatusLine(step, c)
                // A status line still runs a bridge script: no bridge folder may be deleted, wherever it is.
                if outcome.status == .failed { protectBridges = true }
            case .removeCodexMCP: outcome = removeCodexMCP(step, c)
            case .removeSkill: outcome = removeSkill(step, c)
            case .removePath: outcome = removePath(step, c, protectBridges: protectBridges)
            case .removeLaunchAgent:
                if let path = step.path { c.system.unloadLaunchAgent(path) }
                outcome = removePath(step, c, protectBridges: protectBridges)
            case .removeDefaults:
                outcome = flag(step, c.system.removeDefaultsDomain(step.target ?? ""))
            case .removeKeychain:
                outcome = flag(step, c.system.removeKeychainItems(service: step.target ?? ""))
            case .removeApiKeys:
                outcome = flag(step, c.system.removeApiKeys())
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

    /// Never remove the home folder, a parent of it, or a top-level folder. `caseInsensitive` for Windows and macOS file systems.
    public static func isSafeToRemove(_ path: String, home: URL, caseInsensitive: Bool = false) -> Bool {
        func fold(_ text: String) -> String { caseInsensitive ? text.lowercased() : text }
        let standard = fold(URL(fileURLWithPath: path).standardizedFileURL.path)
        let homePath = fold(home.standardizedFileURL.path)
        if standard == homePath || homePath.hasPrefix(standard + "/") { return false }
        return URL(fileURLWithPath: standard).pathComponents.count >= 3
    }

    /// True when the running program lives in `path` (deleting it would remove the tool that is doing the removing).
    static func containsExecutable(_ path: String, _ c: UninstallContext) -> Bool {
        guard let exe = c.executablePath, !exe.isEmpty else { return false }
        let folder = normalized(path, caseInsensitive(c))
        let program = normalized(exe, caseInsensitive(c))
        return program == folder || program.hasPrefix(folder + "/")
    }

    static func removePath(_ step: UninstallStep, _ c: UninstallContext, protectBridges: Bool) -> UninstallOutcome {
        func outcome(_ status: UninstallOutcome.Status, _ detail: String) -> UninstallOutcome { UninstallOutcome(step: step, status: status, detail: detail, backup: nil) }
        guard let path = step.path else { return outcome(.failed, "no path") }
        guard isSafeToRemove(path, home: c.home, caseInsensitive: caseInsensitive(c)) else { return outcome(.failed, "refused: unsafe path") }
        let url = URL(fileURLWithPath: path)
        guard (try? url.checkResourceIsReachable()) == true || isSymlink(url) else { return outcome(.skipped, "already gone") }
        if containsExecutable(path, c) { return outcome(.skipped, "kept: it contains the program that is running; delete the folder yourself afterwards") }
        let fm = FileManager.default
        if protectBridges {
            let bridges = bridgeDirectories(c)
            if bridges.contains(where: { samePath($0.path, path, c) }) { return outcome(.skipped, "kept: a status line still points to these scripts") }
            if bridges.contains(where: { samePath($0.deletingLastPathComponent().path, path, c) }) {
                var failure: String?
                for name in (try? fm.contentsOfDirectory(atPath: path)) ?? [] where name.lowercased() != "bridges" {
                    do { try fm.removeItem(atPath: path + "/" + name) } catch { failure = error.localizedDescription }
                }
                return outcome(failure == nil ? .done : .failed, failure ?? "kept the bridges folder: a status line still points to it")
            }
        }
        do { try fm.removeItem(at: url); return outcome(.done, "") }
        catch { return outcome(.failed, error.localizedDescription) }
    }

    // MARK: Skills

    static func ownsSkill(_ directory: URL) -> Bool {
        guard let text = try? String(contentsOf: directory.appendingPathComponent("SKILL.md"), encoding: .utf8) else { return false }
        return text.contains(skillMarker)
    }

    static func removeSkill(_ step: UninstallStep, _ c: UninstallContext) -> UninstallOutcome {
        func outcome(_ status: UninstallOutcome.Status, _ detail: String, _ backup: String? = nil) -> UninstallOutcome { UninstallOutcome(step: step, status: status, detail: detail, backup: backup) }
        guard let path = step.path else { return outcome(.failed, "no path") }
        let dir = URL(fileURLWithPath: path), fm = FileManager.default
        guard !isSymlink(dir), !isSymlink(dir.appendingPathComponent("SKILL.md")) else { return outcome(.skipped, "symbolic link; left alone") }
        guard ownsSkill(dir) else { return outcome(.skipped, "not made by Coderation") }
        do {
            // The file may have been edited since QuotaPilot wrote it: keep a copy beside the skills folder (not inside it, where it could load as a skill).
            let stamp = Int(c.clock().timeIntervalSince1970 * 1000)
            let copy = dir.deletingLastPathComponent().appendingPathComponent(dir.lastPathComponent + backupInfix + String(stamp))
            try fm.copyItem(at: dir.appendingPathComponent("SKILL.md"), to: copy)
            try fm.removeItem(at: dir.appendingPathComponent("SKILL.md"))
            if ((try? fm.contentsOfDirectory(atPath: path)) ?? []).isEmpty { try fm.removeItem(at: dir); return outcome(.done, "", copy.path) }
            return outcome(.done, "removed SKILL.md; kept other files you added in the folder", copy.path)
        } catch { return outcome(.failed, error.localizedDescription) }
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

    /// Splits a command the way Windows does (`CommandLineToArgvW`, which is what Python's `subprocess.list2cmdline` writes for): a
    /// backslash is a plain character unless it comes right before a double quote, spaces separate words outside quotes.
    public static func windowsWords(_ text: String) -> [String] {
        var words: [String] = [], current = "", started = false, inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                var slashes = 0
                while i < chars.count, chars[i] == "\\" { slashes += 1; i += 1 }
                if i < chars.count, chars[i] == "\"" {
                    current += String(repeating: "\\", count: slashes / 2)
                    if slashes % 2 == 1 { current.append("\""); i += 1 }
                } else { current += String(repeating: "\\", count: slashes) }
                started = true
                continue
            }
            if ch == "\"" { inQuotes.toggle(); started = true }
            else if (ch == " " || ch == "\t") && !inQuotes { if started { words.append(current); current = ""; started = false } }
            else { current.append(ch); started = true }
            i += 1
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

    enum Ownership { case ours, lookalike, none }

    /// The script word of a status-line command when it is exactly what the bridge installer writes: `<provider>-statusline.py`
    /// inside one of QuotaPilot's own bridge folders.
    static func ourBridgeScript(command: String, _ c: UninstallContext) -> String? {
        // The installer writes the command with `shlex.quote` on macOS and Linux and with `list2cmdline` on Windows, which do not agree on
        // backslashes: read it both ways. Only a word that is a script of ours in one of our bridge folders counts.
        for word in shellWords(command) + windowsWords(command) where word.range(of: #"[/\\]bridges[/\\](claude|antigravity)-statusline\.py$"#, options: .regularExpression) != nil {
            let script = word.replacingOccurrences(of: "\\", with: "/")
            let folder = URL(fileURLWithPath: script).deletingLastPathComponent().path
            if bridgeDirectories(c).contains(where: { samePath($0.path, folder, c) }) { return script }
        }
        return nil
    }

    static func statusLineOwnership(_ file: URL, _ c: UninstallContext) -> Ownership {
        guard let object = readJSONObject(file.resolvingSymlinksInPath()), let status = object["statusLine"] as? [String: Any],
              let command = status["command"] as? String else { return .none }
        if ourBridgeScript(command: command, c) != nil { return .ours }
        return isBridgeCommand(command) ? .lookalike : .none
    }

    static func readJSONObject(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object
    }

    /// The command a bridge script forwards to (`ORIGINAL = …`).
    static func bridgeOriginal(script: String) -> PythonLiteral {
        guard let text = try? String(contentsOfFile: script, encoding: .utf8) else { return .unparseable }
        // Current bridges store it as `ORIGINAL = …`; earlier ones inlined it as `if <literal>:`.
        for pattern in [#"(?m)^ORIGINAL = (.*)$"#, #"(?m)^if (.+):\s*$"#] {
            if let range = text.range(of: pattern, options: .regularExpression) {
                let line = String(text[range])
                let value = line.hasPrefix("ORIGINAL = ") ? String(line.dropFirst("ORIGINAL = ".count)) : String(line.dropFirst(3).dropLast(line.hasSuffix(":") ? 1 : 0))
                return parsePythonLiteral(value)
            }
        }
        return .unparseable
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
        // A dotfile manager may link the file elsewhere: back up and write the real file, keep the link.
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard var object = readJSONObject(file), var status = object["statusLine"] as? [String: Any],
              let command = status["command"] as? String, let script = ourBridgeScript(command: command, c) else {
            return UninstallOutcome(step: step, status: .skipped, detail: "status line is not a Coderation bridge (any more)", backup: nil)
        }
        let literal = bridgeOriginal(script: script)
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
        let what = restored != nil ? "restored your earlier status line command" : (note.isEmpty ? "removed the status line Coderation added" : note)
        return UninstallOutcome(step: step, status: .done, detail: what, backup: copy)
    }

    // MARK: Codex MCP

    enum CodexMCPState: Equatable { case absent, ours(Range<Int>), unrecognized }

    /// Recognises only the exact entry `codex mcp add claude-tools -- <claude> mcp serve` writes:
    ///     [mcp_servers.claude-tools]
    ///     command = "<path>"
    ///     args = ["mcp", "serve"]
    /// (blank lines and `#` comments allowed, LF or CRLF). Any other form that mentions the name is `unrecognized`.
    static func codexMCPState(lines: [String]) -> CodexMCPState {
        let cleaned = lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        let headers = ["[mcp_servers.\(mcpName)]", "[mcp_servers.\"\(mcpName)\"]"]
        let mentions = cleaned.indices.filter { i in
            let t = cleaned[i].trimmingCharacters(in: .whitespaces)
            return !t.hasPrefix("#") && t.contains(mcpName)
        }
        if mentions.isEmpty { return .absent }
        let starts = cleaned.indices.filter { headers.contains(cleaned[$0].trimmingCharacters(in: .whitespaces)) }
        guard starts.count == 1, let start = starts.first, cleaned[start] == cleaned[start].trimmingCharacters(in: .whitespaces) else { return .unrecognized }
        var end = start + 1
        var command = 0, args = 0
        while end < cleaned.count {
            let t = cleaned[end].trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("[") { break }
            if t.isEmpty || t.hasPrefix("#") {
            } else if t.range(of: #"^command = "([^"\\]|\\.)*"$"#, options: .regularExpression) != nil { command += 1 }
            else if t == #"args = ["mcp", "serve"]"# { args += 1 }
            else { return .unrecognized }
            end += 1
        }
        // Every mention must be inside this section (the command line may contain the name only there).
        guard command == 1, args == 1, mentions.allSatisfy({ $0 >= start && $0 < end }) else { return .unrecognized }
        return .ours(start..<end)
    }

    /// Splits on LF only, keeping a trailing CR on each line. Works on unicode scalars because Swift treats CRLF as one
    /// Character, and swift-corelibs Foundation's components(separatedBy: "\n") then does not split CRLF text on Linux.
    static func splitLF(_ text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    static func codexMCPState(_ file: URL) -> CodexMCPState {
        guard let text = try? String(contentsOf: file.resolvingSymlinksInPath(), encoding: .utf8) else { return .absent }
        return codexMCPState(lines: splitLF(text))
    }

    static func removeCodexMCP(_ step: UninstallStep, _ c: UninstallContext) -> UninstallOutcome {
        func fail(_ message: String, backup: String? = nil) -> UninstallOutcome { UninstallOutcome(step: step, status: .failed, detail: message, backup: backup) }
        guard let path = step.path else { return fail("no path") }
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return fail("could not read \(path)") }
        var lines = splitLF(text)
        guard case .ours(var range) = codexMCPState(lines: lines) else {
            return UninstallOutcome(step: step, status: .skipped, detail: "no Coderation MCP entry in the form Coderation writes", backup: nil)
        }
        // Take one blank separator line with it so the file does not grow gaps.
        if range.upperBound < lines.count, lines[range.upperBound].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { range = range.lowerBound..<(range.upperBound + 1) }
        let copy: String
        do { copy = try backup(file, c) } catch { return fail("could not back up \(path): \(error.localizedDescription)") }
        lines.removeSubrange(range)
        do { try writePreservingPermissions(Data(lines.joined(separator: "\n").utf8), to: file) }
        catch { return fail("could not write \(path): \(error.localizedDescription)", backup: copy) }
        return UninstallOutcome(step: step, status: .done, detail: "removed [mcp_servers.\(mcpName)]", backup: copy)
    }

    // MARK: Install kind

    /// Homebrew prefixes that need no check; any other prefix counts only when it has `bin/brew`.
    static let homebrewPrefixes = ["/opt/homebrew", "/usr/local", "/home/linuxbrew/.linuxbrew"]

    /// True when `path` is inside the Cellar of the quotapilot formula, or behind its stable `opt` link, of a real Homebrew prefix:
    /// `<prefix>/Cellar/quotapilot/<version>/...` or `<prefix>/opt/quotapilot/...`. A standalone copy in a folder that merely has such
    /// names in its path is not Homebrew's, and `brew upgrade` would update another copy.
    public static func homebrewInstall(executable path: String, fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        for marker in ["/Cellar/quotapilot/", "/opt/quotapilot/"] {
            guard let range = path.range(of: marker) else { continue }
            let prefix = String(path[..<range.lowerBound]), rest = path[range.upperBound...]
            guard !prefix.isEmpty, marker == "/opt/quotapilot/" || rest.contains("/") else { continue }
            if homebrewPrefixes.contains(prefix) || fileExists(prefix + "/bin/brew") { return true }
        }
        return false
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
    public func apiKeysStored() -> Bool { false }
    public func removeApiKeys() -> Bool { true }
    public func windowsRunValue(_ name: String) -> String? { nil }
    public func removeWindowsRunValue(_ name: String) -> Bool { true }
    public func windowsInstallerEntryExists() -> Bool { false }
    public func loginItemEnabled() -> Bool { false }
    public func removeLoginItem() -> Bool { true }
    public func unloadLaunchAgent(_ plist: String) {}
    public func appIsRunning() -> Bool { false }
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

    public func apiKeysStored() -> Bool {
        #if os(macOS)
        return false
        #else
        let store = SecretStores.platform()
        return store.isAvailable && Self.secretAccounts.contains { store.lookup($0) != .absent }
        #endif
    }

    public func removeApiKeys() -> Bool {
        #if os(macOS)
        return true
        #else
        let store = SecretStores.platform()
        var ok = true
        // A store that cannot be asked is a failure here, not "nothing to remove".
        for account in Self.secretAccounts { ok = store.delete(account) && ok }
        return ok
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

    public func appIsRunning() -> Bool {
        #if os(macOS)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-x", "QuotaPilot"]   // the app's executable; the command-line tool is lowercase
        process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        _ = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0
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
