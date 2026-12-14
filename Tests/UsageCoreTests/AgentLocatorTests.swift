import XCTest
@testable import UsageCore
@testable import UsageTransport

/// A Windows machine described as a dictionary of folders, so the locator is tested on every system.
private func windowsFS(_ tree: [String: [String]], appx: [String: [String]] = [:], queried: ((String) -> Void)? = nil) -> LocatorFileSystem {
    // "name/" marks a folder.
    var folders = Set<String>(), files = Set<String>()
    var children: [String: [LocatorFileSystem.Entry]] = [:]
    for (dir, names) in tree {
        folders.insert(dir.lowercased())
        for name in names {
            let isDir = name.hasSuffix("/"), clean = isDir ? String(name.dropLast()) : name
            children[dir.lowercased(), default: []].append(.init(clean, isDir))
            let full = dir + "\\" + clean
            if isDir { folders.insert(full.lowercased()) } else { files.insert(full.lowercased()) }
        }
    }
    return LocatorFileSystem(exists: { folders.contains($0.lowercased()) || files.contains($0.lowercased()) },
                             entries: { children[$0.lowercased()] ?? [] },
                             appxInstallLocations: { queried?($0); return appx[$0] ?? [] })
}

final class AgentLocatorTests: XCTestCase {
    let home = "C:\\Users\\dan"
    let env = ["LOCALAPPDATA": "C:\\Users\\dan\\AppData\\Local", "APPDATA": "C:\\Users\\dan\\AppData\\Roaming", "PATH": ""]

    func testCodexDataPrefersTheFolderThatHoldsSessionsOverAnEmptyDotCodex() {
        let fs = windowsFS([
            "C:\\Users\\dan": [".codex/"], "C:\\Users\\dan\\.codex": ["config.toml"],
            "C:\\Users\\dan\\AppData\\Roaming": ["Codex/"],
            "C:\\Users\\dan\\AppData\\Roaming\\Codex": ["sessions/"],
            "C:\\Users\\dan\\AppData\\Roaming\\Codex\\sessions": ["2026/"],
            "C:\\Users\\dan\\AppData\\Roaming\\Codex\\sessions\\2026": ["11/"],
            "C:\\Users\\dan\\AppData\\Roaming\\Codex\\sessions\\2026\\11": ["30/"],
            "C:\\Users\\dan\\AppData\\Roaming\\Codex\\sessions\\2026\\11\\30": ["rollout-a.jsonl", "rollout-b.jsonl", "notes.txt"],
        ])
        let found = AgentLocator.codexData(environment: env, home: home, fs: fs, windows: true)
        XCTAssertEqual(found.chosen?.path, "C:\\Users\\dan\\AppData\\Roaming\\Codex")
        XCTAssertEqual(found.chosen?.files, 2)
        XCTAssertEqual(found.root, "C:\\Users\\dan\\AppData\\Roaming\\Codex\\sessions")
        XCTAssertEqual(found.searched.first { $0.source == "home" }?.files, 0)
    }

    func testPackagedAppDataFolderIsFound() {
        let pkg = "C:\\Users\\dan\\AppData\\Local\\Packages\\OpenAI.Codex_2p2nqsd0c76g0"
        let fs = windowsFS([
            "C:\\Users\\dan\\AppData\\Local\\Packages": ["OpenAI.Codex_2p2nqsd0c76g0/", "Microsoft.Photos_x/"],
            pkg: ["LocalCache/"], pkg + "\\LocalCache": ["Roaming/"], pkg + "\\LocalCache\\Roaming": [".codex/"],
            pkg + "\\LocalCache\\Roaming\\.codex": ["sessions/"], pkg + "\\LocalCache\\Roaming\\.codex\\sessions": ["rollout-x.jsonl"],
        ])
        let found = AgentLocator.codexData(environment: env, home: home, fs: fs, windows: true)
        XCTAssertEqual(found.chosen?.source, "App package")
        XCTAssertEqual(found.chosen?.files, 1)
        XCTAssertFalse(found.searched.contains { $0.path.contains("Photos") })
    }

