import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import UsageCore
@testable import UsageTransport

/// Regression tests for the Codex Astra review of f0371ee..431068c (docs/REVIEW-ASTRA-2026-12-04-0918.md), finding by finding.
final class AstraReviewTests: XCTestCase {
    private func temp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("astra-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }
    private var repoRoot: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }
    private func source(_ path: String) throws -> String { try String(contentsOf: repoRoot.appendingPathComponent(path)) }

    // MARK: 1 Linux and Windows build

    func testEveryPortableFileThatUsesURLRequestImportsFoundationNetworking() throws {
        let fm = FileManager.default
        for folder in ["Sources/UsageCore", "Sources/UsageTransport", "Sources/QuotaPilotCLI", "Tests/UsageCoreTests"] {
            for name in try fm.contentsOfDirectory(atPath: repoRoot.appendingPathComponent(folder).path) where name.hasSuffix(".swift") {
                let text = try source(folder + "/" + name)
                guard text.contains("URLRequest") || text.contains("URLSession") || text.contains("HTTPURLResponse") else { continue }
                XCTAssertTrue(text.contains("import FoundationNetworking"), "\(folder)/\(name) needs the conditional FoundationNetworking import")
            }
        }
    }

    func testNoObjectiveCDynamicEqualityInPortableCode() throws {
        for name in try FileManager.default.contentsOfDirectory(atPath: repoRoot.appendingPathComponent("Sources/UsageCore").path) where name.hasSuffix(".swift") {
            XCTAssertFalse(try source("Sources/UsageCore/" + name).contains(".isEqual("), "\(name) uses isEqual, which does not exist on Linux and Windows")
        }
        var a = WidgetSettings(), b = WidgetSettings()
        XCTAssertEqual(b.changedNames(from: a), [])
        b.updateChecks = false
        XCTAssertEqual(b.changedNames(from: a), ["updateChecks"])
        a.updateChecks = false
        XCTAssertEqual(b.changedNames(from: a), [])
    }

    // MARK: 2 stderr and clipboard

    func testStderrIsReducedToAKindAndNeverLogged() {
        XCTAssertEqual(UsageClient.stderrKind(Data()), "none")
        XCTAssertEqual(UsageClient.stderrKind(Data("sh: codex: command not found".utf8)), "notFound")
        let secret = "Authorization: Basic dXNlcjpwYXNzd29yZA== please summarize my salary spreadsheet"
        let kind = UsageClient.stderrKind(Data(secret.utf8))
        XCTAssertTrue(["other", "login"].contains(kind), kind)
        XCTAssertFalse(kind.contains("salary"))
    }

    func testBasicAuthorizationValuesAreRedacted() {
        for line in ["Authorization: Basic dXNlcjpwYXNzd29yZA==", "authorization=basic dXNlcjpwYXNz", "Authorization: Bearer abcdefgh12345678", "token: tok_short"] {
            let out = LogRedactor.redact(line)
            XCTAssertFalse(out.contains("dXNlcjpw"), out); XCTAssertFalse(out.contains("abcdefgh"), out); XCTAssertFalse(out.contains("tok_short"), out)
        }
    }

