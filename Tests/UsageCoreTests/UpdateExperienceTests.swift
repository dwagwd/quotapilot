import XCTest
@testable import UsageCore

/// Settings → General: release notes, "Install updates automatically", "Updated to", "Report a problem". The C# tray has the same cases
/// (UpdateExperienceTests.cs); keep the two lists identical.
final class UpdateExperienceTests: XCTestCase {
    // MARK: Release notes (identical cases in C#)

    func testNotesSummaryCases() {
        XCTAssertNil(ReleaseNotes.summary(nil))
        XCTAssertNil(ReleaseNotes.summary(""))
        XCTAssertNil(ReleaseNotes.summary("   \n\n"))
        XCTAssertNil(ReleaseNotes.summary("<!-- x -->\n<br>"))
        XCTAssertEqual(ReleaseNotes.summary("## What's new\n- Fast **update**\n- `config auto-update`\n"), "What's new\n• Fast update\n• config auto-update")
        XCTAssertEqual(ReleaseNotes.summary("See [the page](https://example.com/x) now ![img](a.png)<!-- hidden -->\r\nLine <b>two</b>"), "See the page now\nLine two")
        XCTAssertEqual(ReleaseNotes.summary("## 更新內容\n* 新增自動更新\n+ 修正下載"), "更新內容\n• 新增自動更新\n• 修正下載")
        XCTAssertEqual(ReleaseNotes.summary("abc\u{202E}def"), "abcdef", "bidi overrides are removed")
        XCTAssertEqual(ReleaseNotes.summary("a\u{200B}b"), "ab", "zero-width marks are removed")
        XCTAssertEqual(ReleaseNotes.summary("keep <!-- unterminated"), "keep")
        XCTAssertEqual(ReleaseNotes.summary("👨‍👩‍👧"), "👨‍👩‍👧", "the joiner stays")
    }

    func testNotesSummaryCutsOnWholeCharactersEvenForEmoji() {
        XCTAssertEqual(ReleaseNotes.summary(String(repeating: "a", count: 599) + "👍👍"), String(repeating: "a", count: 599) + "👍…")
    }

    func testNotesSummaryKeepsEightLines() {
        let body = (1...12).map { "line\($0)" }.joined(separator: "\n")
        XCTAssertEqual(ReleaseNotes.summary(body), (1...8).map { "line\($0)" }.joined(separator: "\n") + "…")
    }

    func testNotesSummaryCutsAtAWordBoundary() {
        let body = String(repeating: "abcde ", count: 200)
        XCTAssertEqual(ReleaseNotes.summary(body), String(repeating: "abcde ", count: 99) + "abcde…")
    }

    func testFeedCarriesTheSummaryOfTheBody() throws {
        let release: [String: Any] = ["tag_name": "v0.9.19", "prerelease": false, "draft": false, "body": "## Notes\n- one",
                                      "html_url": "https://github.com/dwagwd/quotapilot/releases/tag/v0.9.19", "assets": []]
        let data = try JSONSerialization.data(withJSONObject: [release])
        XCTAssertEqual(ReleaseFeed.parse(data).first?.notes, "Notes\n• one")
    }

    // MARK: Automatic install (identical table in C#)

    func testAutoUpdateDecisionTable() {
        func d(_ enabled: Bool, _ newer: Bool, _ kind: InstallKind, idle: Bool = true, failed: Bool = false, checks: Bool = true, pre: Bool = false) -> AutoUpdate.Decision {
            AutoUpdate.decide(enabled: enabled, updateChecks: checks, newerAvailable: newer, kind: kind, idle: idle, failedBefore: failed, prerelease: pre)
        }
        XCTAssertEqual(d(false, true, .windowsInstaller), .skip, "off by default: nothing happens")
        XCTAssertEqual(d(true, false, .windowsInstaller), .skip, "nothing newer")
        XCTAssertEqual(d(true, true, .windowsInstaller), .install)
        XCTAssertEqual(d(true, true, .windowsInstaller, idle: false), .skip, "not idle: asked again at the next check")
        XCTAssertEqual(d(true, true, .windowsInstaller, failed: true), .notifyOnly, "a failed or partial attempt is not repeated unasked")
        XCTAssertEqual(d(true, true, .windowsInstaller, checks: false), .skip, "update checks off: nothing is downloaded either")
        XCTAssertEqual(d(true, true, .windowsInstaller, pre: true), .notifyOnly, "a pre-release is only announced")
        XCTAssertEqual(d(true, true, .linux, checks: false), .skip)
        for kind in [InstallKind.windowsZip, .homebrew, .macApp, .linux, .unknown] {
            XCTAssertEqual(d(true, true, kind), .notifyOnly, "\(kind) only notifies")
            XCTAssertEqual(d(true, true, kind, idle: false), .notifyOnly)
        }
    }