    func testChosenFolderAndCodexHomeTakePrecedence() {
        let fs = windowsFS(["D:\\data": ["sessions/"], "D:\\data\\sessions": ["rollout-1.jsonl"], "E:\\env": [], "C:\\Users\\dan": [".codex/"],
                            "C:\\Users\\dan\\.codex": ["sessions/"], "C:\\Users\\dan\\.codex\\sessions": ["rollout-2.jsonl"]])
        var e = env; e["CODEX_HOME"] = "E:\\env"
        XCTAssertEqual(AgentLocator.codexData(environment: e, home: home, fs: fs, windows: true).chosen?.path, "E:\\env", "an existing CODEX_HOME is authoritative, even empty")
        let chosen = AgentLocator.codexData(environment: e, home: home, overrides: AgentOverrides(codexHome: "D:\\data"), fs: fs, windows: true)
        XCTAssertEqual(chosen.chosen?.path, "D:\\data"); XCTAssertEqual(chosen.chosen?.source, "chosen")
        // A chosen folder is trusted even before it has logs.
        let empty = windowsFS(["F:\\empty": []])
        XCTAssertEqual(AgentLocator.codexData(environment: env, home: home, overrides: AgentOverrides(codexHome: "F:\\empty"), fs: empty, windows: true).chosen?.path, "F:\\empty")
    }

    func testEmptyEnvironmentFolderBeatsStaleHomeFolderForClaudeToo() {
        let fs = windowsFS(["G:\\cfg": [], "C:\\Users\\dan": [".claude/"], "C:\\Users\\dan\\.claude": ["projects/"], "C:\\Users\\dan\\.claude\\projects": ["a.jsonl"]])
        var e = env; e["CLAUDE_CONFIG_DIR"] = "G:\\cfg"
        XCTAssertEqual(AgentLocator.claudeData(environment: e, home: home, fs: fs, windows: true).chosen?.path, "G:\\cfg")
        e["CLAUDE_CONFIG_DIR"] = "G:\\missing"
        XCTAssertEqual(AgentLocator.claudeData(environment: e, home: home, fs: fs, windows: true).chosen?.path, "C:\\Users\\dan\\.claude", "a missing folder does not win")
    }

    func testHomeInUrlStyleIsNormalised() {
        XCTAssertEqual(AgentLocator.normalizeHome("/C:/Users/dan", windows: true), "C:\\Users\\dan")
        XCTAssertEqual(AgentLocator.normalizeHome("C:/Users/dan", windows: true), "C:\\Users\\dan")
        XCTAssertEqual(AgentLocator.normalizeHome("/Users/dan", windows: false), "/Users/dan")
        let fs = windowsFS(["C:\\Users\\dan": [".codex/"], "C:\\Users\\dan\\.codex": ["sessions/"], "C:\\Users\\dan\\.codex\\sessions": ["rollout-1.jsonl"]])
        XCTAssertEqual(AgentLocator.codexData(environment: [:], home: "/C:/Users/dan", fs: fs, windows: true).chosen?.path, "C:\\Users\\dan\\.codex")
    }

    func testClaudeDataUsesConfigDirAndHome() {
        let fs = windowsFS(["G:\\claude": ["projects/"], "G:\\claude\\projects": ["app/"], "G:\\claude\\projects\\app": ["s1.jsonl"]])
        var e = env; e["CLAUDE_CONFIG_DIR"] = "G:\\claude"
        let found = AgentLocator.claudeData(environment: e, home: home, fs: fs, windows: true)
        XCTAssertEqual(found.chosen?.source, "CLAUDE_CONFIG_DIR"); XCTAssertEqual(found.chosen?.files, 1)
        XCTAssertNil(AgentLocator.claudeData(environment: env, home: home, fs: windowsFS([:]), windows: true).chosen)
    }

