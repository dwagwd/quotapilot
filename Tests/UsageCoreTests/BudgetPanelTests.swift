import XCTest
@testable import UsageCore

/// Seed helpers kept out of the XCTestCase: swift-corelibs-xctest (Linux, Windows) cannot instantiate a test case without arguments.
struct BudgetSeeder {
    let files: UsageHistoryFiles
    let now: Double

    func q(_ t: Double, _ used: Double, reset: Double, dur: Int = 300, acct: String?) -> HistoryRecord {
        .quota(t: t, agent: "codex", account: acct, window: "codex:primary", name: "W", durationMins: dur, used: used, resetsAt: reset)
    }
    func tok(_ t: Double, model: String = "gpt-6.2-sol", input: Double = 1_000_000, calls: Int = 1) -> HistoryRecord {
        .tokenBucket(t: t, agent: "codex", session: "s", directory: nil, model: model, usage: TokenBreakdown(input: input), calls: calls)
    }
    /// A ready calibration (`count` clean intervals a day ago) and a current reading with tokens of two models.
    func seed(count: Int = 8) -> String {
        let account = HistoryKeys.account("account-A", salt: files.salt() ?? "")!
        let start = now - 86400
        var records = [q(start, 0, reset: start + 20000, acct: account)]
        for i in 1...count {
            records.append(q(start + Double(i) * 300, Double(i), reset: start + 20000, acct: account))
            records.append(tok(start + Double(i - 1) * 300 + 60))
        }
        records.append(q(now - 60, 5, reset: now + 3000, acct: account))
        records.append(tok(now - 1800, input: 2_000_000, calls: 3))
        records.append(tok(now - 1700, model: "gpt-6-luna", input: 4_000_000, calls: 2))
        precondition(UsageHistoryStore.append(records, to: files))
        return "account-A"
    }
}

/// The "Budget by model" section (docs/PLAN-model-budget.md, B3): texts in all ten languages, and what the panel shows or hides.
final class BudgetPanelTests: XCTestCase {
    let now: Double = 1_800_000_000
    var directory: URL!
    var files: UsageHistoryFiles!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-budgetpanel-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    func seed(count: Int = 8) -> String { BudgetSeeder(files: files, now: now).seed(count: count) }

    func testEveryBudgetTextHasAllTenLanguagesAndTheSamePlaceholders() {
        let codes = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"]
        let keys = budgetTranslations.keys.sorted()
        XCTAssertGreaterThanOrEqual(keys.count, 20)
        for key in keys {
            let english = L10n.table[key]?["en"] ?? ""
            XCTAssertFalse(english.isEmpty, key)
            for code in codes {
                let text = L10n.table[key]?[code] ?? ""
                XCTAssertFalse(text.isEmpty, "\(key) \(code)")
                XCTAssertEqual(text.contains("{0}"), english.contains("{0}"), "\(key) \(code) placeholder {0}")
                XCTAssertEqual(text.contains("{1}"), english.contains("{1}"), "\(key) \(code) placeholder {1}")
                XCTAssertFalse(text.contains("%"), "\(key) \(code): no printf placeholders")
                if code != "en", !["budgetNoteTokensBehind"].contains(key) { XCTAssertNotEqual(text, english, "\(key) \(code) is still English") }
            }
        }
    }

