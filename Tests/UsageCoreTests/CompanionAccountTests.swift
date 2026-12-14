import XCTest
@testable import UsageCore

/// QP-A-12: Pilot's reset celebration is tied to the account of the reading. The scenarios are shared with the tray (`CompanionAccountTests.cs`,
/// `Tests/Fixtures/companion-account.json`): each runs the reset tracker and the reset log across several refreshes and checks the mood after the last.
final class CompanionAccountTests: XCTestCase {
    override func setUp() { super.setUp(); IsolatedInstallSalt.begin() }
    override func tearDown() { IsolatedInstallSalt.end(); super.tearDown() }
    func testSharedScenarios() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/companion-account.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let base = try XCTUnwrap(root["base"] as? Double)
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(cases.count, 10)
        for c in cases {
            let name = c["name"] as! String
            var tracker = QuotaResetTracker()
            var log = CompanionResetLog()
            var state = CompanionState(mood: .unknown)
            let mode = WindowsPerAgent.parse(c["mode"] as? String) ?? .all
            for step in c["steps"] as! [[String: Any]] {
                let now = base + (step["now"] as! Double)
                let account = step["account"] as? String
                var items: [WindowItem] = []; var stale = Set<String>(); var readings: [QuotaResetReading] = []
                for w in step["windows"] as! [[String: Any]] {
                    let id = w["id"] as! String
                    var item = WindowItem(id: id, name: id.hasPrefix("claude") ? "Claude" : "Codex",
                                          window: QuotaWindow(usedPercent: w["used"] as? Double, windowDurationMins: Int(w["mins"] as! Double), resetsAt: now + (w["resets"] as! Double)))
                    item.isEstimate = w["estimate"] as! Bool
                    items.append(item)
                    if w["stale"] as! Bool { stale.insert(id) }
                    else if !item.isEstimate {
                        readings.append(QuotaResetReading(id: id, account: AgentRouter.agentID(windowID: id) == "codex" ? account : nil,
                                                          used: item.window.validUsedPercent, resetsAt: item.window.resetsAt, observedAt: nil))
                    }
                }
                _ = log.observe(readings, tracker: &tracker, now: now, notify: true)
                state = Companion.state(items: items, mode: mode, resets: log.resets, now: now, isStale: { stale.contains($0.id) })
            }
            let expect = c["expect"] as! [String: Any]
            XCTAssertEqual(state.mood.rawValue, expect["mood"] as? String, name)
            XCTAssertEqual(state.windowID, expect["window"] as? String, name)
        }
    }
}
