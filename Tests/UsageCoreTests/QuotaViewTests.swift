import XCTest
@testable import UsageCore

/// The "All agents" token total sums the session logs on this computer. Nothing logged here is "—" with a reason, never "0".
final class QuotaViewTests: XCTestCase {
    private let l = L10n(.english)

    func testZeroIsADashAndNeverZero() {
        XCTAssertFalse(TokenTotalDisplay.isKnown(0))
        XCTAssertEqual(TokenTotalDisplay.text(0, l), "—")
        XCTAssertEqual(TokenTotalDisplay.title(0, l), "All agents —")
        XCTAssertNotNil(TokenTotalDisplay.reason(0, l))
        XCTAssertTrue(TokenTotalDisplay.reason(0, l)!.contains("another computer"))
    }

    func testARealTotalIsShownAsBefore() {
        XCTAssertTrue(TokenTotalDisplay.isKnown(766_622_804))
        XCTAssertEqual(TokenTotalDisplay.title(766_622_804, l), "All agents 766.6M")
        XCTAssertNil(TokenTotalDisplay.reason(766_622_804, l))
        XCTAssertEqual(TokenTotalDisplay.text(1, l), "1")
    }

    func testBrokenNumbersAreNotKnown() {
        for bad in [-1.0, Double.nan, Double.infinity] {
            XCTAssertFalse(TokenTotalDisplay.isKnown(bad))
            XCTAssertEqual(TokenTotalDisplay.text(bad, l), "—")
        }
    }

    func testTheReasonExistsInEveryLanguage() {
        for language in WidgetLanguage.allCases where language != .system {
            let text = L10n(language).text("noLocalTokens")
            XCTAssertNotEqual(text, "noLocalTokens", language.rawValue)
            XCTAssertFalse(text.isEmpty)
        }
    }
}
