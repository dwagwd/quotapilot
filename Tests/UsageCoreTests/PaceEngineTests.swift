import XCTest
@testable import UsageCore

final class PaceEngineTests: XCTestCase {
    private let h = 3600.0
    private func item(_ id: String, used: Double, mins: Int, resetIn hours: Double?, limited: Bool = false) -> WindowItem {
        WindowItem(id: id, name: id, window: QuotaWindow(usedPercent: used, windowDurationMins: mins, resetsAt: hours.map { $0 * h }),
                   limitReached: limited)
    }
    private func short(_ p: String, _ used: Double, _ hours: Double = 2) -> WindowItem { item("\(p):primary", used: used, mins: 300, resetIn: hours) }
    private func week(_ p: String, _ used: Double, _ hours: Double) -> WindowItem { item("\(p):secondary", used: used, mins: 10080, resetIn: hours) }
    private func pace(_ items: [WindowItem], _ agent: String, settings: PaceSettings = PaceSettings()) -> AgentPace {
        PaceEngine.evaluate(items: items, now: 0, settings: settings).first { $0.provider == agent }!
    }

    func testEvenBurnIsNormal() {
        // Half the week left, 45% used: usable 45 of 90 vs 50% time → ratio 1.0.
        let p = pace([short("codex", 10), week("codex", 45, 84)], "codex")
        XCTAssertEqual(p.level, .normal)
        XCTAssertEqual(p.longRatio!, 1.0, accuracy: 0.01)
    }

    func testUnderUsedWeekSurgesOnlyIfShortWindowAllows() {
        XCTAssertEqual(pace([short("codex", 10), week("codex", 10, 72)], "codex").level, .surge)
        XCTAssertEqual(pace([short("codex", 70), week("codex", 10, 72)], "codex").level, .normal)
    }

    func testOverspentWeekThrottles() {
        XCTAssertEqual(pace([short("claude", 0), week("claude", 60, 120)], "claude").level, .throttle)
    }

    func testReservePausesUntilWeeklyReset() {
        var settings = PaceSettings(); settings.reserve = ["codex": 15]
        let p = pace([short("codex", 0), week("codex", 86, 30)], "codex", settings: settings)
        XCTAssertEqual(p.level, .pause)
        XCTAssertEqual(p.resumeAt, 30 * h)
    }

    func testShortWindowExhaustedPausesUntilShortReset() {
        let p = pace([short("claude", 97, 1.5), week("claude", 20, 150)], "claude")
        XCTAssertEqual(p.level, .pause)
        XCTAssertEqual(p.resumeAt, 1.5 * h)
    }

    func testLimitReachedPausesEvenWithoutResetTime() {
        XCTAssertEqual(pace([item("codex:secondary", used: 10, mins: 10080, resetIn: nil, limited: true)], "codex").level, .pause)
    }

    func testUnknownResetIsConservativeNotSurge() {
        let p = pace([short("codex", 0), item("codex:secondary", used: 0, mins: 10080, resetIn: nil)], "codex")
        XCTAssertEqual(p.level, .throttle)
        XCTAssertTrue(p.conservative)
    }

    func testNoReadingIsConservativeThrottle() {
        let p = pace([], "claude")
        XCTAssertEqual(p.level, .throttle)
        XCTAssertTrue(p.conservative)
    }

    func testShortWindowAloneCannotSurge() {
        XCTAssertEqual(pace([short("codex", 0)], "codex").level, .normal)
    }

    func testUseItOrLoseItBeforeWeeklyReset() {
        XCTAssertEqual(pace([short("claude", 0), week("claude", 60, 10)], "claude").level, .surge)
    }

    func testPassedResetOnUnexhaustedWindowCountsAsFresh() {
        XCTAssertNotEqual(pace([short("claude", 99, -0.5), week("claude", 20, 150)], "claude").level, .pause)
    }

    func testProjectedWaste() {
        // 40% usable, 20 h left at 1%/h → 20% expires unused.
        let w = PaceEngine.window(week("claude", 50, 20), now: 0, settings: PaceSettings(), ratePerHour: 1)!
        XCTAssertEqual(w.projectedWaste!, 20, accuracy: 0.01)
    }

    func testGateTiersAndPolicies() {
        let throttled = PaceEngine.evaluate(items: [short("codex", 85), week("codex", 20, 100)], now: 0)
        XCTAssertTrue(PaceEngine.gate(agent: "codex", tier: 1, paces: throttled).go)
        XCTAssertFalse(PaceEngine.gate(agent: "codex", tier: 2, paces: throttled).go)
        let surge = PaceEngine.evaluate(items: [short("codex", 0), week("codex", 5, 60)], now: 0)
        let g = PaceEngine.gate(agent: "codex", tier: 3, paces: surge)
        XCTAssertEqual(g.policy.effort, "high")
        XCTAssertEqual(g.policy.maxParallel, 2)
        let none = PaceEngine.gate(agent: "claude", tier: 1, paces: [])
        XCTAssertTrue(none.conservative)
    }