    func testAutoUpdateIsOffByDefaultAndStored() throws {
        XCTAssertFalse(WidgetSettings().autoUpdateEnabled)
        var settings = WidgetSettings(); settings.autoUpdateEnabled = true
        let back = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(back.autoUpdateEnabled)
        // A settings file from before the option existed.
        let old = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(WidgetSettings()))
        XCTAssertFalse(old.autoUpdateEnabled)
    }

    /// QUOTAPILOT_HOME moves the state folder, so a test or a trial can never write the real user's files.
    func testStateDirectoryFollowsQuotapilotHome() {
        let other = URL(fileURLWithPath: "/tmp/qp-isolated-home", isDirectory: true)
        let real = URL(fileURLWithPath: "/Users/someone", isDirectory: true)
        let env = ["QUOTAPILOT_HOME": other.path, "XDG_STATE_HOME": "/should/not/be/used", "LOCALAPPDATA": "/should/not/be/used"]
        let isolated = Portable.stateDirectory(environment: env, home: real)
        XCTAssertTrue(isolated.path.hasPrefix(other.path), isolated.path)
        XCTAssertFalse(isolated.path.contains("/Users/someone"))
        XCTAssertFalse(isolated.path.contains("should/not"))
        XCTAssertEqual(Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": ""], home: real), Portable.stateDirectory(environment: [:], home: real))
        XCTAssertEqual(AppLog.directory(environment: env, home: real).deletingLastPathComponent(), isolated)
    }

    /// Regression: `quotapilot config ...` with QUOTAPILOT_HOME wrote cli-config.json (and the app's preferences) of the real user.
    func testConfigCommandNeverTouchesTheRealFiles() throws {
        let cli = Bundle(for: UpdateExperienceTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: cli.path), "the CLI is not built next to the tests")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-iso-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let realConfig = Portable.stateDirectory(environment: [:]).appendingPathComponent("cli-config.json")
        let before = try? Data(contentsOf: realConfig)
        // The original bug also wrote the app's preferences: read them before and after, never modify them.
        func storedCodexHome() -> String? {
            UserDefaults(suiteName: "io.github.dwagwd.quotapilot")?.data(forKey: "settings")
                .flatMap { try? JSONDecoder().decode(WidgetSettings.self, from: $0) }?.codexHome
        }
        let codexHomeBefore = storedCodexHome()
        let process = Process(); process.executableURL = cli; process.arguments = ["config", "auto-update", "on"]
        var env = ProcessInfo.processInfo.environment; env["QUOTAPILOT_HOME"] = home.path; process.environment = env
        process.standardOutput = Pipe(); process.standardError = Pipe()
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(try? Data(contentsOf: realConfig), before, "the real cli-config.json must not change")
        UserDefaults(suiteName: "io.github.dwagwd.quotapilot")?.synchronize()
        // Only this value is compared (the running app may save its own preferences meanwhile): the test's folder never reaches them.
        XCTAssertEqual(storedCodexHome(), codexHomeBefore, "the app's preferences must not change")
        XCTAssertFalse(storedCodexHome()?.hasPrefix(home.path) ?? false)
        let written = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": home.path], home: home).appendingPathComponent("cli-config.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: written.path), "the isolated home receives the file")
        XCTAssertTrue(written.path.hasPrefix(home.path))
    }

    func testConfigAutoUpdateCommand() throws {
        let cli = Bundle(for: UpdateExperienceTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: cli.path), "the CLI is not built next to the tests")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-auto-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func run(_ args: [String]) throws -> (Int32, String) {
            let process = Process(); process.executableURL = cli; process.arguments = args
            var env = ProcessInfo.processInfo.environment; env["QUOTAPILOT_HOME"] = home.path; process.environment = env
            let out = Pipe(); process.standardOutput = out; process.standardError = Pipe()
            try process.run(); process.waitUntilExit()
            return (process.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        XCTAssertTrue(try run(["config"]).1.contains("auto-update: off"), "off by default")
        let on = try run(["config", "auto-update", "on"]); XCTAssertEqual(on.0, 0); XCTAssertTrue(on.1.contains("auto-update = on"))
        XCTAssertTrue(try run(["config"]).1.contains("auto-update: on"))
        XCTAssertEqual(try run(["config", "auto-update", "off"]).0, 0)
        XCTAssertTrue(try run(["config"]).1.contains("auto-update: off"))
        XCTAssertEqual(try run(["config", "auto-update", "maybe"]).0, 2)
        // "doctor --diagnostics" redacts the whole report: an e-mail address inside a path never reaches the clipboard or a public issue.
        let odd = home.appendingPathComponent("john.doe@example.com/.codex").path
        try FileManager.default.createDirectory(atPath: odd, withIntermediateDirectories: true)
        XCTAssertEqual(try run(["config", "codex-home", odd]).0, 0)
        XCTAssertFalse(try run(["doctor", "--diagnostics"]).1.contains("john.doe@example.com"))
    }

    // MARK: Updated to

    func testUpdatedNotice() {
        XCTAssertNil(UpdatedNotice.check(previous: nil, current: "0.9.19"), "first run")
        XCTAssertNil(UpdatedNotice.check(previous: "", current: "0.9.19"))
        XCTAssertEqual(UpdatedNotice.check(previous: "0.9.18", current: "0.9.19"), "0.9.19")
        XCTAssertNil(UpdatedNotice.check(previous: "0.9.19", current: "0.9.19"))
        XCTAssertNil(UpdatedNotice.check(previous: "0.9.19", current: "0.9.18"), "a downgrade is not an update")
        XCTAssertNil(UpdatedNotice.check(previous: "0.9.18", current: "0.0.0"), "a development build says nothing")
        XCTAssertEqual(UpdatedNotice.check(previous: "0.9.18", current: "0.9.19-rc.1"), "0.9.19-rc.1")
    }

    // MARK: Report a problem

    func testReportAddressIsTheBugFormWithoutPersonalData() throws {
        let url = ReportProblem.issueURL
        XCTAssertEqual(url.scheme, "https"); XCTAssertEqual(url.host, "github.com")
        XCTAssertEqual(url.path, "/dwagwd/quotapilot/issues/new")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.map(\.name), ["template"]); XCTAssertEqual(items.first?.value, "bug_report.yml")
        XCTAssertNil(url.user); XCTAssertNil(url.fragment)
        let user = NSUserName()
        XCTAssertFalse(url.absoluteString.contains(user)); XCTAssertFalse(url.absoluteString.contains(NSHomeDirectory()))
        // The form the address names exists in the repository.
        let form = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".github/ISSUE_TEMPLATE/bug_report.yml")
        XCTAssertTrue(FileManager.default.fileExists(atPath: form.path))
    }

    // MARK: Strings

    func testNewStringsExistInAllTenLanguages() {
        let keys = ["upd.auto", "upd.autoHelp", "upd.autoNotify", "upd.notes", "upd.progress", "upd.cancel", "upd.cancelled", "upd.restarting",
                    "upd.retry", "upd.autoHelpNotifyOnly", "upd.autoLabelNotify", "upd.autoFailedNotify", "report.button", "report.help", "report.copied", "report.failed", "updatedTo", "updatedBody"]
        for code in ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"] {
            let l = L10n(WidgetLanguage(rawValue: code)!)
            for key in keys { XCTAssertNotEqual(l.text(key), key, "\(key) is missing in \(code)") }
            XCTAssertTrue(l.text("upd.progress").contains("%@"), "\(code) upd.progress keeps its placeholder")
        }
    }
}
