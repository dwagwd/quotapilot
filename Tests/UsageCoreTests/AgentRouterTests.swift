import XCTest
@testable import UsageCore

final class AgentRouterTests: XCTestCase {
    private func item(_ id: String, used: Double, reset: Double = 100_000, limited: Bool = false) -> WindowItem {
        WindowItem(id: id, name: id, window: QuotaWindow(usedPercent: used, windowDurationMins: 300, resetsAt: reset), limitReached: limited)
    }
    private var current: [WindowItem] {
        [item("codex:primary", used: 32), item("claude:five_hour:primary", used: 24), item("claude:seven_day:primary", used: 92)]
    }

    func testPassiveQuotaNeedsAFreshVerifiedReadingBeforeAndAfterReset() {
        let now = 10_000.0
        let codex = item("codex:primary", used: 50)
        var bridge = item("antigravity:pro-weekly:primary", used: 20, reset: now + 60)
        bridge.observedAt = now - BridgeSnapshots.freshFor
        XCTAssertEqual(AgentRouter.headroom(items: [bridge], now: now).first?.headroom, 80)
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("antigravity"), items: [codex, bridge], now: now).agent, "antigravity")

        let stale = AgentRouter.assign(.web, rules: [.web: "antigravity"], preference: .auto,
                                       items: [codex, bridge], now: now + 1, known: ["antigravity"])
        XCTAssertEqual(stale.agent, "codex")
        XCTAssertEqual(stale.reason, "ruleQuotaUnavailable")

        bridge.observedAt = now
        bridge.bridgeRoutingVerified = false
        XCTAssertTrue(AgentRouter.headroom(items: [bridge], now: now).isEmpty)
        bridge.bridgeRoutingVerified = true
        XCTAssertTrue(AgentRouter.headroom(items: [bridge], now: now + 60).isEmpty)

        var refreshed = item(bridge.id, used: 5, reset: now + 3600)
        refreshed.observedAt = now + 61
        XCTAssertEqual(AgentRouter.headroom(items: [refreshed], now: now + 61).first?.headroom, 95)
    }

    func testGrokAllowanceCannotSupplyRoutingHeadroom() {
        let allowance = item("grok:weekly:primary", used: 15)
        XCTAssertEqual(AgentRouter.agentID(windowID: allowance.id), "grok")
        XCTAssertTrue(AgentRouter.headroom(items: [allowance], now: 0).isEmpty)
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

    func testAutomaticPicksTheMostHeadroomAmongDispatchableAgentsOnly() {
        // Antigravity has the most room but the skills cannot hand work to it, so Automatic leaves it out.
        let decision = AgentRouter.decide(preference: .auto, items: three, now: 0)
        XCTAssertEqual(decision.agent, "claude")
        XCTAssertEqual(decision.reason, "mostHeadroom")
        XCTAssertEqual(decision.agents.map(\.provider), ["codex", "claude", "antigravity"])
    }

    func testPreferAnyAgentAndFallBackToTheBestOther() {
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("cursor"), items: three + [item("cursor:primary", used: 30)], now: 0).agent, "cursor")
        // The preferred agent has no quota reading: the best other agent takes the work.
        let missing = AgentRouter.decide(preference: .prefer("cursor"), items: three, now: 0)
        XCTAssertEqual(missing.agent, "claude")
        XCTAssertEqual(missing.reason, "preferredLow")
        let exhausted = three + [item("cursor:primary", used: 100, limited: true)]
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("cursor"), items: exhausted, now: 0).agent, "claude")
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("antigravity"), items: three, now: 0).agent, "antigravity", "named agents are honoured")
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
        XCTAssertEqual(pick.agent, "claude"); XCTAssertEqual(pick.reason, "ruleMissing")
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

    func testAlertAdviceSwitchesOnlyToAnAgentTheSkillsCanUse() {
        let items = [item("codex:primary", used: 96), item("claude:five_hour:primary", used: 40), item("antigravity:gemini:primary", used: 10)]
        XCTAssertEqual(quotaAlertAdvice(provider: "codex", items: items, now: 0), .switchTo(agent: "claude", headroom: 60))
        let onlyAntigravity = [item("codex:primary", used: 96), item("antigravity:gemini:primary", used: 10)]
        XCTAssertNil(quotaAlertAdvice(provider: "codex", items: onlyAntigravity, now: 0))
        // A Codex model bucket alert is a Codex alert: never a switch to "codex_spark".
        let spark = [item("codex:primary", used: 96), item("codex_spark:primary", used: 5), item("claude:five_hour:primary", used: 40)]
        XCTAssertNotEqual(quotaAlertAdvice(provider: "codex_spark", items: spark, now: 0), .switchTo(agent: "codex_spark", headroom: 95))
    }

    // MARK: Codex limit-id buckets, detection, CLI/UI consistency

    func testEveryCodexLimitIdBucketCountsAsTheAgentCodex() {
        XCTAssertEqual(AgentRouter.agentID(windowID: "codex:primary"), "codex")
        XCTAssertEqual(AgentRouter.agentID(windowID: "codex_spark:secondary"), "codex")
        XCTAssertEqual(AgentRouter.agentID(windowID: "spark:primary"), "codex")
        XCTAssertEqual(AgentRouter.agentID(windowID: "claude:five_hour:primary"), "claude")
        XCTAssertEqual(AgentRouter.agentID(windowID: "cursor:primary"), "cursor")
        let items = [item("codex:primary", used: 90), item("codex_spark:primary", used: 5), item("spark:secondary", used: 20), item("claude:five_hour:primary", used: 70)]
        let rooms = AgentRouter.headroom(items: items, now: 0)
        XCTAssertEqual(rooms.map(\.provider), ["codex", "claude"], "buckets are not ranked as separate agents")
        XCTAssertEqual(rooms.first?.headroom, 10, "only the main codex windows decide, model-only buckets do not")
        let decision = AgentRouter.decide(preference: .auto, items: items, now: 0)
        XCTAssertEqual(decision.agent, "claude")
        // An exhausted model-only bucket never routes work away from Codex.
        let sparkOut = [item("codex:primary", used: 20), item("codex_spark:primary", used: 100, limited: true), item("claude:five_hour:primary", used: 70)]
        XCTAssertEqual(AgentRouter.decide(preference: .auto, items: sparkOut, now: 0).agent, "codex")
        XCTAssertEqual(AgentRouter.headroom(items: sparkOut, now: 0).first { $0.provider == "codex" }?.headroom, 80)
        XCTAssertEqual(AgentRouter.assign(.web, rules: [.web: "codex"], preference: .auto, items: sparkOut, now: 0, known: []).reason, "rule")
        XCTAssertNil(quotaAlertAdvice(provider: "codex_spark", items: sparkOut, now: 0), "Codex itself has room")
        // Still listed as Codex when only a model bucket reports.
        XCTAssertEqual(AgentRouter.routableAgents(items: [item("codex_spark:primary", used: 5)]).first { $0.id == "codex" }?.hasQuota, true)
        XCTAssertEqual(AgentRouter.routableAgents(items: items).map(\.id), ["codex", "claude"])
    }

    func testRouteOutputContractWithOtherQuotaAgents() {
        let items = three + [item("cursor:primary", used: 1)]
        for kind in TaskKind.allCases {
            let pick = AgentRouter.assign(kind, rules: [:], preference: .auto, items: items, now: 0, known: [])
            XCTAssertTrue(["codex", "claude"].contains(pick.agent ?? "none"), "Automatic prints only codex or claude")
        }
        let named = AgentRouter.assign(.web, rules: [.web: "cursor"], preference: .auto, items: items, now: 0, known: ["cursor"])
        XCTAssertEqual(named.agent, "cursor"); XCTAssertEqual(named.reason, "rule")
    }

    func testRoutableListMatchesWhatTheCommandLineAccepts() {
        let list = AgentRouter.routableAgents(items: three + [item("cursor:primary", used: 1)],
                                              otherDetected: ["gemini", "deepseek", "local-ollama", "somethingnew"])
        for agent in list { XCTAssertTrue(AgentCatalog.isKnown(agent.id), "\(agent.id) is offered, so the CLI must accept it") }
        XCTAssertFalse(list.contains { $0.id == "local-ollama" })
        // Modes need quota numbers; every quota agent is a catalog agent.
        XCTAssertTrue(AgentCatalog.quotaAgents.allSatisfy(AgentCatalog.isKnown))
        XCTAssertTrue(AgentCatalog.isQuotaAgent("cursor")); XCTAssertFalse(AgentCatalog.isQuotaAgent("gemini"))
    }

    func testInstalledAgentsDoNotDependOnRecentLogs() {
        let present: Set<String> = ["/h/.gemini", "/h/.grok", "/Applications/Cursor.app"]
        let found = AgentCatalog.installedAgents(home: "/h", exists: { present.contains($0) })
        XCTAssertEqual(found, ["gemini", "grok", "cursor"])
        // A rule naming an installed agent holds even with no token logs and no windows.
        let pick = AgentRouter.assign(.web, rules: [.web: "gemini"], preference: .auto, items: [item("codex:primary", used: 10)], now: 0, known: found)
        XCTAssertEqual(pick.agent, "gemini"); XCTAssertEqual(pick.reason, "rule")
    }

    func testRenamedAppIsDetectedUnderEitherName() {
        func found(_ present: Set<String>) -> Bool { AgentCatalog.installedAgents(home: "/h", exists: { present.contains($0) }).contains("cursor") }
        for path in ["/Applications/Grok Build.app", "/h/Applications/Grok Build.app", "/Applications/Cursor.app", "/h/Applications/Cursor.app", "/h/.cursor"] {
            XCTAssertTrue(found([path]), path)
        }
        XCTAssertTrue(found(["/Applications/Grok Build.app", "/Applications/Cursor.app"]))
        XCTAssertFalse(found([])); XCTAssertFalse(found(["/h/.grok"]), "the terminal program is its own agent")
    }

    func testReadingStoredBeforeTheRenameShowsTheNewName() throws {
        for (stored, shown) in [("Cursor · on-demand spend cap", "Grok Build · on-demand spend cap"), ("Cursor", "Grok Build"),
                                ("Grok Build · on-demand spend cap", "Grok Build · on-demand spend cap"), ("Cursors", "Cursors")] {
            let json = """
            {"provider":"cursor","account":"a","updatedAt":100,"limits":{"rateLimitsByLimitId":{"cursor:spend":{"limitId":"cursor:spend","limitName":"\(stored)","primary":{"usedPercent":25}}}}}
            """
            let snapshot = try JSONDecoder().decode(ProviderSnapshot.self, from: Data(json.utf8))
            XCTAssertTrue(snapshot.isValid(now: 101, expectedProvider: "cursor"))
            let window = try XCTUnwrap(snapshot.windows().first)
            XCTAssertEqual(window.name, shown); XCTAssertEqual(window.id, "cursor:spend:primary")
            XCTAssertEqual(window.window.usedPercent, 25); XCTAssertEqual(window.observedAt, 100)
        }
        XCTAssertEqual(AgentCatalog.currentWindowName("Cursor", windowID: "claude:x"), "Cursor", "only the renamed product's own windows")
    }

    func testRenamedProductAndItsTerminalProgramHaveDifferentNames() {
        XCTAssertEqual(AgentCatalog.displayName("cursor"), "Grok Build"); XCTAssertEqual(AgentCatalog.displayName("grok"), "Grok Build TUI")
        XCTAssertEqual(Companion.agentName(windowID: "cursor:spend:primary"), "Grok Build"); XCTAssertEqual(Companion.agentName(windowID: "grok:x"), "Grok Build TUI")
    }

    func testRuleLowQuotaFallbackFollowsTheMode() {
        let items = [item("codex:primary", used: 20), item("claude:five_hour:primary", used: 60), item("cursor:primary", used: 99)]
        let pick = AgentRouter.assign(.web, rules: [.web: "cursor"], preference: .prefer("claude"), items: items, now: 0, known: ["cursor"])
        XCTAssertEqual(pick.agent, "claude", "Claude first, though Codex has more room"); XCTAssertEqual(pick.reason, "ruleLowQuota")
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
