import XCTest
@testable import UsageCore
@testable import UsageTransport

/// `quotapilot budget`, the `budget` block of `status --json` and the doctor line (docs/PLAN-model-budget.md, B2).
final class BudgetCommandTests: XCTestCase {
    var now: Double = 1_800_000_000
    var directory: URL!
    var files: UsageHistoryFiles!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-budgetcmd-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // MARK: helpers

    func resetDirectory() {
        try? FileManager.default.removeItem(at: directory)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-budgetcmd-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }

    func q(_ window: String, _ t: Double, _ used: Double, reset: Double, dur: Int, acct: String? = "a") -> HistoryRecord {
        .quota(t: t, agent: AgentRouter.agentID(windowID: window), account: acct, window: window, name: "W", durationMins: dur, used: used, resetsAt: reset)
    }
    func tok(_ t: Double, model: String? = "gpt-6.2-sol", input: Double = 1_000_000, calls: Int = 1, tier: String? = nil) -> HistoryRecord {
        .tokenBucket(t: t, agent: "codex", session: "s", directory: nil, model: model, usage: TokenBreakdown(input: input), calls: calls, tier: tier)
    }

    /// `count` one-point growth intervals a day ago (1M input tokens each: 50 credits on Sol, 20 percent per 1,000 credits), then a current
    /// reading of 5 percent with a live reset time and 2M tokens (3 calls) in the current window.
    func seed(window: String = "codex:primary", dur: Int = 300, count: Int = 8, acct: String? = "a", model: String? = "gpt-6.2-sol", tier: String? = nil,
              current: Bool = true, ago: Double = 86400, input: Double = 1_000_000, calls: Int = 1, currentTokens: Bool = true) {
        let start = now - ago
        var records = [q(window, start, 0, reset: start + 20000, dur: dur, acct: acct)]
        for i in 1...count {
            records.append(q(window, start + Double(i) * 300, Double(i), reset: start + 20000, dur: dur, acct: acct))
            records.append(tok(start + Double(i - 1) * 300 + 60, model: model, input: input, calls: calls, tier: tier))
        }
        if current {
            records.append(q(window, now - 60, 5, reset: now + 3000, dur: dur, acct: acct))
            if currentTokens { records.append(tok(now - 1800, model: model, input: input * 2, calls: calls == 0 ? 0 : 3, tier: tier)) }
        }
        XCTAssertTrue(UsageHistoryStore.append(records, to: files))
    }
    func json(_ args: [String] = []) throws -> [String: Any] {
        let out = BudgetCommand.run(args + ["--json"], files: files, now: now, environment: [:])
        XCTAssertEqual(out.code, 0, out.stderr)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])
    }
    func firstWindow(_ object: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap((object["windows"] as? [[String: Any]])?.first)
    }

    // MARK: text and JSON, ready

    func testReadyTextShowsSplitRemainingAndTurnsAsEstimates() {
        seed()
        let text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("ESTIMATES"), text)
        XCTAssertTrue(text.contains("Codex 5h window"), text)
        XCTAssertTrue(text.contains("Used 5.0% · remaining 95.0%"), text)
        XCTAssertTrue(text.contains("8 samples"), text)
        XCTAssertTrue(text.contains("percent per 1,000 credits"), text)
        XCTAssertTrue(text.contains("gpt-6.2-sol") && text.contains("2.0 pts") && text.contains("100 credits"), text)
        XCTAssertTrue(text.contains("unexplained by local logs") && text.contains("3.0 pts"), text)
        XCTAssertTrue(text.contains("Left: 95.0% ≈ 4.8K credits"), text)
        XCTAssertTrue(text.contains("about 95 more turns"), text)
        XCTAssertTrue(text.contains("tokens"), text)
        XCTAssertTrue(text.contains(BudgetRates.readDate) && text.contains(BudgetRates.sourceURL), text)
        XCTAssertFalse(text.contains("Not enough data"), text)
    }

    func testReadyJSONHasTheVersionedSchema() throws {
        seed()
        let object = try json()
        XCTAssertEqual(object["schema"] as? String, "quotapilot.budget/1")
        XCTAssertEqual(object["estimate"] as? Bool, true)
        XCTAssertEqual((object["rateCard"] as? [String: Any])?["readAt"] as? String, BudgetRates.readDate)
        let w = try firstWindow(object)
        XCTAssertEqual(w["id"] as? String, "codex:primary"); XCTAssertEqual(w["window"] as? String, "5h")
        XCTAssertEqual(w["converted"] as? Bool, true); XCTAssertEqual(w["estimate"] as? Bool, true)
        XCTAssertEqual(w["usedPercent"] as? Double, 5); XCTAssertEqual(w["remainingPercent"] as? Double, 95)
        XCTAssertEqual(w["explainedPercent"] as? Double ?? 0, 2, accuracy: 1e-6)
        XCTAssertEqual(w["notFromThisComputerPercent"] as? Double ?? 0, 3, accuracy: 1e-6)
        XCTAssertEqual(w["remainingCredits"] as? Double ?? 0, 4750, accuracy: 0.1)
        let calibration = try XCTUnwrap(w["calibration"] as? [String: Any])
        XCTAssertEqual(calibration["state"] as? String, "ready"); XCTAssertEqual(calibration["samples"] as? Int, 8)
        XCTAssertEqual(calibration["samplesNeeded"] as? Int, 8)
        XCTAssertEqual(calibration["percentPer1000Credits"] as? Double ?? 0, 20, accuracy: 1e-6)
        XCTAssertEqual(calibration["rough"] as? Bool, false)
        XCTAssertNotNil(calibration["calibratedAt"] as? Double); XCTAssertNotNil(calibration["ageSeconds"] as? Double)
        let share = try XCTUnwrap((w["byModel"] as? [[String: Any]])?.first)
        XCTAssertEqual(share["model"] as? String, "gpt-6-2-sol"); XCTAssertEqual(share["credits"] as? Double ?? 0, 100, accuracy: 1e-6)
        XCTAssertEqual(share["percent"] as? Double ?? 0, 2, accuracy: 1e-6)
        let outlook = try XCTUnwrap((w["outlook"] as? [[String: Any]])?.first)
        XCTAssertEqual(outlook["model"] as? String, "gpt-6-2-sol"); XCTAssertEqual(outlook["displayName"] as? String, "gpt-6.2-sol"); XCTAssertEqual(outlook["turnsLeft"] as? Int, 95)
        XCTAssertEqual(outlook["tokensLeft"] as? Double ?? 0, 4750.0 * 20_000, accuracy: 1e5)   // 10M tokens over 500 credits in 14 days
        XCTAssertEqual(w["partialAccountWindow"] as? Bool, false)
        XCTAssertNotNil(w["readingAgeSeconds"] as? Double)
    }

    // MARK: not enough data, no readings, filters

    func testNotEnoughDataSaysSoAndPrintsNoConversion() throws {
        seed(count: 3)
        let text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("Used 5.0% · remaining 95.0%"), text)
        XCTAssertTrue(text.contains("Not enough data yet"), text)
        XCTAssertTrue(text.contains("3 of 8 clean samples"), text)
        XCTAssertFalse(text.contains("more turns"), text)
        XCTAssertFalse(text.contains("Used by model"), text)
        XCTAssertFalse(text.contains("Left:"), text)
        let w = try firstWindow(try json())
        XCTAssertEqual(w["converted"] as? Bool, false)
        XCTAssertEqual((w["calibration"] as? [String: Any])?["state"] as? String, "notEnoughData")
        XCTAssertEqual((w["calibration"] as? [String: Any])?["samples"] as? Int, 3)
        XCTAssertTrue(w["remainingCredits"] is NSNull); XCTAssertTrue(w["explainedPercent"] is NSNull); XCTAssertTrue(w["notFromThisComputerPercent"] is NSNull)
        XCTAssertEqual((w["outlook"] as? [Any])?.count, 0)
        for share in try XCTUnwrap(w["byModel"] as? [[String: Any]]) { XCTAssertTrue(share["percent"] is NSNull) }
        XCTAssertEqual(w["remainingPercent"] as? Double, 95, "the provider's own reading is still shown")
    }

    func testNoReadingsSaysSoAndJSONHasNoWindows() throws {
        let text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("No current Codex window reading"), text)
        let object = try json()
        XCTAssertEqual((object["windows"] as? [Any])?.count, 0)
        XCTAssertEqual(object["schema"] as? String, "quotapilot.budget/1")
    }

    func testWindowOptionPicksOneWindowAndBadArgumentsAreUsageErrors() throws {
        seed(window: "codex:primary", dur: 300)
        seed(window: "codex:secondary", dur: 10080)
        XCTAssertEqual(((try json()["windows"]) as? [[String: Any]])?.map { $0["window"] as? String }, ["5h", "weekly"])
        XCTAssertEqual(((try json(["--window", "weekly"])["windows"]) as? [[String: Any]])?.map { $0["id"] as? String }, ["codex:secondary"])
        XCTAssertEqual(((try json(["--window", "5h"])["windows"]) as? [[String: Any]])?.map { $0["id"] as? String }, ["codex:primary"])
        let text = BudgetCommand.run(["--window", "weekly"], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("Codex weekly window") && !text.contains("Codex 5h window"), text)
        for bad in [["--window", "monthly"], ["--window"], ["--nope"], ["extra"]] {
            let out = BudgetCommand.run(bad, files: files, now: now, environment: [:])
            XCTAssertEqual(out.code, 2, "\(bad)"); XCTAssertTrue(out.stderr.contains("usage: quotapilot budget"), out.stderr); XCTAssertTrue(out.stdout.isEmpty)
        }
    }

    // MARK: flags

    func testPartialAccountWindowIsFlagged() throws {
        seed(acct: "a", current: false)
        // The account changes inside the current window: eight clean intervals under account b, the window began before them.
        let begin = now - 7200
        var records = [q("codex:primary", begin, 0, reset: now + 3000, dur: 300, acct: "b")]
        for i in 1...8 {
            records.append(q("codex:primary", begin + Double(i) * 300, Double(i), reset: now + 3000, dur: 300, acct: "b"))
            records.append(tok(begin + Double(i - 1) * 300 + 60))
        }
        XCTAssertTrue(UsageHistoryStore.append(records, to: files))
        let w = try firstWindow(try json())
        XCTAssertEqual(w["partialAccountWindow"] as? Bool, true)
        XCTAssertTrue((w["notes"] as? [String] ?? []).contains("partialAccountWindow"))
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("another account"))
    }

    func testAssumedRateIsNoted() throws {
        seed(model: "gpt-6.9-sol")
        let w = try firstWindow(try json())
        XCTAssertEqual(w["converted"] as? Bool, true)
        XCTAssertTrue((w["notes"] as? [String] ?? []).contains("assumedRate"), "\(w["notes"] ?? "")")
        XCTAssertEqual((try XCTUnwrap((w["byModel"] as? [[String: Any]])?.first))["assumedRate"] as? Bool, true)
        let text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("Assumed rate: gpt-6.9-sol"), text); XCTAssertTrue(text.contains("[assumed rate]"), text)
    }

    func testFastTierIsNotedAndCountedDouble() throws {
        seed(tier: "fast")
        let w = try firstWindow(try json())
        XCTAssertTrue((w["notes"] as? [String] ?? []).contains("fastTier"), "\(w["notes"] ?? "")")
        let share = try XCTUnwrap((w["byModel"] as? [[String: Any]])?.first)
        XCTAssertEqual(share["fast"] as? Bool, true); XCTAssertEqual(share["credits"] as? Double ?? 0, 200, accuracy: 1e-6, "2x of 100 credits")
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("Fast service tier is counted at 2x"))
    }

    func testStaleReadingAndMissingTokensAreNoted() throws {
        seed(current: false)
        // A newer reading with no tokens after the calibration series: both the reading age and the token hole are reported.
        UsageHistoryStore.append([q("codex:primary", now - 7000, 9, reset: now + 3000, dur: 300)], to: files)
        let notes = try XCTUnwrap(try firstWindow(try json())["notes"] as? [String])
        XCTAssertTrue(notes.contains("staleReading")); XCTAssertTrue(notes.contains("tokenHistoryBehind"))
    }

    // MARK: status --json block

    func testStatusBlockIsTheSameObjectAndEncodes() throws {
        seed()
        let block = BudgetReport.statusBlock(files: files, now: now)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(block))
        XCTAssertEqual(block["schema"] as? String, "quotapilot.budget/1")
        let direct = try json()
        XCTAssertEqual(NSDictionary(dictionary: block), NSDictionary(dictionary: direct), "the historical block carries the same data as `budget --json`")
        // A status document with the block still decodes as before (extra keys are additive).
        let status: [String: Any] = ["version": "x", "windows": [], "budget": block]
        let data = try JSONSerialization.data(withJSONObject: status)
        XCTAssertNotNil((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["budget"] as? [String: Any])
        let empty = BudgetReport.statusBlock(files: UsageHistoryFiles(directory: directory.appendingPathComponent("none")), now: now)
        XCTAssertEqual((empty["windows"] as? [Any])?.count, 0)
    }

    func testTheExecutableWiresTheCommandTheStatusBlockAndTheHelp() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let main = try String(contentsOf: root.appendingPathComponent("Sources/QuotaPilotCLI/main.swift"), encoding: .utf8)
        XCTAssertTrue(main.contains("case \"budget\":"))
        XCTAssertTrue(main.contains("BudgetCommand.run("))
        XCTAssertTrue(main.contains("\"budget\": BudgetReport.statusBlock("))
        XCTAssertTrue(main.contains("quotapilot budget [--window 5h|weekly] [--json]"), "the help lists the command")
    }

    // MARK: doctor

    func testDoctorPrintsOneCalibrationLinePerWindow() throws {
        seed(window: "codex:primary", dur: 300)
        seed(window: "codex:secondary", dur: 10080, count: 3)
        var report = DoctorReport.make(version: "t", environment: [:], home: "/home/dan", overrides: .none, fs: .real, windows: false)
        XCTAssertFalse(report.text().contains("Budget calibration"), "only the complete report carries the lines")
        report.budgetCheckedAt = now
        report.budgetCalibration = BudgetReport.calibrationStatuses(files: files, now: now)
        let text = report.text()
        XCTAssertTrue(text.contains("Budget calibration (Codex 5h): ready · 8 samples"), text)
        XCTAssertTrue(text.contains("Budget calibration (Codex weekly): not enough data · 3 of 8 clean samples"), text)
        let object = try XCTUnwrap(report.json()["budgetCalibration"] as? [String: Any])
        XCTAssertEqual((object["codex:primary"] as? [String: Any])?["state"] as? String, "ready")
        XCTAssertEqual((object["codex:secondary"] as? [String: Any])?["samples"] as? Int, 3)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(report.json()))
    }

    func testCompleteDoctorSaysWhenThereIsNoReadingYet() throws {
        let report = DoctorReport.complete(version: "t", home: directory.path, overrides: .none, settings: WidgetSettings(), stateDirectory: directory)
        XCTAssertEqual(report.budgetCalibration?.count, 0)
        XCTAssertTrue(report.text().contains("Budget calibration (Codex): no Codex window reading"))
    }

    // MARK: B2-01 account isolation

    func hashed(_ raw: String) -> String { HistoryKeys.account(raw, salt: files.salt() ?? "")! }

    func testStatusBlockNeverShowsAnotherAccountsBudget() throws {
        seed(acct: hashed("account-A"))
        func block(_ scope: BudgetScope) -> [String: Any] { BudgetReport.statusBlock(files: files, now: now, scope: scope, useCache: false) }
        let same = block(.live("account-A"))
        XCTAssertEqual(same["account"] as? String, "match"); XCTAssertEqual(same["scope"] as? String, "currentAccount")
        XCTAssertEqual((same["windows"] as? [Any])?.count, 1)
        let mismatch = block(.live("account-B"))
        XCTAssertTrue(files.setEnabled(false))   // recording off (or failing): the stored history stays the last one written
        for other in [mismatch, block(.live("account-B"))] {
            XCTAssertEqual(other["account"] as? String, "mismatch"); XCTAssertEqual(other["unavailable"] as? String, "accountChanged")
            XCTAssertEqual((other["windows"] as? [Any])?.count, 0, "nothing derived from account A under account B")
        }
        let unknown = block(.live(nil))
        XCTAssertEqual(unknown["account"] as? String, "unknown"); XCTAssertEqual(unknown["unavailable"] as? String, "noLiveAccount")
        XCTAssertEqual((unknown["windows"] as? [Any])?.count, 0)
        XCTAssertEqual((block(.live(""))["windows"] as? [Any])?.count, 0)
        XCTAssertEqual(block(.history)["account"] as? String, "latestRecorded", "the standalone command stays historical, for the newest recorded account only")
        XCTAssertEqual((block(.live("account-B"))["recording"] as? [String: Any])?["enabled"] as? Bool, false, "recording was turned off above")
    }

    func testPartlyMatchingAccountsKeepOnlyTheLiveOnes() throws {
        seed(window: "codex:primary", acct: hashed("account-A"))
        seed(window: "codex:secondary", dur: 10080, acct: hashed("account-B"))
        let block = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-B"), useCache: false)
        // QP-A-17: the windows of the live account stay, and the block says `match` for them (the same rule in the tray).
        XCTAssertEqual(block["account"] as? String, "match"); XCTAssertTrue(block["unavailable"] is NSNull)
        XCTAssertEqual(((block["windows"] as? [[String: Any]]) ?? []).map { $0["id"] as? String }, ["codex:secondary"])
    }

    // MARK: B2-02, B2-03, B2-08

    func testResidualIsLabelledAsUnexplainedByLocalLogs() throws {
        seed(currentTokens: false)
        let text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("unexplained by local logs") && text.contains("5.0 pts"), text)
        XCTAssertFalse(text.contains("not from this computer"), text)
        XCTAssertTrue(text.contains("unrated models, or calibration error"), text)
        // Remote use in the same interval as local calls cannot be told apart: the calibration reads the extra growth as local (documented).
        let providers = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/providers.md"), encoding: .utf8)
        XCTAssertTrue(providers.contains("cannot tell"), "providers.md says that mixed local and remote use cannot be told apart")
        resetDirectory()
        seed(input: 500_000)   // 25 credits for 1 point (as if one more point came from elsewhere): the rate doubles, nothing flags it
        let rate = try XCTUnwrap(((try firstWindow(try json()))["calibration"] as? [String: Any])?["percentPer1000Credits"] as? Double)
        XCTAssertEqual(rate, 40, accuracy: 1e-6)
    }

    func testSmallCreditAmountsNeverReadAsZero() throws {
        XCTAssertEqual(BudgetReport.creditsText(0.4), "0.40"); XCTAssertEqual(BudgetReport.creditsText(0.04), "0.04")
        XCTAssertEqual(BudgetReport.creditsText(0.0004), "0.0004"); XCTAssertEqual(BudgetReport.creditsText(0), "0")
        XCTAssertEqual(BudgetReport.significant(0.0004), 0.0004); XCTAssertEqual(BudgetReport.significant(1e-9), 1e-9)
        seed(input: 8_000)   // 0.4 credits a call
        var text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("0.80 credits"), text)   // two calls' worth in the window: 16,000 tokens
        XCTAssertTrue(text.contains("median 0.40 credits per call"), text)
        XCTAssertFalse(text.contains(" 0 credits"), text)
        resetDirectory()
        seed(input: 8)       // 0.0004 credits a call
        text = BudgetCommand.run([], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(text.contains("median 0.0004 credits per call"), text)
        let w = try firstWindow(try json())
        XCTAssertEqual(try XCTUnwrap((w["outlook"] as? [[String: Any]])?.first?["medianCreditsPerCall"] as? Double), 0.0004, accuracy: 1e-12)
        XCTAssertGreaterThan(try XCTUnwrap((w["byModel"] as? [[String: Any]])?.first?["credits"] as? Double), 0)
    }

    func testModelsShowTheIdFromTheLogsAndKeepTheCanonicalKey() throws {
        seed(model: "gpt-6-2-sol", current: false)
        // Newest bucket spells the id with dots and a date; the same canonical model.
        UsageHistoryStore.append([q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300), tok(now - 1800, model: "gpt-6.2-sol-2026-12-01", input: 2_000_000, calls: 3),
                                  tok(now - 1700, model: "mystery-model", input: 1000)], to: files)
        let w = try firstWindow(try json())
        let shares = try XCTUnwrap(w["byModel"] as? [[String: Any]])
        let sol = try XCTUnwrap(shares.first { $0["model"] as? String == "gpt-6-2-sol" })
        XCTAssertEqual(sol["displayName"] as? String, "gpt-6.2-sol", "the public name: a dated spelling is shown as its canonical model (QP-A-4)")
        XCTAssertEqual(shares.filter { $0["model"] as? String == "gpt-6-2-sol" }.count, 1, "one canonical group")
        let odd = try XCTUnwrap(shares.first { ($0["model"] as? String) == "other" })   // a name that is not a public model id is never shown (QP-A-4)
        XCTAssertTrue(odd["credits"] is NSNull, "an unknown model has no rate")
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("gpt-6.2-sol"))
    }

    // MARK: B2-04, B2-09, B2-10

    func testFastCallsOutsideTheCalibrationFlagTheOutlook() throws {
        seed()
        UsageHistoryStore.append([tok(now - 40000, input: 1_000_000, calls: 1, tier: "fast")], to: files)
        let w = try firstWindow(try json())
        XCTAssertEqual((w["calibration"] as? [String: Any])?["fastSamples"] as? Int, 0)
        XCTAssertEqual((try XCTUnwrap((w["outlook"] as? [[String: Any]])?.first))["fast"] as? Bool, true)
        XCTAssertTrue((w["notes"] as? [String] ?? []).contains("fastTier"))
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("[includes fast tier]"))
    }

    func testTokenLagBoundaryIsExactlySixHours() throws {
        seed(current: false)
        let reading = now - 60
        for (gap, flagged) in [(21_600.0, false), (21_601.0, true)] {
            resetDirectory()
            seed(current: false)
            UsageHistoryStore.append([q("codex:primary", reading, 5, reset: now + 3000, dur: 300), tok(reading - gap)], to: files)
            XCTAssertEqual((try firstWindow(try json())["notes"] as? [String] ?? []).contains("tokenHistoryBehind"), flagged, "gap \(gap)")
        }
    }

    func testStaleCalibrationNamesNewerTokensAndEmptyOutlookSaysWhy() throws {
        seed(ago: 4 * 86400)
        var w = try firstWindow(try json())
        XCTAssertTrue((w["notes"] as? [String] ?? []).contains("staleCalibration"))
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("does not include it"))
        resetDirectory()
        seed(calls: 0)   // buckets without calls: ready, but no per-call estimate
        w = try firstWindow(try json())
        XCTAssertEqual(w["converted"] as? Bool, true); XCTAssertEqual((w["outlook"] as? [Any])?.count, 0)
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("No rated model with calls"))
    }

    func testRoughScaledAndUnratedWindowsReportTheirNotes() throws {
        // Unrated model in the window and a used percent below the split: scaled, unrated, and the conversion stays on.
        seed(current: false)
        UsageHistoryStore.append([q("codex:primary", now - 60, 1, reset: now + 3000, dur: 300), tok(now - 1800, input: 4_000_000, calls: 3),
                                  tok(now - 1700, model: "mystery-model", input: 5000)], to: files)
        let w = try firstWindow(try json())
        XCTAssertEqual(w["converted"] as? Bool, true); XCTAssertEqual(w["scaledToUsed"] as? Bool, true)
        let notes = w["notes"] as? [String] ?? []
        XCTAssertTrue(notes.contains("scaledToUsed")); XCTAssertTrue(notes.contains("unratedModels"))
        XCTAssertGreaterThan(w["unratedTokens"] as? Double ?? 0, 0)
        // Rough: samples that disagree strongly.
        resetDirectory()
        let start = now - 86400
        var records = [q("codex:primary", start, 0, reset: start + 20000, dur: 300)]
        for i in 1...12 {
            records.append(q("codex:primary", start + Double(i) * 300, Double(i), reset: start + 20000, dur: 300))
            records.append(tok(start + Double(i - 1) * 300 + 60, input: i % 2 == 0 ? 100_000 : 4_000_000))
        }
        records.append(q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300)); records.append(tok(now - 1800))
        UsageHistoryStore.append(records, to: files)
        let rough = try firstWindow(try json())
        XCTAssertEqual((rough["calibration"] as? [String: Any])?["rough"] as? Bool, true)
        XCTAssertTrue((rough["notes"] as? [String] ?? []).contains("roughCalibration"))
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("treat the figures as rough"))
    }

    func testDoctorSeparatesCalibrationFromTheCurrentWindow() throws {
        seed(count: 3)
        let statuses = BudgetReport.calibrationStatuses(files: files, now: now)
        XCTAssertTrue(try XCTUnwrap(statuses.first).line(now: now).contains("newest sample"), "an insufficient calibration still reports the age of its samples")
        let later = BudgetReport.calibrationStatuses(files: files, now: now + 10_000)   // the window's reset time has passed
        XCTAssertEqual(later.first?.current, false)
        XCTAssertTrue(try XCTUnwrap(later.first).line(now: now + 10_000).contains("no current reading"))
        XCTAssertEqual((later.first?.json(now: now)["currentWindow"] as? Bool), false)
    }

    // MARK: B2-07 the status block is computed at most once per cache period

    func testStatusBlockIsReusedForTheCachePeriodPerAccountAndThenRecomputed() throws {
        seed(acct: hashed("account-A"))
        let first = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        let cacheFile = BudgetReport.cacheFile(files)
        XCTAssertTrue(FileManager.default.fileExists(atPath: cacheFile.path))
        #if !os(Windows)   // POSIX permission bits do not exist there; the file lives in the per-user state folder
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: cacheFile.path)[.posixPermissions] as? Int) ?? 0, 0o600)
        #endif
        // The history changes (as it does on every status call), but inside the period the same block is returned.
        UsageHistoryStore.append([q("codex:primary", now - 30, 9, reset: now + 3000, dur: 300, acct: hashed("account-A"))], to: files)
        let again = BudgetReport.statusBlock(files: files, now: now + 60, scope: .live("account-A"))
        XCTAssertEqual(NSDictionary(dictionary: again), NSDictionary(dictionary: first))
        // Another account is never served from this cache; after the period the block is computed again.
        XCTAssertEqual(BudgetReport.statusBlock(files: files, now: now + 60, scope: .live("account-B"))["account"] as? String, "mismatch")
        let later = BudgetReport.statusBlock(files: files, now: now + BudgetReport.cacheSeconds + 1, scope: .live("account-A"))
        XCTAssertEqual(try firstWindow(later)["usedPercent"] as? Double, 9)
        // A damaged or foreign cache file is ignored.
        try Data("not json".utf8).write(to: cacheFile)
        XCTAssertEqual(try firstWindow(BudgetReport.statusBlock(files: files, now: now + 200, scope: .live("account-A")))["usedPercent"] as? Double, 9)
        // The standalone command never reads it.
        XCTAssertEqual(try firstWindow(try json())["usedPercent"] as? Double, 9)
    }

    // MARK: B2-05 CSV compatibility

    func testCSVKeepsTheOldColumnsInPlaceAndAppendsTheNewOnes() throws {
        seed()
        let out = HistoryCommand.run(["--csv", "--by", "session", "--agent", "codex", "--since", "2d"], files: files, now: now, environment: [:]).stdout
        let lines = out.split(separator: "\n").map(String.init)
        let legacy = "agent,window,window_label,by,group,percent,share_of_window,weight,input,cache_read,cache_write,output,reasoning,intervals".split(separator: ",").map(String.init)
        let header = lines[0].split(separator: ",").map(String.init)
        XCTAssertEqual(Array(header.prefix(legacy.count)), legacy, "companion-0.10 columns keep their positions")
        XCTAssertEqual(Array(header.dropFirst(legacy.count)), ["credits", "api_cost_usd", "weighting"])
        let row = lines[1].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertGreaterThan(Double(row[8]) ?? 0, 0, "a positional reader still finds input tokens in column 9")
        XCTAssertEqual(row[header.firstIndex(of: "weighting")!], "rateCard")
        let export = HistoryCommand.run(["export", "--format", "csv", "--since", "2d"], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(export.hasPrefix("start,end,agent,window,window_label,kind,delta_percent,coarse,session,directory,task,percent,weight,input,cache_read,cache_write,output,unit_weight,weighting\n"))
    }

    /// QP-A-23: the history text says how the percentages were weighted; `--weights tokens` says raw tokens; the CSV/JSON are unchanged.
    func testHistoryTextExplainsTheWeighting() throws {
        seed()
        let priced = HistoryCommand.run(["--by", "session", "--agent", "codex", "--since", "2d"], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(priced.contains("Weighting: OpenAI rate-card credits"), priced)
        XCTAssertTrue(priced.contains("estimate"), priced)
        let raw = HistoryCommand.run(["--by", "session", "--agent", "codex", "--since", "2d", "--weights", "tokens"], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(raw.contains("Weighting: raw tokens (--weights tokens)"), raw)
        let csv = HistoryCommand.run(["--csv", "--by", "session", "--agent", "codex", "--since", "2d"], files: files, now: now, environment: [:]).stdout
        XCTAssertFalse(csv.contains("Weighting:"), "machine-readable output carries no prose")
    }

    // MARK: B2-06 numbers that JSON cannot carry

    func testExtremeValuesStillGiveAValidVersionedReport() throws {
        XCTAssertEqual(BudgetReport.round(1e308), 1e308); XCTAssertEqual(BudgetReport.significant(1e308), 1e308)
        XCTAssertEqual(BudgetReport.significant(.infinity), .infinity)
        seed(current: false)
        UsageHistoryStore.append([q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300), tok(now - 1800, input: 1.7e308, calls: Int.max / 4),
                                  tok(now - 1700, input: 1.7e308, calls: 3)], to: files)
        let out = BudgetCommand.run(["--json"], files: files, now: now, environment: [:])
        XCTAssertEqual(out.code, 0)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(object["schema"] as? String, "quotapilot.budget/1", "never a bare {}")
        let block = BudgetReport.statusBlock(files: files, now: now, scope: .history)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(block))
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: ["version": "x", "windows": [], "budget": block]))
        let w = try firstWindow(block)
        for share in try XCTUnwrap(w["byModel"] as? [[String: Any]]) { XCTAssertTrue(share["tokens"] is NSNull || share["tokens"] is NSNumber) }
    }

    // MARK: B2-12 the real executable

    private func executable() throws -> URL {
        let sibling = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        guard FileManager.default.isExecutableFile(atPath: sibling.path) else { throw XCTSkip("quotapilot executable not built next to the tests") }
        return sibling
    }
    /// A "Codex" in the fixture folder that exits at once: the client sets it aside quickly, with no real program and no wait.
    private func unusableCodex() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("unusable-codex")
        try "#!/bin/sh\nexit 3\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
    /// Fixture creation and process launch are serialised: two `run` calls at once (the concurrent-status test) raced on Linux, where
    /// `createDirectory(withIntermediateDirectories:)` can throw when another thread makes the same folder first, and `Process.run` is not
    /// meant to be entered by several threads at once. The programs themselves still run (and are waited for) concurrently.
    private static let launchLock = NSLock()
    private func run(_ arguments: [String], environment extra: [String: String] = [:]) throws -> (code: Int32, out: String, err: String) {
        let process = Process(); process.executableURL = try executable(); process.arguments = arguments
        // A fixture home with every agent folder it can name already created (a missing CODEX_HOME would let discovery fall back to the real
        // one), and no other variable that could point out of it (QP-A-21).
        let home = directory.appendingPathComponent("fixture-home", isDirectory: true)
        let agentFolders = [".codex", ".claude", ".gemini", ".grok", ".antigravity", ".cursor"].map { home.appendingPathComponent($0, isDirectory: true) }
        Self.launchLock.lock()
        var launchLocked = true
        defer { if launchLocked { Self.launchLock.unlock() } }
        for folder in agentFolders { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        var env: [String: String] = ["PATH": "/usr/bin:/bin", "QUOTAPILOT_HOME": directory.path, "HOME": home.path, "USERPROFILE": home.path,
                                     "CODEX_HOME": agentFolders[0].path, "CLAUDE_CONFIG_DIR": agentFolders[1].path, "XDG_STATE_HOME": directory.appendingPathComponent("xdg").path]
        env.merge(extra) { $1 }
        // Every path the program is given lies inside the fixture folder: a test cannot point it at a real or a missing location (QP-A-21).
        for (key, value) in env where key != "PATH" && value.hasPrefix("/") {
            XCTAssertTrue(URL(fileURLWithPath: value).standardizedFileURL.path.hasPrefix(directory.standardizedFileURL.path), "\(key) points outside the fixture: \(value)")
        }
        process.environment = env
        let stdout = Pipe(), stderr = Pipe(); process.standardOutput = stdout; process.standardError = stderr
        try process.run()
        launchLocked = false; Self.launchLock.unlock()
        let out = stdout.fileHandleForReading.readDataToEndOfFile(), err = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: out, as: UTF8.self), String(decoding: err, as: UTF8.self))
    }

    /// QP-A-21: with the fixture environment the program discovers agents only below the fixture home, whatever the real home holds.
    func testExecutableDiscoversAgentsOnlyInTheFixtureHome() throws {
        let result = try run(["doctor", "--json"])
        XCTAssertTrue(result.out.contains("fixture-home"), "doctor reports the fixture folders: \(result.out.prefix(300))")
        let realHome = NSHomeDirectory()
        if !realHome.isEmpty, !directory.path.hasPrefix(realHome) {
            XCTAssertFalse(result.out.contains(realHome + "/"), "no path of the real home is read or reported")
        }
    }

    func testExecutableBudgetCommandInIsolatedHome() throws {
        let state = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": directory.path])
        files = UsageHistoryFiles(directory: state)
        seed()
        for arguments in [["budget", "--json"], ["--json", "budget"]] {
            let result = try run(arguments)
            XCTAssertEqual(result.code, 0, result.err)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any], "\(arguments): \(result.out)")
            XCTAssertEqual(object["schema"] as? String, "quotapilot.budget/1")
        }
        XCTAssertTrue(try run(["budget"]).out.contains("ESTIMATES"))
        XCTAssertEqual(try run(["budget", "--window", "monthly"]).code, 2)
        XCTAssertTrue(try run(["help"]).out.contains("quotapilot budget [--window 5h|weekly] [--json]"))
        // Recording turned off by the environment: the empty-history advice says so instead of recommending `record`.
        let empty = directory.appendingPathComponent("empty").path
        let off = try run(["budget"], environment: ["QUOTAPILOT_HOME": empty, "QUOTAPILOT_HISTORY": "0"])
        XCTAssertTrue(off.out.contains("recording is off"), off.out); XCTAssertFalse(off.out.contains("run `quotapilot record`"), off.out)
        let on = try run(["budget"], environment: ["QUOTAPILOT_HOME": empty])
        XCTAssertTrue(on.out.contains("quotapilot record"), on.out)
    }

    // MARK: B2-09 the documented schema is the emitted one

    func testDocumentedExampleHasTheKeysOfTheEmittedReport() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let doc = try String(contentsOf: root.appendingPathComponent("docs/usage-history.md"), encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")   // a Windows checkout may use CRLF
        let section = try XCTUnwrap(doc.range(of: "(schema `quotapilot.budget/1`)"))
        let rest = doc[section.upperBound...]
        let open = try XCTUnwrap(rest.range(of: "```json\n")), close = try XCTUnwrap(rest.range(of: "\n```", range: open.upperBound..<rest.endIndex))
        let example = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(rest[open.upperBound..<close.lowerBound].utf8)) as? [String: Any])
        seed()
        UsageHistoryStore.append([tok(now - 40000, input: 1000, tier: "fast")], to: files)
        let emitted = try json()
        func keys(_ o: [String: Any]) -> Set<String> { Set(o.keys) }
        XCTAssertEqual(keys(example), keys(emitted), "top level")
        XCTAssertEqual(keys(try XCTUnwrap(example["rateCard"] as? [String: Any])), keys(try XCTUnwrap(emitted["rateCard"] as? [String: Any])))
        let a = try firstWindow(example), b = try firstWindow(emitted)
        XCTAssertEqual(keys(a), keys(b), "window")
        XCTAssertEqual(keys(try XCTUnwrap(a["calibration"] as? [String: Any])), keys(try XCTUnwrap(b["calibration"] as? [String: Any])))
        XCTAssertEqual(keys(try XCTUnwrap((a["byModel"] as? [[String: Any]])?.first)), keys(try XCTUnwrap((b["byModel"] as? [[String: Any]])?.first)))
        XCTAssertEqual(keys(try XCTUnwrap((a["outlook"] as? [[String: Any]])?.first)), keys(try XCTUnwrap((b["outlook"] as? [[String: Any]])?.first)))
    }

    // MARK: fix round 2: the status cache and the live identity

    func cacheEntry() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: BudgetReport.cacheFile(files))) as? [String: Any])
    }

    func testIdentityIsResolvedOnceAndAnUnknownOneNeverTouchesTheCache() throws {
        seed(acct: hashed("account-A"))
        // The salt fails the first time it is asked and works afterwards: the report must be the empty unavailable one, from one ask only.
        var asked = 0
        let real = files.salt()
        let block = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"), useCache: true, salt: { asked += 1; return asked == 1 ? nil : real })
        XCTAssertEqual(asked, 1, "the salt is read once for both the filter and the cache key")
        XCTAssertEqual(block["account"] as? String, "unknown"); XCTAssertEqual(block["unavailable"] as? String, "noLiveAccount")
        XCTAssertEqual((block["windows"] as? [Any])?.count, 0); XCTAssertTrue(block["newestTokenAt"] is NSNull)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BudgetReport.cacheFile(files).path), "no entry is written without an identity")
        // A good entry for account A exists; an unknown identity (no account, or no salt) neither reads nor replaces it.
        let good = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        XCTAssertEqual((good["windows"] as? [Any])?.count, 1)
        let before = try Data(contentsOf: BudgetReport.cacheFile(files))
        for unknown in [BudgetReport.statusBlock(files: files, now: now + 10, scope: .live(nil)),
                        BudgetReport.statusBlock(files: files, now: now + 10, scope: .live("account-A"), useCache: true, salt: { nil })] {
            XCTAssertEqual(unknown["unavailable"] as? String, "noLiveAccount"); XCTAssertEqual((unknown["windows"] as? [Any])?.count, 0)
            XCTAssertTrue(unknown["newestTokenAt"] is NSNull)
        }
        XCTAssertEqual(try Data(contentsOf: BudgetReport.cacheFile(files)), before)
        XCTAssertTrue((try cacheEntry()["key"] as? String ?? "").hasPrefix("live:"), "the entry is keyed by the salted account")
        XCTAssertFalse((try cacheEntry()["key"] as? String ?? "").contains("none"))
    }

    func testRejectedAccountsShowNoActivityTime() throws {
        seed(acct: hashed("account-A"))
        let other = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-B"))
        XCTAssertEqual(other["account"] as? String, "mismatch"); XCTAssertTrue(other["newestTokenAt"] is NSNull)
        XCTAssertNotNil(BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"), useCache: false)["newestTokenAt"] as? Double)
    }

    func testDamagedAndStructurallyBadCacheEntriesAreIgnored() throws {
        seed(acct: hashed("account-A"))
        let file = BudgetReport.cacheFile(files)
        _ = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        let good = try cacheEntry()
        let goodBlock = try XCTUnwrap(good["block"] as? [String: Any])
        func write(_ block: [String: Any]) throws {
            var entry = good; entry["block"] = block
            try JSONSerialization.data(withJSONObject: entry).write(to: file)
        }
        func broken(_ change: (inout [String: Any]) -> Void) -> [String: Any] { var b = goodBlock; change(&b); return b }
        var windowBroken = goodBlock; var windows = try XCTUnwrap(goodBlock["windows"] as? [[String: Any]]); windows[0]["byModel"] = "oops"; windowBroken["windows"] = windows
        var noCalibration = goodBlock; var w2 = windows; w2[0]["byModel"] = []; w2[0].removeValue(forKey: "calibration"); noCalibration["windows"] = w2
        let bad: [[String: Any]] = [broken { $0.removeValue(forKey: "windows") }, broken { $0["windows"] = "x" }, broken { $0["schema"] = "other/1" },
                                    broken { $0["account"] = "mismatch" }, broken { $0["unavailable"] = "accountChanged" }, broken { $0.removeValue(forKey: "rateCard") },
                                    windowBroken, noCalibration]
        for block in bad {
            try write(block)
            XCTAssertFalse(BudgetReport.validStatusBlock(block, now: now + 5), "\(block.keys.sorted())")
            let result = BudgetReport.statusBlock(files: files, now: now + 5, scope: .live("account-A"))
            XCTAssertEqual((result["windows"] as? [[String: Any]])?.first?["id"] as? String, "codex:primary", "recomputed, not served")
            XCTAssertEqual(result["generatedAt"] as? Double, now + 5)
        }
        for junk in ["", "not json", "[1,2]", "{\"v\":1}"] {
            try Data(junk.utf8).write(to: file)
            XCTAssertEqual(BudgetReport.statusBlock(files: files, now: now + 6, scope: .live("account-A"))["generatedAt"] as? Double, now + 6)
        }
        XCTAssertTrue(BudgetReport.validStatusBlock(goodBlock, now: now + 5))
    }

    /// B2-R: the cache is read back with a strict decode into `BudgetReport.CachedBlock`; the examples of the B2 recheck all missed the old
    /// hand-written validator and must all be misses now.
    func testStrictDecodeTurnsEveryIncompleteCachedBlockIntoAMiss() throws {
        seed(acct: hashed("account-A"))
        let file = BudgetReport.cacheFile(files)
        _ = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        let good = try cacheEntry()
        let goodBlock = try XCTUnwrap(good["block"] as? [String: Any])
        let goodWindows = try XCTUnwrap(goodBlock["windows"] as? [[String: Any]])
        func block(_ change: (inout [String: Any]) -> Void) -> [String: Any] { var b = goodBlock; change(&b); return b }
        func window(_ change: (inout [String: Any]) -> Void) -> [String: Any] {
            var w = goodWindows; change(&w[0]); return block { $0["windows"] = w }
        }
        let bad: [(String, [String: Any])] = [
            ("missing generatedAt", block { $0.removeValue(forKey: "generatedAt") }),
            ("newestTokenAt missing", block { $0.removeValue(forKey: "newestTokenAt") }),
            ("newestTokenAt wrong type", block { $0["newestTokenAt"] = "yesterday" }),
            ("empty rateCard", block { $0["rateCard"] = [String: Any]() }),
            ("empty calibration", window { $0["calibration"] = [String: Any]() }),
            ("byModel [{}]", window { $0["byModel"] = [[String: Any]()] }),
            ("outlook [{}]", window { $0["outlook"] = [[String: Any]()] }),
            ("estimate false", block { $0["estimate"] = false }),
            ("usedPercent a string", window { $0["usedPercent"] = "5" }),
            ("calls a fraction", window { var m = ($0["byModel"] as? [[String: Any]]) ?? []; m[0]["calls"] = 1.5; $0["byModel"] = m }),
            ("note not a string", window { $0["notes"] = [1] }),
            ("recording missing", block { $0.removeValue(forKey: "recording") }),
            ("recording null", block { $0["recording"] = NSNull() }),
            ("usedPercent null", window { $0["usedPercent"] = NSNull() }),
            ("remainingPercent null", window { $0["remainingPercent"] = NSNull() }),
            ("observedAt null", window { $0["observedAt"] = NSNull() }),
            ("resetsAt null", window { $0["resetsAt"] = NSNull() }),
            ("unsupported window id", window { $0["id"] = "claude:five_hour" }),
            ("unsupported window kind", window { $0["window"] = "monthly" }),
            ("kind does not match the id", window { $0["window"] = "weekly" }),
            ("usedPercent above 100", window { $0["usedPercent"] = 120 }),
            ("remainingPercent below 0", window { $0["remainingPercent"] = -1 }),
        ]
        for (name, changed) in bad {
            var entry = good; entry["block"] = changed
            try JSONSerialization.data(withJSONObject: entry).write(to: file)
            XCTAssertFalse(BudgetReport.validStatusBlock(changed, now: now + 5), name)
            let result = BudgetReport.statusBlock(files: files, now: now + 5, scope: .live("account-A"))
            XCTAssertEqual(result["generatedAt"] as? Double, now + 5, "\(name): recomputed, not served")
            XCTAssertEqual((result["windows"] as? [[String: Any]])?.first?["id"] as? String, "codex:primary", name)
        }
        // A good entry is served from the decoded value, and what the type does not know is dropped.
        var entry = good; entry["block"] = block { $0["extra"] = "x" }
        try JSONSerialization.data(withJSONObject: entry).write(to: file)
        let hit = BudgetReport.statusBlock(files: files, now: now + 5, scope: .live("account-A"))
        XCTAssertEqual(hit["generatedAt"] as? Double, now, "served")
        XCTAssertNil(hit["extra"])
    }

    /// The cache type and the serializer must not drift apart: a block the serializer wrote (converted, not ready, fast tier, assumed rate,
    /// no windows) decodes, and the decoded value has exactly the keys it was written with.
    func testCachedBlockTypeMatchesTheEmittedReport() throws {
        func keyTree(_ value: Any) -> Any {
            if let d = value as? [String: Any] { return d.mapValues(keyTree) as NSDictionary }
            if let a = value as? [Any] { return a.map(keyTree) as NSArray }
            return value is NSNull ? "null" : "value"
        }
        func check(_ label: String) throws {
            for scope in [BudgetScope.live("account-A")] {
                let written = BudgetReport.statusBlock(files: files, now: now, scope: scope, useCache: false)
                let read = try XCTUnwrap(BudgetReport.checkedStatusBlock(written, now: now), label)
                XCTAssertEqual(keyTree(written) as? NSDictionary, keyTree(read) as? NSDictionary, label)
            }
        }
        seed(acct: hashed("account-A"), model: "gpt-6.9-sol", tier: "fast"); try check("converted, fast, assumed rate")
        resetDirectory(); seed(count: 3, acct: hashed("account-A")); try check("not enough data")
        resetDirectory(); seed(acct: hashed("account-A"), current: false); try check("no current window")
        resetDirectory(); seed(acct: hashed("account-A"), currentTokens: false); try check("no tokens in the window")
    }

    func testAnExpiredWindowIsNotServedFromTheCacheAndRecordingIsRefreshed() throws {
        seed(acct: hashed("account-A"), current: false)
        UsageHistoryStore.append([q("codex:primary", now - 60, 5, reset: now + 50, dur: 300, acct: hashed("account-A"))], to: files)
        let first = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        XCTAssertEqual((first["windows"] as? [Any])?.count, 1)
        XCTAssertEqual((first["recording"] as? [String: Any])?["enabled"] as? Bool, true)
        // Within the cache period but past the window's reset time: computed again, no window.
        XCTAssertEqual((BudgetReport.statusBlock(files: files, now: now + 60, scope: .live("account-A"))["windows"] as? [Any])?.count, 0)
        // A hit shows the current recording state, not the one at computation time.
        resetDirectory(); seed(acct: hashed("account-A"))
        _ = BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))
        XCTAssertTrue(files.setEnabled(false))
        let hit = BudgetReport.statusBlock(files: files, now: now + 30, scope: .live("account-A"))
        XCTAssertEqual(hit["generatedAt"] as? Double, now, "served from the cache")
        XCTAssertEqual((hit["recording"] as? [String: Any])?["enabled"] as? Bool, false)
    }

    func testTwoWritersLeaveOneCompleteOwnerOnlyEntry() throws {
        seed(acct: hashed("account-A"))
        let queue = DispatchQueue(label: "writers", attributes: .concurrent), group = DispatchGroup()
        for i in 0..<12 {
            group.enter()
            queue.async { _ = BudgetReport.statusBlock(files: self.files, now: self.now + Double(i), scope: .live("account-A"), useCache: i % 3 != 0); group.leave() }
        }
        group.wait()
        let entry = try cacheEntry()
        XCTAssertTrue(BudgetReport.validStatusBlock(try XCTUnwrap(entry["block"] as? [String: Any]), now: now + 20), "a complete entry, never a torn one")
        #if !os(Windows)
        let attributes = try FileManager.default.attributesOfItem(atPath: BudgetReport.cacheFile(files).path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
        #endif
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".tmp") }, [], "no temporary file is left behind")
        // An older computation does not replace a newer entry.
        let at = try XCTUnwrap(entry["at"] as? Double)
        _ = BudgetReport.statusBlock(files: files, now: at - 5, scope: .live("account-A"), useCache: false)
        _ = BudgetReport.statusBlock(files: files, now: at - 4, scope: .live("account-A"))
        XCTAssertEqual(try cacheEntry()["at"] as? Double, at)
    }

    func testAccountSwitchNeverServesTheOtherAccountsEntryAndBackAgain() throws {
        seed(acct: hashed("account-A"))
        XCTAssertEqual((BudgetReport.statusBlock(files: files, now: now, scope: .live("account-A"))["windows"] as? [Any])?.count, 1)
        let b = BudgetReport.statusBlock(files: files, now: now + 5, scope: .live("account-B"))
        XCTAssertEqual(b["unavailable"] as? String, "accountChanged"); XCTAssertEqual((b["windows"] as? [Any])?.count, 0)
        let again = BudgetReport.statusBlock(files: files, now: now + 10, scope: .live("account-A"))
        XCTAssertEqual((again["windows"] as? [Any])?.count, 1); XCTAssertEqual(again["account"] as? String, "match")
    }

    func testCallCountsAddUpWithoutTrapping() throws {
        seed(current: false)
        UsageHistoryStore.append([q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300), tok(now - 1800, calls: Int.max), tok(now - 1790, calls: Int.max),
                                  tok(now - 40000, calls: Int.max), tok(now - 40100, calls: Int.max)], to: files)
        let w = try firstWindow(try json())
        XCTAssertEqual(try XCTUnwrap((w["byModel"] as? [[String: Any]])?.first)["calls"] as? Int, Int.max)
        XCTAssertEqual(saturatingAdd(Int.min, Int.min), Int.min)
    }

    func testNewerUseThanTheCalibrationIsReportedWhateverItsAge() throws {
        seed(ago: 6 * 3600)   // calibration about 6 h old: not "stale", but tokens an hour ago are newer than its newest sample
        let w = try firstWindow(try json())
        let notes = w["notes"] as? [String] ?? []
        XCTAssertFalse(notes.contains("staleCalibration")); XCTAssertTrue(notes.contains("calibrationBehindTokens"), "\(notes)")
        XCTAssertTrue(BudgetCommand.run([], files: files, now: now, environment: [:]).stdout.contains("does not include it"))
    }

    // MARK: the real status command

    func testExecutableStatusWithoutALiveAccountShowsNoBudget() throws {
        let state = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": directory.path])
        files = UsageHistoryFiles(directory: state)
        seed(acct: "someoneelse")
        // HOME and CODEX_HOME point into the test folder: no real Codex login or agent log is read, so there is no live account.
        let result = try run(["status", "--json"], environment: ["QUOTAPILOT_CODEX_PATH": try unusableCodex().path])   // fixture home only; a Codex program that exits at once, so no wait for a login
        let status = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any], result.err)
        XCTAssertNotNil(status["windows"] as? [Any], "the rest of the status document is unchanged")
        let budget = try XCTUnwrap(status["budget"] as? [String: Any])
        XCTAssertEqual(budget["schema"] as? String, "quotapilot.budget/1"); XCTAssertEqual(budget["scope"] as? String, "currentAccount")
        XCTAssertEqual(budget["account"] as? String, "unknown"); XCTAssertEqual(budget["unavailable"] as? String, "noLiveAccount")
        XCTAssertEqual((budget["windows"] as? [Any])?.count, 0, "history of another account is not shown")
        XCTAssertTrue(budget["newestTokenAt"] is NSNull)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BudgetReport.cacheFile(files).path))
    }

    #if !os(Windows)   // the fake Codex is an executable script with a shebang
    /// A fake Codex app server (as in `TransportTests`) with a populated account: `status --json` gets a live account, the budget of that
    /// account is shown, and a second run inside the cache period is served from the cache. The real Codex login is never read (HOME and
    /// CODEX_HOME point into the test folder, `QUOTAPILOT_CODEX_PATH` names the fake).
    func testExecutableStatusWithAPopulatedFakeAccountHitsTheCache() throws {
        now = floor(Date().timeIntervalSince1970)
        let state = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": directory.path])
        files = UsageHistoryFiles(directory: state)
        seed(acct: hashed(Portable.sha256Hex("fixture-account")))
        let fake = directory.appendingPathComponent("fake-codex")
        let script = """
        #!/usr/bin/env python3
        import json,sys
        for line in sys.stdin:
            request=json.loads(line)
            method=request.get('method')
            if method=='initialized': continue
            if method=='initialize': result={}
            elif method=='account/read': result={'account':{'type':'chatgpt','email':'fixture@example.invalid'}}
            elif method=='account/rateLimits/read': result={'accountId':'fixture-account','rateLimitsByLimitId':{'codex':{'primary':{'usedPercent':5,'windowDurationMins':300,'resetsAt':\(Int(now + 3000))}}}}
            elif method=='account/usage/read': result={'summary':{'lifetimeTokens':100000}}
            else: result={}
            print(json.dumps({'id':request['id'],'result':result}),flush=True)
        """
        try script.write(to: fake, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fake.path)   // (POSIX only: this test is not built on Windows)
        let environment = ["QUOTAPILOT_CODEX_PATH": fake.path]
        func budget() throws -> [String: Any] {
            let result = try run(["status", "--json"], environment: environment)
            let status = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any], result.err)
            return try XCTUnwrap(status["budget"] as? [String: Any])
        }
        let first = try budget()
        XCTAssertEqual(first["account"] as? String, "match", "\(first)"); XCTAssertNil((first["unavailable"] as? String))
        XCTAssertEqual((first["windows"] as? [[String: Any]])?.first?["id"] as? String, "codex:primary")
        XCTAssertEqual(try cacheEntry()["key"] as? String, "live:" + hashed(Portable.sha256Hex("fixture-account")))
        let second = try budget()
        XCTAssertEqual(second["generatedAt"] as? Double, first["generatedAt"] as? Double, "the second run is served from the cache")
        XCTAssertEqual(second["account"] as? String, "match")
        XCTAssertEqual((second["windows"] as? [Any])?.count, 1)
    }
    #endif

    func testExecutableStatusWithRecordingOffAndTwoStatusRunsAtOnce() throws {
        let environment = ["QUOTAPILOT_HISTORY": "0", "QUOTAPILOT_CODEX_PATH": try unusableCodex().path]
        let queue = DispatchQueue(label: "status", attributes: .concurrent), group = DispatchGroup(), lock = NSLock()
        var outputs: [String] = [], failures: [String] = [], skips: [XCTSkip] = []
        for _ in 0..<2 {
            group.enter()
            queue.async {
                do { let r = try self.run(["status", "--json"], environment: environment); lock.lock(); outputs.append(r.out); lock.unlock() }
                catch let skip as XCTSkip { lock.lock(); skips.append(skip); lock.unlock() }   // the CLI is not built next to the tests here
                catch { lock.lock(); failures.append("\(error)"); lock.unlock() }
                group.leave()
            }
        }
        group.wait()
        if let skip = skips.first, failures.isEmpty { throw skip }
        XCTAssertEqual(outputs.count, 2, "run threw: \(failures)")
        for out in outputs {
            let budget = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any])?["budget"] as? [String: Any])
            XCTAssertEqual((budget["recording"] as? [String: Any])?["enabled"] as? Bool, false)
            XCTAssertEqual(budget["unavailable"] as? String, "noLiveAccount")
        }
    }
}
