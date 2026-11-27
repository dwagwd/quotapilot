import XCTest
@testable import UsageCore

final class QuotaEstimatorTests: XCTestCase {
    func testResetAfterParsing() {
        XCTAssertEqual(LimitHitParser.resetAfter("your quota will reset after 113h0m4s."), 113 * 3600 + 4)
        XCTAssertEqual(LimitHitParser.resetAfter("resets in 2h 5m"), 2 * 3600 + 300)
        XCTAssertEqual(LimitHitParser.resetAfter("please retry after 90s"), 90)
        XCTAssertNil(LimitHitParser.resetAfter("no time here"))
    }

    func testLimitLineParsing() {
        let line = #"{"type":"error","timestamp":"2026-11-27T05:00:00Z","message":"Error: You have exhausted your capacity on this model. Your quota will reset after 3h12m5s."}"#
        let hit = LimitHitParser.parse(provider: "gemini", line: line)!
        let expected: Double = 11525
        XCTAssertEqual(hit.resetsAt! - hit.at, expected)
        XCTAssertNil(LimitHitParser.parse(provider: "gemini", line: #"{"type":"gemini","tokens":{"input":5}}"#))
        // A limit text without any timestamp is ignored unless the caller gives one.
        XCTAssertNil(LimitHitParser.parse(provider: "grok", line: "rate limit exceeded"))
        XCTAssertEqual(LimitHitParser.parse(provider: "grok", line: "rate limit exceeded", fallbackTime: 10)?.at, 10)
    }

    func testGeminiTierFromPlanOrHistory() {
        XCTAssertEqual(QuotaEstimator.geminiDailyLimit(planID: "google_ai_ultra", pastDays: []), 2000)
        XCTAssertEqual(QuotaEstimator.geminiDailyLimit(planID: "oauth_personal", pastDays: [(400, false)]), 1000)
        // A 1,200-request day without a limit means at least the 1,500 tier: raised automatically, no budget to type.
        XCTAssertEqual(QuotaEstimator.geminiDailyLimit(planID: "oauth_personal", pastDays: [(1200, false), (300, false)]), 1500)
        // A day that hit the limit at ~1,480 pins the nearest tier.
        XCTAssertEqual(QuotaEstimator.geminiDailyLimit(planID: nil, pastDays: [(1480, true)]), 1500)
    }

    func testGeminiWindowAndLimitMessage() {
        let now = 1_800_000_000.0
        let w = QuotaEstimator.geminiWindow(callsToday: 750, dailyLimit: 1500, latestHit: nil, now: now)
        XCTAssertEqual(w.window.validUsedPercent, 50)
        XCTAssertTrue(w.estimated)
        XCTAssertGreaterThan(w.window.resetsAt!, now)
        let hit = LimitHit(provider: "gemini", at: now - 60, resetsAt: now + 7200)
        let limited = QuotaEstimator.geminiWindow(callsToday: 750, dailyLimit: 1500, latestHit: hit, now: now)
        XCTAssertTrue(limited.limitReached)
        XCTAssertEqual(limited.window.resetsAt, now + 7200)
        let pace = PaceEngine.evaluate(items: [limited], now: now, agents: ["gemini"]).first!
        XCTAssertEqual(pace.level, .pause)
        XCTAssertEqual(pace.resumeAt, now + 7200)
    }

    func testLearnedCapacityKeepsLowestAndPaces() {
        var q = QuotaEstimator.learn(nil, tokensBeforeHit: 10_000_000, windowSeconds: 7 * 86400, at: 100)!
        q = QuotaEstimator.learn(q, tokensBeforeHit: 8_000_000, windowSeconds: 7 * 86400, at: 200)!
        XCTAssertEqual(q.capacityTokens, 8_000_000)
        XCTAssertEqual(q.samples, 2)
        let w = QuotaEstimator.learnedWindow(provider: "grok", learned: q, tokensInWindow: 2_000_000, latestHit: nil, now: 1_000_000)
        XCTAssertEqual(w.window.validUsedPercent, 25)
        XCTAssertEqual(w.id, "grok:estimated")
    }

    func testEstimatesNeverSurge() {
        let now = 1_800_000_000.0
        let w = QuotaEstimator.geminiWindow(callsToday: 0, dailyLimit: 1000, latestHit: nil, now: now)
        let pace = PaceEngine.evaluate(items: [w], now: now, agents: ["gemini"]).first!
        XCTAssertNotEqual(pace.level, .surge)
        XCTAssertTrue(pace.estimated)
    }

    func testEstimateFromLedger() {
        let now = 1_800_000_000.0
        var ledger = AgentTokenLedger()
        for i in 0..<30 {
            ledger.add(AgentTokenEvent(provider: "gemini", timestamp: now - Double(i) * 60, usage: TokenBreakdown(input: 100, output: 10),
                                       dedupeKey: "g\(i)", model: "gemini-3-pro"))
        }
        let hitAt = now - 3600
        ledger.add(AgentTokenEvent(provider: "grok", timestamp: hitAt - 100, usage: TokenBreakdown(input: 900_000, output: 100_000),
                                   dedupeKey: "x1", model: "grok-5"))
        let result = QuotaEstimator.estimate(ledger: ledger, hits: [LimitHit(provider: "grok", at: hitAt, resetsAt: nil)],
                                             geminiPlan: "google_ai_pro", learned: [:], now: now)
        XCTAssertEqual(result.learned["grok"]?.capacityTokens, 1_000_000)
        let gemini = result.windows.first { $0.id == "gemini:estimated_day" }!
        XCTAssertLessThanOrEqual(gemini.window.validUsedPercent!, 2.1)   // ≤30 of 1,500 today
        XCTAssertNotNil(result.windows.first { $0.id == "grok:estimated" })
        // Learning is idempotent for the same hit.
        let again = QuotaEstimator.estimate(ledger: ledger, hits: [LimitHit(provider: "grok", at: hitAt, resetsAt: nil)],
                                            geminiPlan: nil, learned: result.learned, now: now)
        XCTAssertEqual(again.learned["grok"]?.samples, 1)
    }
}
