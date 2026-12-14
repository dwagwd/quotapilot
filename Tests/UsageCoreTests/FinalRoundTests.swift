import XCTest
@testable import UsageCore

/// B4-R3 (docs/RECHECK-2026-12-15-astra-0.10.0-r3.md): delayed observations and the held confirmation, the persistent install salt,
/// the live-window filter of the budget block, and the plan fields.
extension AccountIsolationTests {
    func testADelayedUnchangedObservationNeverOverwritesTheNewerHeldConfirmation() throws {
        let now = self.now
        let obs = { (t: Double, window: String, used: Double, account: String) in
            HistoryQuotaObservation(time: t, windowID: window, name: "W", durationMins: window == "codex:primary" ? 300 : 10080, usedPercent: used, resetsAt: now + 3000, account: account)
        }
        UsageHistoryRecorder.record(quota: [obs(now - 700, "codex:primary", 5, "A")], tokenEvents: [], now: now - 690, files: files, environment: [:])
        // Unchanged A at the newer time becomes the held confirmation.
        UsageHistoryRecorder.record(quota: [obs(now - 500, "codex:primary", 5, "A")], tokenEvents: [], now: now - 490, files: files, environment: [:])
        // A delayed, older unchanged observation arrives in a separate recording call.
        UsageHistoryRecorder.record(quota: [obs(now - 600, "codex:primary", 5, "A")], tokenEvents: [], now: now - 480, files: files, environment: [:])
        // B appears on another window at the newer time.
        UsageHistoryRecorder.record(quota: [obs(now - 500, "codex:secondary", 9, "B")], tokenEvents: [], now: now - 470, files: files, environment: [:])
        let samples = UsageHistoryStore.load(files).filter(\.isQuota)
        let timeline = CodexAccountTimeline(quota: samples)
        XCTAssertEqual(samples.filter { $0.t == now - 500 }.count, 2, "A's newest confirmation and B's switch are both persisted at that time")
        XCTAssertNil(timeline.latestAccount, "two accounts at the newest time: ambiguous")
        let span = tok(((now - 530) / 300).rounded(.down) * 300, model: "gpt-6-luna", acct: nil)
        XCTAssertFalse(timeline.owns(span, account: HistoryKeys.account("B", salt: files.salt() ?? "")), "tokens are not attributed to B")
    }

    func testAnInvalidatedWindowThatVanishedDoesNotComeBackThroughTheCacheOrTheHistory() throws {
        seed(calibrated(acct: a, from: now - 86400) + calibrated("codex:secondary", dur: 10080, acct: a, from: now - 86400, model: "gpt-6.2-sol")
            + [q("codex:primary", now - 60, 80, reset: now + 3000, dur: 300, acct: a), q("codex:secondary", now - 60, 30, reset: now + 9000, dur: 10080, acct: a)])
        let both = [LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: now + 3000, limitReached: false),
                    LiveWindowReading(id: "codex:secondary", usedPercent: 30, resetsAt: now + 9000, limitReached: false)]
        XCTAssertEqual(Set(windows(block("account-A", cache: true, live: both)).compactMap { $0["id"] as? String }), ["codex:primary", "codex:secondary"])
        // The weekly window vanishes from the poll (also: the poll reads it without a reset time).
        let only = [both[0]]
        let noReset = [both[0], LiveWindowReading(id: "codex:secondary", usedPercent: 30, resetsAt: nil, limitReached: false)]
        for live in [only, noReset] {
            for cache in [true, false] {
                XCTAssertEqual(windows(block("account-A", cache: cache, live: live)).compactMap { $0["id"] as? String }, ["codex:primary"], "cache \(cache)")
            }
        }
        // The widget path: invalidate, refresh, restrict. The typed block is cut to the live windows as well.
        let state = BudgetLiveState(); state.setAccount("account-A")
        state.finish(account: "account-A", generation: state.generation, block: BudgetReport.liveBlock(files: files, account: "account-A", now: now, live: both))
        XCTAssertEqual(state.block?.windows.count, 2)
        state.invalidate()
        let job = try XCTUnwrap(state.begin(now: now))
        let refreshed = BudgetReport.restrictedToLive(BudgetReport.liveBlock(files: files, account: "account-A", now: now, live: only), live: only)
        XCTAssertTrue(state.finish(account: job.account, generation: job.generation, block: refreshed))
        XCTAssertEqual(state.block?.windows.map(\.id), ["codex:primary"])
        // Pure: the full block restricted by a poll without the weekly window or without its reset.
        let full = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: "account-A", now: now, live: both))
        XCTAssertEqual(BudgetReport.restrictedToLive(full, live: only)?.windows.map(\.id), ["codex:primary"])
        XCTAssertEqual(BudgetReport.restrictedToLive(full, live: noReset)?.windows.map(\.id), ["codex:primary"])
        XCTAssertNil(BudgetReport.restrictedToLive(full, live: []))
    }
}

/// Explicit test isolation of the install salt: a test that can reach `InstallSalt.processValue()` gets a fixed salt injected, so it never
/// reads or creates the installation's file, whatever the runner detection says.
enum IsolatedInstallSalt {
    static func begin() { InstallSalt.injected = "isolated-test-salt-0123456789abcdef0123456789" }
    static func end() { InstallSalt.injected = nil }
}

