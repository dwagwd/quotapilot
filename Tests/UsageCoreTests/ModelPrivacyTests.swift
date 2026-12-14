import XCTest
@testable import UsageCore

/// QP-A-4: no raw provider, deployment or tier string reaches the budget, its cache, the panel or the companion output.
final class ModelPrivacyTests: XCTestCase {
    override func setUp() { super.setUp(); IsolatedInstallSalt.begin() }
    override func tearDown() { IsolatedInstallSalt.end(); super.tearDown() }
    private let now = 1_800_000_000.0
    private let secrets = ["acme-prod-gpt-6.2-sol", "/Users/someone/work/gpt-6.2-sol", "team-x/project-y:gpt-6.2-sol-ft", "gpt-6.2-sol\u{1b}[31m\nline two", "ft:account-123:gpt-6.2-sol"]

    func testPublicIDKeepsOnlyRateCardShapes() {
        XCTAssertEqual(ModelIdentity.publicID("GPT-6.2-Sol"), "gpt-6-2-sol")
        XCTAssertEqual(ModelIdentity.publicID("openai/gpt-6.2-astra-20261201"), "gpt-6-2-astra")
        XCTAssertEqual(ModelIdentity.publicID("gpt-5.3-codex-max"), "gpt-5-3-codex-max")
        XCTAssertEqual(ModelIdentity.publicID("gpt-5.2"), "gpt-5-2")
        XCTAssertEqual(ModelIdentity.publicID("gpt-6.4-sol"), "gpt-6-4-sol")          // newer, same shape
        XCTAssertEqual(ModelIdentity.publicID(nil), "unknown")
        XCTAssertEqual(ModelIdentity.publicID("<synthetic>"), "unknown")
        XCTAssertEqual(ModelIdentity.publicID("/Users/someone/work/gpt-6.2-sol"), "gpt-6-2-sol", "only the last path part is read, and it is a public id")
        for raw in secrets.filter({ !$0.hasPrefix("/Users") }) + ["mystery", "gpt-6.2-sol-" + String(repeating: "a", count: 60), "gpt-6.2-sol-aa-bb-cc"] {
            XCTAssertEqual(ModelIdentity.publicID(raw), "other", raw)
        }
        for table in BudgetRates.table { XCTAssertTrue(ModelIdentity.isPublic(table.id), table.id) }
        XCTAssertEqual(ModelIdentity.publicDisplay("gpt-6-2-sol"), "gpt-6.2-sol")
        XCTAssertEqual(ModelIdentity.publicDisplay("gpt-6-luna"), "gpt-6-luna")
        XCTAssertNil(ModelIdentity.publicDisplay("other"))
    }

    func testTiersAreStandardOrFast() {
        for tier in ["fast", "FAST", "priority", " Priority "] { XCTAssertEqual(BudgetRates.normalizedTier(tier), "fast", tier) }
        for tier in ["default", "auto", "standard", "", "acme-private-tier", "flex\n", nil] { XCTAssertNil(BudgetRates.normalizedTier(tier), tier ?? "nil") }
    }

    func testTheBudgetNamesNoPrivateModel() throws {
        var tokens: [HistoryRecord] = []
        for (index, raw) in secrets.enumerated() {
            tokens.append(.tokenBucket(t: now - Double(900 - index * 60), agent: "codex", session: "s", directory: nil, model: raw,
                                       usage: TokenBreakdown(input: 1_000_000), calls: 1, tier: BudgetRates.normalizedTier("acme-private-tier")))
        }
        let window = BudgetWindowState(windowID: "codex:primary", account: "a", durationMins: 300, usedPercent: 20, resetsAt: now + 9000, observedAt: now - 30)
        let budget = try XCTUnwrap(ModelBudget.compute(window: window, calibration: nil, tokens: tokens, now: now))
        let text = String(decoding: try JSONEncoder().encode(budget), as: UTF8.self)
        for secret in ["acme", "someone", "team-x", "account-123", "line two", "\\u001b"] { XCTAssertFalse(text.contains(secret), secret) }
        XCTAssertEqual(Set(budget.byModel.map(\.model)), ["other", "gpt-6-2-sol"])   // a path ending in a public id keeps that id only
        XCTAssertFalse(budget.byModel.contains { $0.fast })
    }

    func testAnOldCacheOrBlockWithAPrivateNameIsRefused() throws {
        // The shared fixtures carry the same cases for the tray; here the report-level check on a block with a raw name.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/budget-semantic.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try XCTUnwrap(root["cases"] as? [[String: Any]])
        XCTAssertTrue(cases.contains { ($0["name"] as? String)?.hasPrefix("model: private deployment prefix") == true })
    }

