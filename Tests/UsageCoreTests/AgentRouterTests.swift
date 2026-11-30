import XCTest
@testable import UsageCore

final class AgentRouterTests: XCTestCase {
    private func item(_ id: String, used: Double, reset: Double = 100_000, limited: Bool = false) -> WindowItem {
        WindowItem(id: id, name: id, window: QuotaWindow(usedPercent: used, windowDurationMins: 300, resetsAt: reset), limitReached: limited)
    }
    private var current: [WindowItem] {
        [item("codex:primary", used: 32), item("claude:five_hour:primary", used: 24), item("claude:seven_day:primary", used: 92)]
    }

    func testAutoUsesTightestWindowPerAgent() {
        let decision = AgentRouter.decide(mode: .auto, items: current, now: 0)
        XCTAssertEqual(decision.agent, "codex")
        XCTAssertEqual(decision.agents.first { $0.provider == "claude" }?.headroom, 8)
        XCTAssertEqual(decision.agents.first { $0.provider == "claude" }?.limitingWindow, "claude:seven_day:primary")
    }

    func testPreferenceFallsBackWhenPreferredAgentIsLow() {
        XCTAssertEqual(AgentRouter.decide(mode: .preferClaude, items: current, now: 0).agent, "codex")
        XCTAssertEqual(AgentRouter.decide(mode: .preferClaude, items: current, now: 0).reason, "preferredLow")
        XCTAssertEqual(AgentRouter.decide(mode: .preferCodex, items: current, now: 0).reason, "preferred")
    }

    func testWindowResettingSoonCountsAsReplenished() {
        var items = current
        items[2] = item("claude:seven_day:primary", used: 92, reset: 1_000)
        let decision = AgentRouter.decide(mode: .preferClaude, items: items, now: 0)
        XCTAssertEqual(decision.agent, "claude")
        XCTAssertEqual(decision.agents.first { $0.provider == "claude" }?.headroom, 76)
    }

    func testExhaustedAgentStaysUnavailableEvenIfResetIsNear() {
        // Codex is backend-limited with a reset in 10 minutes; Claude has real headroom now.
        let items = [item("codex:primary", used: 100, reset: 600, limited: true), item("claude:five_hour:primary", used: 20, reset: 7_200)]
        let decision = AgentRouter.decide(mode: .auto, items: items, now: 0)
        XCTAssertEqual(decision.agent, "claude")
        XCTAssertEqual(decision.agents.first { $0.provider == "codex" }?.headroom, 0)
        // A passed reset time without a fresh reading is not recovery either.
        let stale = [item("codex:primary", used: 100, reset: -10, limited: true), item("claude:five_hour:primary", used: 20)]
        XCTAssertEqual(AgentRouter.decide(mode: .preferCodex, items: stale, now: 0).agent, "claude")
        XCTAssertEqual(AgentRouter.assign(.web, rules: [.web: .codex], mode: .auto, items: stale, now: 0).agent, "claude")
    }

    func testAllLowOrRateLimited() {
        let items = [item("codex:primary", used: 10, limited: true), item("claude:five_hour:primary", used: 95)]
        let decision = AgentRouter.decide(mode: .auto, items: items, now: 0)
        XCTAssertNil(decision.agent)
        XCTAssertEqual(decision.reason, "allLow")
        XCTAssertEqual(AgentRouter.decide(mode: .auto, items: [], now: 0).reason, "noData")
    }

    func testTaskRulesWinUnlessThatAgentIsLow() {
        let rules: [TaskKind: TaskAssignee] = [.web: .codex, .review: .codex, .plan: .claude, .implement: .claude]
        let healthy = [item("codex:primary", used: 30), item("claude:five_hour:primary", used: 20), item("claude:seven_day:primary", used: 40)]
        XCTAssertEqual(AgentRouter.assign(.web, rules: rules, mode: .auto, items: healthy, now: 0).agent, "codex")
        XCTAssertEqual(AgentRouter.assign(.implement, rules: rules, mode: .auto, items: healthy, now: 0).agent, "claude")
        let claudeLow = AgentRouter.assign(.implement, rules: rules, mode: .auto, items: current, now: 0)
        XCTAssertEqual(claudeLow.agent, "codex")
        XCTAssertEqual(claudeLow.reason, "ruleLowQuota")
        XCTAssertEqual(AgentRouter.assign(.plan, rules: [:], mode: .preferClaude, items: current, now: 0).agent, "codex", "auto follows the quota router")
    }