final class InstallSaltTests: XCTestCase {
    private func freshFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("install-salt-\(UUID().uuidString)", isDirectory: true)
    }

    func testConcurrentInitialisationsOfOneFolderAgreeAndLeaveOneFile() throws {
        let home = freshFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        let lock = NSLock()
        var seen: [String] = []
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let value = InstallSalt.value(directory: home)
            lock.lock(); seen.append(value); lock.unlock()
        }
        XCTAssertEqual(seen.count, 16)
        XCTAssertEqual(Set(seen).count, 1, "every initialiser got the same salt")
        XCTAssertEqual(try String(contentsOf: InstallSalt.fileURL(directory: home), encoding: .utf8), seen[0])
        let names = try FileManager.default.contentsOfDirectory(atPath: home.path).sorted()
        XCTAssertEqual(names, ["install-salt", "install-salt.lock"], "no temporary file left behind")
    }

    func testAnInitialiserWaitingOnTheLockAdoptsTheSaltThePublisherMade() throws {
        let home = freshFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        // The first initialiser pauses inside the lock after its re-read; the second starts then and must wait, then read the published value.
        let paused = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        var first = "", second = ""
        group.enter()
        DispatchQueue.global().async { first = InstallSalt.value(directory: home, beforePublish: { paused.signal(); resume.wait() }); group.leave() }
        paused.wait()
        group.enter()
        DispatchQueue.global().async { second = InstallSalt.value(directory: home); group.leave() }
        Thread.sleep(forTimeInterval: 0.3)
        resume.signal()
        XCTAssertEqual(group.wait(timeout: .now() + 20), .success)
        XCTAssertEqual(first, second)
        XCTAssertGreaterThanOrEqual(first.count, 32)
    }

    func testAnEmptyOrMalformedSaltFileIsRepairedUnderTheLock() throws {
        for broken in ["", "   \n", "short", "\u{0}\u{1}garbage"] {
            let home = freshFolder()
            defer { try? FileManager.default.removeItem(at: home) }
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let url = InstallSalt.fileURL(directory: home)
            try Data(broken.utf8).write(to: url)
            let repaired = InstallSalt.value(directory: home)
            XCTAssertGreaterThanOrEqual(repaired.count, 32, broken)
            XCTAssertEqual(InstallSalt.value(directory: home), repaired, "stable after the repair")
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), repaired)
            #if !os(Windows)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
            #endif
        }
    }

    func testTheLockNeverRemovesADirectoryAtItsPath() throws {
        let home = freshFolder()
        defer { try? FileManager.default.removeItem(at: home) }
        let lockPath = InstallSalt.lockURL(directory: home)
        try FileManager.default.createDirectory(at: lockPath, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: lockPath.appendingPathComponent("inner"))
        XCTAssertGreaterThanOrEqual(InstallSalt.value(directory: home).count, 32, "a per-process value when the lock cannot be taken")
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockPath.appendingPathComponent("inner").path))
    }

    func testTwoProcessEquivalentInitialisationsOfOneFolderGiveTheSameIdAndTheFileIsPrivate() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("install-salt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let folder = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": home.path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: InstallSalt.fileURL(directory: folder).path))
        let first = InstallSalt.value(directory: folder), second = InstallSalt.value(directory: folder)
        XCTAssertEqual(first, second)
        XCTAssertGreaterThanOrEqual(first.count, 32)
        let id = { (salt: String) in Companion.publicWindowID("antigravity:some-private-bucket", salt: salt) }
        XCTAssertEqual(id(first), id(second))
        XCTAssertTrue(id(first).hasPrefix("antigravity:x"))
        #if !os(Windows)
        let mode = try FileManager.default.attributesOfItem(atPath: InstallSalt.fileURL(directory: folder).path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        #endif
        // Independent of history recording: nothing but the salt file was needed, no history salt was made.
        XCTAssertFalse(FileManager.default.fileExists(atPath: UsageHistoryFiles(directory: folder).saltFile.path))
        XCTAssertNotEqual(InstallSalt.value(directory: home.appendingPathComponent("other")), first)
    }
}

final class PlanFieldPrivacyTests: XCTestCase {
    func testOnlyRecognisedPlansReachPublicOutputs() {
        XCTAssertEqual(PlanCatalog.recognizedID(provider: "codex", raw: "Pro 20x"), "pro_20x")
        XCTAssertEqual(PlanCatalog.recognizedID(provider: "claude", raw: "max_5x"), "max_5x")
        for raw in ["acme-corp-internal-seat", "max_secret_plan", "Jane Doe Workspace", "", "  "] {
            XCTAssertNil(PlanCatalog.recognizedID(provider: "codex", raw: raw), raw)
            XCTAssertNil(PlanCatalog.displayName(provider: "codex", raw: raw), raw)
        }
        XCTAssertNil(PlanCatalog.displayName(provider: nil, raw: "acme-corp-internal-seat"))
    }
}

final class InstallSaltIsolationTests: XCTestCase {
    func testATestRunnerNeverUsesTheRealStateFolder() {
        let real = Portable.stateDirectory(environment: [:])
        XCTAssertNotEqual(InstallSalt.processDirectory(environment: [:], underTests: true).path, real.path)
        XCTAssertEqual(InstallSalt.processDirectory(environment: [:], underTests: false).path, real.path)
        XCTAssertEqual(InstallSalt.processDirectory(environment: ["QUOTAPILOT_HOME": "/x/y"], underTests: true).path, Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": "/x/y"]).path)
    }
}

final class InjectedInstallSaltTests: XCTestCase {
    func testAnInjectedSaltIsUsedAndTheRealFileIsNotNeeded() {
        IsolatedInstallSalt.begin()
        defer { IsolatedInstallSalt.end() }
        let id = Companion.publicWindowID("antigravity:some-private-bucket")
        XCTAssertEqual(id, Companion.publicWindowID("antigravity:some-private-bucket", salt: InstallSalt.processValue()))
        XCTAssertEqual(InstallSalt.processValue(), "isolated-test-salt-0123456789abcdef0123456789")
    }
}
