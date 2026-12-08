import XCTest
@testable import UsageCore

/// The reset-detection rule. The same cases, with the same numbers, run in desktop/QuotaPilotTray.Tests/QuotaResetTests.cs.
final class QuotaResetTests: XCTestCase {
    private let w = "codex:primary"
    private let r1 = 101_000.0
    private let r2 = 119_000.0   // the next window, five hours later

    private func feed(_ tracker: inout QuotaResetTracker, _ id: String? = nil, used: Double?, reset: Double?, now: Double, observed: Double? = nil) -> Bool {
        tracker.didReset(windowID: id ?? w, used: used, resetsAt: reset, observedAt: observed, now: now)
    }

    func testFirstReadingNeverNotifies() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 0, reset: r1, now: 1_000))
        var restarted = QuotaResetTracker()   // the app was closed over a reset: the first reading after the start says nothing
        XCTAssertFalse(feed(&restarted, used: 3, reset: r2, now: 101_100))
    }

    func testNormalReset() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&t, used: 85, reset: r1, now: 100_900))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100))
        XCTAssertFalse(feed(&t, used: 4, reset: r2, now: 101_160), "one notification per reset")
    }

    func testEarlyResetBeforeTheReportedTime() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 90, reset: 110_000, now: 100_000))
        XCTAssertTrue(feed(&t, used: 1, reset: 118_000, now: 100_060))
    }

    func testNoisyReadingsAreNotResets() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&t, used: 77, reset: r1 + 5, now: 100_060), "a rounded dip and a few seconds of reset-time jitter")
        XCTAssertFalse(feed(&t, used: 82, reset: r1, now: 100_120))
        XCTAssertFalse(feed(&t, used: 60, reset: r1, now: 100_180), "a fall of 22 points that is not to half")
        XCTAssertFalse(feed(&t, used: 2, reset: r1, now: 100_240), "a sharp fall with the same reset time is another account or a stale cache")
        XCTAssertFalse(feed(&t, used: 80, reset: r1 - 5_000, now: 100_300))
        XCTAssertFalse(feed(&t, used: 2, reset: r1 - 9_000, now: 100_360), "a sharp fall with an earlier reset time")
        var small = QuotaResetTracker()
        XCTAssertFalse(feed(&small, used: 5, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&small, used: 0, reset: r2, now: 101_100), "nothing to reset")
        var bare = QuotaResetTracker()
        XCTAssertFalse(feed(&bare, used: 80, reset: nil, now: 100_000))
        XCTAssertFalse(feed(&bare, used: 2, reset: nil, now: 100_060), "no reset time on either side")
    }

    func testRolledWindowWithASmallerFall() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 12, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_050), "the old reset time arrived and the window rolled over")
        var early = QuotaResetTracker()
        XCTAssertFalse(feed(&early, used: 12, reset: r1, now: 90_000))
        XCTAssertFalse(feed(&early, used: 3, reset: r2, now: 90_060), "a nine-point fall long before the old reset time is not enough")
    }

    func testMissingDataIsIgnoredAndKeepsTheState() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&t, used: nil, reset: r2, now: 101_000))
        XCTAssertFalse(feed(&t, used: .nan, reset: r2, now: 101_020))
        XCTAssertFalse(feed(&t, used: 140, reset: r2, now: 101_040))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100))
    }

    func testStaleReadingsAreIgnored() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000, observed: 100_000))
        XCTAssertFalse(feed(&t, used: 3, reset: r2, now: 101_100, observed: 100_500), "observed 10 minutes ago")
        XCTAssertFalse(feed(&t, used: 3, reset: r2, now: 101_100, observed: 101_160), "observed in the future")
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100, observed: 101_090), "the same numbers, fresh")
    }

    func testAReadingWhoseResetTimeHasPassedIsIgnored() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&t, used: 3, reset: r1, now: 101_100), "the backend still reports the old window")
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_160))
    }

    func testAVanishedResetTimeCountsAsMoved() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, used: 2, reset: nil, now: 101_100), "an unused window has no reset time")
    }

    func testFlappingReadingsReportOnce() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100))
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 101_160), "an old cached reading")
        XCTAssertFalse(feed(&t, used: 3, reset: r2, now: 101_220), "the new one again")
    }

    func testNextResetIsReportedAgain() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100))
        XCTAssertFalse(feed(&t, used: 90, reset: r2, now: 118_000))
        XCTAssertTrue(feed(&t, used: 2, reset: r2 + 18_000, now: 119_100))
    }

    func testEachWindowIsIndependent() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, "codex:primary", used: 80, reset: r1, now: 100_000))
        XCTAssertFalse(feed(&t, "codex:secondary", used: 60, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, "codex:primary", used: 3, reset: r2, now: 101_100))
        XCTAssertTrue(feed(&t, "codex:secondary", used: 1, reset: r2, now: 101_100))
        XCTAssertFalse(feed(&t, "claude:primary", used: 1, reset: r2, now: 101_100), "a window seen for the first time")
    }

    func testAFailedNotificationCanBeTriedAgain() {
        var t = QuotaResetTracker()
        XCTAssertFalse(feed(&t, used: 80, reset: r1, now: 100_000))
        XCTAssertTrue(feed(&t, used: 3, reset: r2, now: 101_100))
        t.unmark(windowID: w)
        XCTAssertFalse(feed(&t, used: 3, reset: r2, now: 101_160), "the comparison already moved on to the new window")
    }

    func testTheWindowNameInTheNotification() {
        XCTAssertEqual(QuotaResetWindowKind(durationMins: 10_080), .weekly)
        XCTAssertEqual(QuotaResetWindowKind(durationMins: 300), .hours(5))
        XCTAssertEqual(QuotaResetWindowKind(durationMins: 1_440), .hours(24))
        XCTAssertEqual(QuotaResetWindowKind(durationMins: 45), .generic)
        XCTAssertEqual(QuotaResetWindowKind(durationMins: 0), .generic)
        XCTAssertEqual(QuotaResetWindowKind(durationMins: nil), .generic)
        let en = L10n(.english)
        XCTAssertEqual(en.quotaResetBody(agent: "Codex", durationMins: 10_080), "Your weekly Codex quota just reset.")
        XCTAssertEqual(en.quotaResetBody(agent: "Claude", durationMins: 300), "Your 5-hour Claude quota just reset.")
        XCTAssertEqual(en.quotaResetBody(agent: "Codex", durationMins: nil), "Your Codex quota just reset.")
    }

    func testEveryLanguageHasTheTextsAndFillsTheirPlaceholders() {
        for code in WidgetLanguage.allCases.filter({ $0 != .system }).map(\.rawValue) {
            let l = L10n(WidgetLanguage(rawValue: code)!)
            for key in ["quotaResetNotify", "quotaResetNotifyHelp"] { XCTAssertFalse(l.text(key).isEmpty, "\(key) \(code)") }
            for minutes in [10_080, 300, 45] {
                let body = l.quotaResetBody(agent: "Codex", durationMins: minutes)
                XCTAssertTrue(body.contains("Codex"), "\(code) \(minutes)")
                XCTAssertFalse(body.contains("{"), "\(code) \(minutes): \(body)")
            }
            XCTAssertTrue(l.quotaResetBody(agent: "Codex", durationMins: 300).contains("5"), code)
        }
    }

    func testTheSettingIsOnByDefaultAndSurvivesEncoding() throws {
        var s = WidgetSettings()
        XCTAssertTrue(s.quotaResetNotifyEnabled)
        s.quotaResetNotifyEnabled = false
        let back = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(s))
        XCTAssertFalse(back.quotaResetNotifyEnabled)
        let old = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(WidgetSettings()))   // the key is simply absent
        XCTAssertTrue(old.quotaResetNotifyEnabled, "settings saved before this switch existed")
    }

    // observe(_:now:notify:), the path the macOS app uses on every refresh (M1 and L6 of the 2026-12-06 review).

    private func reading(_ used: Double, _ reset: Double, account: String? = nil, id: String? = nil) -> QuotaResetReading {
        QuotaResetReading(id: id ?? w, account: account, used: used, resetsAt: reset, observedAt: nil)
    }

    func testObserveAResetWhileTheSwitchIsOffIsNotReportedWhenItIsTurnedOn() {
        var t = QuotaResetTracker()
        XCTAssertEqual(t.observe([reading(80, r1)], now: 100_000, notify: true), [])
        XCTAssertEqual(t.observe([reading(3, r2)], now: 101_100, notify: false), [], "the switch is off: nothing is returned, but the reading is kept")
        XCTAssertEqual(t.observe([reading(4, r2)], now: 101_160, notify: true), [], "turning it on later does not report the old reset")
        XCTAssertEqual(t.observe([reading(90, r2)], now: 118_000, notify: true), [])
        XCTAssertEqual(t.observe([reading(2, r2 + 18_000)], now: 119_100, notify: true).map(\.id), [w], "the next real reset is reported")
    }

    func testObserveAnAccountSwitchIsNotAReset() {
        var t = QuotaResetTracker()
        XCTAssertEqual(t.observe([reading(80, r1, account: "a@example.com")], now: 100_000, notify: true), [])
        XCTAssertEqual(t.observe([reading(3, r2, account: "b@example.com")], now: 100_060, notify: true), [],
                       "account B with a later reset time and lower use is a switch, not a reset")
        XCTAssertEqual(t.observe([reading(3, r2, account: "a@example.com")], now: 101_100, notify: true), [],
                       "switching back starts account A over: its old 80% reading was forgotten, so 3% with a later reset is not a reset")
        var unknown = QuotaResetTracker()   // a reading without an account is tracked apart from account A's
        XCTAssertEqual(unknown.observe([reading(80, r1, account: "a@example.com")], now: 100_000, notify: true), [])
        XCTAssertEqual(unknown.observe([reading(3, r2)], now: 101_100, notify: true), [], "no account is not account A: nothing to compare with")
    }

    func testObserveARealResetOfTheSameAccountIsReported() {
        var t = QuotaResetTracker()
        XCTAssertEqual(t.observe([reading(80, r1, account: "a@example.com"), reading(60, r1, id: "claude:primary")], now: 100_000, notify: true), [])
        let found = t.observe([reading(3, r2, account: "a@example.com"), reading(61, r1, id: "claude:primary")], now: 101_100, notify: true)
        XCTAssertEqual(found.map(\.id), [w])
        XCTAssertEqual(found.first?.account, "a@example.com")
        XCTAssertEqual(t.observe([reading(4, r2, account: "a@example.com")], now: 101_160, notify: true), [], "one notification per reset")
    }
}