    func testReadyPanelShowsSplitLeftOutlookCalibrationAndTheEstimateLabel() throws {
        let account = seed()
        let block = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: account, now: now))
        let panel = try XCTUnwrap(BudgetPanel.make(block, l: L10n(.english)))
        XCTAssertEqual(panel.title, "Budget by model")
        let window = try XCTUnwrap(panel.windows.first)
        XCTAssertEqual(window.id, "codex:primary"); XCTAssertEqual(window.title, "5-hour"); XCTAssertEqual(window.estimateLabel, "Estimate")
        XCTAssertNil(window.notEnough)
        XCTAssertEqual(window.usedRows.map(\.name), ["gpt-6.2-sol", "gpt-6-luna"].sorted { a, b in
            (window.usedRows.first { $0.name == a }?.percent ?? 0) > (window.usedRows.first { $0.name == b }?.percent ?? 0) }, "names from the logs, largest first")
        XCTAssertTrue(window.usedRows.allSatisfy { ($0.percent ?? -1) > 0 && ($0.percent ?? 101) <= 100 && $0.detail.hasSuffix("%") })
        XCTAssertEqual(window.unexplained?.name, "Unexplained by local logs")
        XCTAssertTrue(window.left?.hasPrefix("Left 95%") == true && window.left?.hasSuffix("credits") == true, window.left ?? "nil")
        XCTAssertFalse(window.outlook.isEmpty)
        XCTAssertTrue(window.outlook.allSatisfy { $0.detail.contains("more turns") && $0.detail.contains("tokens") && $0.percent == nil })
        XCTAssertTrue(window.calibration.hasPrefix("Calibration: 8 samples, "), window.calibration)
        XCTAssertTrue(panel.rates.hasPrefix("Rates: OpenAI rate card, read 2026-12-14"), panel.rates)
        let text = try XCTUnwrap(panel.text(windowID: "codex:primary"))
        XCTAssertTrue(text.contains("5-hour · Estimate") && text.contains("Used by model") && text.contains(panel.rates), text)
        XCTAssertNil(panel.text(windowID: "codex:secondary"))
    }

    func testTraditionalChinesePanelUsesItsOwnWords() throws {
        let account = seed()
        let block = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: account, now: now))
        let panel = try XCTUnwrap(BudgetPanel.make(block, l: L10n(.zhHant)))
        XCTAssertEqual(panel.title, "各模型額度用量")
        XCTAssertEqual(panel.windows.first?.estimateLabel, "估算")
        XCTAssertTrue(panel.windows.first?.left?.hasPrefix("剩餘 95%") == true, panel.windows.first?.left ?? "nil")
        XCTAssertEqual(panel.windows.first?.unexplained?.name, "本機記錄無法解釋的部分")
    }

    func testNotEnoughDataShowsOneLineAndNoNumbers() throws {
        let account = seed(count: 3)
        let block = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: account, now: now))
        let window = try XCTUnwrap(try XCTUnwrap(BudgetPanel.make(block, l: L10n(.english))).windows.first)
        XCTAssertEqual(window.notEnough, "Not enough data yet (3 of 8 samples)")
        XCTAssertTrue(window.usedRows.isEmpty); XCTAssertNil(window.unexplained); XCTAssertNil(window.left); XCTAssertTrue(window.outlook.isEmpty)
        XCTAssertEqual(window.lines(usedByModel: "x"), ["5-hour · Estimate", "Not enough data yet (3 of 8 samples)"])
    }

    func testAnUnavailableOrEmptyBlockDrawsNothing() throws {
        let account = seed()
        XCTAssertNil(BudgetPanel.make(nil, l: L10n(.english)))
        // Another live account: the block is the empty `accountChanged` one.
        XCTAssertNil(BudgetPanel.make(BudgetReport.liveBlock(files: files, account: "account-B", now: now), l: L10n(.english)))
        // No live account at all.
        XCTAssertNil(BudgetPanel.make(BudgetReport.liveBlock(files: files, account: nil, now: now), l: L10n(.english)))
        _ = account
    }

    func testPercentAndAgeFormatting() {
        let l = L10n(.english)
        XCTAssertEqual(BudgetPanel.percent(0, l: l), "0%"); XCTAssertEqual(BudgetPanel.percent(4.3, l: l), "4.3%"); XCTAssertEqual(BudgetPanel.percent(41.2, l: l), "41%")
        XCTAssertEqual(BudgetPanel.age(90 * 60, l: l), "1h 30min"); XCTAssertEqual(BudgetPanel.age(30, l: l), "1min"); XCTAssertEqual(BudgetPanel.age(2 * 86400 + 3 * 3600, l: l), "2d 3h")
        XCTAssertEqual(BudgetPanel.credits(1234.5, l: l), "1.2K"); XCTAssertEqual(BudgetPanel.credits(0.456, l: l), "0.46")
    }
}

/// B3-01: which account's budget the app may show (`BudgetLiveState`), and the other B3 review fixes in the panel.
final class BudgetLiveStateTests: XCTestCase {
    func block() -> BudgetBlock {
        let json = """
        {"schema":"quotapilot.budget/1","generatedAt":1,"estimate":true,"scope":"currentAccount","account":"match","unavailable":null,
         "rateCard":{"source":"s","title":"t","readAt":"2026-12-14","use":"u"},"newestTokenAt":null,"windows":[],"recording":{"enabled":true}}
        """
        return try! JSONDecoder().decode(BudgetBlock.self, from: Data(json.utf8))
    }

    func testNothingIsComputedWithoutAConfirmedLiveAccount() {
        let state = BudgetLiveState()   // startup: a persisted account is not a confirmed one, so the app never sets it
        XCTAssertNil(state.begin(now: 1000)); XCTAssertNil(state.block)
        state.setAccount(""); XCTAssertNil(state.begin(now: 1000))
    }

    func testAccountSwitchInsideAMinuteClearsAtOnceAndDoesNotWait() throws {
        let state = BudgetLiveState()
        state.setAccount("A")
        let a = try XCTUnwrap(state.begin(now: 1000))
        XCTAssertTrue(state.finish(account: a.account, generation: a.generation, block: block()))
        XCTAssertNotNil(state.block)
        XCTAssertNil(state.begin(now: 1010), "the ordinary gate holds")
        XCTAssertTrue(state.setAccount("B"))
        XCTAssertNil(state.block, "A's block is gone the moment B is confirmed")
        XCTAssertEqual(state.begin(now: 1011)?.account, "B", "an identity change bypasses the minute gate")
    }