    func testReserveIsClamped() {
        var s = PaceSettings(); s.reserve = ["claude": 90, "codex": -5]
        XCTAssertEqual(s.reservePercent("claude"), 50)
        XCTAssertEqual(s.reservePercent("codex"), 0)
    }
}

final class SteadyRouterTests: XCTestCase {
    private let h = 3600.0
    private func w(_ id: String, _ used: Double, _ mins: Int, _ hours: Double) -> WindowItem {
        WindowItem(id: id, name: id, window: QuotaWindow(usedPercent: used, windowDurationMins: mins, resetsAt: hours * h))
    }
    /// Codex Plus barely used this week, Claude Max spent fast: steady sends work to Codex.
    private var plusBehind: [WindowItem] {
        [w("codex:primary", 10, 300, 2), w("codex:secondary", 10, 10080, 100),
         w("claude:five_hour:primary", 5, 300, 2), w("claude:seven_day:primary", 55, 10080, 100)]
    }
    private func lane(_ model: String?, _ state: LocalLane.State = .ready) -> LocalLane {
        LocalLane(backend: .ollama, port: 11434, state: state, model: model)
    }

    func testSteadyPicksPlanFurthestBehindPace() {
        // `auto` picks Claude (most headroom right now); steady picks the weekly plan furthest behind an even burn.
        let mixed = [w("codex:primary", 40, 300, 2), w("codex:secondary", 10, 10080, 100),
                     w("claude:five_hour:primary", 5, 300, 2), w("claude:seven_day:primary", 30, 10080, 100)]
        XCTAssertEqual(AgentRouter.decide(mode: .auto, items: mixed, now: 0).agent, "claude")
        let d = AgentRouter.decide(mode: .steady, items: mixed, now: 0)
        XCTAssertEqual(d.agent, "codex")
        XCTAssertEqual(d.reason, "behindPace")
        let claudeBehind = [w("codex:primary", 10, 300, 2), w("codex:secondary", 70, 10080, 100),
                            w("claude:five_hour:primary", 30, 300, 2), w("claude:seven_day:primary", 5, 10080, 100)]
        XCTAssertEqual(AgentRouter.decide(mode: .steady, items: claudeBehind, now: 0).agent, "claude")
    }

    func testSteadySkipsPausedAgent() {
        let items = [w("codex:primary", 97, 300, 2), w("codex:secondary", 5, 10080, 100),
                     w("claude:five_hour:primary", 30, 300, 2), w("claude:seven_day:primary", 50, 10080, 100)]
        XCTAssertEqual(AgentRouter.decide(mode: .steady, items: items, now: 0).agent, "claude")
    }

    func testTaskRuleStillWinsInSteady() {
        let pick = AgentRouter.assign(.implement, rules: [.implement: .claude], mode: .steady, items: plusBehind, now: 0)
        XCTAssertEqual(pick.agent, "claude")
    }

    func testLocalOnlyNeverLeavesTheMachine() {
        let rules: [TaskKind: LocalTaskRule] = [.review: .localOnly]
        let ok = AgentRouter.assignBalanced(.review, rules: [:], localRules: rules, mode: .steady, items: plusBehind,
                                            lanes: [lane("qwen3-coder:30b")], minLocalParamsB: nil, now: 0)
        XCTAssertEqual(ok.agent, "local:ollama")
        let down = AgentRouter.assignBalanced(.review, rules: [:], localRules: rules, mode: .steady, items: plusBehind,
                                              lanes: [lane(nil, .down)], minLocalParamsB: nil, now: 0)
        XCTAssertNil(down.agent)
        XCTAssertEqual(down.reason, "localUnavailable")
    }

    func testLocalFirstFallsBackToCloud() {
        let rules: [TaskKind: LocalTaskRule] = [.web: .localFirst]
        XCTAssertEqual(AgentRouter.assignBalanced(.web, rules: [:], localRules: rules, mode: .auto, items: plusBehind,
                                                  lanes: [lane("llama3.1:8b")], minLocalParamsB: nil, now: 0).agent, "local:ollama")
        XCTAssertEqual(AgentRouter.assignBalanced(.web, rules: [:], localRules: rules, mode: .auto, items: plusBehind,
                                                  lanes: [], minLocalParamsB: nil, now: 0).agent, "codex")
    }