    func testProgramFoundInAppPackageAskingOncePerPattern() {
        var queried: [String] = []
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_1.0_x64__abc"
        let fs = windowsFS([pkg: ["app/"], pkg + "\\app": ["resources/", "Codex.exe"], pkg + "\\app\\resources": ["codex-windows-sandbox-setup.exe", "codex.exe"]],
                           appx: ["*Codex*": [pkg]], queried: { queried.append($0) })
        let found = ProgramLocator.codex(environment: env, home: home, fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(queried, ["*Codex*", "*OpenAI*", "*ChatGPT*"])
        XCTAssertEqual(found.chosen?.path, pkg + "\\app\\resources\\codex.exe")
        XCTAssertEqual(found.chosen?.source, "App package")
    }

    func testNoPowerShellWhenAnEarlierCandidateIsRunnable() {
        var queried: [String] = []
        let fs = windowsFS(["C:\\Users\\dan\\AppData\\Local\\Microsoft\\WindowsApps": ["codex.exe"]], appx: ["*Codex*": ["C:\\pkg"]], queried: { queried.append($0) })
        let found = ProgramLocator.codex(environment: env, home: home, fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.chosen?.source, "App Execution Alias")
        XCTAssertTrue(queried.isEmpty, "the Appx query runs only when nothing else was found")
        let usual = ProgramLocator.codex(environment: env, home: home, overrides: AgentOverrides(codexPath: "D:\\tools\\codex.exe"), fs: windowsFS(["D:\\tools": ["codex.exe"]], queried: { queried.append($0) }), windows: true, isRunnable: { _ in false })
        XCTAssertEqual(usual.chosen?.source, "chosen"); XCTAssertTrue(queried.isEmpty)
    }

    func testAliasComesBeforePackagePrograms() {
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_1.0_x64__abc"
        let apps = "C:\\Users\\dan\\AppData\\Local\\Microsoft\\WindowsApps"
        let fs = windowsFS([pkg: ["app/"], pkg + "\\app": ["resources/"], pkg + "\\app\\resources": ["codex.exe"], apps: ["codex.exe"]], appx: ["*Codex*": [pkg]])
        // The alias is "found" without PowerShell; the package is never even listed.
        let found = ProgramLocator.codex(environment: env, home: home, fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.chosen?.source, "App Execution Alias")
        XCTAssertFalse(found.searched.contains { $0.source == "App package" })
    }

    func testGuiCodexExeInThePackageIsNeverOffered() {
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_1.0_x64__abc"
        let fs = windowsFS([pkg: ["Codex.exe", "app/"], pkg + "\\app": ["Codex.exe", "resources/"], pkg + "\\app\\resources": ["codex.exe"]], appx: ["*Codex*": [pkg]])
        let found = ProgramLocator.codex(environment: env, home: home, fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.searched.filter { $0.source == "App package" }.map(\.path), [pkg + "\\app\\resources\\codex.exe"])
        let onlyGui = windowsFS([pkg: ["Codex.exe", "app/"], pkg + "\\app": ["Codex.exe"]], appx: ["*Codex*": [pkg]])
        XCTAssertNil(ProgramLocator.codex(environment: env, home: home, fs: onlyGui, windows: true, isRunnable: { _ in false }).chosen)
    }

    /// A user's Windows doctor output (0.9.17): three programs in resources, and the picker took the first alphabetically.
    func testOnlyExactCodexExeIsTakenFromThePackageResources() {
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_26.1120.6357.0_x64__2p2nqsd0c76g0"
        let tree = [pkg: ["Codex.exe", "app/"], pkg + "\\app": ["resources/"],
                    pkg + "\\app\\resources": ["codex-code-mode-host.exe", "codex-command-runner.exe", "codex.exe"]]
        let found = ProgramLocator.codex(environment: env, home: home, fs: windowsFS(tree, appx: ["*Codex*": [pkg]]), windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.chosen?.path, pkg + "\\app\\resources\\codex.exe")
        XCTAssertEqual(found.searched.filter { $0.source == "App package" }.map(\.path), [pkg + "\\app\\resources\\codex.exe"])
        // The same package with the helpers only: no CLI at all, so nothing is chosen (the card then asks for the CLI).
        let helpersOnly = windowsFS([pkg: ["app/"], pkg + "\\app": ["resources/"],
                                     pkg + "\\app\\resources": ["codex-code-mode-host.exe", "codex-command-runner.exe", "codex-windows-sandbox-setup.exe"]], appx: ["*Codex*": [pkg]])
        XCTAssertNil(ProgramLocator.codex(environment: env, home: home, fs: helpersOnly, windows: true, isRunnable: { _ in false }).chosen)
    }

    func testAppxOutputParsing() {
        let parsed = AppxQuery.parse("OpenAI.Codex|C:\\WindowsApps\\OpenAI.Codex_1\nBroken line\nMicrosoft.ChatGPT|\n")
        XCTAssertEqual(parsed.count, 1); XCTAssertEqual(parsed.first?.name, "OpenAI.Codex")
    }

    func testExecutionAliasIsDetectedFromTheFolderListing() {
        // stat-style checks fail on the alias (a reparse point), the listing of WindowsApps shows it.
        let apps = "C:\\Users\\dan\\AppData\\Local\\Microsoft\\WindowsApps"
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { $0.lowercased() == apps.lowercased() ? [.init("codex.exe", false), .init("python.exe", false)] : [] })
        let found = ProgramLocator.codex(environment: env, home: home, fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.chosen?.path, apps + "\\codex.exe")
        XCTAssertEqual(found.chosen?.source, "App Execution Alias")
    }

