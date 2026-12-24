import XCTest
@testable import UsageCore

/// A model's price can change on a known day; usage keeps the price of the day it was used.
final class DatedPricesTests: XCTestCase {
    private let change = ModelPrices.january2027
    private let model = "gemini-3.8-flash"

    private func event(_ key: String, at time: Double, input: Double = 1_000_000) -> AgentTokenEvent {
        AgentTokenEvent(provider: "gemini", timestamp: time, usage: TokenBreakdown(input: input), dedupeKey: key, model: model)
    }

    /// The price table changes by itself, so the expected cost is taken from the lookup, whose rule has its own test.
    private func expectedCost() throws -> Double {
        try XCTUnwrap(ModelPrices.price(for: model, at: change - 600)).input + XCTUnwrap(ModelPrices.price(for: model, at: change + 600)).input
    }

    func testTheSameCallCostsTheNewPriceFromTheChangeOn() {
        for id in ["gemini-3-8-flash", "gemini-3-6-flash"] {
            XCTAssertEqual(ModelPrices.price(for: id, at: change - 1)?.input, 0.75)
            XCTAssertEqual(ModelPrices.datedPrice(id: id, at: change, table: nil)?.input, 1.5)
        }
        XCTAssertEqual(ModelPrices.price(for: "gemini-4-carbon", at: ModelPrices.december2026 - 1)?.output, 10)
        XCTAssertNil(ModelPrices.datedPrice(id: "gemini-4-carbon", at: ModelPrices.december2026, table: nil), "the table's price from then on")
    }

    func testOnlyATableRowWithANewPriceReplacesThePlannedOne() {
        let id = "gemini-3-8-flash"
        // Another model was reviewed after the change, this row still has the old price.
        let old = ModelPrice(id: id, input: 0.75, output: 3.75, cacheRead: 0.075)
        XCTAssertEqual(ModelPrices.datedPrice(id: id, at: change + 60, table: old)?.input, 1.5)
        let oldWithoutCache = ModelPrice(id: id, input: 0.75, output: 3.75)
        XCTAssertEqual(ModelPrices.datedPrice(id: id, at: change + 60, table: oldWithoutCache)?.input, 1.5)
        let new = ModelPrice(id: id, input: 2, output: 9, cacheRead: 0.2)
        XCTAssertNil(ModelPrices.datedPrice(id: id, at: change + 60, table: new))
        XCTAssertEqual(ModelPrices.datedPrice(id: id, at: change - 60, table: new)?.input, 0.75)
    }

    /// The models named in Gemini CLI's `models.ts` (2026-12-25): priced, or left out for a known reason.
    func testEveryGeminiCLIModelIsPricedOrKnowinglyLeftOut() {
        for id in ["gemini-3.8-flash", "gemini-3-flash-preview", "gemini-3-flash", "gemini-3.5-flash-lite", "gemini-3.1-flash-lite"] {
            XCTAssertNotNil(ModelPrices.price(for: id), id)
        }
        // The Pro models cost more for long prompts, and the sums do not keep the size of each call; the others are not on the price page.
        for id in ["gemini-3.1-pro-preview", "gemini-3-pro-preview", "gemini-2.5-pro", "gemini-2.5-flash", "gemini-3.5-flash"] {
            XCTAssertFalse(ModelPrices.dated.contains { $0.price.id == ModelIdentity.canonical(id) }, id)
        }
        let row = ModelPrice(id: "gemini-3-5-flash-lite", input: 1, output: 2)
        XCTAssertNil(ModelPrices.datedPrice(id: row.id, at: change, table: row), "a row in the generated table wins")
    }

    func testReportsAddBothPeriodsUnderOneModel() throws {
        let events = [event("a", at: change - 600), event("b", at: change + 600)]
        var ledger = AgentTokenLedger()
        var store = UsageStatsStore()
        for item in events { ledger.add(item); store.add(item) }
        for input in [ledger.statsInput(since: change - 3600, now: change + 3600), store.statsInput(since: change - 3600, now: change + 3600)] {
            let report = UsageReport(input)
            XCTAssertEqual(report.models.count, 1)
            XCTAssertEqual(report.calls, 2)
            XCTAssertEqual(report.costUSD, try expectedCost(), accuracy: 1e-9)
        }
        let rows = UsageBreakdown.rows(events, by: .project, since: change - 3600, until: change + 3600)
        XCTAssertEqual(rows.reduce(0) { $0 + $1.costUSD }, try expectedCost(), accuracy: 1e-9)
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
        XCTAssertEqual(try XCTUnwrap(days.first?.costUSD), try expectedCost(), accuracy: 1e-9)
    }
}