    func testLocalAllowedIsOverflow() {
        let rules: [TaskKind: LocalTaskRule] = [.web: .localAllowed]
        // Codex behind pace: stays on the cloud plan that would otherwise waste quota.
        XCTAssertEqual(AgentRouter.assignBalanced(.web, rules: [:], localRules: rules, mode: .steady, items: plusBehind,
                                                  lanes: [lane("llama3.1:8b")], minLocalParamsB: nil, now: 0).agent, "codex")
        // Both plans spent faster than time passes: overflow to the idle local model.
        let ahead = [w("codex:primary", 10, 300, 2), w("codex:secondary", 60, 10080, 120),
                     w("claude:five_hour:primary", 10, 300, 2), w("claude:seven_day:primary", 50, 10080, 120)]
        let pick = AgentRouter.assignBalanced(.web, rules: [:], localRules: rules, mode: .steady, items: ahead,
                                              lanes: [lane("llama3.1:8b")], minLocalParamsB: nil, now: 0)
        XCTAssertEqual(pick.agent, "local:ollama")
        // Cloud all low: local takes it.
        let low = [w("codex:primary", 99, 300, 2), w("claude:five_hour:primary", 99, 300, 2)]
        XCTAssertEqual(AgentRouter.assignBalanced(.web, rules: [:], localRules: rules, mode: .auto, items: low,
                                                  lanes: [lane("llama3.1:8b")], minLocalParamsB: nil, now: 0).reason, "cloudLow")
    }

    func testMinimumLocalModelSize() {
        let rules: [TaskKind: LocalTaskRule] = [.implement: .localFirst]
        XCTAssertEqual(AgentRouter.assignBalanced(.implement, rules: [:], localRules: rules, mode: .auto, items: plusBehind,
                                                  lanes: [lane("llama3.2:3b")], minLocalParamsB: 14, now: 0).agent, "codex")
        XCTAssertEqual(AgentRouter.assignBalanced(.implement, rules: [:], localRules: rules, mode: .auto, items: plusBehind,
                                                  lanes: [lane("qwen2.5-coder:32b")], minLocalParamsB: 14, now: 0).agent, "local:ollama")
    }

    func testCloudRuleDefaultIgnoresLocal() {
        XCTAssertEqual(AgentRouter.assignBalanced(.web, rules: [:], localRules: [:], mode: .auto, items: plusBehind,
                                                  lanes: [lane("llama3.1:8b")], minLocalParamsB: nil, now: 0).agent, "codex")
    }

    func testEachPlanIsPacedAgainstItsOwnWeeklyReset() {
        // Same 50% used, but Codex resets in 12 h (use it or lose it) and Claude in 6 days (spent fast).
        let items = [w("codex:primary", 10, 300, 2), w("codex:secondary", 50, 10080, 12),
                     w("claude:five_hour:primary", 10, 300, 2), w("claude:seven_day:primary", 50, 10080, 144)]
        let paces = PaceEngine.evaluate(items: items, now: 0)
        XCTAssertEqual(paces.first { $0.provider == "codex" }?.level, .surge)
        XCTAssertEqual(paces.first { $0.provider == "claude" }?.level, .throttle)
        XCTAssertEqual(AgentRouter.decide(mode: .steady, items: items, now: 0).agent, "codex")
    }

    func testOrchestratorReserveSteersAutomaticBuildAway() {
        // Both plans on the same pace; the orchestrator's agent keeps 10% more, so automatic build goes to the other one.
        let items = [w("codex:primary", 10, 300, 2), w("codex:secondary", 40, 10080, 100),
                     w("claude:five_hour:primary", 10, 300, 2), w("claude:seven_day:primary", 40, 10080, 100)]
        var s = WidgetSettings(); s.orchestrator = "codex"
        XCTAssertEqual(s.effectivePace.reservePercent("codex"), 20)
        XCTAssertEqual(s.effectivePace.reservePercent("claude"), 10)
        XCTAssertEqual(AgentRouter.assign(.implement, rules: [:], mode: .steady, items: items, now: 0, pace: s.effectivePace).agent, "claude")
        s.orchestrator = "claude"
        XCTAssertEqual(AgentRouter.assign(.implement, rules: [:], mode: .steady, items: items, now: 0, pace: s.effectivePace).agent, "codex")
        // A manual build choice still wins.
        XCTAssertEqual(AgentRouter.assign(.implement, rules: [.implement: .claude], mode: .steady, items: items, now: 0, pace: s.effectivePace).agent, "claude")
    }

    func testSteadyModeStaysReadableByOlderApps() throws {
        var s = WidgetSettings()
        s.activeRouterMode = .steady
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        XCTAssertTrue(json.contains("\"routerMode\":\"auto\""), json)
        XCTAssertFalse(json.contains("\"steady\""))
        let decoded = try JSONDecoder().decode(WidgetSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.activeRouterMode, .steady)
        s.activeRouterMode = .preferCodex
        XCTAssertNil(s.steadyRouter)
        XCTAssertEqual(try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(s)).activeRouterMode, .preferCodex)
    }

    func testSettingsRoundTrip() throws {
        var s = WidgetSettings()
        s.localRouting = [.review: .localOnly, .web: .cloud]
        XCTAssertEqual(s.localTaskRules, ["review": "localOnly"])
        XCTAssertTrue(s.routesLocally)
        let decoded = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(decoded.localRouting[.review], .localOnly)
    }
}