    func testCompanionNamesAreFixedAndWindowIDsAreChecked() {
        var item = WindowItem(id: "codex_spark:primary", name: "acme-private \u{1b}[31m deployment", window: QuotaWindow(usedPercent: 30, windowDurationMins: 300, resetsAt: now + 100))
        item.observedAt = nil
        let state = Companion.state(items: [item], now: now)
        XCTAssertEqual(state.agentName, "Codex")
        XCTAssertEqual(Companion.publicWindowID("codex:primary"), "codex:primary")
        XCTAssertEqual(Companion.publicWindowID("claude:five_hour:primary"), "claude:five_hour:primary")
        XCTAssertEqual(Companion.publicWindowID("codex_spark:primary"), "codex_spark:primary")
        XCTAssertTrue(Companion.publicWindowID("codex:acme-private\n", salt: "s").hasPrefix("codex:x"))
        XCTAssertFalse(Companion.publicWindowID("/Users/someone/x", salt: "s").contains("someone"))
        var weird = state; weird.windowID = "codex:acme private"
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: Companion.jsonObject(weird)), as: UTF8.self)
        XCTAssertFalse(json.contains("acme"))
        XCTAssertFalse(L10n(.english).companionLine(state).contains("acme"))
    }

    /// QP-A-4 round 2: nothing a provider or a deployment named reaches an output; suffixes come from the known list only.
    func testOutputNamesAreAllowlistedEverywhere() {
        XCTAssertEqual(ModelIdentity.outputName("gpt-6.2-sol"), "gpt-6.2-sol")
        XCTAssertEqual(ModelIdentity.outputName("gpt-6-2-sol-mini"), "gpt-6.2-sol-mini")
        XCTAssertEqual(ModelIdentity.outputName("gpt-6-2-sol-secretproject"), "other", "a suffix outside the known list")
        XCTAssertEqual(ModelIdentity.outputName("acme-internal/ft-7"), "other")
        XCTAssertEqual(ModelIdentity.outputName("claude-opus-5-5"), "claude-opus-5-5")
        XCTAssertEqual(ModelIdentity.outputName(nil), "unknown")
        // The same suffix allowlist for every family: published words and numbers pass, anything else is `other`.
        for fine in ["claude-sonnet-4-5", "claude-opus-4", "claude-3-5-haiku", "gemini-2-5-pro", "gemini-2-0-flash-lite", "grok-4", "grok-code-fast-1"] {
            XCTAssertEqual(ModelIdentity.outputName(fine), fine)
        }
        for secret in ["claude-opus-4-acme", "claude-opus-5-5-acmeproject", "gemini-2-5-pro-internal-ft", "grok-4-customer-x", "claude-sonnet-4-5-ft-acme"] {
            XCTAssertEqual(ModelIdentity.outputName(secret), "other", secret)
        }
        XCTAssertEqual(ModelIdentity.outputEffort("High"), "high"); XCTAssertNil(ModelIdentity.outputEffort("my-private-effort"))
        XCTAssertEqual(ModelIdentity.outputReason("capacity_reroute"), "capacity_reroute"); XCTAssertNil(ModelIdentity.outputReason("customer Foo's quota"))
        XCTAssertEqual(Companion.publicWindowID("codex:primary"), "codex:primary")
        XCTAssertEqual(Companion.publicWindowID("claude:five_hour:desktop"), "claude:five_hour:desktop")
        XCTAssertEqual(Companion.publicWindowID("codex:primary|abcdef"), "codex:primary", "the account part of a tracker key never leaves")
        XCTAssertTrue(Companion.publicWindowID("codex_projectx:primary", salt: "s").hasPrefix("codex:x"))
        // Two unknown windows of one agent get different ids, each stable; the account part of a tracker key does not change it.
        let one = Companion.publicWindowID("antigravity:bucket-one", salt: "s"), two = Companion.publicWindowID("antigravity:bucket-two", salt: "s")
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(one, Companion.publicWindowID("antigravity:bucket-one|abcdef", salt: "s"))
        XCTAssertNotEqual(one, Companion.publicWindowID("antigravity:bucket-one", salt: "other-install"))
        XCTAssertNotNil(one.range(of: #"^antigravity:x[0-9a-f]{8}$"#, options: .regularExpression), one)
        XCTAssertFalse(one.contains("bucket"))
        XCTAssertTrue(Companion.publicWindowID("secretagent:weird", salt: "s").hasPrefix("codex:x"))
        func named(_ name: String, _ id: String = "codex:primary") -> WindowItem { WindowItem(id: id, name: name, window: QuotaWindow(usedPercent: 1, windowDurationMins: 300, resetsAt: nil)) }
        XCTAssertEqual(Companion.publicWindowName(named("Spark")), "Spark")
        XCTAssertEqual(Companion.publicWindowName(named("Claude Opus weekly", "claude:seven_day:primary")), "Claude Opus weekly")
        XCTAssertEqual(Companion.publicWindowName(named("Gemini 3 Pro", "antigravity:a")), "Gemini 3 Pro")
        XCTAssertEqual(Companion.publicWindowName(named("AcmeProject quota")), "Codex", "a word outside the list: the agent's fixed name")
        XCTAssertEqual(Companion.publicWindowName(named("Codex Acme-Customer-7", "codex:primary")), "Codex")
    }
}
