import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import UsageCore
import UsageTransport

/// Built at run time so the source holds no key-shaped text (scripts/check-release.py scans for it).
private let fakeKey = "sk" + "-0123456789abcdef0123456789abcdef"

private final class FakeHTTP: ApiHTTP {
    var status = 200, body = Data(), seen: [URLRequest] = []
    func perform(_ request: URLRequest) -> (status: Int, body: Data)? { seen.append(request); return (status, body) }
}

final class TrayParityTests: XCTestCase {
    private func temp() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("parity-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); addTeardownBlock { try? FileManager.default.removeItem(at: d) }; return d
    }

    // MARK: DeepSeek

    func testDeepSeekKeyStaysInTheSecretStoreAndOnlyTheMaskLeaves() throws {
        let store = InMemorySecretStore(), http = FakeHTTP()
        let service = DeepSeekService(store: store, http: http)
        XCTAssertEqual(service.setKey("short"), .invalid)
        XCTAssertEqual(service.setKey(fakeKey), .stored)
        XCTAssertEqual(service.maskedKey, "••••cdef")
        let object = DeepSeekService.jsonObject(nil, store: store)
        let text = String(data: try JSONSerialization.data(withJSONObject: object), encoding: .utf8)!
        XCTAssertFalse(text.contains("0123456789abcdef0123")); XCTAssertTrue(text.contains("cdef"))
        XCTAssertEqual(DeepSeekService(store: InMemorySecretStore(available: false), http: http).setKey(fakeKey), .storeUnavailable)
        XCTAssertTrue(service.deleteKey()); XCTAssertFalse(service.hasKey)
    }

