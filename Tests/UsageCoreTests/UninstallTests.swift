import XCTest
@testable import UsageCore

/// Records what the uninstall asked the system to do instead of touching preferences, keychain or the registry.
final class FakeUninstallSystem: UninstallSystem {
    var defaults: Set<String> = [], keychain: Set<String> = [], runValue: String?, installerEntry = false, loginItem = false
    var calls: [String] = []
    func defaultsDomainExists(_ domain: String) -> Bool { defaults.contains(domain) }
    func removeDefaultsDomain(_ domain: String) -> Bool { calls.append("defaults:" + domain); defaults.remove(domain); return true }
    func keychainHasItems(service: String) -> Bool { keychain.contains(service) }
    func removeKeychainItems(service: String) -> Bool { calls.append("keychain:" + service); keychain.remove(service); return true }
    var apiKeys = false
    func apiKeysStored() -> Bool { apiKeys }
    func removeApiKeys() -> Bool { calls.append("apikeys"); apiKeys = false; return true }
    func windowsRunValue(_ name: String) -> String? { runValue }
    func removeWindowsRunValue(_ name: String) -> Bool { calls.append("run:" + name); runValue = nil; return true }
    func windowsInstallerEntryExists() -> Bool { installerEntry }
    func loginItemEnabled() -> Bool { loginItem }
    func removeLoginItem() -> Bool { calls.append("loginitem"); loginItem = false; return true }
    func unloadLaunchAgent(_ plist: String) { calls.append("unload:" + (plist as NSString).lastPathComponent) }
    var running = false
    func appIsRunning() -> Bool { running }
}

final class UninstallTests: XCTestCase {
    var home: URL!
    let fm = FileManager.default

    override func setUpWithError() throws {
        home = fm.temporaryDirectory.appendingPathComponent("qp-uninstall-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        home = home.resolvingSymlinksInPath()
    }
    override func tearDown() {
        if let home {
            // A test may have made a folder read-only.
            for path in ["/.claude"] { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.path + path) }
            try? fm.removeItem(at: home)
        }
    }

