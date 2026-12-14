import XCTest
import Foundation
import UsageTransport
@testable import UsageCore

// Second-round regression tests (QP-A-1, -5, -17; docs/RECHECK-2026-12-14-astra-0.10.0.md): the whole production path, starting from the windows a
// fake Codex app server really answers, through the transport, the history adapter and recorder the apps use, to the budget block of `status --json`.
// The server reads `scenario.json` on every request, so a test changes the account, the usage or the limit between polls.
// POSIX only (a shell-started child process), like TransportTests.
#if !os(Windows)
final class EndToEndBudgetTests: XCTestCase {
    private var directory: URL!
    private var files: UsageHistoryFiles!
    private var client: UsageClient?

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-e2e-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        files = UsageHistoryFiles(directory: directory.appendingPathComponent("state"))
    }
    override func tearDown() { client?.stop(); try? FileManager.default.removeItem(at: directory) }

    private func startServer() throws -> URL {
        let executable = directory.appendingPathComponent("fake-codex")
        let script = """
        #!/usr/bin/python3
        import json,sys
        from pathlib import Path
        root=Path(__file__).parent
        for line in sys.stdin:
            request=json.loads(line)
            method=request.get('method')
            if method=='initialize': result={}
            elif method=='initialized': continue
            elif method=='account/read': result={'account':{'type':'chatgpt'}}
            elif method=='account/rateLimits/read':
                s=json.loads((root/'scenario.json').read_text())
                bucket={'primary':{'usedPercent':s['used'],'windowDurationMins':300,'resetsAt':s['reset']}}
                if s.get('reached'): bucket['rateLimitReachedType']='rate_limit_reached'
                result={'accountId':s['account'],'rateLimitsByLimitId':{'codex':bucket}}
            elif method=='account/usage/read': result={'summary':{'lifetimeTokens':1}}
            else: sys.exit(2)
            print(json.dumps({'id':request['id'],'result':result}),flush=True)
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }

    private func scenario(account: String, used: Double, reset: Double, reached: Bool = false) throws {
        let object: [String: Any] = ["account": account, "used": used, "reset": reset, "reached": reached]
        try JSONSerialization.data(withJSONObject: object).write(to: directory.appendingPathComponent("scenario.json"))
    }

    /// One poll through the real transport: the windows and account identity the app would receive.
    private func poll() throws -> (windows: [WindowItem], identity: String) {
        let got = expectation(description: "poll"); got.assertForOverFulfill = false
        var result: (windows: [WindowItem], identity: String)?
        // A new connection per poll: the app's own reconnects and the scheduled refresh are not under test, the data path is.
        client?.stop()
        client = UsageClient(executable: directory.appendingPathComponent("fake-codex").path, requestTimeout: 15)
        client?.onResult = { response, account in result = (response.windows(), account); got.fulfill() }
        client?.onFailure = { XCTFail("transport failure \($0)"); got.fulfill() }
        client?.refresh()
        wait(for: [got], timeout: 20)
        return try XCTUnwrap(result)
    }

    /// What the apps do after a poll: record the quota through the production adapter, then ask for the budget with the poll's own readings.
    private func record(_ polled: (windows: [WindowItem], identity: String), at time: Double) {
        UsageHistoryRecorder.record(quota: HistoryQuotaObservation.from(polled.windows, time: time, account: polled.identity), tokenEvents: [],
                                    tokenAccount: polled.identity, now: time, files: files, environment: [:])
    }
    private func budget(_ polled: (windows: [WindowItem], identity: String), now: Double, cache: Bool = true) -> [String: Any] {
        BudgetReport.statusBlock(files: files, now: now, scope: .live(polled.identity), useCache: cache, live: LiveWindowReading.from(polled.windows))
    }
    private func window(_ block: [String: Any]) -> [String: Any]? { (block["windows"] as? [[String: Any]])?.first }

    /// Eight calibrated one-point spans (1M Sol input tokens each) under an account, ending an hour ago.
    private func seedCalibration(identity: String, model: String = "gpt-6.2-sol", now: Double) {
        let acct = HistoryKeys.account(identity, salt: files.salt() ?? "")
        let start = now - 86400
        var records: [HistoryRecord] = [.quota(t: start, agent: "codex", account: acct, window: "codex:primary", name: "Codex", durationMins: 300, used: 0, resetsAt: start + 20000)]
        for i in 1...8 {
            records.append(.quota(t: start + Double(i) * 300, agent: "codex", account: acct, window: "codex:primary", name: "Codex", durationMins: 300, used: Double(i), resetsAt: start + 20000))
            records.append(.tokenBucket(t: start + Double(i - 1) * 300 + 60, agent: "codex", session: "s", directory: nil, model: model, usage: TokenBreakdown(input: 1_000_000), calls: 1))
        }
        XCTAssertTrue(UsageHistoryStore.append(records, to: files))
    }

    func testTheAdapterCarriesTheReachedFlagFromTheTransportWindows() throws {
        client = UsageClient(executable: try startServer().path, requestTimeout: 15)
        let t = Date().timeIntervalSince1970
        try scenario(account: "acct-one", used: 80, reset: t + 3000, reached: true)
        let polled = try poll()
        XCTAssertEqual(polled.windows.first?.limitReached, true, "the transport derives the flag from rateLimitReachedType")
        XCTAssertEqual(HistoryQuotaObservation.from(polled.windows, time: t, account: polled.identity).map(\.limitReached), [true])
        record(polled, at: t)
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isQuota).map(\.limitReached), [true], "the recorded sample says reached")
    }

    func testAnExhaustedLimitShowsNothingLeftWhetherRecordingWorkedOrFailedAndThroughAWarmCache() throws {
        client = UsageClient(executable: try startServer().path, requestTimeout: 15)
        let t = Date().timeIntervalSince1970
        let probe = { () throws -> (windows: [WindowItem], identity: String) in try self.scenario(account: "acct-one", used: 40, reset: t + 3000); return try self.poll() }
        let first = try probe()
        seedCalibration(identity: first.identity, now: t)
        record(first, at: t - 120)
        // 1) Not reached: a converted estimate, and the warm cache serves the same block.
        let open = budget(first, now: t - 100)
        XCTAssertEqual(window(open)?["converted"] as? Bool, true, "\(open)")
        let warm = try XCTUnwrap(budget(first, now: t - 90)["generatedAt"] as? Double), computed = try XCTUnwrap(open["generatedAt"] as? Double)
        XCTAssertEqual(warm, computed, accuracy: 1e-3, "warm")   // JSON text may lose the last bit of a Double on Linux
        // 2) The poll says the limit is reached at 80%. Recording FAILS (nothing is written), yet the live reading wins, cache included.
        try scenario(account: "acct-one", used: 80, reset: t + 3000, reached: true)
        let reached = try poll()
        let withoutRecording = budget(reached, now: t - 80)
        XCTAssertEqual(window(withoutRecording)?["limitReached"] as? Bool, true)
        XCTAssertEqual(window(withoutRecording)?["converted"] as? Bool, false)
        XCTAssertEqual(window(withoutRecording)?["remainingPercent"] as? Double, 0)
        XCTAssertTrue((window(withoutRecording)?["outlook"] as? [Any])?.isEmpty ?? false)
        // 3) Recording then works: the same through the production adapter, cold and warm.
        record(reached, at: t - 70)
        for cache in [false, true, true] {
            let w = try XCTUnwrap(window(budget(reached, now: t - 60, cache: cache)))
            XCTAssertEqual(w["limitReached"] as? Bool, true); XCTAssertEqual(w["converted"] as? Bool, false)
            XCTAssertEqual(w["remainingPercent"] as? Double, 0); XCTAssertTrue(w["remainingCredits"] is NSNull)
        }
        let decoded = try XCTUnwrap(BudgetReport.checkedBlock(budget(reached, now: t - 50), now: t - 50))
        XCTAssertNil(decoded.semanticProblem())
        // 4) The limit clears (a new cycle): the estimate comes back from the new reading, never the stale reached state.
        try scenario(account: "acct-one", used: 5, reset: t + 18000)
        let fresh = try poll()
        record(fresh, at: t - 45)
        let afterReset = budget(fresh, now: t - 40)
        // The window must be there (an absent one fails), on its new cycle, no longer reached.
        let after = try XCTUnwrap(window(afterReset), "the new cycle's window is shown")
        XCTAssertEqual(after["limitReached"] as? Bool, false)
        XCTAssertEqual(after["usedPercent"] as? Double, 5)
    }

    func testAnAccountSwitchBetweenPollsNeverShowsTheOldAccountsActivityEvenWithAWarmCache() throws {
        client = UsageClient(executable: try startServer().path, requestTimeout: 15)
        let t = Date().timeIntervalSince1970
        try scenario(account: "acct-one", used: 30, reset: t + 3000)
        let one = try poll()
        seedCalibration(identity: one.identity, model: "gpt-6-luna", now: t)
        record(one, at: t - 200)
        let warm = budget(one, now: t - 190)
        XCTAssertEqual(warm["account"] as? String, "match")
        XCTAssertEqual(window(warm)?["id"] as? String, "codex:primary")
        // The person switches account. The first poll of the new account is not recorded yet: the budget is not the old account's.
        try scenario(account: "acct-two", used: 10, reset: t + 3000)
        let two = try poll()
        XCTAssertNotEqual(two.identity, one.identity)
        let before = budget(two, now: t - 150)
        XCTAssertEqual(before["account"] as? String, "mismatch", "\(before)")
        XCTAssertTrue((before["windows"] as? [Any])?.isEmpty ?? false)
        XCTAssertFalse(String(decoding: (try? JSONSerialization.data(withJSONObject: before)) ?? Data(), as: UTF8.self).contains("luna"))
        // Recorded: the new account's own windows only, with none of the old account's activity.
        record(two, at: t - 140)
        let after = budget(two, now: t - 130)
        XCTAssertEqual(after["account"] as? String, "match")
        XCTAssertTrue(String(decoding: (try? JSONSerialization.data(withJSONObject: after)) ?? Data(), as: UTF8.self).contains("luna") == false)
        XCTAssertEqual(window(after)?["usedPercent"] as? Double, 10)
        // Back to the first account within the heartbeat: the switch is recorded as a sample, so the timeline sees A again.
        try scenario(account: "acct-one", used: 30, reset: t + 3000)
        let back = try poll()
        record(back, at: t - 120)
        XCTAssertEqual(budget(back, now: t - 110)["account"] as? String, "match")
        let recorded = UsageHistoryStore.load(files).filter { $0.isQuota && $0.t >= t - 200 }
        XCTAssertEqual(recorded.map(\.acct), [one.identity, two.identity, one.identity].map { HistoryKeys.account($0, salt: files.salt() ?? "") }, "every transition is a sample")
    }
}
#endif