    func testDeepSeekBalanceUsesOnlyTheOfficialEndpointAndCachesTenMinutes() throws {
        let store = InMemorySecretStore(), http = FakeHTTP(), dir = temp()
        http.body = Data(#"{"is_available":true,"balance_infos":[{"currency":"USD","total_balance":"12.50","granted_balance":"0","topped_up_balance":"12.50"}]}"#.utf8)
        let service = DeepSeekService(store: store, http: http)
        XCTAssertNil(service.current(cacheDirectory: dir), "no key, no request")
        _ = service.setKey(fakeKey)
        let first = service.current(cacheDirectory: dir, now: 1000)
        XCTAssertEqual(first?.balances, [.init(currency: "USD", total: 12.5)])
        XCTAssertEqual(http.seen.count, 1)
        XCTAssertEqual(http.seen[0].url?.absoluteString, "https://api.deepseek.com/user/balance")
        XCTAssertEqual(http.seen[0].value(forHTTPHeaderField: "Authorization"), "Bearer " + fakeKey)
        _ = service.current(cacheDirectory: dir, now: 1300); XCTAssertEqual(http.seen.count, 1, "cached")
        _ = service.current(cacheDirectory: dir, now: 1700); XCTAssertEqual(http.seen.count, 2, "older than ten minutes")
        // The cache holds numbers only.
        let cached = try String(contentsOf: dir.appendingPathComponent("deepseek-balance.json"))
        XCTAssertFalse(cached.contains("sk-0123"))
        // Deleting the key removes the cached balance.
        _ = service.deleteKey(); XCTAssertNil(service.current(cacheDirectory: dir))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("deepseek-balance.json").path))
    }

    func testDeepSeekErrorsAreCodesNotBodies() {
        let store = InMemorySecretStore(), http = FakeHTTP()
        _ = DeepSeekService(store: store, http: http).setKey(fakeKey)
        http.status = 401; http.body = Data(("bad key " + fakeKey).utf8)
        XCTAssertEqual(DeepSeekService(store: store, http: http).fetch(now: 5)?.error, "keyRejected")
        http.status = 503; XCTAssertEqual(DeepSeekService(store: store, http: http).fetch(now: 5)?.error, "network")
        http.status = 200; http.body = Data("not json".utf8); XCTAssertEqual(DeepSeekService(store: store, http: http).fetch(now: 5)?.error, "other")
    }

    // MARK: Antigravity bridge snapshots

    func testAntigravityBridgeSnapshotFeedsWindowsAndStaleOnesAreDropped() throws {
        let dir = temp(), now = 2_000_000_000.0
        func write(_ reset: Double?, at updated: Double) throws {
            let reset = reset.map { String(Int($0)) } ?? "null"
            let json = """
            {"provider":"antigravity","account":"abc","updatedAt":\(updated),"limits":{"rateLimitsByLimitId":{"antigravity:main":{"limitName":"Antigravity","primary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":\(reset)}}}}}
            """
            try json.write(to: dir.appendingPathComponent("antigravity.json"), atomically: true, encoding: .utf8)
        }
        try write(now + 3600, at: now - 60)
        let live = BridgeSnapshots.windows(directory: dir, now: now)
        XCTAssertEqual(live.map(\.provider), ["antigravity"])
        XCTAssertTrue(live[0].windows.allSatisfy { $0.id.hasPrefix("antigravity:") })
        try write(now - 10, at: now - 60)
        XCTAssertTrue(BridgeSnapshots.windows(directory: dir, now: now).isEmpty, "a window past its reset is unknown")
        try write(nil, at: now - 7 * 3600)
        XCTAssertTrue(BridgeSnapshots.windows(directory: dir, now: now).isEmpty, "an undated window older than six hours is unknown")
        XCTAssertNil(BridgeSnapshots.latest(provider: "claude", directory: dir, now: now), "Claude has its own reader")
    }

    func testProviderDiagnosticsDistinguishNoSnapshotLegacyCountsAndStale() throws {
        let home = temp(), state = temp(), now = 2_000_000_000.0
        let snapshots = state.appendingPathComponent("providers", isDirectory: true)
        try FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let settingsFile = snapshots.appendingPathComponent("antigravity.json")
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { _ in [] })
        var report = DoctorReport.make(version: "test", environment: [:], home: home.path, overrides: .none, fs: fs, windows: false)
        var settings = WidgetSettings()
        settings.options.bridges = true

        func diagnostic(now: Double) -> DoctorReport.UsageSourceCheck? {
            report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/tools"], now: now,
                                       isRunnable: { path in
                                           let name = URL(fileURLWithPath: path).lastPathComponent
                                           return AgentLocator.isWindowsHost ? name == "agy.exe" : name == "agy" })
            return report.usageSources.first { $0.id == "antigravity" }
        }
        XCTAssertEqual(diagnostic(now: now)?.state, "waitingForSnapshot")
        func write(schema: Bool) throws {
            var object: [String: Any] = [
                "provider": "antigravity", "account": "scope-test", "updatedAt": now,
                "limits": ["rateLimitsByLimitId": [
                    "antigravity:amount": ["primary": ["remainingAmount": 1]],
                    "antigravity:disabled": ["disabled": true, "primary": ["usedPercent": 0]],
                ]],
            ]
            if schema { object["quotaSchemaVersion"] = 2 }
            try JSONSerialization.data(withJSONObject: object).write(to: settingsFile)
        }
        try write(schema: false)
        XCTAssertEqual(diagnostic(now: now)?.state, "bridgeUpdateRequired")
        try write(schema: true)
        XCTAssertEqual(diagnostic(now: now)?.state, "amountOnly")
        let readings = BridgeSnapshots.windows(directory: snapshots, now: now).flatMap(\.windows)
        XCTAssertEqual(readings.map(\.id), ["antigravity:amount:primary"])
        XCTAssertNil(readings.first?.window.validUsedPercent)
        XCTAssertEqual(readings.first?.window.validRemainingAmount, 1)
        XCTAssertEqual(diagnostic(now: now + 301)?.state, "stale")
        let emptyClaude = """
        {"provider":"claude","account":"scope-test","updatedAt":\(now),"limits":{"rateLimitsByLimitId":{}}}
        """
        try emptyClaude.write(to: snapshots.appendingPathComponent("claude.json"), atomically: true, encoding: .utf8)
        _ = diagnostic(now: now)
        let empty = report.usageSources.first { $0.id == "claude" }
        XCTAssertEqual(empty?.state, "noUsableQuota")
        XCTAssertNil(empty?.observedAt)
        settings.options.bridges = false
        XCTAssertNil(diagnostic(now: now)?.observedAt)
        XCTAssertEqual(diagnostic(now: now)?.state, "disabled")
        XCTAssertFalse(report.text().contains("scope-test"))
    }

    // MARK: Claude desktop file candidates

    func testClaudeDesktopCandidatesOnWindowsIncludeMsixAndSquirrelHomes() {
        let env = ["APPDATA": "C:\\Users\\a\\AppData\\Roaming", "LOCALAPPDATA": "C:\\Users\\a\\AppData\\Local"]
        let list = ClaudeDesktopUsage.candidates(environment: env, home: "C:\\Users\\a", platform: .windows,
                                                 listDirectory: { $0.hasSuffix("\\Packages") ? ["Claude_pzs8sxrjxfjjc", "Microsoft.Edge_x", "OpenAI.Codex_2p2"] : [] })
        let file = ClaudeDesktopUsage.fileName
        XCTAssertEqual(list, ["C:\\Users\\a\\AppData\\Roaming\\Claude\\" + file, "C:\\Users\\a\\AppData\\Local\\Claude\\" + file,
                              "C:\\Users\\a\\AppData\\Local\\AnthropicClaude\\" + file,
                              "C:\\Users\\a\\AppData\\Local\\Packages\\Claude_pzs8sxrjxfjjc\\LocalCache\\Roaming\\Claude\\" + file,
                              "C:\\Users\\a\\AppData\\Local\\Packages\\Claude_pzs8sxrjxfjjc\\LocalCache\\Local\\Claude\\" + file])
        XCTAssertTrue(list.allSatisfy { $0.hasSuffix("\\plan-usage-history.json") }, "only that one file is ever looked for")
        // The first candidate that holds the file wins; none holds it: the expected path is reported.
        let found = list[3]
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: env, home: "C:\\Users\\a", platform: .windows, exists: { $0 == found }, listDirectory: { _ in ["Claude_pzs8sxrjxfjjc"] }), found)
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: env, home: "C:\\Users\\a", platform: .windows, exists: { _ in false }, listDirectory: { _ in [] }), list[0])
    }

    func testDoctorDiagnosticsListsEveryClaudeDesktopCandidate() {
        let env = ["APPDATA": "C:\\Users\\a\\AppData\\Roaming", "LOCALAPPDATA": "C:\\Users\\a\\AppData\\Local"]
        let d = ClaudeDesktopUsage.diagnostics(enabled: true, environment: env, home: "C:\\Users\\a", platform: .windows, stateDirectory: temp(),
                                               exists: { $0.contains("\\Local\\Claude\\") }, listDirectory: { _ in [] })
        XCTAssertEqual(d.searched.count, 3)
        XCTAssertEqual(d.searched.map(\.exists), [false, true, false])
        XCTAssertTrue(d.exists); XCTAssertTrue(d.path.contains("\\AppData\\Local\\Claude\\"))
    }

    /// Danny's Windows machine (0.9.18 doctor): Codex desktop package with helpers, no ~\\AppData\\Roaming\\Claude, ~\\AppData\\Local\\Claude present.
    func testDannyWindowsLayoutPicksCodexExeAndFindsClaudeDesktopFile() {
        let env = ["APPDATA": "C:\\Users\\danny\\AppData\\Roaming", "LOCALAPPDATA": "C:\\Users\\danny\\AppData\\Local", "PATH": ""]
        let home = "C:\\Users\\danny"
        let pkg = "C:\\Program Files\\WindowsApps\\OpenAI.Codex_26.1123.13983.0_x64__2p2nqsd0c76g0"
        let programs = LocatorFileSystem(exists: { $0.hasPrefix(pkg) },
                                         entries: { dir in
                                             switch dir {
                                             case pkg: return [.init("app", true)]
                                             case pkg + "\\app": return [.init("resources", true)]
                                             case pkg + "\\app\\resources": return [.init("codex-code-mode-host.exe", false), .init("codex-command-runner.exe", false), .init("codex.exe", false)]
                                             default: return []
                                             }
                                         }, appxInstallLocations: { $0 == "*Codex*" ? [pkg] : [] })
        let codex = ProgramLocator.codex(environment: env, home: home, fs: programs, windows: true, isRunnable: { _ in false })
        XCTAssertEqual(codex.chosen?.path, pkg + "\\app\\resources\\codex.exe")
        // Claude desktop: nothing under Roaming\\Claude; the file sits one level inside a Local\\Claude subfolder.
        let local = "C:\\Users\\danny\\AppData\\Local"
        let hit = local + "\\Claude\\Storage\\" + ClaudeDesktopUsage.fileName
        func list(_ dir: String) -> [String] {
            switch dir {
            case local: return ["Claude", "Microsoft", "Packages"]
            case local + "\\Packages": return ["Claude_pzs8sxrjxfjjc", "OpenAI.Codex_2p2nqsd0c76g0"]
            case local + "\\Claude": return ["Storage", "Cache", "Local State"]
            case local + "\\Claude\\Storage": return [ClaudeDesktopUsage.fileName]
            default: return []
            }
        }
        let candidates = ClaudeDesktopUsage.candidates(environment: env, home: home, platform: .windows, listDirectory: list)
        XCTAssertTrue(candidates.contains(local + "\\Claude\\" + ClaudeDesktopUsage.fileName), "%LOCALAPPDATA%\\Claude is a candidate")
        XCTAssertTrue(candidates.contains { $0.contains("\\Packages\\Claude_pzs8sxrjxfjjc\\LocalCache\\Roaming\\Claude\\") }, "MSIX paths are candidates")
        XCTAssertEqual(candidates.filter { $0 == hit }.count, 1, "the search finds the file by its exact name")
        XCTAssertTrue(candidates.allSatisfy { $0.hasSuffix("\\" + ClaudeDesktopUsage.fileName) })
        let d = ClaudeDesktopUsage.diagnostics(enabled: true, environment: env, home: home, platform: .windows, stateDirectory: temp(),
                                               exists: { $0 == hit }, listDirectory: list)
        XCTAssertEqual(d.path, hit)
        XCTAssertTrue(d.searched.contains(ClaudeDesktopUsage.Candidate(path: hit, exists: true)))
        XCTAssertTrue(d.searched.contains(ClaudeDesktopUsage.Candidate(path: local + "\\Claude\\" + ClaudeDesktopUsage.fileName, exists: false)))
    }

    func testClaudeDesktopSearchIsDepthLimitedAndIgnoresOtherFolders() {
        let env = ["APPDATA": "C:\\R", "LOCALAPPDATA": "C:\\L"]
        let deep = "C:\\L\\Claude\\a\\b\\c\\d\\" + ClaudeDesktopUsage.fileName
        func list(_ dir: String) -> [String] {
            switch dir {
            case "C:\\L": return ["Claude", "Other"]
            case "C:\\R": return ["Anthropic Claude"]
            case "C:\\L\\Claude": return ["a"]
            case "C:\\L\\Claude\\a": return ["b"]
            case "C:\\L\\Claude\\a\\b": return ["c"]
            case "C:\\L\\Claude\\a\\b\\c": return ["d"]
            case "C:\\L\\Claude\\a\\b\\c\\d": return [ClaudeDesktopUsage.fileName]
            case "C:\\L\\Other": return [ClaudeDesktopUsage.fileName]
            case "C:\\R\\Anthropic Claude": return [ClaudeDesktopUsage.fileName]
            default: return []
            }
        }
        let list2 = ClaudeDesktopUsage.candidates(environment: env, home: "C:\\u", platform: .windows, listDirectory: list)
        XCTAssertFalse(list2.contains(deep), "deeper than the limit")
        XCTAssertFalse(list2.contains { $0.contains("\\Other\\") }, "only Claude* and Anthropic* folders")
        XCTAssertTrue(list2.contains("C:\\R\\Anthropic Claude\\" + ClaudeDesktopUsage.fileName))
    }

    // MARK: Strings

    func testNewStringsExistInAllTenLanguages() {
        let keys = parityTranslations.keys
        for key in keys {
            for code in ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"] {
                XCTAssertFalse(parityTranslations[key]?[code]?.isEmpty ?? true, "\(key) \(code)")
            }
        }
        XCTAssertNotNil(parityTranslations["clientUnusable"])
    }

    func testDoctorRecognisesAntigravityDesktopAppWithoutCLI() throws {
        let home = temp(), state = temp()
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".gemini/antigravity"), withIntermediateDirectories: true)
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { _ in [] })
        var report = DoctorReport.make(version: "test", environment: [:], home: home.path, overrides: .none, fs: fs, windows: false)
        var settings = WidgetSettings()
        settings.options.bridges = true
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/tools"], now: 2_000_000_000, isRunnable: { _ in false })
        XCTAssertEqual(report.usageSources.first { $0.id == "antigravity" }?.state, "desktopOnly")
        XCTAssertTrue(report.text().contains("no status-line usage hook"))
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".gemini/antigravity-cli"), withIntermediateDirectories: true)
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/tools"], now: 2_000_000_000, isRunnable: { _ in false })
        XCTAssertEqual(report.usageSources.first { $0.id == "antigravity" }?.state, "waitingForSnapshot")
    }
}
