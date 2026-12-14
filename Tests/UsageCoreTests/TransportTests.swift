import XCTest
import Foundation
import UsageTransport
@testable import UsageCore

// These tests start a fake Codex app server from a shell script and check process ids with POSIX kill,
// so they run on macOS and Linux only. Windows builds the transport and runs the other suites.
#if !os(Windows)
final class TransportTests: XCTestCase {
    private var directories: [URL] = []
    override func tearDown() {
        directories.forEach { try? FileManager.default.removeItem(at: $0) }
        directories = []
        super.tearDown()
    }
    private func fixture(mode: String) throws -> (URL, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("usage-transport-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directories.append(dir)
        let executable = dir.appendingPathComponent("fake-codex")
        let script = """
        #!/usr/bin/python3
        import json,sys,os
        from pathlib import Path
        root=Path(__file__).parent
        (root/'pid').write_text(str(os.getpid()))
        for line in sys.stdin:
            request=json.loads(line)
            method=request.get('method')
            with (root/'requests').open('a') as log: log.write(method+'\\n')
            if method=='initialize': result={}
            elif method=='initialized': continue
            elif method=='account/read': result={'account':{'type':'chatgpt','email':'fixture@example.invalid'}}
            elif method=='account/rateLimits/read':
                if '\(mode)'=='hang': continue
                if '\(mode)'=='exit': sys.exit(1)
                if '\(mode)'=='error':
                    print(json.dumps({'id':request['id'],'error':{'code':-1,'message':'test error'}}),flush=True)
                    continue
                result={'accountId':'fixture-account','rateLimitsByLimitId':{'codex':{'primary':{'usedPercent':25,'windowDurationMins':10080,'resetsAt':2000000000}}}}
            elif method=='account/usage/read':
                if '\(mode)'=='tokens-hang': continue
                if '\(mode)'=='tokens-error':
                    print(json.dumps({'id':request['id'],'error':{'code':-32601,'message':'Unsupported'}}),flush=True)
                    continue
                result={'summary':{'lifetimeTokens':100000}}
            else: sys.exit(2)
            print(json.dumps({'id':request['id'],'result':result}),flush=True)
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return (executable, dir)
    }
    /// A user's Windows case: a helper program (codex-code-mode-host.exe) that is chosen as the Codex program exits at once without
    /// speaking the protocol. The card must not say "reconnecting" forever: the program is set aside, the exit is logged, and when no
    /// other program is left the failure is `clientUnusable`.
    func testProgramThatExitsAtStartIsSetAsideAndLogged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("usage-transport-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directories.append(dir)
        let host = dir.appendingPathComponent("codex-code-mode-host")
        try "#!/bin/sh\necho 'usage: this is a helper, not codex' >&2\nexit 3\n".write(to: host, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: host.path)
        let previous = AppLog.shared
        AppLog.shared = AppLog(component: "cli", directory: dir.appendingPathComponent("logs"), level: { .debug })
        defer { AppLog.shared = previous }
        let client = UsageClient(requestTimeout: 3, retryBase: 0.2)
        client.overrides = AgentOverrides(codexPath: host.path)
        var codes: [String] = []
        let first = expectation(description: "first failure"); first.assertForOverFulfill = false
        client.onFailure = { codes.append($0); first.fulfill() }
        client.refresh()
        wait(for: [first], timeout: 8)
        Thread.sleep(forTimeInterval: 1.5)   // a machine with a real Codex moves on to it; one without ends in clientUnusable
        client.stop()
        XCTAssertNotEqual(codes.first, "readFailed")
        XCTAssertTrue(["serviceStopped", "disconnected", "clientUnusable"].contains(codes[0]), "\(codes)")
        // The helper was tried once and then skipped, never started again.
        let log = try String(contentsOf: dir.appendingPathComponent("logs/cli.log"))
        XCTAssertEqual(log.components(separatedBy: "codex.appserver.exited").count - 1, 1, log)
        XCTAssertTrue(log.contains("ready=false")); XCTAssertTrue(log.contains("exit=3"))
        XCTAssertFalse(log.contains("this is a helper"), "error output text is never logged")
        XCTAssertTrue(log.contains("stderrKind=usage"), "only a recognized kind is")
    }

    /// A program that answers `initialize` with an error is not a Codex app server: it is set aside after one start, never restarted.
    func testInitializeErrorSetsTheProgramAsideAndAdvances() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("usage-transport-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        directories.append(dir)
        let bad = dir.appendingPathComponent("fake-codex")
        let script = """
        #!/usr/bin/python3
        import json,sys
        from pathlib import Path
        with (Path(__file__).parent/'starts').open('a') as f: f.write('x')
        for line in sys.stdin:
            request=json.loads(line)
            print(json.dumps({'id':request.get('id'),'error':{'code':-32600,'message':'not an app server'}}),flush=True)
        """
        try script.write(to: bad, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bad.path)
        let previous = AppLog.shared
        AppLog.shared = AppLog(component: "cli", directory: dir.appendingPathComponent("logs"), level: { .debug })
        defer { AppLog.shared = previous }
        let client = UsageClient(executable: bad.path, requestTimeout: 3, retryBase: 0.2)
        client.overrides = AgentOverrides(codexPath: bad.path)
        var codes: [String] = []
        let first = expectation(description: "first failure"); first.assertForOverFulfill = false
        client.onFailure = { codes.append($0); first.fulfill() }
        client.refresh()
        wait(for: [first], timeout: 8)
        Thread.sleep(forTimeInterval: 1.5)   // retries (0.5 s) would restart the program if it were not rejected
        client.stop()
        XCTAssertTrue(["readFailed", "clientUnusable"].contains(codes[0]), "\(codes)")
        let starts = try String(contentsOf: dir.appendingPathComponent("starts"))
        XCTAssertEqual(starts.count, 1, "the program that rejected initialize is started once, then set aside")
        let log = try String(contentsOf: dir.appendingPathComponent("logs/cli.log"))
        XCTAssertTrue(log.contains("ready=false"), log)
    }

    func testReadOnlyProtocolAndCleanShutdown() throws {
        let (executable, dir) = try fixture(mode: "success")
        let client = UsageClient(executable: executable.path, requestTimeout: 3)
        let received = expectation(description: "quota")
        let tokens = expectation(description: "tokens")
        client.onTokens = { total, _ in XCTAssertEqual(total, 100000); tokens.fulfill() }
        client.onResult = { response, account in
            XCTAssertEqual(response.windows().first?.window.usedPercent, 25)
            XCTAssertEqual(account.count, 64)
            XCTAssertNotNil(client.diagnostics.lastAttemptAt)
            XCTAssertNotNil(client.diagnostics.lastQuotaSuccessAt)
            received.fulfill()
        }
        client.onFailure = { XCTFail($0) }
        client.refresh()
        wait(for: [received, tokens], timeout: 5)
        XCTAssertNotNil(client.diagnostics.lastTokenSuccessAt)
        XCTAssertEqual(client.diagnostics.lastTokenAttemptAccountKey, client.diagnostics.lastTokenSuccessAccountKey)
        XCTAssertNotNil(client.diagnostics.lastTokenSuccessAccountKey)
        XCTAssertNil(client.diagnostics.lastTokenErrorCode)
        let pid = Int32(try String(contentsOf: dir.appendingPathComponent("pid")))!
        client.stop()
        XCTAssertEqual(kill(pid, 0), -1)
        let methods = try String(contentsOf: dir.appendingPathComponent("requests"))
        XCTAssertTrue(methods.contains("account/rateLimits/read"))
        XCTAssertTrue(methods.contains("account/usage/read"))
        XCTAssertFalse(methods.contains("turn/start"))
        XCTAssertFalse(methods.contains("thread/start"))
    }
    /// The menu bar app and the CLI both record the account identity the transport delivers, never the raw account id.
    func testDeliveredIdentityIsTheOneBothHistoryWritersRecord() throws {
        let (executable, dir) = try fixture(mode: "success")
        let client = UsageClient(executable: executable.path, requestTimeout: 15)
        let received = expectation(description: "quota")
        var identity = "", windows: [WindowItem] = []
        client.onResult = { response, account in identity = account; windows = response.windows(); received.fulfill() }
        client.refresh()
        wait(for: [received], timeout: 20)  // a loaded CI runner starts the fixture slowly (flaked once on v0.9.17's release job)
        client.stop()
        XCTAssertEqual(identity, Portable.sha256Hex("fixture-account"))
        XCTAssertNotEqual(identity, "fixture-account")
        let files = UsageHistoryFiles(directory: dir.appendingPathComponent("state"))
        let now = Date().timeIntervalSince1970
        // The app passes `identity`; the CLI session stores the same value. Two writers, one account, one series.
        XCTAssertEqual(UsageHistoryRecorder.record(quota: HistoryQuotaObservation.from(windows, time: now, account: identity), tokenEvents: [], now: now, files: files, environment: [:]).quotaRecords, 1)
        XCTAssertEqual(UsageHistoryRecorder.record(quota: HistoryQuotaObservation.from(windows, time: now + 1, account: identity), tokenEvents: [], now: now + 1, files: files, environment: [:]).quotaRecords, 0)
        XCTAssertEqual(Set(UsageHistoryStore.load(files).compactMap(\.acct)).count, 1)
    }
    func testErrorTimeoutAndUnexpectedExit() throws {
        for mode in ["error", "hang", "exit"] {
            let (executable, _) = try fixture(mode: mode)
            let client = UsageClient(executable: executable.path, requestTimeout: 0.5, retryBase: 10)
            let failed = expectation(description: mode)
            client.onResult = { _, _ in XCTFail("Unexpected success") }
            client.onFailure = { _ in failed.fulfill() }
            client.refresh()
            wait(for: [failed], timeout: 3)
            client.stop()
        }
    }
    func testSuspendAndResumeStartsFreshConnection() throws {
        let (executable, dir) = try fixture(mode: "success")
        let client = UsageClient(executable: executable.path, requestTimeout: 3)
        let first = expectation(description: "before sleep")
        client.onResult = { _, _ in first.fulfill() }
        client.refresh(); wait(for: [first], timeout: 5)
        let oldPID = Int32(try String(contentsOf: dir.appendingPathComponent("pid")))!
        client.suspend()
        let second = expectation(description: "after wake")
        client.onResult = { _, _ in second.fulfill() }
        client.resume(); wait(for: [second], timeout: 5)
        let newPID = Int32(try String(contentsOf: dir.appendingPathComponent("pid")))!
        XCTAssertNotEqual(oldPID, newPID)
        client.stop()
        XCTAssertEqual(kill(newPID, 0), -1)
    }
    func testMissingTokenEndpointAndTimeoutPreserveFreshQuota() throws {
        for mode in ["tokens-error", "tokens-hang"] {
            let (executable, _) = try fixture(mode: mode)
            // Real-time timer in the client: 4 s keeps a cold Python start on a slow CI disk from timing out the handshake, and the
            // expectation below allows the handshake, the quota call and the hung token call (one timeout) with plenty of margin.
            let client = UsageClient(executable: executable.path, requestTimeout: 4)
            let quota = expectation(description: "quota preserved")
            let tokens = expectation(description: "tokens unavailable")
            client.onResult = { response, _ in
                XCTAssertEqual(response.windows().first?.window.usedPercent, 25); quota.fulfill()
            }
            client.onTokens = { value, _ in XCTAssertNil(value); tokens.fulfill() }
            client.onFailure = { XCTFail("Optional tokens must not invalidate quota: " + $0) }
            client.refresh(); wait(for: [quota, tokens], timeout: 40)
            XCTAssertNotNil(client.diagnostics.lastQuotaSuccessAt)
            XCTAssertNil(client.diagnostics.lastTokenSuccessAt)
            XCTAssertNotNil(client.diagnostics.lastTokenErrorCode)
            XCTAssertEqual(client.diagnostics.consecutiveTokenFailures, 1)
            XCTAssertNotNil(client.diagnostics.lastTokenAttemptAccountKey)
            XCTAssertNil(client.diagnostics.lastTokenSuccessAccountKey)
            client.stop()
        }
    }


    func testExecutableCandidatesIncludeChatGPTCodexCLIBundle() {
        let candidates = UsageClient.executableCandidates(environment: ["PATH": "/bin"], home: "/Users/u")
        let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        XCTAssertTrue(candidates.contains(bundled))
        XCTAssertLessThan(candidates.firstIndex(of: bundled)!, candidates.firstIndex(of: "/bin/codex")!)
        XCTAssertEqual(UsageClient.executableCandidates(environment: ["CODEX_USAGE_CODEX_PATH": "/x/codex"], home: "/h").first, "/x/codex")
        // An explicit program returns before discovery: no folder is listed.
        var listed: [String] = []
        let explicit = UsageClient.executableCandidates(environment: ["QUOTAPILOT_CODEX_PATH": "/x/codex"], home: "/h") { listed.append($0); return [] }
        XCTAssertEqual(explicit, ["/x/codex"])
        XCTAssertTrue(listed.isEmpty, "listed: \(listed)")
        let win = UsageClient.windowsCandidates(environment: ["QUOTAPILOT_CODEX_PATH": "D:\\codex.exe"], home: "C:\\h") { listed.append($0); return [] }
        XCTAssertEqual(win, ["D:\\codex.exe"]); XCTAssertTrue(listed.isEmpty)
    }
    func testWindowsCandidatesFindNpmVendoredCodexWingetAndScoop() {
        let home = "C:\\Users\\u"
        let env = ["PATH": "C:\\Windows\\system32;C:\\nvm4w\\nodejs\\", "APPDATA": home + "\\AppData\\Roaming",
                   "LOCALAPPDATA": home + "\\AppData\\Local"]
        let npm = home + "\\AppData\\Roaming\\npm\\node_modules\\@openai\\codex"
        let candidates = UsageClient.windowsCandidates(environment: env, home: home) { directory in
            switch directory {
            case npm + "\\vendor": return ["aarch64-pc-windows-msvc", "x86_64-pc-windows-msvc", "x86_64-apple-darwin"]
            case npm + "\\node_modules\\@openai": return ["codex-win32-x64"]
            case npm + "\\node_modules\\@openai\\codex-win32-x64\\vendor": return ["x86_64-pc-windows-msvc"]
            case "C:\\nvm4w\\nodejs\\node_modules\\@openai\\codex\\vendor": return ["x86_64-pc-windows-msvc"]
            default: return []
            }
        }
        XCTAssertEqual(candidates.first, "C:\\Windows\\system32\\codex.exe")
        XCTAssertTrue(candidates.contains(npm + "\\vendor\\x86_64-pc-windows-msvc\\codex\\codex.exe"))
        XCTAssertTrue(candidates.contains(npm + "\\vendor\\aarch64-pc-windows-msvc\\codex\\codex.exe"))
        XCTAssertFalse(candidates.contains { $0.contains("apple-darwin") })
        XCTAssertTrue(candidates.contains(npm + "\\node_modules\\@openai\\codex-win32-x64\\vendor\\x86_64-pc-windows-msvc\\codex\\codex.exe"))
        XCTAssertTrue(candidates.contains("C:\\nvm4w\\nodejs\\node_modules\\@openai\\codex\\vendor\\x86_64-pc-windows-msvc\\codex\\codex.exe"))
        XCTAssertTrue(candidates.contains(home + "\\AppData\\Local\\Microsoft\\WinGet\\Links\\codex.exe"))
        XCTAssertTrue(candidates.contains(home + "\\scoop\\shims\\codex.exe"))
        XCTAssertEqual(UsageClient.windowsCandidates(environment: ["QUOTAPILOT_CODEX_PATH": "D:\\codex.exe"], home: home) { _ in [] }.first, "D:\\codex.exe")
    }
    func testNewestFirstComparesVersionsNumerically() {
        XCTAssertEqual(UsageClient.newestFirst(["v9.0.0", "v20.11.1", "v20.9.0", "v18.20.4", "v20.11.10"]),
                       ["v20.11.10", "v20.11.1", "v20.9.0", "v18.20.4", "v9.0.0"])
        XCTAssertEqual(UsageClient.newestFirst(["20.1", "v20.1.0.1", "v20"]), ["v20.1.0.1", "20.1", "v20"])
        XCTAssertEqual(UsageClient.newestFirst([]), [])
    }
    func testNodeVersionManagerCandidatesComeAfterTheUsualOnesNewestFirst() {
        let home = "/Users/u"
        let candidates = UsageClient.executableCandidates(environment: ["PATH": "/bin"], home: home) { directory in
            directory.hasSuffix("/.nvm/versions/node") ? ["v18.20.4", "v22.1.0", "v9.0.0"]
                : directory == home + "/.fnm/node-versions" ? ["v20.0.0", "v20.10.0"]
                : directory == home + "/Library/Application Support/fnm/node-versions" ? ["v22.2.0"] : []
        }
        func index(_ path: String) -> Int { candidates.firstIndex(of: path)! }
        let nvm = { (v: String) in home + "/.nvm/versions/node/" + v + "/bin/codex" }
        XCTAssertLessThan(index(home + "/.npm-global/bin/codex"), index(home + "/.volta/bin/codex"))
        XCTAssertLessThan(index(nvm("v22.1.0")), index(nvm("v18.20.4")))
        XCTAssertLessThan(index(nvm("v18.20.4")), index(nvm("v9.0.0")))
        XCTAssertLessThan(index(home + "/.fnm/node-versions/v20.10.0/installation/bin/codex"), index(home + "/.fnm/node-versions/v20.0.0/installation/bin/codex"))
        XCTAssertTrue(candidates.contains(home + "/Library/Application Support/fnm/node-versions/v22.2.0/installation/bin/codex"))
        for path in ["/Library/Application Support/fnm/aliases/default/bin", "/.bun/bin", "/Library/pnpm", "/.local/share/pnpm", "/.local/share/mise/shims", "/.asdf/shims", "/.local/share/fnm/aliases/default/bin"] {
            XCTAssertTrue(candidates.contains(home + path + "/codex"), path)
        }
    }
    func testChildPathPutsTheExecutableFolderFirst() {
        XCTAssertEqual(UsageClient.childPath(executable: "/h/.nvm/versions/node/v22/bin/codex", inheritedPath: "/usr/bin:/bin"), "/h/.nvm/versions/node/v22/bin:/usr/bin:/bin")
        XCTAssertEqual(UsageClient.childPath(executable: "/h/bin/codex", inheritedPath: nil), "/h/bin")
        XCTAssertEqual(UsageClient.childPath(executable: "/h/bin/codex", inheritedPath: ""), "/h/bin")
    }
    func testPortableSHA256MatchesKnownVectors() {
        XCTAssertEqual(Portable.sha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(Portable.sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(Portable.sha256Hex(String(repeating: "a", count: 1000)).count, 64)
    }
}
#endif

final class PortableAtomicReplaceTests: XCTestCase {
    func testAtomicReplaceOverwritesExistingFileAndKeepsPrivatePermissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("target.jsonl")
        let temp = dir.appendingPathComponent("target.jsonl.tmp")
        try Data("old".utf8).write(to: target)
        XCTAssertTrue(FileManager.default.createFile(atPath: temp.path, contents: Data("new".utf8), attributes: [.posixPermissions: 0o600]))
        XCTAssertTrue(Portable.atomicReplace(target, with: temp))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new")
        XCTAssertFalse(FileManager.default.fileExists(atPath: temp.path))
        #if !os(Windows)
        let mode = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? NSNumber)
        XCTAssertEqual(mode.intValue & 0o777, 0o600)
        #endif
    }

    func testAtomicReplaceCreatesMissingDestinationAndFailsWithoutSource() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("replace-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("fresh")
        let temp = dir.appendingPathComponent("fresh.tmp")
        try Data("x".utf8).write(to: temp)
        XCTAssertTrue(Portable.atomicReplace(target, with: temp))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "x")
        XCTAssertFalse(Portable.atomicReplace(target, with: dir.appendingPathComponent("missing")))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "x")
    }
}