    func context(_ platform: UninstallPlatform, keepData: Bool = false, env: [String: String] = [:], system: FakeUninstallSystem = FakeUninstallSystem(),
                 executable: String? = nil) -> UninstallContext {
        UninstallContext(home: home, environment: env, platform: platform, keepData: keepData, system: system, executablePath: executable)
    }
    func write(_ text: String, _ relative: String) throws {
        let url = home.appendingPathComponent(relative)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func exists(_ relative: String) -> Bool { fm.fileExists(atPath: home.appendingPathComponent(relative).path) || (try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent(relative).path)) != nil }
    func json(_ relative: String) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: home.appendingPathComponent(relative))) as! [String: Any]
    }
    func changes(_ steps: [UninstallStep]) -> [UninstallStep] { steps.filter { $0.kind != .note } }

    /// Same text the bridge installer writes (scripts/setup-provider.py).
    func bridgeScript(original: String) -> String {
        "import json, subprocess, sys\nORIGINAL = \(original)\nfrom provider_bridge import normalize, write_snapshot\nraw = sys.stdin.buffer.read(262145)\n"
    }
    /// Installs a bridge the way setup-provider.py does, with the user's earlier status line preserved in the script.
    func installBridge(provider: String, settings: String, original: String, extra: [String: Any] = [:]) throws {
        let bridges = "Library/Application Support/QuotaPilot/bridges"
        try write(bridgeScript(original: original), "\(bridges)/\(provider)-statusline.py")
        try write("x = 1\n", "\(bridges)/provider_bridge.py")
        let script = home.appendingPathComponent("\(bridges)/\(provider)-statusline.py").path
        var statusLine: [String: Any] = ["type": "command", "command": "/usr/bin/python3 '\(script)'"]
        for (key, value) in extra { statusLine[key] = value }
        let object: [String: Any] = ["theme": "dark", "statusLine": statusLine, "env": ["A": "1"]]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try fm.createDirectory(at: home.appendingPathComponent(settings).deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: home.appendingPathComponent(settings))
    }
    func backups(of relative: String) -> [String] {
        let url = home.appendingPathComponent(relative)
        let names = (try? fm.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)) ?? []
        return names.filter { $0.hasPrefix(url.lastPathComponent + Uninstaller.backupInfix) }
    }

    // MARK: Plain parts

    func testStateDirectoryMatchesPortableForThisPlatform() {
        for env in [[String: String](), ["XDG_STATE_HOME": "/tmp/xdg-state", "LOCALAPPDATA": "/tmp/lad"]] {
            let c = UninstallContext(home: home, environment: env, platform: .current)
            XCTAssertEqual(Uninstaller.stateDirectory(c).path, Portable.stateDirectory(environment: env, home: home).path)
        }
    }

    func testShellWordsAndPythonLiterals() {
        XCTAssertEqual(Uninstaller.shellWords("/usr/bin/python3 '/a b/c.py' \"d e\" f\\ g"), ["/usr/bin/python3", "/a b/c.py", "d e", "f g"])
        XCTAssertEqual(Uninstaller.parsePythonLiteral("None"), .none)
        XCTAssertEqual(Uninstaller.parsePythonLiteral("'echo hi'"), .string("echo hi"))
        XCTAssertEqual(Uninstaller.parsePythonLiteral("\"it's\""), .string("it's"))
        XCTAssertEqual(Uninstaller.parsePythonLiteral("'it\\'s \\\\ \\n \\x41 \\u00e9'"), .string("it's \\ \n A é"))
        XCTAssertEqual(Uninstaller.parsePythonLiteral("'unterminated"), .unparseable)
        XCTAssertEqual(Uninstaller.parsePythonLiteral("os.environ['X']"), .unparseable)
    }

    func testWindowsCommandLineWordsKeepBackslashes() {
        // What subprocess.list2cmdline writes on Windows (UPD-05): backslashes are plain characters, quotes only around spaces.
        XCTAssertEqual(Uninstaller.windowsWords(#""C:\Program Files\Python\python.exe" C:\Users\me\AppData\Local\QuotaPilot\bridges\claude-statusline.py"#),
                       [#"C:\Program Files\Python\python.exe"#, #"C:\Users\me\AppData\Local\QuotaPilot\bridges\claude-statusline.py"#])
        XCTAssertEqual(Uninstaller.windowsWords(#"a "b c\\" d"#), ["a", #"b c\"#, "d"], "backslashes before a closing quote are halved")
        XCTAssertEqual(Uninstaller.windowsWords(#"x \"q\" y"#), ["x", "\"q\"", "y"])
        // The macOS/Linux reader would have eaten every one of those backslashes.
        XCTAssertNotEqual(Uninstaller.shellWords(#"C:\Users\me"#), [#"C:\Users\me"#])
    }

    func testSafeRemovalRefusesHomeAndShortPaths() {
        XCTAssertFalse(Uninstaller.isSafeToRemove(home.path, home: home))
        XCTAssertFalse(Uninstaller.isSafeToRemove(home.deletingLastPathComponent().path, home: home))
        XCTAssertFalse(Uninstaller.isSafeToRemove("/", home: home))
        XCTAssertFalse(Uninstaller.isSafeToRemove("/Users", home: home))
        XCTAssertTrue(Uninstaller.isSafeToRemove(home.appendingPathComponent(".config/x").path, home: home))
    }

    func testHomebrewDetection() {
        XCTAssertTrue(Uninstaller.homebrewInstall(executable: "/opt/homebrew/Cellar/quotapilot/0.9.11/QuotaPilot.app/Contents/Helpers/quotapilot"))
        XCTAssertTrue(Uninstaller.homebrewInstall(executable: "/opt/homebrew/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot"))
        XCTAssertFalse(Uninstaller.homebrewInstall(executable: "/Applications/QuotaPilot.app/Contents/MacOS/QuotaPilot"))
        let steps = Uninstaller.plan(context(.macOS, executable: "/opt/homebrew/Cellar/quotapilot/0.9.11/bin/quotapilot"))
        XCTAssertTrue(steps.contains { $0.kind == .note && $0.title.contains("brew uninstall dwagwd/quotapilot/quotapilot") })
    }

    func testEmptyHomeHasNothingToRemoveOnEveryPlatform() {
        for platform in [UninstallPlatform.macOS, .linux, .windows] {
            XCTAssertTrue(changes(Uninstaller.plan(context(platform))).isEmpty, "\(platform)")
        }
    }

    // MARK: Agent configuration

    func testClaudeStatusLineIsPutBackAndBridgeScriptsGo() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "'~/bin/mystatus --fast'", extra: ["padding": 1])
        let before = Uninstaller.plan(context(.macOS))
        XCTAssertEqual(before.filter { $0.kind == .revertStatusLine }.count, 1)
        // Planning changes nothing.
        XCTAssertTrue(exists("Library/Application Support/QuotaPilot/bridges/claude-statusline.py"))
        XCTAssertTrue(backups(of: ".claude/settings.json").isEmpty)

        let outcomes = Uninstaller.run(before, context(.macOS))
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed }, "\(outcomes)")
        let settings = try json(".claude/settings.json")
        let status = settings["statusLine"] as! [String: Any]
        XCTAssertEqual(status["command"] as? String, "~/bin/mystatus --fast")
        XCTAssertEqual(status["type"] as? String, "command")
        XCTAssertEqual(status["padding"] as? Int, 1)
        XCTAssertEqual(settings["theme"] as? String, "dark")
        XCTAssertEqual((settings["env"] as? [String: String])?["A"], "1")
        XCTAssertEqual(backups(of: ".claude/settings.json").count, 1)
        XCTAssertFalse(exists("Library/Application Support/QuotaPilot/bridges"))
        // Nothing left to do on a second run.
        XCTAssertTrue(changes(Uninstaller.plan(context(.macOS))).isEmpty)
    }

    func testWindowsStyleStatusLineCommandIsRecognisedAndPutBack() throws {
        // UPD-05: on Windows the installer writes the command with list2cmdline: backslashes stay, quotes only around spaces. The reader
        // for macOS and Linux used to eat the backslashes, so the status line was left pointing at the deleted script.
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "\"~/bin/mystatus --fast\"")
        let script = home.appendingPathComponent("Library/Application Support/QuotaPilot/bridges/claude-statusline.py").path
        let windows = script.replacingOccurrences(of: "/", with: "\\")
        var object = try json(".claude/settings.json")
        var status = object["statusLine"] as! [String: Any]
        status["command"] = "\"C:\\Program Files\\Python\\python.exe\" \"\(windows)\""
        object["statusLine"] = status
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: home.appendingPathComponent(".claude/settings.json"))
        XCTAssertEqual(Uninstaller.statusLineOwnership(home.appendingPathComponent(".claude/settings.json"), context(.macOS)), .ours)
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.macOS)), context(.macOS))
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed }, "\(outcomes)")
        XCTAssertEqual((try json(".claude/settings.json")["statusLine"] as? [String: Any])?["command"] as? String, "~/bin/mystatus --fast", "the user's own command is back")
        XCTAssertFalse(exists("Library/Application Support/QuotaPilot/bridges"))
    }

    func testStatusLineWithoutEarlierCommandIsRemovedAndAntigravityToo() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "None")
        try installBridge(provider: "antigravity", settings: ".gemini/antigravity-cli/settings.json", original: "\"echo 'a b'\"")
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.linux)), context(.linux))
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed }, "\(outcomes)")
        XCTAssertNil(try json(".claude/settings.json")["statusLine"])
        XCTAssertEqual(try json(".claude/settings.json")["theme"] as? String, "dark")
        XCTAssertEqual((try json(".gemini/antigravity-cli/settings.json")["statusLine"] as? [String: Any])?["command"] as? String, "echo 'a b'")
    }

    func testForeignStatusLineIsNeverTouched() throws {
        try write("{\"statusLine\": {\"type\": \"command\", \"command\": \"echo mine\"}}", ".claude/settings.json")
        XCTAssertTrue(changes(Uninstaller.plan(context(.macOS))).isEmpty)
        try write("not json at all", ".gemini/antigravity-cli/settings.json")
        XCTAssertTrue(changes(Uninstaller.plan(context(.macOS))).isEmpty)
    }

    func testMissingBridgeScriptRemovesOnlyTheBrokenLine() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "'x'")
        try fm.removeItem(at: home.appendingPathComponent("Library/Application Support/QuotaPilot/bridges/claude-statusline.py"))
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.macOS)), context(.macOS))
        let revert = try XCTUnwrap(outcomes.first { $0.step.kind == .revertStatusLine })
        XCTAssertEqual(revert.status, .done)
        XCTAssertTrue(revert.detail.contains("could not be recovered"))
        XCTAssertNil(try json(".claude/settings.json")["statusLine"])
        XCTAssertEqual(try json(".claude/settings.json")["theme"] as? String, "dark")
    }

    func testFailedRevertKeepsTheBridgeScriptsThatTheLineStillRuns() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "'echo keep'")
        try write("keep me", "Library/Application Support/QuotaPilot/history.json")
        // The backup cannot be written next to the settings file: the revert must stop before changing anything.
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home.appendingPathComponent(".claude").path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent(".claude").path) }
        #if os(Windows)
        throw XCTSkip("POSIX permissions do not apply on Windows")
        #else
        if getuid() == 0 { throw XCTSkip("root can write anywhere") }
        #endif
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.macOS)), context(.macOS))
        XCTAssertEqual(outcomes.first { $0.step.kind == .revertStatusLine }?.status, .failed)
        XCTAssertTrue(exists("Library/Application Support/QuotaPilot/bridges/claude-statusline.py"))
        XCTAssertFalse(exists("Library/Application Support/QuotaPilot/history.json"), "data is still removed")
        let status = try json(".claude/settings.json")["statusLine"] as? [String: Any]
        XCTAssertTrue((status?["command"] as? String)?.contains("claude-statusline.py") == true)
    }

    func testSkillsAreRemovedOnlyWhenQuotaPilotMadeThem() throws {
        let marker = Uninstaller.skillMarker
        try write("---\nname: codex-review\n---\n\(marker)\nbody", ".claude/skills/codex-review/SKILL.md")
        try write("---\nname: orchestrate-codex\n---\n\(marker)\n", ".claude/skills/orchestrate-codex/SKILL.md")
        try write("my notes", ".claude/skills/orchestrate-codex/notes.txt")
        try write("---\nname: mine\n---\nno marker", ".codex/skills/claude-review/SKILL.md")
        try write("---\n---\n\(marker)", ".codex/skills/orchestrate-claude/SKILL.md")
        try write("---\n---\n\(marker)", ".claude/skills/codex-delegate/SKILL.md")
        try write("keep", ".claude/skills/other/SKILL.md")
        let steps = Uninstaller.plan(context(.linux))
        XCTAssertEqual(steps.filter { $0.kind == .removeSkill }.count, 4)
        let outcomes = Uninstaller.run(steps, context(.linux))
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed })
        XCTAssertFalse(exists(".claude/skills/codex-review"))
        XCTAssertFalse(exists(".claude/skills/codex-delegate"))
        XCTAssertFalse(exists(".codex/skills/orchestrate-claude"))
        XCTAssertTrue(exists(".claude/skills/orchestrate-codex/notes.txt"), "files the user added stay")
        XCTAssertFalse(exists(".claude/skills/orchestrate-codex/SKILL.md"))
        XCTAssertTrue(exists(".codex/skills/claude-review/SKILL.md"), "a skill without the marker is not ours")
        XCTAssertTrue(exists(".claude/skills/other/SKILL.md"))
    }

    func testCodexMCPEntryIsRemovedWithItsSubTablesAndBackedUp() throws {
        let toml = """
        model = "gpt-6"

        [mcp_servers.other]
        command = "other"

        [mcp_servers.claude-tools]
        command = "/home/me/.local/bin/claude"
        args = ["mcp", "serve"]

        [profiles.fast]
        model = "x"

        """
        try write(toml, ".codex/config.toml")
        let steps = Uninstaller.plan(context(.macOS))
        XCTAssertEqual(steps.filter { $0.kind == .removeCodexMCP }.count, 1)
        _ = Uninstaller.run(steps, context(.macOS))
        let after = try String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertFalse(after.contains("claude-tools"))
        XCTAssertTrue(after.contains("[mcp_servers.other]") && after.contains("[profiles.fast]") && after.contains("model = \"gpt-6\""))
        XCTAssertEqual(backups(of: ".codex/config.toml").count, 1)
    }

    func testCodexMCPNamesakeThatIsNotOursStays() throws {
        try write("[mcp_servers.claude-tools]\ncommand = \"my-own\"\nargs = [\"run\"]\n", ".codex/config.toml")
        XCTAssertTrue(changes(Uninstaller.plan(context(.macOS))).isEmpty)
    }

    func testCodexHomeEnvironmentVariableIsHonoured() throws {
        let custom = home.appendingPathComponent("elsewhere").path
        try write("[mcp_servers.claude-tools]\ncommand = \"claude\"\nargs = [\"mcp\", \"serve\"]\n", "elsewhere/config.toml")
        let steps = Uninstaller.plan(context(.linux, env: ["CODEX_HOME": custom]))
        XCTAssertEqual(steps.filter { $0.kind == .removeCodexMCP }.count, 1)
    }

    // MARK: Per platform

    func testLinuxRemovesStateTrayFolderAndAutostart() throws {
        try write("{}", ".local/state/quotapilot/cli-config.json")
        try write("{}", ".local/share/QuotaPilot/tray-settings.json")
        try write("[Desktop Entry]\nName=QuotaPilot\nExec=\"/opt/qp/QuotaPilot\"\n", ".config/autostart/quotapilot-tray.desktop")
        try write("[Desktop Entry]\nName=Other\n", ".config/autostart/other.desktop")
        let steps = Uninstaller.plan(context(.linux))
        XCTAssertEqual(Set(steps.compactMap { $0.path }.map { URL(fileURLWithPath: $0).lastPathComponent }),
                       ["quotapilot", "QuotaPilot", "quotapilot-tray.desktop"])
        XCTAssertTrue(Uninstaller.run(steps, context(.linux)).allSatisfy { $0.status != .failed })
        XCTAssertFalse(exists(".local/state/quotapilot"))
        XCTAssertFalse(exists(".local/share/QuotaPilot"))
        XCTAssertFalse(exists(".config/autostart/quotapilot-tray.desktop"))
        XCTAssertTrue(exists(".config/autostart/other.desktop"))
        XCTAssertTrue(changes(Uninstaller.plan(context(.linux))).isEmpty)
    }

    /// 0.11.0 writes the entry under the new name; entries written by older versions (the tests above) are still removed.
    func testLinuxRemovesTheAutostartEntryUnderTheNewName() throws {
        try write("[Desktop Entry]\nType=Application\nName=Coderation\nComment=Codex and Claude Code quota in the tray\nExec=\"/opt/qp/QuotaPilot\"\nTerminal=false\n",
                  ".config/autostart/quotapilot-tray.desktop")
        XCTAssertTrue(Uninstaller.run(Uninstaller.plan(context(.linux)), context(.linux)).allSatisfy { $0.status != .failed })
        XCTAssertFalse(exists(".config/autostart/quotapilot-tray.desktop"))
    }

    func testOnlyEntriesTheTrayWroteCountAsItsAutostartEntry() {
        func entry(_ name: String, _ exec: String, _ more: String = "") -> String { "[Desktop Entry]\nType=Application\nName=\(name)\n\(more)Exec=\(exec)\n" }
        // Both names, both program names, and no "QuotaPilot" outside the line that decides.
        XCTAssertTrue(Uninstaller.isTrayAutostartEntry(entry("QuotaPilot", "\"/opt/qp/QuotaPilot\"")))
        XCTAssertTrue(Uninstaller.isTrayAutostartEntry(entry("Coderation", "\"/home/a b/QuotaPilotTray\"")))
        // The old name or the new one only in a comment, another name, another program, or no command at all.
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Notes", "\"/usr/bin/notes\"", "Comment=Coderation reminders\n")))
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Coderation notes", "\"/opt/qp/QuotaPilot\"")))
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Coderation", "\"/usr/bin/notes\"")))
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Coderation", "sh -c \"/opt/qp/QuotaPilot\"")))
        // The characters the tray escapes in a path.
        XCTAssertTrue(Uninstaller.isTrayAutostartEntry(entry("Coderation", #""/opt/a\"b\$c\\d\`e 100%%/QuotaPilot""#)))
        // More than the one quoted path: a second word, an argument, a field code, an open quote, a relative path, a second command.
        for exec in [#""/usr/bin/other" "/opt/QuotaPilot""#, #""/opt/qp/QuotaPilot" --flag"#, #""/opt/qp/QuotaPilot" "x/QuotaPilot""#,
                     #""/opt/%f/QuotaPilot""#, #""/opt/qp/QuotaPilot\""#, #""/opt/$HOME/QuotaPilot""#, #""QuotaPilot""#, #""""#, #"""#, "/opt/qp/QuotaPilot"] {
            XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Coderation", exec)), exec)
        }
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry(entry("Coderation", "\"/opt/qp/QuotaPilot\"\nExec=\"/usr/bin/other\"")))
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry("[Desktop Entry]\nName=Coderation\n"))
        XCTAssertFalse(Uninstaller.isTrayAutostartEntry("# Coderation\n"))
    }

    func testLinuxLeavesARepurposedAutostartEntryAlone() throws {
        try write("[Desktop Entry]\nName=Mine\nComment=starts after Coderation\nExec=\"/usr/bin/mine\"\n", ".config/autostart/quotapilot-tray.desktop")
        _ = Uninstaller.run(Uninstaller.plan(context(.linux)), context(.linux))
        XCTAssertTrue(exists(".config/autostart/quotapilot-tray.desktop"))
    }

    func testLinuxHonoursXDGFolders() throws {
        let env = ["XDG_STATE_HOME": home.path + "/xs", "XDG_DATA_HOME": home.path + "/xd", "XDG_CONFIG_HOME": home.path + "/xc"]
        try write("{}", "xs/quotapilot/a.json")
        try write("{}", "xd/QuotaPilot/b.json")
        try write("[Desktop Entry]\nName=QuotaPilot\nExec=\"/opt/qp/QuotaPilot\"\n", "xc/autostart/quotapilot-tray.desktop")
        _ = Uninstaller.run(Uninstaller.plan(context(.linux, env: env)), context(.linux, env: env))
        XCTAssertFalse(exists("xs/quotapilot")); XCTAssertFalse(exists("xd/QuotaPilot")); XCTAssertFalse(exists("xc/autostart/quotapilot-tray.desktop"))
    }

    func testWindowsRemovesRunValueAndLocalAppDataFolder() throws {
        let system = FakeUninstallSystem()
        system.runValue = "\"C:\\Users\\me\\AppData\\Local\\Programs\\QuotaPilot\\QuotaPilot.exe\""
        system.installerEntry = true
        let env = ["LOCALAPPDATA": home.path + "/AppData/Local"]
        try write("{}", "AppData/Local/QuotaPilot/cli-config.json")
        try write("{}", "AppData/Local/QuotaPilot/tray-settings.json")
        try write("keep", "AppData/Local/Programs/QuotaPilot/QuotaPilot.exe")
        let c = context(.windows, env: env, system: system)
        let steps = Uninstaller.plan(c)
        XCTAssertTrue(steps.contains { $0.kind == .removeRunValue })
        XCTAssertTrue(steps.contains { $0.kind == .note && $0.title.contains("Settings > Apps") })
        XCTAssertEqual(steps.filter { $0.kind == .removePath }.count, 1, "the tray folder is the state folder on Windows")
        XCTAssertTrue(Uninstaller.run(steps, c).allSatisfy { $0.status != .failed })
        XCTAssertEqual(system.calls, ["run:QuotaPilot"])
        XCTAssertFalse(exists("AppData/Local/QuotaPilot"))
        XCTAssertTrue(exists("AppData/Local/Programs/QuotaPilot/QuotaPilot.exe"), "program files belong to the installer")
    }

    func testMacOSRemovesPreferencesKeychainLaunchAgentsAndLinks() throws {
        #if os(Windows)
        throw XCTSkip("macOS layout with POSIX symbolic links; Windows symlinks resolve differently")
        #else
        let system = FakeUninstallSystem()
        system.defaults = [Uninstaller.appDomain, Uninstaller.legacyDomain]
        system.keychain = [Uninstaller.appDomain]
        system.loginItem = true
        try write("{}", "Library/Application Support/QuotaPilot/history.json")
        try write("{}", "Library/Application Support/CodexUsageWidget/old.json")
        try write("x", "Library/Caches/QuotaPilot/Cache.db")
        try write("x", "Library/Preferences/io.github.dwagwd.quotapilot.plist")
        try write("x", "Library/LaunchAgents/io.github.dwagwd.quotapilot.helper.plist")
        try write("x", "Library/LaunchAgents/com.other.plist")
        try write("app", "Real/QuotaPilot.app/Contents/Info.plist")
        try fm.createDirectory(at: home.appendingPathComponent("Applications"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent("Applications/QuotaPilot.app"), withDestinationURL: home.appendingPathComponent("Real/QuotaPilot.app"))
        try fm.createDirectory(at: home.appendingPathComponent(".local/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent(".local/bin/quotapilot"), withDestinationURL: home.appendingPathComponent("Real/QuotaPilot.app/Contents/Helpers/quotapilot"))
        try fm.createSymbolicLink(at: home.appendingPathComponent(".local/bin/other"), withDestinationURL: home.appendingPathComponent("Real/elsewhere"))
        let c = context(.macOS, system: system)
        let outcomes = Uninstaller.run(Uninstaller.plan(c), c)
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed }, "\(outcomes.filter { $0.status == .failed })")
        XCTAssertFalse(exists(".local/bin/quotapilot"))
        XCTAssertTrue(exists(".local/bin/other"))
        XCTAssertEqual(Set(system.calls), ["defaults:io.github.dwagwd.quotapilot", "defaults:local.codex.usage-widget",
                                           "keychain:io.github.dwagwd.quotapilot", "loginitem", "unload:io.github.dwagwd.quotapilot.helper.plist"])
        for gone in ["Library/Application Support/QuotaPilot", "Library/Application Support/CodexUsageWidget", "Library/Caches/QuotaPilot",
                     "Library/Preferences/io.github.dwagwd.quotapilot.plist", "Library/LaunchAgents/io.github.dwagwd.quotapilot.helper.plist",
                     "Applications/QuotaPilot.app"] {
            XCTAssertFalse(exists(gone), gone)
        }
        XCTAssertTrue(exists("Library/LaunchAgents/com.other.plist"))
        XCTAssertTrue(exists("Real/QuotaPilot.app/Contents/Info.plist"), "the link goes, never the app it points to")
        #endif
    }

    func testApiUsageAdminKeysAreRemovedOnEveryPlatform() throws {
        // macOS: the api-usage keychain service is one more service to clear.
        XCTAssertTrue(Uninstaller.keychainServices.contains("io.github.dwagwd.quotapilot.api-usage"))
        let mac = FakeUninstallSystem(); mac.keychain = [ApiUsageProvider.keychainService]
        let macContext = context(.macOS, system: mac)
        let macSteps = Uninstaller.plan(macContext)
        XCTAssertTrue(macSteps.contains { $0.kind == .removeKeychain && $0.target == ApiUsageProvider.keychainService })
        _ = Uninstaller.run(macSteps, macContext)
        XCTAssertTrue(mac.calls.contains("keychain:io.github.dwagwd.quotapilot.api-usage"))
        // Windows Credential Manager and Linux Secret Service.
        for platform in [UninstallPlatform.windows, .linux] {
            let system = FakeUninstallSystem(); system.apiKeys = true
            let c = context(platform, system: system)
            let steps = Uninstaller.plan(c)
            XCTAssertTrue(steps.contains { $0.kind == .removeApiKeys }, "\(platform)")
            let outcomes = Uninstaller.run(steps, c)
            XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed })
            XCTAssertEqual(system.calls, ["apikeys"]); XCTAssertFalse(system.apiKeys)
            // Nothing stored: no step. Keep-data keeps the keys with the rest of the data.
            XCTAssertFalse(Uninstaller.plan(context(platform, system: FakeUninstallSystem())).contains { $0.kind == .removeApiKeys })
            system.apiKeys = true
            XCTAssertFalse(Uninstaller.plan(context(platform, keepData: true, system: system)).contains { $0.kind == .removeApiKeys })
        }
    }

    func testKeepDataKeepsSettingsButStillRevertsAndRemovesAutostart() throws {
        let system = FakeUninstallSystem()
        system.defaults = [Uninstaller.appDomain]; system.keychain = [Uninstaller.appDomain]
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "None")
        try write("{}", "Library/Application Support/QuotaPilot/history.json")
        try write("x", "Library/LaunchAgents/io.github.dwagwd.quotapilot.plist")
        let c = context(.macOS, keepData: true, system: system)
        let steps = Uninstaller.plan(c)
        XCTAssertFalse(steps.contains { $0.category == .data })
        _ = Uninstaller.run(steps, c)
        XCTAssertTrue(exists("Library/Application Support/QuotaPilot/history.json"))
        XCTAssertTrue(system.defaults.contains(Uninstaller.appDomain))
        XCTAssertNil(try json(".claude/settings.json")["statusLine"])
        XCTAssertFalse(exists("Library/LaunchAgents/io.github.dwagwd.quotapilot.plist"))
        XCTAssertFalse(exists("Library/Application Support/QuotaPilot/bridges"))
    }

    func testPlanNeverChangesAnything() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "'x'")
        try write("{}", "Library/Application Support/QuotaPilot/history.json")
        let a = Uninstaller.plan(context(.macOS)), b = Uninstaller.plan(context(.macOS))
        XCTAssertEqual(a, b)
        XCTAssertTrue(exists("Library/Application Support/QuotaPilot/history.json"))
        XCTAssertTrue(backups(of: ".claude/settings.json").isEmpty)
    }

    // MARK: Review fixes

    func testIsolatedContextIgnoresTheProcessEnvironment() throws {
        let outside = home.appendingPathComponent("outside").path
        let leaky = UninstallContext(home: home, environment: ["XDG_STATE_HOME": outside, "XDG_DATA_HOME": outside, "XDG_CONFIG_HOME": outside,
                                                               "CODEX_HOME": outside, "CLAUDE_CONFIG_DIR": outside, "LOCALAPPDATA": outside],
                                      platform: .linux, system: FakeUninstallSystem())
        XCTAssertTrue(Uninstaller.stateDirectory(leaky).path.hasPrefix(outside))
        let isolated = UninstallContext.isolated(home: home)
        XCTAssertTrue(isolated.environment.isEmpty)
        XCTAssertTrue(Uninstaller.stateDirectory(isolated).path.hasPrefix(home.path))
        XCTAssertTrue(Uninstaller.codexHome(isolated).path.hasPrefix(home.path))
        XCTAssertTrue(Uninstaller.claudeConfigDirectories(isolated).allSatisfy { $0.path.hasPrefix(home.path) })
        XCTAssertTrue(Uninstaller.autostartFile(isolated).path.hasPrefix(home.path))
        XCTAssertNil(Uninstaller.trayDirectory(isolated).flatMap { $0.path.hasPrefix(home.path) ? nil : $0 })
        XCTAssertFalse(isolated.system.appIsRunning())
    }

    func testFailedRevertAlsoProtectsTheLegacyBridgeFolder() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.json", original: "'echo keep'")
        // The line points to the pre-rename folder.
        let legacy = "Library/Application Support/CodexUsageWidget/bridges"
        try fm.createDirectory(at: home.appendingPathComponent(legacy), withIntermediateDirectories: true)
        try fm.moveItem(at: home.appendingPathComponent("Library/Application Support/QuotaPilot/bridges/claude-statusline.py"),
                        to: home.appendingPathComponent(legacy + "/claude-statusline.py"))
        let script = home.appendingPathComponent(legacy + "/claude-statusline.py").path
        try write("{\"statusLine\": {\"type\": \"command\", \"command\": \"python3 '\(script)'\"}}", ".claude/settings.json")
        try write("data", "Library/Application Support/CodexUsageWidget/old.json")
        #if os(Windows)
        throw XCTSkip("POSIX permissions do not apply on Windows")
        #else
        if getuid() == 0 { throw XCTSkip("root can write anywhere") }
        #endif
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: home.appendingPathComponent(".claude").path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: home.appendingPathComponent(".claude").path) }
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.macOS)), context(.macOS))
        XCTAssertEqual(outcomes.first { $0.step.kind == .revertStatusLine }?.status, .failed)
        XCTAssertTrue(exists(legacy + "/claude-statusline.py"), "the script the status line runs must survive")
        XCTAssertFalse(exists("Library/Application Support/CodexUsageWidget/old.json"))
    }

    func testOnlyScriptsInQuotaPilotsOwnBridgeFoldersAreRecognised() throws {
        let lookalikes = ["python3 '\(home.path)/dev/QuotaPilot/bridges/claude-statusline.py'",      // a dev checkout
                          "python3 '\(home.path)/quotapilot/bridges/mine.sh'",                     // not the bridge file name
                          "python3 '\(home.path)/Library/Application Support/QuotaPilot/bridges/other-tool.py'"]
        for command in lookalikes {
            let data = try JSONSerialization.data(withJSONObject: ["theme": "x", "statusLine": ["type": "command", "command": command]])
            try fm.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
            try data.write(to: home.appendingPathComponent(".claude/settings.json"))
            XCTAssertTrue(changes(Uninstaller.plan(context(.linux))).isEmpty, command)
        }
        try write("{\"statusLine\": {\"type\": \"command\", \"command\": \"python3 '\(home.path)/dev/QuotaPilot/bridges/claude-statusline.py'\"}}", ".claude/settings.json")
        let steps = Uninstaller.plan(context(.linux))
        XCTAssertTrue(changes(steps).isEmpty)
        XCTAssertTrue(steps.contains { $0.kind == .note && $0.title.contains("left as it is") })
        let before = try String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8)
        _ = Uninstaller.run(steps, context(.linux))
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".claude/settings.json"), encoding: .utf8), before)
        XCTAssertTrue(backups(of: ".claude/settings.json").isEmpty)
    }

    func testSettingsLocalAndClaudeConfigDirAreRevertedToo() throws {
        try installBridge(provider: "claude", settings: ".claude/settings.local.json", original: "'echo local'")
        let custom = home.appendingPathComponent("cfg").path
        try write(try String(contentsOf: home.appendingPathComponent(".claude/settings.local.json"), encoding: .utf8), "cfg/settings.json")
        let c = context(.macOS, env: ["CLAUDE_CONFIG_DIR": custom])
        XCTAssertEqual(Uninstaller.plan(c).filter { $0.kind == .revertStatusLine }.count, 2)
        _ = Uninstaller.run(Uninstaller.plan(c), c)
        XCTAssertEqual((try json(".claude/settings.local.json")["statusLine"] as? [String: Any])?["command"] as? String, "echo local")
        XCTAssertEqual((try json("cfg/settings.json")["statusLine"] as? [String: Any])?["command"] as? String, "echo local")
        // The scripts are only removed after both files were put back.
        XCTAssertFalse(exists("Library/Application Support/QuotaPilot/bridges"))
    }

    func testSymlinkedSettingsFileIsEditedWhereItReallyLives() throws {
        try installBridge(provider: "claude", settings: "dotfiles/settings.json", original: "'echo linked'")
        try fm.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent(".claude/settings.json"), withDestinationURL: home.appendingPathComponent("dotfiles/settings.json"))
        let outcomes = Uninstaller.run(Uninstaller.plan(context(.macOS)), context(.macOS))
        XCTAssertTrue(outcomes.allSatisfy { $0.status != .failed }, "\(outcomes)")
        XCTAssertNotNil(try? fm.destinationOfSymbolicLink(atPath: home.appendingPathComponent(".claude/settings.json").path), "the link stays a link")
        XCTAssertEqual((try json("dotfiles/settings.json")["statusLine"] as? [String: Any])?["command"] as? String, "echo linked")
        let backup = try XCTUnwrap(backups(of: "dotfiles/settings.json").first)
        let backupPath = home.appendingPathComponent("dotfiles/" + backup).path
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: backupPath), "the backup is a copy of the content, not a link")
        XCTAssertTrue(try String(contentsOfFile: backupPath, encoding: .utf8).contains("claude-statusline.py"))
    }

    func testTomlOnlyTheExactEntryQuotaPilotWritesIsCut() throws {
        let exact = "model = \"gpt-6\"\r\n\r\n# added by codex\r\n[mcp_servers.claude-tools]\r\ncommand = \"C:\\\\bin\\\\claude.exe\"\r\nargs = [\"mcp\", \"serve\"]\r\n\r\n[profiles.fast]\r\nmodel = \"x\"\r\n"
        try write(exact, ".codex/config.toml")
        XCTAssertEqual(Uninstaller.plan(context(.linux)).filter { $0.kind == .removeCodexMCP }.count, 1)
        _ = Uninstaller.run(Uninstaller.plan(context(.linux)), context(.linux))
        let after = try String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8)
        XCTAssertEqual(after, "model = \"gpt-6\"\r\n\r\n# added by codex\r\n[profiles.fast]\r\nmodel = \"x\"\r\n")

        let others = [
            "[mcp_servers.claude-tools]\ncommand = \"claude\"\nargs = [\n  \"mcp\",\n  \"serve\",\n]\n",                      // multi-line args
            "[mcp_servers.claude-tools] # mine\ncommand = \"claude\"\nargs = [\"mcp\", \"serve\"]\n",                              // header comment
            "[mcp_servers]\nclaude-tools = { command = \"claude\", args = [\"mcp\", \"serve\"] }\n",                               // inline table
            "mcp_servers.claude-tools = { command = \"claude\" }\n",                                                              // dotted key
            "[mcp_servers.claude-tools]\ncommand = \"claude\"\nargs = [\"mcp\", \"serve\"]\nenabled = false\n",                  // extra key
            "[mcp_servers.claude-tools]\ncommand = \"claude\"\nargs = [\"mcp\", \"serve\"]\n[mcp_servers.claude-tools.env]\nA = \"1\"\n", // sub-table
            "[mcp_servers.claude-tools]\ncommand = \"my-own\"\nargs = [\"run\"]\n",                                               // not ours
        ]
        for text in others {
            try write(text, ".codex/config.toml")
            let steps = Uninstaller.plan(context(.linux))
            XCTAssertTrue(changes(steps).isEmpty, text)
            XCTAssertTrue(steps.contains { $0.kind == .note && $0.title.contains("form Coderation did not write") }, text)
            XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".codex/config.toml"), encoding: .utf8), text)
        }
    }

    func testSymlinkedSkillIsLeftAloneAndEditedSkillIsBackedUp() throws {
        let marker = Uninstaller.skillMarker
        try write("---\n---\n\(marker)\nreal", "skills-repo/codex-review/SKILL.md")
        try fm.createDirectory(at: home.appendingPathComponent(".claude/skills"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: home.appendingPathComponent(".claude/skills/codex-review"), withDestinationURL: home.appendingPathComponent("skills-repo/codex-review"))
        try write("---\n---\n\(marker)\nmy edits", ".codex/skills/claude-review/SKILL.md")
        let steps = Uninstaller.plan(context(.linux))
        XCTAssertEqual(steps.filter { $0.kind == .removeSkill }.count, 1)
        XCTAssertTrue(steps.contains { $0.kind == .note && $0.title.contains("symbolic link") })
        let outcomes = Uninstaller.run(steps, context(.linux))
        XCTAssertTrue(exists("skills-repo/codex-review/SKILL.md"))
        XCTAssertFalse(exists(".codex/skills/claude-review"))
        let backup = try XCTUnwrap(outcomes.first { $0.step.kind == .removeSkill }?.backup)
        XCTAssertTrue(try String(contentsOfFile: backup, encoding: .utf8).contains("my edits"))
        XCTAssertFalse(backup.hasSuffix("SKILL.md"))
    }

    func testRefusesToDeleteTheFolderThatHoldsTheRunningProgram() throws {
        try write("{}", ".local/state/quotapilot/cli-config.json")
        try write("exe", ".local/state/quotapilot/bin/quotapilot")
        let exe = home.appendingPathComponent(".local/state/quotapilot/bin/quotapilot").path
        let c = context(.linux, executable: exe)
        let outcomes = Uninstaller.run(Uninstaller.plan(c), c)
        XCTAssertTrue(outcomes.contains { $0.status == .skipped && $0.detail.contains("running") })
        XCTAssertTrue(exists(".local/state/quotapilot/bin/quotapilot"))
        XCTAssertTrue(Uninstaller.containsExecutable(home.appendingPathComponent(".local/state").path, c))
        XCTAssertFalse(Uninstaller.containsExecutable(home.appendingPathComponent(".local/state/quotapilotx").path, c))
    }

    func testCaseInsensitiveSafetyCheck() {
        let upper = home.deletingLastPathComponent().appendingPathComponent(home.lastPathComponent.uppercased()).path
        XCTAssertTrue(Uninstaller.isSafeToRemove(upper, home: home, caseInsensitive: false))
        XCTAssertFalse(Uninstaller.isSafeToRemove(upper, home: home, caseInsensitive: true))
        XCTAssertFalse(Uninstaller.isSafeToRemove(home.deletingLastPathComponent().path.uppercased(), home: home, caseInsensitive: true))
    }

    func testRunningAppIsReportedBySystem() {
        let system = FakeUninstallSystem()
        system.running = true
        XCTAssertTrue(context(.macOS, system: system).system.appIsRunning())
    }
}