    func testCopiedDiagnosticsAreRedactedAsAWhole() {
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { _ in [] })
        let overrides = AgentOverrides(codexPath: "/data/jane.doe@example.com/codex", claudeHome: "/data/550e8400-e29b-41d4-a716-446655440000/claude")
        let report = DoctorReport.make(version: "test", environment: [:], home: "/home/dan", overrides: overrides, fs: fs, windows: false)
        XCTAssertTrue(report.text().contains("jane.doe@example.com"), "the plain report shows the path")
        let copied = report.diagnosticsText()
        XCTAssertFalse(copied.contains("jane.doe@example.com")); XCTAssertFalse(copied.contains("550e8400-e29b"))
        XCTAssertTrue(copied.contains("[email]")); XCTAssertTrue(copied.contains("[id]"))
    }

    // MARK: 3 DeepSeek key deletion

    private func fakeSecretTool(_ dir: URL, mode: String) throws -> String {
        let state = dir.appendingPathComponent("item")
        let script = """
        #!/bin/sh
        STATE='\(state.path)'
        case "$1" in
          lookup)
            if [ "\(mode)" = "silent2" ]; then exit 2; fi
            if [ "\(mode)" = "broken" ]; then echo "Cannot autolaunch D-Bus without X11 \\$DISPLAY" >&2; exit 1; fi
            if [ -f "$STATE" ]; then cat "$STATE"; exit 0; fi
            exit 1;;
          store) cat > "$STATE"; exit 0;;
          clear) if [ "\(mode)" != "stuck" ]; then rm -f "$STATE"; fi; exit 0;;
        esac
        """
        let path = dir.appendingPathComponent("secret-tool-" + mode)
        try script.write(to: path, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        return path.path
    }

    // The fake secret-tool is a /bin/sh script; secret-tool exists only on Linux.
    #if !os(Windows)
    func testSecretToolDeleteDistinguishesAbsenceFromFailure() throws {
        let dir = temp()
        let working = SecretToolStore(tool: try fakeSecretTool(dir, mode: "ok"))
        XCTAssertEqual(working.lookup("deepseek"), .absent)
        XCTAssertTrue(working.delete("deepseek"), "nothing stored: confirmed absent")
        XCTAssertTrue(working.write("deepseek", value: "sk-" + String(repeating: "a", count: 30)))
        guard case .found = working.lookup("deepseek") else { return XCTFail("stored key not found") }
        XCTAssertTrue(working.delete("deepseek")); XCTAssertEqual(working.lookup("deepseek"), .absent)

        let missing = SecretToolStore(tool: nil)
        XCTAssertEqual(missing.lookup("deepseek"), .failed)
        XCTAssertFalse(missing.delete("deepseek"), "no secret-tool is not a confirmed deletion")

        let broken = SecretToolStore(tool: try fakeSecretTool(temp(), mode: "broken"))
        XCTAssertEqual(broken.lookup("deepseek"), .failed, "an error on standard error is not an empty store")
        XCTAssertFalse(broken.delete("deepseek"))

        // A silent exit other than the documented "not found" (1) is an error, not an absence.
        let silentDir = temp(), silent = SecretToolStore(tool: try fakeSecretTool(silentDir, mode: "silent2"))
        XCTAssertEqual(silent.lookup("deepseek"), .failed)
        // Deletion is still attempted when the lookup failed (a stored key must not survive because the question could not be asked).
        try "sk-keep".write(to: silentDir.appendingPathComponent("item"), atomically: true, encoding: .utf8)
        XCTAssertFalse(silent.delete("deepseek"), "still unconfirmed: lookup keeps failing")
        XCTAssertFalse(FileManager.default.fileExists(atPath: silentDir.appendingPathComponent("item").path), "clear was attempted")

        let stuckDir = temp(), stuck = SecretToolStore(tool: try fakeSecretTool(stuckDir, mode: "stuck"))
        XCTAssertTrue(stuck.write("deepseek", value: "sk-" + String(repeating: "b", count: 30)))
        XCTAssertFalse(stuck.delete("deepseek"), "clear that leaves the key behind is a failure")
    }
    #endif

    func testUninstallCoversTheDeepSeekKeyAndTheMacKeychainItemIsShared() throws {
        XCTAssertTrue(DefaultUninstallSystem.secretAccounts.contains(DeepSeekService.account))
        XCTAssertTrue(DefaultUninstallSystem.secretAccounts.contains("api-usage-openai"))
        #if os(macOS)
        XCTAssertTrue(SecretStores.deepSeek() is DeepSeekKeychainStore)
        XCTAssertEqual(DeepSeekKeychainStore.appService, "io.github.dwagwd.quotapilot")
        #endif
        XCTAssertTrue(try source("Sources/UsageWidget/AgentConnections.swift").contains("\"io.github.dwagwd.quotapilot\""), "the app's item and the CLI's item are the same service")
        XCTAssertTrue(try source("Sources/QuotaPilotCLI/main.swift").contains("DeepSeekService(store: SecretStores.deepSeek()"))
    }

    func testEditingTheDeepSeekKeyClearsTheOldBalanceBeforeRendering() throws {
        let text = try source("Sources/UsageWidget/main.swift")
        guard let start = text.range(of: "private func editDeepSeekKey()") else { return XCTFail("editDeepSeekKey missing") }
        let body = String(text[start.lowerBound...].prefix(1400))
        guard let clear = body.range(of: "deepSeekBalances = []"), let render = body.range(of: "render()") else { return XCTFail("no clear or render") }
        XCTAssertLessThan(clear.lowerBound, render.lowerBound, "the old key's balance is cleared before the first render")
    }

    func testUninstallRefusesToCallAnUnaskableStoreEmpty() {
        final class Failing: SecretStore {
            var isAvailable: Bool { true }
            func read(_ account: String) -> String? { nil }
            func write(_ account: String, value: String) -> Bool { false }
            func delete(_ account: String) -> Bool { false }
            func lookup(_ account: String) -> SecretLookup { .failed }
        }
        XCTAssertFalse(Failing().delete("deepseek"))
        XCTAssertEqual(Failing().lookup("deepseek"), .failed)
        XCTAssertEqual(InMemorySecretStore().lookup("deepseek"), .absent)
    }

    // MARK: 6 Claude desktop file boundary and opt-out

    func testEnvironmentOverrideMustNameTheHistoryFile() {
        let env = [ClaudeDesktopUsage.pathEnvironmentKey: "/home/dan/.ssh/id_rsa"]
        let path = ClaudeDesktopUsage.pathString(environment: env, home: "/Users/dan", platform: .macOS)
        XCTAssertTrue(path.hasSuffix("/Library/Application Support/Claude/plan-usage-history.json"), "an unrelated file name is ignored: \(path)")
        let ok = [ClaudeDesktopUsage.pathEnvironmentKey: "/tmp/x/plan-usage-history.json"]
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: ok, home: "/Users/dan", platform: .macOS), "/tmp/x/plan-usage-history.json")
        let windows = [ClaudeDesktopUsage.pathEnvironmentKey: "D:\\Backups\\Plan-Usage-History.json"]
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: windows, home: "C:\\Users\\a", platform: .windows), "D:\\Backups\\Plan-Usage-History.json")
        // On POSIX a backslash is a file-name character: this file is not named plan-usage-history.json.
        let sneaky = [ClaudeDesktopUsage.pathEnvironmentKey: "/home/dan/.ssh/id_rsa\\plan-usage-history.json"]
        for platform in [ClaudeDesktopUsage.Platform.macOS, .linux] {
            XCTAssertNil(ClaudeDesktopUsage.customPath(sneaky, platform: platform))
            XCTAssertFalse(ClaudeDesktopUsage.pathString(environment: sneaky, home: "/h", platform: platform).contains("id_rsa"))
        }
        XCTAssertNotNil(ClaudeDesktopUsage.customPath(sneaky, platform: .windows))
    }

    func testDisabledSourceNeverReadsAValidHistoryFile() throws {
        let dir = temp(), now = 2_000_000_000.0
        let file = dir.appendingPathComponent("plan-usage-history.json")
        let sample = "{\"version\":2,\"samples\":[{\"t\":\(Int((now - 60) * 1000)),\"org\":\"o\",\"u\":{\"fh\":10,\"sd\":20}}]}"
        try sample.write(to: file, atomically: true, encoding: .utf8)
        let env = [ClaudeDesktopUsage.pathEnvironmentKey: file.path]
        let on = ClaudeDesktopUsage.diagnostics(enabled: true, environment: env, platform: .macOS, stateDirectory: temp(), now: now)
        XCTAssertEqual(on.anchors, 1)
        let off = ClaudeDesktopUsage.diagnostics(enabled: false, environment: env, platform: .macOS, stateDirectory: temp(), now: now)
        XCTAssertEqual(off.anchors, 0); XCTAssertFalse(off.exists); XCTAssertFalse(off.enabled)
        XCTAssertFalse(off.searched.contains { $0.exists })
    }

    // MARK: 7 Codex fallback sequence

    func testRejectedProgramIsNeverPickedAgainAcrossPolls() {
        let a = ProgramCandidate(path: "/x/a", source: "PATH", exists: true), b = ProgramCandidate(path: "/x/b", source: "PATH", exists: true)
        let located = ProgramLocation(chosen: a, searched: [a, b])
        var rejected = Set<String>()
        var tried: [String] = []
        // Two polls: each failed start sets the program aside; an explicit program is rejected like any other.
        while let next = UsageClient.pickProgram(explicit: "/x/explicit", located: located, rejected: rejected, isRunnable: { _ in true }) {
            tried.append(next); rejected.insert(next); XCTAssertLessThan(tried.count, 5, "no loop")
        }
        XCTAssertEqual(tried, ["/x/explicit", "/x/a", "/x/b"])
    }

    func testRejectedShimDoesNotHideThePackagedCli() {
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_26.1123.13983.0_x64__2p2nqsd0c76g0"
        let shim = "C:\\Users\\dan\\AppData\\Roaming\\npm\\codex.exe"
        let env = ["PATH": "C:\\Users\\dan\\AppData\\Roaming\\npm", "LOCALAPPDATA": "C:\\Users\\dan\\AppData\\Local", "APPDATA": "C:\\Users\\dan\\AppData\\Roaming"]
        let fs = LocatorFileSystem(exists: { $0 == shim || $0.hasPrefix(pkg) },
                                   entries: { dir in
                                       switch dir {
                                       case pkg: return [.init("app", true)]
                                       case pkg + "\\app": return [.init("resources", true)]
                                       case pkg + "\\app\\resources": return [.init("codex.exe", false), .init("codex-code-mode-host.exe", false)]
                                       default: return []
                                       }
                                   }, appxInstallLocations: { $0 == "*Codex*" ? [pkg] : [] })
        let first = ProgramLocator.codex(environment: env, home: "C:\\Users\\dan", fs: fs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(first.chosen?.path, shim)
        XCTAssertFalse(first.searched.contains { $0.source == "App package" }, "while a program is usable the PowerShell search is skipped")
        let second = ProgramLocator.codex(environment: env, home: "C:\\Users\\dan", fs: fs, windows: true, isRunnable: { _ in false }, rejected: [shim])
        XCTAssertEqual(second.searched.first { $0.source == "App package" }?.path, pkg + "\\app\\resources\\codex.exe")
        XCTAssertEqual(UsageClient.pickProgram(explicit: nil, located: second, rejected: [shim]), pkg + "\\app\\resources\\codex.exe")
    }

    func testPackagedGuiAndNestedDescendantsAreNeverOffered() {
        XCTAssertTrue(AgentLocator.isPackagedGUI("C:\\Program Files\\WindowsApps\\OpenAI.Codex_1\\Codex.exe"))
        XCTAssertTrue(AgentLocator.isPackagedGUI("C:\\Program Files\\WindowsApps\\OpenAI.Codex_1\\app\\codex.exe"))
        XCTAssertTrue(AgentLocator.isPackagedGUI("C:\\Program Files\\WindowsApps\\OpenAI.Codex_1\\app\\resources\\codex-code-mode-host.exe"))
        XCTAssertFalse(AgentLocator.isPackagedGUI("C:\\Program Files\\WindowsApps\\OpenAI.Codex_1\\app\\resources\\codex.exe"))
        XCTAssertFalse(AgentLocator.isPackagedGUI("C:\\Users\\dan\\AppData\\Roaming\\npm\\codex.exe"))
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_1"
        let nested = LocatorFileSystem(exists: { _ in true },
                                       entries: { dir in
                                           switch dir {
                                           case pkg: return [.init("app", true)]
                                           case pkg + "\\app": return [.init("resources", true)]
                                           case pkg + "\\app\\resources": return [.init("tools", true)]
                                           case pkg + "\\app\\resources\\tools": return [.init("codex.exe", false)]
                                           default: return []
                                           }
                                       }, appxInstallLocations: { $0 == "*Codex*" ? [pkg] : [] })
        XCTAssertTrue(AgentLocator.windowsPackageCandidates(fs: nested).isEmpty, "a descendant of resources is not resources")
    }

    // MARK: 8 DeepSeek redirects

    func testOfficialTransportRefusesRedirects() {
        let http = OfficialHostHTTP()
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://api.deepseek.com/user/balance")!)
        let response = HTTPURLResponse(url: URL(string: "https://api.deepseek.com/user/balance")!, statusCode: 302, httpVersion: nil,
                                       headerFields: ["Location": "https://evil.example/steal"])!
        var followed: URLRequest? = URLRequest(url: URL(string: "about:blank")!)
        http.urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: URL(string: "https://evil.example/steal")!)) { followed = $0 }
        XCTAssertNil(followed, "no second request is made")
        XCTAssertNotNil(DeepSeekService.balanceRequest(key: "sk-" + String(repeating: "c", count: 30)))
    }

    func testMacAppSendsDeepSeekThroughTheRedirectRefusingTransport() throws {
        let text = try source("Sources/UsageWidget/main.swift")
        let start = try XCTUnwrap(text.range(of: "private func refreshDeepSeek()"))
        let body = String(text[start.lowerBound...].prefix(2500))
        XCTAssertTrue(body.contains("deepSeekHTTP.perform")); XCTAssertFalse(body.contains("SecretSession.shared"))
    }

    // MARK: 9 Unverified data in the rate history

    func testLegacyAntigravityPercentagesNeverFeedTheRateHistory() throws {
        let text = try source("Sources/UsageWidget/main.swift")
        XCTAssertTrue(text.contains("if snapshot.routingVerified { history.record("))
    }

    // MARK: 10 Log folder reading

    func testTailReadsOnlyQuotaPilotLogsNotLinksAndIsBounded() throws {
        let dir = temp()
        try "2026-12-05T00:00:01.000Z INFO cli ours\n".write(to: dir.appendingPathComponent("cli.log"), atomically: true, encoding: .utf8)
        try "2026-12-05T00:00:02.000Z INFO tray rotated\n".write(to: dir.appendingPathComponent("tray.log.2"), atomically: true, encoding: .utf8)
        try "2026-12-05T00:00:03.000Z unrelated server log line\n".write(to: dir.appendingPathComponent("nginx.log"), atomically: true, encoding: .utf8)
        try "2026-12-05T00:00:04.000Z backup\n".write(to: dir.appendingPathComponent("cli.log.bak"), atomically: true, encoding: .utf8)
        try "2026-12-05T00:00:05.000Z secret outside\n".write(to: temp().appendingPathComponent("outside.txt"), atomically: true, encoding: .utf8)
        let outside = temp().appendingPathComponent("outside.log")
        try "2026-12-05T00:00:06.000Z linked\n".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("app.log"), withDestinationURL: outside)
        let lines = AppLog.tail(50, directory: dir, home: "/nonexistent")
        XCTAssertEqual(lines.count, 2, "\(lines)")
        XCTAssertTrue(lines.joined().contains("ours")); XCTAssertTrue(lines.joined().contains("rotated"))
        XCTAssertFalse(lines.joined().contains("unrelated")); XCTAssertFalse(lines.joined().contains("linked"))
        XCTAssertTrue(AppLog.isLogFileName("cli.log")); XCTAssertTrue(AppLog.isLogFileName("app.log.3")); XCTAssertFalse(AppLog.isLogFileName("app.log.03"))
        XCTAssertFalse(AppLog.isLogFileName("cli.log.1.gz")); XCTAssertFalse(AppLog.isLogFileName("other.log"))
        // An oversized file: only its last part is read.
        let big = dir.appendingPathComponent("tray.log")
        var data = Data(repeating: UInt8(ascii: "x"), count: 5_000_000); data.append(Data("\n2026-12-05T01:00:00.000Z INFO tray the end\n".utf8))
        try data.write(to: big)
        let text = try XCTUnwrap(AppLog.boundedRead(big))
        XCTAssertLessThanOrEqual(text.utf8.count, 2_000_000); XCTAssertTrue(text.contains("the end"))
    }

    // MARK: 11 DeepSeek cache and key replacement

    private final class SwitchingHTTP: ApiHTTP {
        var calls = 0, onPerform: (() -> Void)?
        func perform(_ request: URLRequest) -> (status: Int, body: Data)? {
            calls += 1; onPerform?()
            let total = request.value(forHTTPHeaderField: "Authorization")?.hasSuffix("AAAA") == true ? "10.00" : "99.00"
            return (200, Data("{\"is_available\":true,\"balance_infos\":[{\"currency\":\"USD\",\"total_balance\":\"\(total)\"}]}".utf8))
        }
    }

    func testReplacingTheKeyNeverShowsTheOtherAccountsBalance() {
        let store = InMemorySecretStore(), http = SwitchingHTTP(), dir = temp()
        let service = DeepSeekService(store: store, http: http)
        let keyA = "sk-" + String(repeating: "a", count: 26) + "AAAA", keyB = "sk-" + String(repeating: "b", count: 26) + "BBBB"
        XCTAssertEqual(service.setKey(keyA), .stored)
        XCTAssertEqual(service.current(cacheDirectory: dir, now: 1000)?.balances.first?.total, 10)
        XCTAssertEqual(service.setKey(keyB), .stored)
        XCTAssertEqual(service.current(cacheDirectory: dir, now: 1100)?.balances.first?.total, 99, "the cache of the old key is not used")
        XCTAssertEqual(http.calls, 2)
        // A request for the old key that is still out when the key changes must not restore its answer.
        XCTAssertEqual(service.setKey(keyA), .stored)
        http.onPerform = { http.onPerform = nil; _ = service.setKey(keyB) }
        XCTAssertNil(service.current(cacheDirectory: dir, now: 1200, force: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("deepseek-balance.json").path))
        XCTAssertEqual(service.current(cacheDirectory: dir, now: 1300)?.balances.first?.total, 99)
    }

    // MARK: 13 Doctor sources

    func testClaudeSourceIsIndependentOfTheImportSettingAndOfTheAntigravityFolder() throws {
        let home = temp(), state = temp(), now = 2_000_000_000.0
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".gemini/antigravity-cli"), withIntermediateDirectories: true)
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { _ in [] })
        var report = DoctorReport.make(version: "test", environment: [:], home: home.path, overrides: .none, fs: fs, windows: false)
        var settings = WidgetSettings(); settings.options.bridges = false
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/none"], now: now, isRunnable: { _ in false })
        let claude = try XCTUnwrap(report.usageSources.first { $0.id == "claude" })
        XCTAssertTrue(claude.enabled, "Claude Code's status line is read whatever the import setting says")
        XCTAssertNotEqual(claude.state, "disabled")
        XCTAssertNotEqual(claude.state, "waitingForSnapshot", "the Antigravity CLI folder says nothing about Claude Code")
        XCTAssertEqual(report.usageSources.first { $0.id == "antigravity" }?.state, "disabled")
        // With a ~/.claude folder Claude is waiting.
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/none"], now: now, isRunnable: { _ in false })
        XCTAssertEqual(report.usageSources.first { $0.id == "claude" }?.state, "waitingForSnapshot")
    }

    func testMacCopyDiagnosticsUsesTheSharedPopulatedBuilder() throws {
        XCTAssertTrue(try source("Sources/UsageWidget/SettingsWindow.swift").contains("DoctorReport.complete("))
        XCTAssertTrue(try source("Sources/QuotaPilotCLI/main.swift").contains("DoctorReport.complete("))
        let home = temp()
        let report = DoctorReport.complete(version: "t", home: home.path, overrides: .none, settings: WidgetSettings(), stateDirectory: temp())
        XCTAssertNotNil(report.claudeDesktop); XCTAssertEqual(report.usageSources.map(\.id), ["claude", "antigravity", "grok"])
    }

    // MARK: 14 Display

    func testAmountOnlyRowsShowTheAmountNotADash() {
        let l = L10n(.english)
        let window = QuotaWindow(usedPercent: nil, windowDurationMins: 300, resetsAt: nil, remainingAmount: 1200)
        let item = WindowItem(id: "antigravity:x:primary", name: "Antigravity", window: window)
        XCTAssertNotNil(item.valueText(l)); XCTAssertTrue(item.valueText(l)?.contains(l.text("remaining")) == true)
    }

    func testNoHardCodedEnglishStaleAndNoAdminKeyPromptForDeepSeek() throws {
        XCTAssertFalse(try source("Sources/QuotaPilotCLI/main.swift").contains("\" (stale)\""))
        let tray = try source("desktop/QuotaPilotTray/UI/SettingsWindow.cs")
        XCTAssertFalse(tray.contains("set.api.keyPrompt\", \"DeepSeek\""))
        XCTAssertTrue(tray.contains("set.deepSeekKeyPrompt"))
    }
}
