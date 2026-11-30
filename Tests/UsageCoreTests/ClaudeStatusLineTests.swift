import XCTest
@testable import UsageCore

final class ClaudeStatusLineTests: XCTestCase {
    private func directory(with json: String?) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-sl-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let json { try Data(json.utf8).write(to: dir.appendingPathComponent("claude.json")) }
        return dir
    }
    private func snapshot(updatedAt: Double) -> String {
        """
        {"provider":"claude","account":"abc","updatedAt":\(updatedAt),"limits":{"rateLimitsByLimitId":{
          "claude:five_hour":{"limitName":"Claude Code","primary":{"usedPercent":23.5,"resetsAt":\(updatedAt + 3600),"windowDurationMins":300}},
          "claude:seven_day":{"limitName":"Claude Code","primary":{"usedPercent":41.2,"resetsAt":\(updatedAt + 86400),"windowDurationMins":10080}}}}}
        """
    }

    func testLatestReadingKeepsItsTimeAndBecomesStaleInsteadOfDisappearing() throws {
        let now = 1_796_000_000.0
        let fresh = try XCTUnwrap(ClaudeStatusLine.latest(directory: directory(with: snapshot(updatedAt: now - 60)), now: now))
        XCTAssertFalse(fresh.isStale(now: now)); XCTAssertEqual(fresh.updatedAt, now - 60)
        XCTAssertEqual(fresh.snapshot.limits.windows().map(\.id).sorted(), ["claude:five_hour:primary", "claude:seven_day:primary"])
        let old = try XCTUnwrap(ClaudeStatusLine.latest(directory: directory(with: snapshot(updatedAt: now - 7200)), now: now))
        XCTAssertTrue(old.isStale(now: now)); XCTAssertEqual(old.snapshot.limits.windows().count, 2, "stale data is still there, shown greyed")
    }

    func testCurrentWindowsDropExpiredAndTooOldReadings() throws {
        let t0 = 1_796_000_000.0
        let reading = try XCTUnwrap(ClaudeStatusLine.latest(directory: directory(with: snapshot(updatedAt: t0)), now: t0))
        func ids(_ now: Double) -> [String] { ClaudeStatusLine.currentWindows(reading, now: now).map(\.id).sorted() }
        XCTAssertEqual(ids(t0 + 60), ["claude:five_hour:primary", "claude:seven_day:primary"])
        // five_hour resets at t0 + 3600: after that only the seven-day window is left.
        XCTAssertEqual(ids(t0 + 3601), ["claude:seven_day:primary"])
        XCTAssertEqual(ids(t0 + 86401), [], "both resets have passed")
        XCTAssertEqual(ids(t0 - 10), [], "a snapshot from the future is not trusted")
    }

    func testFiveHourReadingOlderThanTheCapIsUnknownEvenBeforeItsReset() throws {
        let t0 = 1_796_000_000.0
        let json = """
        {"provider":"claude","account":"abc","updatedAt":\(t0),"limits":{"rateLimitsByLimitId":{
          "claude:five_hour":{"limitName":"Claude Code","primary":{"usedPercent":20,"resetsAt":\(t0 + 20 * 3600),"windowDurationMins":300}},
          "claude:seven_day":{"limitName":"Claude Code","primary":{"usedPercent":40,"resetsAt":\(t0 + 3 * 86400),"windowDurationMins":10080}}}}}
        """
        let reading = try XCTUnwrap(ClaudeStatusLine.latest(directory: directory(with: json), now: t0))
        XCTAssertEqual(ClaudeStatusLine.currentWindows(reading, now: t0 + 5 * 3600).count, 2)
        XCTAssertEqual(ClaudeStatusLine.currentWindows(reading, now: t0 + 7 * 3600).map(\.id), ["claude:seven_day:primary"])
        XCTAssertEqual(ClaudeStatusLine.currentWindows(reading, now: t0 + 2 * 86400).map(\.id), ["claude:seven_day:primary"])
    }

    func testShareSkipsAWindowWhoseResetHasPassed() {
        let now = 1_796_000_000.0
        func item(_ reset: Double) -> WindowItem {
            WindowItem(id: "claude:five_hour:primary", name: "Claude", window: QuotaWindow(usedPercent: 30, windowDurationMins: 300, resetsAt: reset))
        }
        let none = ContributionReport.windowUses(items: [item(now - 1)], now: now, tokensSince: { _, _ in TokenBreakdown() }, model: { _ in nil })
        XCTAssertTrue(none.isEmpty)
        let one = ContributionReport.windowUses(items: [item(now + 600)], now: now, tokensSince: { _, _ in TokenBreakdown() }, model: { _ in nil })
        XCTAssertEqual(one.count, 1)
    }

    func testNoFileOrANonClaudeFileMeansNoData() throws {
        XCTAssertNil(ClaudeStatusLine.latest(directory: try directory(with: nil)))
        XCTAssertNil(ClaudeStatusLine.latest(directory: try directory(with: "not json")))
    }

    /// QuotaPilot never uses the Claude login: nothing in the program names the credentials, the keychain item or the usage endpoint.
    func testSourcesNeverTouchTheClaudeLoginOrItsUsageEndpoint() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let forbidden = ["oauth/usage", "Claude Code-credentials", "claudeAiOauth", ".credentials.json", "oauth-2025-04-20", "accessToken"]
        for folder in ["Sources", "scripts", "desktop/QuotaPilotTray"] {
            guard let walker = FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil) else { continue }
            for case let url as URL in walker where ["swift", "py", "cs", "sh"].contains(url.pathExtension) && !url.path.contains("/bin/") && !url.path.contains("/obj/") && !url.path.contains("/tests/") {
                let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                for word in forbidden { XCTAssertFalse(text.contains(word), "\(url.lastPathComponent) mentions \(word)") }
            }
        }
    }
}
