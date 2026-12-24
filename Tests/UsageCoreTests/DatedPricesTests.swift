import XCTest
@testable import UsageCore

/// A model's price can change on a known day; usage keeps the price of the day it was used.
final class DatedPricesTests: XCTestCase {
    private let change = ModelPrices.january2027
    private let model = "gemini-3.8-flash"

    private func event(_ key: String, at time: Double, input: Double = 1_000_000) -> AgentTokenEvent {
        AgentTokenEvent(provider: "gemini", timestamp: time, usage: TokenBreakdown(input: input), dedupeKey: key, model: model)
    }

    func testTheSameCallCostsTheNewPriceFromTheChangeOn() {
        XCTAssertEqual(ModelPrices.price(for: model, at: change - 1)?.input, 0.75)
        XCTAssertEqual(ModelPrices.price(for: model, at: change)?.input, 1.5)
        XCTAssertEqual(ModelPrices.price(for: "gemini-4-carbon", at: ModelPrices.december2026 - 1)?.output, 10)
        XCTAssertEqual(ModelPrices.price(for: "gemini-4-carbon", at: ModelPrices.december2026)?.output, 20)
    }

    func testATableReviewedAfterTheChangeWins() {
        XCTAssertEqual(ModelPrices.datedPrice(id: "gemini-3-8-flash", at: change + 60, reviewed: "2026-12-31")?.input, 1.5)
        XCTAssertNil(ModelPrices.datedPrice(id: "gemini-3-8-flash", at: change + 60, reviewed: "2027-01-01"))
        XCTAssertEqual(ModelPrices.datedPrice(id: "gemini-3-8-flash", at: change - 60, reviewed: "2027-06-01")?.input, 0.75)
    }

    func testReportsAddBothPeriodsUnderOneModel() {
        let events = [event("a", at: change - 600), event("b", at: change + 600)]
        var ledger = AgentTokenLedger()
        var store = UsageStatsStore()
        for item in events { ledger.add(item); store.add(item) }
        for input in [ledger.statsInput(since: change - 3600, now: change + 3600), store.statsInput(since: change - 3600, now: change + 3600)] {
            let report = UsageReport(input)
            XCTAssertEqual(report.models.count, 1)
            XCTAssertEqual(report.calls, 2)
            XCTAssertEqual(report.costUSD, 2.25, accuracy: 1e-9)
        }
        let rows = UsageBreakdown.rows(events, by: .project, since: change - 3600, until: change + 3600)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.costUSD }, 2.25, accuracy: 1e-9)
    }

    func testADayThatHoldsTheChangeIsOneRow() throws {
        // Midnight UTC is 08:00 in Taipei: both prices fall on 1 January there.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Taipei"))
        var store = UsageStatsStore()
        for item in [event("a", at: change - 600), event("b", at: change + 600)] { store.add(item, timeZone: calendar.timeZone) }
        let days = store.dailyModelUsage(since: change - 3600, now: change + 3600, calendar: calendar)
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.usage.input, 2_000_000)
        XCTAssertEqual(try XCTUnwrap(days.first?.costUSD), 2.25, accuracy: 1e-9)
    }
}