    // MARK: any detected agent

    private var three: [WindowItem] {
        [item("codex:primary", used: 70), item("claude:five_hour:primary", used: 60), item("antigravity:gemini:primary", used: 20)]
    }

    func testAutomaticPicksTheMostHeadroomAmongThreeAgents() {
        let decision = AgentRouter.decide(preference: .auto, items: three, now: 0)
        XCTAssertEqual(decision.agent, "antigravity")
        XCTAssertEqual(decision.reason, "mostHeadroom")
        XCTAssertEqual(decision.agents.map(\.provider), ["codex", "claude", "antigravity"])
    }

    func testPreferAnyAgentAndFallBackToTheBestOther() {
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("cursor"), items: three + [item("cursor:primary", used: 30)], now: 0).agent, "cursor")
        // The preferred agent has no quota reading: the best other agent takes the work.
        let missing = AgentRouter.decide(preference: .prefer("cursor"), items: three, now: 0)
        XCTAssertEqual(missing.agent, "antigravity")
        XCTAssertEqual(missing.reason, "preferredLow")
        let exhausted = three + [item("cursor:primary", used: 100, limited: true)]
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("cursor"), items: exhausted, now: 0).agent, "antigravity")
    }

    func testRoutableAgentsListsQuotaAgentsAndDetectedOnes() {
        let list = AgentRouter.routableAgents(items: three, otherDetected: ["gemini", "deepseek"])
        XCTAssertEqual(list.map(\.id), ["codex", "claude", "antigravity", "deepseek", "gemini"])
        XCTAssertEqual(list.first { $0.id == "antigravity" }, RoutableAgent(id: "antigravity", name: "Antigravity", detected: true, hasQuota: true))
        XCTAssertEqual(list.first { $0.id == "gemini" }, RoutableAgent(id: "gemini", name: "Gemini", detected: true, hasQuota: false))
        // Codex and Claude stay listed when nothing is detected.
        let none = AgentRouter.routableAgents(items: [])
        XCTAssertEqual(none.map(\.id), ["codex", "claude"])
        XCTAssertEqual(none.map(\.detected), [false, false])
    }

    func testAutomaticNeverPicksAnAgentWithoutQuotaData() {
        let decision = AgentRouter.decide(preference: .auto, items: [item("codex:primary", used: 99)], now: 0)
        XCTAssertNil(decision.agent)
        let pick = AgentRouter.assign(.web, rules: [:], preference: .auto, items: [item("codex:primary", used: 99)], now: 0, known: ["gemini"])
        XCTAssertNil(pick.agent)
    }

    func testRuleCanNameAnAgentWithoutQuotaDataWhileItIsDetected() {
        let pick = AgentRouter.assign(.web, rules: [.web: "gemini"], preference: .auto, items: three, now: 0, known: ["gemini"])
        XCTAssertEqual(pick.agent, "gemini"); XCTAssertEqual(pick.reason, "rule")
    }

    func testRuleForAnAgentThatDisappearedFollowsTheRouterWithoutChangingTheRule() {
        var settings = WidgetSettings()
        settings.taskAssignments = [.web: "gemini", .plan: "antigravity"]
        let pick = AgentRouter.assign(.web, rules: settings.taskAssignments, preference: .auto, items: three, now: 0, known: [])
        XCTAssertEqual(pick.agent, "antigravity"); XCTAssertEqual(pick.reason, "ruleMissing")
        XCTAssertEqual(settings.taskAssignments[.web], "gemini", "the stored rule is kept")
    }

    func testRuleAgentWithLowQuotaFallsBackToTheBestOther() {
        let items = [item("codex:primary", used: 50), item("claude:five_hour:primary", used: 30), item("cursor:primary", used: 97)]
        let pick = AgentRouter.assign(.review, rules: [.review: "cursor"], preference: .auto, items: items, now: 0, known: ["cursor"])
        XCTAssertEqual(pick.agent, "claude"); XCTAssertEqual(pick.reason, "ruleLowQuota")
    }

    func testPreferenceRawValuesAreBackwardCompatible() {
        XCTAssertEqual(RouterPreference(raw: "preferCodex"), .prefer("codex"))
        XCTAssertEqual(RouterPreference(raw: "prefer:codex")?.raw, "preferCodex")
        XCTAssertEqual(RouterPreference(raw: "prefer:Antigravity")?.raw, "prefer:antigravity")
        XCTAssertEqual(RouterPreference.prefer("claude").raw, "preferClaude")
        XCTAssertNil(RouterPreference(raw: "prefer:"))
        XCTAssertNil(RouterPreference(raw: "prefer:a b"))
        XCTAssertNil(RouterPreference(raw: "fastest"))
    }

    func testSettingsStoreOtherAgentsWithoutBreakingOlderApps() throws {
        var settings = WidgetSettings()
        settings.routerPreference = .prefer("antigravity")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        // 0.9.x only knows `routerMode` (an enum that cannot decode other values): it must read `auto`.
        XCTAssertEqual(json?["routerMode"] as? String, "auto")
        XCTAssertEqual(json?["routerPrefer"] as? String, "antigravity")
        settings.routerPreference = .prefer("claude")
        let legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any]
        XCTAssertEqual(legacy?["routerMode"] as? String, "preferClaude")
        XCTAssertNil(legacy?["routerPrefer"])
    }

    private func decode(_ overrides: [String: Any]) throws -> WidgetSettings {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetSettings())) as? [String: Any] ?? [:]
        for (key, value) in overrides { object[key] = value }
        return try JSONDecoder().decode(WidgetSettings.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testOldSettingsAndUnknownValuesStillDecode() throws {
        let old = try decode(["routerMode": "preferCodex", "taskRules": ["web": "claude", "plan": "auto"]])
        XCTAssertEqual(old.routerPreference, .prefer("codex"))
        XCTAssertEqual(old.taskAssignments[.web], "claude")
        let odd = try decode(["routerMode": "prefer:gemini", "taskRules": ["web": "Not An Id"]])
        XCTAssertEqual(odd.routerPreference, .auto)
        XCTAssertEqual(odd.taskAssignments[.web], "auto")
        let next = try decode(["routerMode": "auto", "routerPrefer": "antigravity", "taskRules": ["web": "gemini"]])
        XCTAssertEqual(next.routerPreference, .prefer("antigravity"))
        XCTAssertEqual(next.taskAssignments[.web], "gemini")
    }

    func testAlertAdviceSwitchesToAnyAgentWithRoom() {
        let items = [item("codex:primary", used: 96), item("claude:five_hour:primary", used: 90), item("antigravity:gemini:primary", used: 10)]
        XCTAssertEqual(quotaAlertAdvice(provider: "codex", items: items, now: 0), .switchTo(agent: "antigravity", headroom: 90))
    }

    /// What `quotapilot config mode X` stores and `quotapilot config` prints must read back as the same value.
    func testConfigValuesRoundTripThroughStoredSettings() throws {
        for raw in ["auto", "preferCodex", "preferClaude", "prefer:antigravity", "prefer:cursor"] {
            var settings = WidgetSettings()
            settings.routerPreference = try XCTUnwrap(RouterPreference(raw: raw))
            let again = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
            XCTAssertEqual(again.routerPreference.raw, raw)
        }
        var settings = WidgetSettings()
        settings.taskAssignments = [.web: "gemini", .review: "codex", .plan: "auto", .implement: "antigravity"]
        let again = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(again.taskAssignments, settings.taskAssignments)
    }
}
