import XCTest
@testable import UsageCore

/// "Show quota as: Used / Remaining". The cases are the same as `QuotaDisplayTests` of the C# tray (desktop/QuotaPilotTray.Tests).
final class QuotaDisplayTests: XCTestCase {
    private let l = L10n(.english)

    func testPercentTextInBothModes() {
        let table: [(QuotaDisplay, Double, Bool, Bool, String)] = [
            (.used, 61, false, false, "61%"), (.used, 61, false, true, "61%"),
            (.remaining, 61, false, false, "39%"), (.remaining, 61, false, true, "39% left"),
            (.remaining, 0, false, false, "100%"), (.remaining, 0, false, true, "100% left"),
            (.remaining, 100, false, false, "0%"), (.remaining, 100, false, true, "0% left"),
            (.used, 100, false, false, "100%"), (.used, 0, false, false, "0%"),
            (.used, 7, true, false, "≈7%"), (.used, 7, true, true, "≈7%"),
            (.remaining, 7, true, false, "≈93%"), (.remaining, 7, true, true, "≈93% left"),
            (.remaining, 120, false, false, "0%"), (.remaining, -5, false, false, "100%"),
            (.used, 120, false, false, "100%"), (.used, -5, false, false, "0%"),
            // Half rounds away from zero in both modes and on both platforms (12.5 -> 13, not the half-to-even 12).
            (.used, 12.5, false, false, "13%"), (.remaining, 87.5, false, false, "13%"), (.remaining, 12.5, false, false, "88%"),
            (.used, 0.5, false, false, "1%"), (.used, 99.5, false, false, "100%"),
        ]
        for (mode, used, estimate, long, expected) in table {
            XCTAssertEqual(mode.percentText(used: used, l, estimate: estimate, long: long), expected, "\(mode) \(used) estimate \(estimate) long \(long)")
        }
    }

    func testTheBarAndTheNumberAlwaysAgree() {
        for used in stride(from: 0.0, through: 100.0, by: 7) {
            for mode in QuotaDisplay.allCases {
                let text = mode.percentText(used: used, l)
                XCTAssertEqual(text, l.number(mode.barValue(used: used), decimals: 0) + "%", "\(mode) \(used)")
            }
        }
        XCTAssertEqual(QuotaDisplay.remaining.barValue(used: 61), 39, accuracy: 0.0001)
        XCTAssertEqual(QuotaDisplay.used.barValue(used: 61), 61, accuracy: 0.0001)
    }

    func testTheTwoReadingsAddUpToOneHundred() {
        for used in [0.0, 1, 27, 49, 50.4, 61, 99, 100] {
            XCTAssertEqual(QuotaDisplay.used.shown(used: used) + QuotaDisplay.remaining.shown(used: used), 100, accuracy: 0.0001)
        }
    }

    func testTheOtherReadingRoundsTheSameWay() {
        XCTAssertEqual(QuotaDisplay.used.complementText(used: 87.5, l), "13% left")
        XCTAssertEqual(QuotaDisplay.remaining.complementText(used: 12.5, l), "13% used")
    }

    func testTheOtherReadingIsNamed() {
        XCTAssertEqual(QuotaDisplay.used.complementText(used: 61, l), "39% left")
        XCTAssertEqual(QuotaDisplay.remaining.complementText(used: 61, l), "61% used")
    }

    func testParsingIsStrictAndTheDefaultIsWhatItAlwaysWas() {
        XCTAssertEqual(QuotaDisplay.default, .used)
        XCTAssertEqual(QuotaDisplay.parse("remaining"), .remaining)
        XCTAssertEqual(QuotaDisplay.parse(" Remaining "), .remaining)
        XCTAssertEqual(QuotaDisplay.parse("USED"), .used)
        XCTAssertNil(QuotaDisplay.parse("left"))
        XCTAssertNil(QuotaDisplay.parse(""))
        XCTAssertNil(QuotaDisplay.parse(nil))
    }

    private func item(used: Double?, amount: Double? = nil, reached: Bool = false) -> WindowItem {
        WindowItem(id: "codex:primary", name: "Codex", window: QuotaWindow(usedPercent: used, windowDurationMins: 300, resetsAt: nil, remainingAmount: amount), limitReached: reached)
    }

    func testTheStatusTextOfAWindow() {
        XCTAssertEqual(item(used: 92).valueText(l), "92%")
        XCTAssertEqual(item(used: 92).valueText(l, display: .used, long: true), "92%")
        XCTAssertEqual(item(used: 92).valueText(l, display: .remaining), "8%")
        XCTAssertEqual(item(used: 92).valueText(l, display: .remaining, long: true), "8% left")
        XCTAssertEqual(item(used: 100, reached: true).valueText(l, display: .remaining, long: true), "0% left")
        XCTAssertNil(item(used: nil).valueText(l, display: .remaining))
    }

    func testAnAmountOnlyRowReadsTheSameInBothModes() {
        for mode in QuotaDisplay.allCases {
            XCTAssertEqual(item(used: nil, amount: 12).valueText(l, display: mode, long: true), "12 left", "\(mode)")
            XCTAssertEqual(item(used: nil, amount: 1500).valueText(l, display: mode), "1.5K left", "\(mode)")
        }
    }

    // MARK: storage

    func testTheSettingIsStoredInTheSharedSettingsAndOldFilesStillRead() throws {
        var settings = WidgetSettings()
        XCTAssertEqual(settings.quotaDisplayMode, .used)
        XCTAssertNil(settings.quotaDisplay, "the default is not written, so older apps see the file they always saw")
        settings.quotaDisplayMode = .remaining
        let data = try JSONEncoder().encode(settings)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"quotaDisplay\":\"remaining\""))
        XCTAssertEqual(try JSONDecoder().decode(WidgetSettings.self, from: data).quotaDisplayMode, .remaining)
        settings.quotaDisplayMode = .used
        XCTAssertNil(settings.quotaDisplay)
        // A file written before the setting existed has no key; a damaged value reads as the default.
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetSettings())) as? [String: Any])
        object.removeValue(forKey: "quotaDisplay")
        XCTAssertEqual(try JSONDecoder().decode(WidgetSettings.self, from: JSONSerialization.data(withJSONObject: object)).quotaDisplayMode, .used)
        object["quotaDisplay"] = "nonsense"
        XCTAssertEqual(try JSONDecoder().decode(WidgetSettings.self, from: JSONSerialization.data(withJSONObject: object)).quotaDisplayMode, .used)
    }

    // MARK: alerts keep their own meaning

    func testAlertsStillSayUsedWhateverIsShown() {
        let body = l.quotaAlertBody(kind: .highUsage, used: 92, resetsAt: nil, forecast: nil, advice: nil, agentName: { $0 }, now: 0)
        XCTAssertTrue(body.contains("92%"), body)
        XCTAssertTrue(body.contains(l.text("alertHighUsage")), body)
    }

    func testTheSettingTextsExistInEveryLanguage() {
        for language in WidgetLanguage.allCases where language != .system {
            let l = L10n(language)
            for key in ["quotaDisplay", "quotaDisplayUsed", "quotaDisplayRemaining", "quotaDisplayHelp"] {
                XCTAssertNotEqual(l.text(key), key, "\(key) \(language.rawValue)")
                if language != .english { XCTAssertNotEqual(l.text(key), L10n(.english).text(key), "\(key) \(language.rawValue)") }
            }
        }
    }
}