    func testAComputationThatFinishesAfterTheSwitchIsDiscarded() throws {
        let state = BudgetLiveState()
        state.setAccount("A")
        let a = try XCTUnwrap(state.begin(now: 1000))
        state.setAccount("B")
        let b = try XCTUnwrap(state.begin(now: 1001))
        XCTAssertFalse(state.finish(account: a.account, generation: a.generation, block: block()), "A's late result is dropped")
        XCTAssertNil(state.block)
        XCTAssertNil(state.begin(now: 1002), "B's computation is still the one running; A's late finish did not free it")
        XCTAssertTrue(state.finish(account: b.account, generation: b.generation, block: block()))
        XCTAssertNotNil(state.block)
    }

    func testLogoutClearsAndABAIsNotRevivedByTheOldComputation() throws {
        let state = BudgetLiveState()
        state.setAccount("A")
        let first = try XCTUnwrap(state.begin(now: 1000))
        XCTAssertTrue(state.setAccount(nil)); XCTAssertNil(state.block); XCTAssertNil(state.begin(now: 1001))
        state.setAccount("B"); state.setAccount("A")
        XCTAssertFalse(state.finish(account: first.account, generation: first.generation, block: block()), "same account, older generation")
        XCTAssertNil(state.block)
        XCTAssertNotNil(state.begin(now: 1002))
    }

    func testPanelLeavesOutAnExpiredWindowAndUsesSingularForms() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-bp-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = UsageHistoryFiles(directory: dir)
        let seeder = BudgetSeeder(files: files, now: 1_800_000_000)
        let account = seeder.seed()
        let now = seeder.now
        let blockValue = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: account, now: now))
        XCTAssertNotNil(BudgetPanel.make(blockValue, l: L10n(.english), now: now))
        XCTAssertNil(BudgetPanel.make(blockValue, l: L10n(.english), now: now + 4000), "the window reset at now + 3000")
        // Singular forms
        var edited = blockValue
        edited.windows[0].outlook[0].turnsLeft = 1; edited.windows[0].outlook[0].tokensLeft = BudgetNull(1)
        let row = try XCTUnwrap(BudgetPanel.make(edited, l: L10n(.english), now: now)?.windows.first?.outlook.first)
        XCTAssertEqual(row.detail, "about 1 more turn · about 1 token")
        edited.windows[0].outlook[0].turnsLeft = 2
        XCTAssertTrue(try XCTUnwrap(BudgetPanel.make(edited, l: L10n(.english), now: now)?.windows.first?.outlook.first).detail.hasPrefix("about 2 more turns"))
        for code in ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"] {
            XCTAssertFalse((L10n.table["budgetTurnsOne"]?[code] ?? "").isEmpty, code); XCTAssertFalse((L10n.table["budgetTokensOne"]?[code] ?? "").isEmpty, code)
        }
        XCTAssertEqual(L10n.table["budgetNoteAssumed"]?["es"], "Tarifa supuesta (modelo no incluido en la tabla de tarifas)")
        XCTAssertFalse(L10n.table["budgetNotePartial"]?["ja"]?.contains("ウィンドウ") ?? true)
    }

    /// 0, 1 and 2 turns in every language: the real number is always in the text (a singular form never hard-codes "1"), and 1 is the only singular.
    func testTurnsAndTokensKeepTheirNumberForZeroOneAndTwoInAllTenLanguages() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-bp-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = UsageHistoryFiles(directory: dir)
        let seeder = BudgetSeeder(files: files, now: 1_800_000_000)
        let account = seeder.seed()
        let base = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: account, now: seeder.now))
        for language in WidgetLanguage.allCases where language != .system {
            for count in [0, 1, 2] {
                var edited = base
                edited.windows[0].outlook[0].turnsLeft = count; edited.windows[0].outlook[0].tokensLeft = BudgetNull(Double(count))
                let detail = try XCTUnwrap(BudgetPanel.make(edited, l: L10n(language), now: seeder.now)?.windows.first?.outlook.first).detail
                let parts = detail.components(separatedBy: " · ")
                XCTAssertEqual(parts.count, 2, "\(language) \(count): \(detail)")
                for part in parts { XCTAssertTrue(part.contains(String(count)), "\(language) \(count): \(part)"); XCTAssertFalse(part.contains("{"), part) }
                if count != 1 { for part in parts { XCTAssertFalse(part.contains("1"), "\(language) \(count) shows a 1: \(part)") } }
            }
        }
    }

    func testNextResetIsTheEarliestOneStillAhead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("qp-bp-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = UsageHistoryFiles(directory: dir)
        let seeder = BudgetSeeder(files: files, now: 1_800_000_000)
        let block = try XCTUnwrap(BudgetReport.liveBlock(files: files, account: seeder.seed(), now: seeder.now))
        let resets = block.windows.map { $0.resetsAt }.sorted()
        XCTAssertEqual(BudgetPanel.nextReset(block, after: seeder.now), resets.first)
        XCTAssertEqual(BudgetPanel.nextReset(block, after: resets[0]), resets.count > 1 ? resets[1] : nil)
        XCTAssertNil(BudgetPanel.nextReset(block, after: resets.last! + 1)); XCTAssertNil(BudgetPanel.nextReset(nil, after: 0))
    }
}