    func testChosenProgramWinsOverEverything() {
        let fs = windowsFS(["D:\\tools": ["codex.exe"]])
        let found = ProgramLocator.codex(environment: env, home: home, overrides: AgentOverrides(codexPath: "D:\\tools\\codex.exe"), fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(found.chosen?.path, "D:\\tools\\codex.exe"); XCTAssertEqual(found.chosen?.source, "chosen")
    }

    func testDoctorShowsPathsAndCountsButNoSecretsOrFileContents() throws {
        var e = env
        e["ANTHROPIC_API_KEY"] = "sk" + "-ant-api03-SECRETSECRETSECRET"; e["OPENAI_API_KEY"] = "sk" + "-proj-SECRETSECRETSECRET"; e["GITHUB_TOKEN"] = "gh" + "p_SECRETSECRETSECRET"
        let fs = windowsFS(["C:\\Users\\dan": [".codex/"], "C:\\Users\\dan\\.codex": ["auth.json", "sessions/"], "C:\\Users\\dan\\.codex\\sessions": ["rollout-1.jsonl"]])
        let report = DoctorReport.make(version: "9.9.9", environment: e, home: home, overrides: AgentOverrides(codexHome: "C:\\Users\\dan\\.codex"), fs: fs, windows: true, platform: "Windows", isRunnable: { _ in false })
        let text = report.text(), json = String(decoding: try JSONSerialization.data(withJSONObject: report.json()), as: UTF8.self)
        for output in [text, json] {
            XCTAssertFalse(output.contains("SECRET")); XCTAssertFalse(output.contains("auth.json"))
        }
        XCTAssertTrue(text.contains("Codex program: NOT FOUND"))
        XCTAssertTrue(text.contains("Codex data: ~\\.codex (chosen) · 1 log files"))
        XCTAssertTrue(text.contains("codex-home=~\\.codex"))
        XCTAssertFalse(text.contains("dan"), "the user name is not in copied diagnostics")
        XCTAssertTrue(report.warnings.isEmpty)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(object["platform"] as? String, "Windows")
        XCTAssertEqual(((object["codex"] as? [String: Any])?["data"] as? [String: Any])?["hasFiles"] as? Bool, true)
    }

    func testChosenFolderThatIsMissingOrEmptyGivesAWarning() {
        let fs = windowsFS(["C:\\Users\\dan": [], "F:\\empty": []])
        let missing = DoctorReport.make(version: "1", environment: env, home: home, overrides: AgentOverrides(codexHome: "Z:\\nope"), fs: fs, windows: true, platform: "Windows", isRunnable: { _ in false })
        XCTAssertEqual(missing.warnings.count, 1); XCTAssertTrue(missing.warnings[0].contains("does not exist"))
        XCTAssertTrue(missing.text().contains("WARNING"))
        let empty = DoctorReport.make(version: "1", environment: env, home: home, overrides: AgentOverrides(codexHome: "F:\\empty"), fs: fs, windows: true, platform: "Windows", isRunnable: { _ in false })
        XCTAssertEqual(empty.warnings.count, 1); XCTAssertTrue(empty.warnings[0].contains("none of"))
        let good = windowsFS(["D:\\codex": ["auth.json"]])
        XCTAssertTrue(DoctorReport.make(version: "1", environment: env, home: home, overrides: AgentOverrides(codexHome: "D:\\codex"), fs: good, windows: true, platform: "Windows", isRunnable: { _ in false }).warnings.isEmpty)
    }

    func testScannerSourcesFollowTheLocatedFolders() {
        let fs = windowsFS(["D:\\data": ["sessions/"], "D:\\data\\sessions": ["rollout-1.jsonl"]])
        let sources = AgentLogScanner.defaultSources(home: URL(fileURLWithPath: "/nonexistent-home"), overrides: AgentOverrides(codexHome: "D:\\data"), environment: [:], fs: fs)
        XCTAssertEqual(sources.first { $0.provider == "codex" }?.root.path.hasSuffix("sessions"), true)
        XCTAssertEqual(sources.map(\.provider), ["codex", "claude", "gemini", "grok"])
    }

    func testSettingsKeepOverridesAndTreatBlankAsAutomatic() throws {
        var settings = WidgetSettings()
        settings.agentOverrides = AgentOverrides(codexHome: " D:\\data ", codexPath: "", claudeHome: nil)
        XCTAssertEqual(settings.codexHome, "D:\\data"); XCTAssertNil(settings.codexPath)
        let again = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(again.agentOverrides, AgentOverrides(codexHome: "D:\\data"))
    }
}
