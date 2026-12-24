import XCTest
@testable import UsageCore
@testable import UsageTransport

/// Regression tests for the B1 review findings (docs/REVIEW-2026-12-14-budget-B1.md).
final class ModelBudgetFixTests: XCTestCase {
    let now: Double = 1_800_000_000
    var directory: URL!
    var files: UsageHistoryFiles!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-budgetfix-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() {
        // A directory made unreadable by a test must be removable.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.appendingPathComponent("denied").path)
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: helpers

    func q(_ window: String = "codex:primary", _ t: Double, _ used: Double, reset: Double? = nil, dur: Int? = 300, acct: String? = "a") -> HistoryRecord {
        .quota(t: t, agent: AgentRouter.agentID(windowID: window), account: acct, window: window, name: "W", durationMins: dur, used: used, resetsAt: reset)
    }
    func tok(_ agent: String = "codex", _ t: Double, _ session: String = "s", model: String? = "gpt-6.2-sol", input: Double = 1_000_000, output: Double = 0,
             calls: Int = 1, tier: String? = nil) -> HistoryRecord {
        .tokenBucket(t: t, agent: agent, session: session, directory: nil, model: model, usage: TokenBreakdown(input: input, output: output), calls: calls, tier: tier)
    }
    func ready(_ rate: Double, kind: BudgetWindowKind = .fiveHour, id: String = "codex:primary", account: String? = "a") -> BudgetCalibration {
        BudgetCalibration(account: account, windowID: id, window: kind, state: .ready, intervals: 10, totalDeltaPercent: 20, totalCredits: 1,
                          percentPer1000Credits: rate, spread: 1, rough: false, assumedIntervals: 0, fastIntervals: 0, calibratedAt: now - 3600)
    }
    func window(used: Double = 10, dur: Int = 300, observedAgo: Double = 10, accountSince: Double? = nil, account: String? = "a", id: String = "codex:primary") -> BudgetWindowState {
        let begin = now - 3600
        return BudgetWindowState(windowID: id, account: account, durationMins: dur, usedPercent: used, resetsAt: begin + Double(dur) * 60, observedAt: now - observedAgo, accountSince: accountSince)
    }
    /// `count` growth intervals of `delta` points, one bucket each (default Sol, 1M input = 50 credits), 5 minutes apart.
    func series(window id: String = "codex:primary", dur: Int = 300, acct: String? = "a", count: Int = 8, delta: Double = 1, input: Double = 1_000_000,
                model: String? = "gpt-6.2-sol", from: Double? = nil) -> (quota: [HistoryRecord], tokens: [HistoryRecord]) {
        let start = from ?? now - 86400
        let reset = start + Double(dur) * 60 * 10
        var quota = [q(id, start, 0, reset: reset, dur: dur, acct: acct)], tokens: [HistoryRecord] = []
        for i in 1...count {
            quota.append(q(id, start + Double(i) * 300, delta * Double(i), reset: reset, dur: dur, acct: acct))
            tokens.append(tok("codex", start + Double(i - 1) * 300 + 60, "s", model: model, input: input))
        }
        return (quota, tokens)
    }
    func flatOptions() -> AttributionOptions { var o = AttributionOptions(); o.includeFlatIntervals = true; return o }

    // MARK: B1-01 and B1-02

    private func seedAstraLuna(agentA: String = "codex", window: String = "codex:primary", modelA: String? = "gpt-6.2-astra", modelB: String? = "gpt-6-luna") {
        let t0 = now - 3600
        var records = [q(window, t0, 0, reset: t0 + 18000), q(window, t0 + 300, 10, reset: t0 + 18000)]
        records.append(tok(agentA, t0 + 60, "A", model: modelA, input: 100_000, output: 10_000))
        records.append(tok(agentA, t0 + 120, "B", model: modelB, input: 100_000, output: 10_000))
        UsageHistoryStore.append(records, to: files)
    }
    private func rows(_ args: [String]) throws -> [[String: Any]] {
        let out = HistoryCommand.run(args + ["--json"], files: files, now: now, environment: [:])
        XCTAssertEqual(out.code, 0, out.stderr)
        return try XCTUnwrap((JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])?["rows"] as? [[String: Any]])
    }
    private func percents(_ rows: [[String: Any]]) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: rows.compactMap { row in (row["group"] as? String).map { ($0, row["percent"] as? Double ?? 0) } })
    }

    func testWeightsTokensGivesTheRawSplitForCodexAndPricedClaudeModels() throws {
        seedAstraLuna()
        let raw = percents(try rows(["--by", "session", "--since", "2h", "--weights", "tokens"]))
        XCTAssertEqual(raw["A"] ?? 0, 5, accuracy: 0.01); XCTAssertEqual(raw["B"] ?? 0, 5, accuracy: 0.01)
        let priced = percents(try rows(["--by", "session", "--since", "2h"]))
        XCTAssertEqual(priced["A"] ?? 0, 10 * 80.0 / 81, accuracy: 0.01, "the default is the rate-card split")
        let out = HistoryCommand.run(["--by", "session", "--since", "2h", "--weights", "tokens", "--json"], files: files, now: now, environment: [:])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(object["weights"] as? String, "tokens")
        let weightings = ((object["coverage"] as? [String: Any])?["weightings"] as? [String: Int]) ?? [:]
        XCTAssertEqual(weightings, ["tokens": 1], "the JSON says which weighting was used")

        // Two differently priced Claude models with equal tokens.
        try? FileManager.default.removeItem(at: directory)
        let t0 = now - 3600
        let usage = TokenBreakdown(input: 100_000, output: 20_000)
        func bucket(_ t: Double, _ session: String, _ model: String) -> HistoryRecord {
            .tokenBucket(t: t, agent: "claude", session: session, directory: nil, model: model, usage: usage, calls: 1)
        }
        UsageHistoryStore.append([q("claude:five_hour", t0, 0, reset: t0 + 18000), q("claude:five_hour", t0 + 300, 10, reset: t0 + 18000),
                                  bucket(t0 + 60, "O", "claude-opus-5-5"), bucket(t0 + 120, "H", "claude-haiku-5-5")], to: files)
        let claudeRaw = percents(try rows(["--by", "session", "--since", "2h", "--weights", "tokens"]))
        XCTAssertEqual(claudeRaw["O"] ?? 0, claudeRaw["H"] ?? -1, accuracy: 1e-9, "equal tokens, equal share")
        let claudePriced = percents(try rows(["--by", "session", "--since", "2h"]))
        XCTAssertGreaterThan(claudePriced["O"] ?? 0, claudePriced["H"] ?? 0, "the API price ratio favours the dearer model")
    }

    func testSummariesKeepUnitsApartAndExportsNameTheWeighting() throws {
        // Session S: a fully rated interval, then an interval with an unrated model.
        let t0 = now - 7200
        let records = [q("codex:primary", t0, 0, reset: t0 + 18000), q("codex:primary", t0 + 300, 10, reset: t0 + 18000), q("codex:primary", t0 + 600, 20, reset: t0 + 18000),
                       tok("codex", t0 + 60, "S", model: "gpt-6.2-sol", input: 1_000_000), tok("codex", t0 + 360, "S", model: "mystery-model", input: 100_000)]
        UsageHistoryStore.append(records, to: files)
        let list = try rows(["--by", "session", "--since", "3h"])
        let row = try XCTUnwrap(list.first { $0["group"] as? String == "S" })
        XCTAssertEqual(row["weighting"] as? String, "mixed")
        XCTAssertEqual(row["credits"] as? Double ?? 0, 50, accuracy: 1e-6, "only the rated interval adds credits")
        // Legacy weight: the same token-weight unit in both intervals (1,000,000 + 100,000 input tokens at weight 1).
        XCTAssertEqual(row["weight"] as? Double ?? 0, 1_100_000, accuracy: 0.01)
        XCTAssertEqual(row["apiCostUSD"] as? Double ?? -1, 0, accuracy: 1e-9)

        let export = HistoryCommand.run(["export", "--format", "json", "--since", "3h"], files: files, now: now, environment: [:]).stdout
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(export.utf8)) as? [String: Any])
        let intervals = try XCTUnwrap(object["intervals"] as? [[String: Any]])
        XCTAssertEqual(Set(intervals.compactMap { $0["weighting"] as? String }), ["rateCard", "tokens"])
        let rated = try XCTUnwrap(intervals.first { $0["weighting"] as? String == "rateCard" })
        XCTAssertEqual(rated["credits"] as? Double ?? 0, 50, accuracy: 1e-6)
        let piece = try XCTUnwrap((rated["pieces"] as? [[String: Any]])?.first)
        XCTAssertEqual(piece["unitWeight"] as? Double ?? 0, 50, accuracy: 1e-6); XCTAssertEqual(piece["weight"] as? Double ?? 0, 1_000_000, accuracy: 0.01)
        let csv = HistoryCommand.run(["export", "--format", "csv", "--since", "3h"], files: files, now: now, environment: [:]).stdout
        XCTAssertTrue(csv.contains(",rateCard\n"), csv); XCTAssertTrue(csv.contains(",tokens\n"), csv)
    }

    func testSmallApiPriceWeightsAreNotRoundedToZero() throws {
        let t0 = now - 3600
        let tiny = TokenBreakdown(input: 10, output: 5)
        UsageHistoryStore.append([q("claude:five_hour", t0, 0, reset: t0 + 18000), q("claude:five_hour", t0 + 300, 2, reset: t0 + 18000),
                                  .tokenBucket(t: t0 + 60, agent: "claude", session: "O", directory: nil, model: "claude-opus-5-5", usage: tiny, calls: 1)], to: files)
        let row = try XCTUnwrap(try rows(["--by", "session", "--since", "2h"]).first { $0["group"] as? String == "O" })
        XCTAssertEqual(row["weighting"] as? String, "apiPrice")
        XCTAssertGreaterThan(row["apiCostUSD"] as? Double ?? 0, 0, "dollars are kept at six decimals")
        XCTAssertEqual(row["credits"] as? Double ?? -1, 0)
    }

    // MARK: B1-03

    func testCalibrationNeverCombinesWindowLengthsUnderOneId() throws {
        let short = series(window: "codex:primary", dur: 300, count: 4, delta: 2, from: now - 3 * 86400)
        let long = series(window: "codex:primary", dur: 10080, count: 4, delta: 2, from: now - 86400)
        let intervals = UsageAttribution.attribute(quota: short.quota + long.quota, tokens: short.tokens + long.tokens).intervals
        let result = BudgetCalibration.calibrate(intervals: intervals, now: now)
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.allSatisfy { $0.state == .notEnoughData && $0.intervals == 4 }, "4 + 4 intervals of two lengths do not make one ready calibration")
        XCTAssertEqual(Set(result.map(\.window)), [.fiveHour, .weekly])
        // An unsupported duration is dropped, and does not hide the valid ones.
        let odd = series(window: "codex:primary", dur: 123, count: 3, from: now - 5 * 86400)
        let mixed = UsageAttribution.attribute(quota: odd.quota + series(count: 8).quota, tokens: odd.tokens + series(count: 8).tokens).intervals
        XCTAssertEqual(BudgetCalibration.calibrate(intervals: mixed, now: now).filter { $0.state == .ready }.count, 1)
    }

    func testAMismatchedReadyCalibrationIsNotUsed() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000)]
        for wrong in [ready(10, kind: .weekly), ready(10, id: "codex:secondary"), ready(10, account: "other")] {
            let budget = try XCTUnwrap(ModelBudget.compute(window: window(), calibration: wrong, tokens: tokens, now: now))
            XCTAssertNil(budget.calibration); XCTAssertNil(budget.remainingCredits); XCTAssertNil(budget.byModel.first?.percent)
        }
        XCTAssertNotNil(try XCTUnwrap(ModelBudget.compute(window: window(), calibration: ready(10), tokens: tokens, now: now)).remainingCredits)
    }

    // MARK: B1-04, B1-05, B1-06

    func testUsageAfterTheReadingDoesNotChangeTheSplit() throws {
        let tokens = [tok("codex", now - 3000, model: "gpt-6.2-sol", input: 1_000_000),                    // before the reading (an hour ago)
                      tok("codex", now - 600, model: "gpt-6.2-astra", input: 10_000_000)]                  // after it
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 2, observedAgo: 1800), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertEqual(budget.byModel.map(\.model), ["gpt-6-2-sol"])
        XCTAssertEqual(budget.byModel[0].percent ?? 0, 0.5, accuracy: 1e-9); XCTAssertFalse(budget.scaledToUsed)
        XCTAssertEqual(budget.readingAgeSeconds, 1800, accuracy: 1e-9)
        XCTAssertNil(ModelBudget.compute(window: BudgetWindowState(windowID: "codex:primary", account: "a", durationMins: 300, usedPercent: 5, resetsAt: now - 1, observedAt: now - 4000),
                                         calibration: ready(10), tokens: tokens, now: now), "a window whose reset has passed is not shown")
    }

    func testTokensBeforeAnAccountSwitchAreNotCountedForTheNewAccount() throws {
        let tokens = [tok("codex", now - 3000, model: "gpt-6.2-astra", input: 1_000_000), tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(accountSince: now - 1800), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertEqual(budget.byModel.map(\.model), ["gpt-6-2-sol"]); XCTAssertTrue(budget.partialAccountWindow)
        XCTAssertFalse(try XCTUnwrap(ModelBudget.compute(window: window(), calibration: ready(10), tokens: tokens, now: now)).partialAccountWindow)

        // Through the history: account A read the window first, then account B; only B's period counts for B.
        let t0 = now - 3000
        let history = [q("codex:primary", t0, 5, reset: now + 14400, acct: "A"), q("codex:primary", t0 + 600, 6, reset: now + 14400, acct: "A"),
                       q("codex:primary", now - 1700, 1, reset: now + 14400, acct: "B"), q("codex:primary", now - 60, 3, reset: now + 14400, acct: "B")] + tokens
        let all = ModelBudget.all(history: history, now: now)
        let b = try XCTUnwrap(all.first)
        XCTAssertEqual(b.account, "B"); XCTAssertTrue(b.partialAccountWindow)
        XCTAssertFalse(b.byModel.contains { $0.model == "gpt-6-2-astra" }, "A's Astra usage is not shown under B")
    }

    func testInvalidRatesAndPercentagesNeverTrap() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000, calls: 1)]
        for rate in [0.0, -5, .infinity, .nan] {
            let budget = try XCTUnwrap(ModelBudget.compute(window: window(), calibration: ready(rate), tokens: tokens, now: now), "rate \(rate)")
            XCTAssertNil(budget.remainingCredits, "rate \(rate)"); XCTAssertTrue(budget.outlook.isEmpty)
        }
        // A tiny positive rate: the turns estimate would overflow Int, so the model is left out instead of trapping.
        let tiny = try XCTUnwrap(ModelBudget.compute(window: window(), calibration: ready(1e-300), tokens: tokens, now: now))
        XCTAssertTrue(tiny.outlook.isEmpty)
        for used in [-1.0, 100.5, .nan, .infinity] {
            XCTAssertNil(ModelBudget.compute(window: window(used: used), calibration: ready(10), tokens: tokens, now: now), "used \(used)")
        }
        let full = try XCTUnwrap(ModelBudget.compute(window: window(used: 100), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertEqual(full.remainingPercent, 0); XCTAssertEqual(full.remainingCredits ?? -1, 0, accuracy: 1e-9)
    }

    // MARK: B1-07

    func testTurnsUseACallWeightedMedian() throws {
        // 100 calls at 1 credit each in one bucket, then two single calls at 100 credits: the typical call costs 1 credit.
        let tokens = [tok("codex", now - 5 * 86400, model: "gpt-6.2-sol", input: 2_000_000, calls: 100),
                      tok("codex", now - 4 * 86400, model: "gpt-6.2-sol", input: 2_000_000, calls: 1),
                      tok("codex", now - 3 * 86400, model: "gpt-6.2-sol", input: 2_000_000, calls: 1)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 50), calibration: ready(10), tokens: tokens, now: now))
        let sol = try XCTUnwrap(budget.outlook.first)
        XCTAssertEqual(sol.medianCreditsPerCall, 1, accuracy: 1e-9)
        XCTAssertEqual(sol.turnsLeft, 5000)
    }

    // MARK: B1-08

    func testFastTierFromAnOlderChunkReachesRetainedEventsAfterAnOutOfWindowOne() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        func tokens(_ time: String, _ total: Int) -> String {
            #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(total)},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":0,"output_tokens":100}}}}"#
        }
        let fast = #"{"timestamp":"2026-12-01T00:00:00.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"service_tier":"fast"}}}"#
        let turn = #"{"timestamp":"2026-12-01T00:00:01.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}"#
        let filler = #"{"type":"response_item","pad":""# + String(repeating: "a", count: 5 * 1_048_576) + #""}"#
        let file = root.appendingPathComponent("rollout.jsonl")
        try [fast, turn, filler, tokens("2026-12-02T00:00:00.000Z", 1100), tokens("2026-12-13T00:00:00.000Z", 2200)].joined(separator: "\n").appending("\n")
            .write(to: file, atomically: true, encoding: .utf8)
        let windowStart = ISO8601DateFormatter().date(from: "2026-12-10T00:00:00Z")!.timeIntervalSince1970
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])
        let events = scanner.scan(windowStart: windowStart)
        XCTAssertEqual(events.map(\.serviceTier), ["fast"], "the retained call is fast although the older call before it was out of the window")
        XCTAssertEqual(events.map(\.model), ["gpt-6.2-sol"])
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd(); try handle.write(contentsOf: Data((tokens("2026-12-13T01:00:00.000Z", 3300) + "\n").utf8)); try handle.close()
        XCTAssertEqual(scanner.scan(windowStart: windowStart).map(\.serviceTier), ["fast"], "a later incremental read keeps the tier")
    }

    // MARK: NEW-01 (fix round 2)

    private func codexLogFixture(_ parts: [String], file name: String = "rollout.jsonl") throws -> (root: URL, file: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent(name)
        try Data(parts.joined(separator: "\n").appending("\n").utf8).write(to: file)
        return (root, file)
    }
    private func codexTokens(_ time: String, _ total: Int) -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(total)},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":0,"output_tokens":100}}}}"#
    }
    private func windowStart(_ iso: String = "2026-12-10T00:00:00Z") -> Double { ISO8601DateFormatter().date(from: iso)!.timeIntervalSince1970 }

    func testContextSearchStopsAtItsByteAllowanceInsideALongNewlineFreeRecord() throws {
        // [model line][one 24 MiB record without a newline][old call][in-window call]: the context line is beyond the 8 MiB allowance.
        let turn = #"{"timestamp":"2026-12-01T00:00:01.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}"#
        let huge = #"{"type":"response_item","pad":""# + String(repeating: "a", count: 24 * 1_048_576) + #""}"#
        let (root, _) = try codexLogFixture([turn, huge, codexTokens("2026-12-02T00:00:00.000Z", 1100), codexTokens("2026-12-13T00:00:00.000Z", 2200)])
        defer { try? FileManager.default.removeItem(at: root) }
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])
        let events = scanner.scan(windowStart: windowStart())
        XCTAssertEqual(events.count, 1, "the in-window call is still returned")
        XCTAssertNil(events.first?.model, "the context line lies beyond the allowance, so the call stays without a model")
        // Read: the two short lines at the end plus at most the allowance (and one chunk-size rounding of the first read), never the 24 MiB record.
        XCTAssertLessThanOrEqual(scanner.lastScanBytes, AgentLogScanner.contextSearchBytes + 4 * 1_048_576 + 1024,
                                 "read \(scanner.lastScanBytes) bytes of a 24 MiB record")
    }

    func testAnOverLongRecordInsideTheWindowIsSkippedAndTheLinesAroundItAreKept() throws {
        let turn = #"{"timestamp":"2026-12-11T00:00:01.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}"#
        let huge = #"{"type":"response_item","pad":""# + String(repeating: "b", count: 20 * 1_048_576) + #""}"#
        let (root, _) = try codexLogFixture([turn, codexTokens("2026-12-11T00:00:02.000Z", 1100), huge, codexTokens("2026-12-12T00:00:00.000Z", 2200),
                                             codexTokens("2026-12-13T00:00:00.000Z", 3300)])
        defer { try? FileManager.default.removeItem(at: root) }
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])
        let events = scanner.scan(windowStart: windowStart())
        XCTAssertEqual(events.count, 3, "the record is skipped and the calls on both sides are kept")
        XCTAssertEqual(events.map(\.model), ["gpt-6.2-sol", "gpt-6.2-sol", "gpt-6.2-sol"])
    }

    func testAFileOfOneEnormousLineIsGivenUpAfterTheSkipAllowance() throws {
        let (root, file) = try codexLogFixture([])
        defer { try? FileManager.default.removeItem(at: root) }
        // 70 MiB with no newline at all except the last byte: the read gives up (64 MiB of skipping) without holding it.
        let handle = try FileHandle(forWritingTo: file); try handle.truncate(atOffset: 0)
        let block = Data(repeating: 0x61, count: 1_048_576)
        for _ in 0..<70 { try handle.write(contentsOf: block) }
        try handle.write(contentsOf: Data("\n".utf8)); try handle.close()
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])
        XCTAssertEqual(scanner.scan(windowStart: windowStart()).count, 0)
        XCTAssertLessThanOrEqual(scanner.lastScanBytes, AgentLogScanner.maxLineBytes + AgentLogScanner.maxSkipBytes + 8 * 1_048_576,
                                 "read \(scanner.lastScanBytes) bytes")
    }

    // MARK: B1-09

    func testFutureObservationsAreNotUsed() throws {
        // The eighth interval ends after `now`: it does not make a calibration ready.
        let s = series(count: 8, delta: 1, from: now - 7 * 300 - 100)
        let intervals = UsageAttribution.attribute(quota: s.quota, tokens: s.tokens, options: flatOptions()).intervals
        XCTAssertEqual(intervals.count, 8)
        let c = try XCTUnwrap(BudgetCalibration.calibrate(intervals: intervals, now: now).first)
        XCTAssertEqual(c.intervals, 7); XCTAssertEqual(c.state, .notEnoughData)
        // A far-future reading does not hide the valid current one, and a future-only model bucket is not in the outlook.
        let history = [q("codex:primary", now - 60, 5, reset: now + 3000), q("codex:primary", now + 99_999, 90, reset: now + 3000),
                       tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000), tok("codex", now + 3000, model: "gpt-6-luna", input: 1_000_000)]
        let all = ModelBudget.all(history: history, now: now)
        XCTAssertEqual(all.first?.usedPercent, 5)
        let outlook = ModelBudget.compute(window: window(used: 5), calibration: ready(10), tokens: [tok("codex", now + 3000, model: "gpt-6-luna", input: 1_000_000)], now: now)
        XCTAssertTrue(outlook?.outlook.isEmpty ?? false)
    }

    func testAFiniteButHugeRateGivesNoNonFiniteShares() throws {
        let tokens = [tok("codex", now - 1800, model: "gpt-6.2-sol", input: 1_000_000), tok("codex", now - 1700, model: "gpt-6-luna", input: 500_000)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 10), calibration: ready(Double.greatestFiniteMagnitude), tokens: tokens, now: now))
        XCTAssertTrue(budget.byModel.allSatisfy { ($0.percent ?? 0).isFinite }, "\(budget.byModel)")
        XCTAssertNil(budget.explainedPercent); XCTAssertNil(budget.remainingCredits)
        XCTAssertNoThrow(try JSONEncoder().encode(budget), "the result must be encodable")
        // The same with credits too large to multiply.
        let big = [tok("codex", now - 1800, model: "gpt-6.2-astra", input: 1e307)]
        let b2 = try XCTUnwrap(ModelBudget.compute(window: window(used: 10), calibration: ready(1e5), tokens: big, now: now))
        XCTAssertTrue((b2.explainedPercent ?? 0).isFinite && b2.byModel.allSatisfy { ($0.percent ?? 0).isFinite })
        XCTAssertNoThrow(try JSONEncoder().encode(b2))
        // An ordinary rate is unaffected.
        XCTAssertNotNil(ModelBudget.compute(window: window(used: 10), calibration: ready(10), tokens: tokens, now: now)?.explainedPercent)
    }

    // MARK: B1-10

    func testTheRateCacheAgreesWithTheDirectLookups() throws {
        var cache = BudgetRateCache()
        let usage = TokenBreakdown(input: 123_456, cacheRead: 7_000, output: 8_900)
        for model in ["gpt-6.2-sol", "GPT-6.2-SOL", "gpt-6.9-sol", "gpt-6-luna", "mystery", nil, "gpt-6.2-sol"] as [String?] {
            for tier in [nil, "fast", "priority", "default"] as [String?] {
                XCTAssertEqual(cache.credits(for: usage, model: model, serviceTier: tier), BudgetRates.credits(for: usage, model: model, serviceTier: tier), "\(model ?? "nil") \(tier ?? "nil")")
            }
            XCTAssertEqual(cache.canonical(model), ModelIdentity.canonical(model))
        }
    }

    func testManyBucketsOfOneModelStayFast() throws {
        let tokens = (0..<60_000).map { tok("codex", now - 13 * 86400 + Double($0) * 15, "s\($0 % 7)", model: "gpt-6.2-sol", input: 1000) }
        let started = Date()
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertEqual(budget.outlook.first?.sampleCalls, 60_000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "accumulating one model's buckets must be linear, not quadratic")
        XCTAssertEqual(BudgetRates.rate(for: "gpt-6.9-sol")?.assumed, true)
    }

    // MARK: B1-11

    func testOnlyThePrimaryAndSecondaryWindowsAreShown() throws {
        let history = [q("codex:experimental", now - 60, 5, reset: now + 3000), q("codex:primary", now - 60, 7, reset: now + 3000),
                       q("codex:secondary", now - 60, 9, reset: now + 3000, dur: 10080)]
        XCTAssertEqual(ModelBudget.all(history: history, now: now).map(\.windowID), ["codex:primary", "codex:secondary"])
    }

    // MARK: B1-12

    func testEveryRateOfTheTableMatchesTheRateCard() throws {
        // Written out independently of the table: id -> input, cached input, output (credits per 1M tokens, rate card read 2026-12-14).
        let card: [(String, Double, Double, Double)] = [
            ("gpt-6.3-astra", 200, 10, 1000), ("gpt-6.2-astra", 200, 10, 1000), ("gpt-6.2-sol", 50, 2.5, 250), ("gpt-6.1-sol", 50, 2.5, 250),
            ("gpt-6.1-terra", 25, 1.25, 125), ("gpt-6-astra", 250, 25, 1250), ("gpt-6-sol", 50, 5, 250), ("gpt-6-luna", 2.5, 0.25, 12.5),
            ("gpt-5.6-sol", 125, 12.5, 750), ("gpt-5.6-terra", 50, 5, 300), ("gpt-5.6-luna", 5, 0.5, 30), ("gpt-5.3-codex", 43.75, 4.375, 350), ("gpt-5.2", 43.75, 4.375, 350)]
        XCTAssertEqual(BudgetRates.table.count, card.count)
        for (id, input, cached, output) in card {
            let rate = try XCTUnwrap(BudgetRates.rate(for: id), id)
            XCTAssertFalse(rate.assumed, id)
            XCTAssertEqual(rate.rate.input, input, id); XCTAssertEqual(rate.rate.cacheRead, cached, id); XCTAssertEqual(rate.rate.output, output, id)
        }
    }

    // MARK: B1-13

    /// Readings tick up by 1 every third interval; every interval uses 50 credits.
    func tickingHistory(ticks: Int, unratedFlatAt: Int? = nil) -> (quota: [HistoryRecord], tokens: [HistoryRecord]) {
        let start = now - 86400, reset = start + 180_000
        var quota = [q("codex:primary", start, 0, reset: reset)], tokens: [HistoryRecord] = []
        for i in 1...(ticks * 3) {
            quota.append(q("codex:primary", start + Double(i) * 300, Double(i / 3), reset: reset))
            tokens.append(tok("codex", start + Double(i - 1) * 300 + 60, "s", model: i == unratedFlatAt ? "mystery-model" : "gpt-6.2-sol"))
        }
        return (quota, tokens)
    }

    func testFlatIntervalsBelongInTheDenominator() throws {
        let h = tickingHistory(ticks: 8)
        let old = UsageAttribution.attribute(quota: h.quota, tokens: h.tokens).intervals
        let growthOnly = old.reduce(0) { $0 + $1.deltaPercent } / old.reduce(0) { $0 + $1.credits } * 1000
        XCTAssertEqual(growthOnly, 20, accuracy: 1e-9, "growth-only intervals overstate the rate: 1 point per 50 credits")
        XCTAssertNil(BudgetCalibration.calibrate(intervals: old, now: now).first?.percentPer1000Credits, "without the flat intervals the gaps are not guessed at")
        let new = BudgetCalibration.calibrate(intervals: UsageAttribution.attribute(quota: h.quota, tokens: h.tokens, options: flatOptions()).intervals, now: now)
        let c = try XCTUnwrap(new.first)
        XCTAssertEqual(c.state, .ready); XCTAssertEqual(c.intervals, 8); XCTAssertEqual(c.flatIntervals, 16)
        XCTAssertEqual(c.totalCredits, 24 * 50, accuracy: 1e-9)
        XCTAssertEqual(c.percentPer1000Credits ?? 0, 8.0 / 1200 * 1000, accuracy: 1e-9)
        // Flat intervals are not part of the summaries unless asked for.
        XCTAssertEqual(UsageAttribution.attribute(quota: h.quota, tokens: h.tokens).intervals.count, 8)
    }

    func testASpanWithUnexplainedGrowthOrAnUnratedFlatIntervalIsDropped() throws {
        // An unrated flat interval inside the third span drops that span: 7 left, not enough.
        let unrated = tickingHistory(ticks: 8, unratedFlatAt: 8)
        let a = BudgetCalibration.calibrate(intervals: UsageAttribution.attribute(quota: unrated.quota, tokens: unrated.tokens, options: flatOptions()).intervals, now: now)
        XCTAssertEqual(a.first?.intervals, 7); XCTAssertEqual(a.first?.state, .notEnoughData)
        // Growth with no local tokens (another device) also drops the span it ends, and the flat intervals before it.
        var h = tickingHistory(ticks: 9)
        h.tokens.removeAll { abs($0.t - (now - 86400 + Double(14 - 1) * 300 + 60)) < 1 || abs($0.t - (now - 86400 + Double(15 - 1) * 300 + 60)) < 1 }
        let b = BudgetCalibration.calibrate(intervals: UsageAttribution.attribute(quota: h.quota, tokens: h.tokens, options: flatOptions()).intervals, now: now)
        XCTAssertEqual(b.first?.intervals, 8, "nine spans, one of them (intervals 13 to 15) unexplained")
    }

    func testSpansDoNotCrossAResetOrAnAccountChange() throws {
        let start = now - 86400, reset1 = start + 1000
        // Two flat intervals, then a reset with a tick after it: the flats before the reset are not pooled with the growth after it.
        let quota = [q("codex:primary", start, 3, reset: reset1), q("codex:primary", start + 300, 3, reset: reset1), q("codex:primary", start + 600, 3, reset: reset1),
                     q("codex:primary", start + 1300, 1, reset: reset1 + 18000)]
        let tokens = [tok("codex", start + 100), tok("codex", start + 400), tok("codex", start + 1100)]
        let intervals = UsageAttribution.attribute(quota: quota, tokens: tokens, options: flatOptions()).intervals
        let c = try XCTUnwrap(BudgetCalibration.calibrate(intervals: intervals, now: now).first)
        XCTAssertEqual(c.intervals, 1); XCTAssertEqual(c.flatIntervals, 0)
        XCTAssertEqual(c.totalCredits, 50, accuracy: 1e-9, "only the interval after the reset")
    }

    // MARK: B1-14

    func testScanReportsTellDeniedMissingEmptyAndOk() throws {
        let ok = directory.appendingPathComponent("ok"), empty = directory.appendingPathComponent("empty"), denied = directory.appendingPathComponent("denied")
        for url in [ok, empty, denied] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data("{}\n".utf8).write(to: ok.appendingPathComponent("x.jsonl"))
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: denied.path)
        #endif
        func state(_ url: URL) -> String {
            let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: url, parse: AgentLogParser.codexEvent)])
            _ = scanner.scan(windowStart: 0)
            return scanner.lastSourceReports.first?.state ?? "none"
        }
        XCTAssertEqual(state(ok), "ok"); XCTAssertEqual(state(empty), "empty")
        XCTAssertEqual(state(directory.appendingPathComponent("nope")), "missing")
        #if !os(Windows)   // permission bits and the user id are POSIX; root reads anything
        if getuid() != 0 { XCTAssertEqual(state(denied), "denied", "a folder the system refuses is not reported as empty") }
        #endif
    }

    func testScanHealthLogsChangesOnceAndWritesTheStatus() throws {
        let log = AppLog(component: "app", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func report(_ state: String, files: Int = 0) -> AgentLogScanner.SourceReport {
            .init(state: state, provider: "codex", linked: true, external: true, files: files, unreadableFiles: 0, detail: state == "denied" ? "NSCocoaErrorDomain 257" : nil)
        }
        XCTAssertEqual(AgentScanHealth.record([report("ok", files: 12)], by: "app", now: now, directory: directory, log: log), [])
        XCTAssertEqual(AgentScanHealth.record([report("denied")], by: "app", now: now + 60, directory: directory, log: log), ["problem:codex"])
        XCTAssertEqual(AgentScanHealth.record([report("denied")], by: "app", now: now + 120, directory: directory, log: log), [], "same state: no repeated line")
        XCTAssertEqual(AgentScanHealth.record([report("ok", files: 12)], by: "app", now: now + 180, directory: directory, log: log), ["recovered:codex"])
        XCTAssertEqual(AgentScanHealth.record([report("empty")], by: "app", now: now + 240, directory: directory, log: log), ["empty:codex"], "a folder that held logs and now looks empty")
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        XCTAssertTrue(text.contains("WARN app agent.scan.problem") && text.contains("state=denied") && text.contains("INFO app agent.scan.recovered"), text)
        XCTAssertEqual(AgentScanHealth.load(directory, by: "app")?.sources.first?.state, "empty")
    }

    func testScanHealthKeepsNoPathsAndASeparateStatusPerProgram() throws {
        let log = AppLog(component: "app", directory: directory.appendingPathComponent("logs"), level: { .normal })
        // Scan a real folder behind a link on "another volume"-like path: the report, the status files and the log carry no path.
        let secret = directory.appendingPathComponent("PrivateClientName/ProjectX/sessions")
        try FileManager.default.createDirectory(at: secret, withIntermediateDirectories: true)
        let link = directory.appendingPathComponent("home/.codex/sessions")
        try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: secret)
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: link, parse: AgentLogParser.codexEvent)])
        _ = scanner.scan(windowStart: 0)
        let found = try XCTUnwrap(scanner.lastSourceReports.first)
        XCTAssertTrue(found.linked); XCTAssertFalse(found.external)
        var denied = found; denied.state = "denied"; denied.detail = "NSCocoaErrorDomain 257"
        AgentScanHealth.record([found], by: "cli", now: now, directory: directory, log: log)
        AgentScanHealth.record([denied], by: "app", now: now + 1, directory: directory, log: log)
        AgentScanHealth.record([found], by: "cli", now: now + 2, directory: directory, log: log)
        XCTAssertEqual(AgentScanHealth.load(directory, by: "app")?.sources.first?.state, "denied", "a scan by the command line does not replace the app's result")
        XCTAssertEqual(AgentScanHealth.load(directory, by: "cli")?.sources.first?.state, "empty")
        XCTAssertEqual(AgentScanHealth.loadAll(directory).map(\.by), ["app", "cli"])
        var everything = try String(contentsOf: log.fileURL, encoding: .utf8)
        for url in AgentScanHealth.components { everything += (try? String(contentsOf: AgentScanHealth.statusFile(directory, by: url), encoding: .utf8)) ?? "" }
        var report = DoctorReport.make(version: "1", home: directory.path, overrides: AgentOverrides())
        report.scanStatuses = AgentScanHealth.loadAll(directory)
        everything += report.text().components(separatedBy: "Log folder").first!.components(separatedBy: "Log scan").dropFirst().joined()
        everything += String(describing: report.json()["logScan"] ?? "")
        for forbidden in ["PrivateClientName", "ProjectX", "qp-budgetfix", "/sessions"] {
            XCTAssertFalse(everything.contains(forbidden), "\(forbidden) must not appear in scan-health output:\n\(everything)")
        }
        XCTAssertTrue(everything.contains("denied") && everything.contains("agent.scan.problem"))
    }

    func testAnInitialEmptyScanWarnsWhenTheHistoryHasBookedTokensFromThatSource() throws {
        let log = AppLog(component: "app", directory: directory.appendingPathComponent("logs"), level: { .normal })
        let empty = AgentLogScanner.SourceReport(state: "empty", provider: "codex", linked: true, external: true, files: 0, unreadableFiles: 0, detail: nil)
        // Nothing booked yet (a new install, or an agent never used): an empty folder is normal and silent.
        XCTAssertEqual(AgentScanHealth.record([empty], by: "app", now: now, directory: directory, log: log), [])
        // Tokens were booked before, so logs existed: the first empty scan of this program (a status file does not exist yet) warns once.
        try FileManager.default.removeItem(at: AgentScanHealth.statusFile(directory, by: "app"))
        var state = UsageHistoryState(); state.tokenWatermarks["codex"] = now - 5 * 86400
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: files.state)
        XCTAssertEqual(AgentScanHealth.record([empty], by: "app", now: now + 10, directory: directory, log: log), ["empty:codex"])
        XCTAssertEqual(AgentScanHealth.record([empty], by: "app", now: now + 20, directory: directory, log: log), [], "not repeated")
        XCTAssertTrue(try String(contentsOf: log.fileURL, encoding: .utf8).contains("agent.scan.empty"))
    }

    func testDoctorWarnsWhenTokenHistoryIsBehindTheLogs() throws {
        var report = DoctorReport.make(version: "1", home: directory.path, overrides: AgentOverrides())
        XCTAssertNil(report.tokenRecordingProblem)
        report.codexRecordedAt = now - 5 * 86400; report.codexNewestLogAt = now
        report.scanStatuses = [AgentScanStatus(at: now, by: "app", sources: [.init(state: "denied", provider: "codex", linked: true, external: true,
                                                                                     files: 0, unreadableFiles: 0, detail: "NSCocoaErrorDomain 257")])]
        let text = report.text()
        XCTAssertTrue(text.contains("codex: denied"), text)
        XCTAssertTrue(text.contains("WARNING: Codex token history is behind the logs"), text)
        let json = report.json()
        XCTAssertEqual((json["codexTokenRecording"] as? [String: Any])?["behind"] as? Bool, true)
        XCTAssertNotNil(json["logScan"] as? [String: Any])
        report.codexRecordedAt = now - 600
        XCTAssertNil(report.tokenRecordingProblem)
    }

    /// Folders the scan could not list mean incomplete totals, so the JSON must say so like the text does (0 when there were none).
    func testDoctorJSONReportsFoldersThatCouldNotBeListed() throws {
        var report = DoctorReport.make(version: "1", home: directory.path, overrides: AgentOverrides())
        var partial = AgentLogScanner.SourceReport(state: "ok", provider: "codex", linked: false, external: false, files: 3, unreadableFiles: 0, detail: nil)
        partial.unlistedFolders = 2
        let complete = AgentLogScanner.SourceReport(state: "ok", provider: "claude", linked: false, external: false, files: 1, unreadableFiles: 0, detail: nil)
        report.scanStatuses = [AgentScanStatus(at: now, by: "app", sources: [partial, complete])]
        XCTAssertTrue(report.text().contains("2 folders not listable"))
        let scan = try XCTUnwrap(report.json()["logScan"] as? [String: Any])
        let sources = try XCTUnwrap((scan["app"] as? [String: Any])?["sources"] as? [[String: Any]])
        XCTAssertEqual(sources.map { $0["unlistedFolders"] as? Int }, [2, 0])
    }

    /// QP-A-19: recording switched off, no permission advice without a denied scan, an older folder holding the newest write.
    func testDoctorRespectsTheRecordingSettingAndGivesFitAdvice() throws {
        var report = DoctorReport.make(version: "1", home: directory.path, overrides: AgentOverrides())
        report.codexRecordedAt = now - 5 * 86400; report.codexNewestLogAt = now
        let plain = try XCTUnwrap(report.tokenRecordingProblem)
        XCTAssertFalse(plain.contains("System Settings"), "a lagging history is not a permission problem unless the scan says denied")
        XCTAssertTrue(plain.contains("quotapilot status"), plain)
        report.agentLogsEnabled = false
        XCTAssertNil(report.tokenRecordingProblem, "log reading is off on purpose")
        report.agentLogsEnabled = true
        report.recordingEnabled = false
        XCTAssertNil(report.tokenRecordingProblem, "history recording is off (marker or environment)")
        report.recordingEnabled = true
        report.scanStatuses = [AgentScanStatus(at: now, by: "app", sources: [.init(state: "denied", provider: "codex", linked: true, external: true, files: 0, unreadableFiles: 0, detail: nil)])]
        let denied = try XCTUnwrap(report.tokenRecordingProblem)
        #if os(macOS)
        XCTAssertTrue(denied.contains("System Settings"), denied)
        #else
        XCTAssertFalse(denied.contains("System Settings"), denied)
        #endif
    }

    func testDoctorReadsTheRecordingMarkerAndEnvironment() throws {
        let store = directory.appendingPathComponent("rec-state")
        let files = UsageHistoryFiles(directory: store)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        XCTAssertTrue(files.isEnabled(environment: [:]))
        XCTAssertFalse(files.isEnabled(environment: ["QUOTAPILOT_HISTORY": "off"]))
        try Data().write(to: files.disabledMarker)
        XCTAssertFalse(files.isEnabled(environment: [:]))
    }

    func testNewestCodexLogCountsAResumedOlderSessionAndEmptyToOkRecovers() throws {
        let newer = directory.appendingPathComponent("sessions/2026/12/13"), older = directory.appendingPathComponent("sessions/2026/12/09")
        for url in [newer, older] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: newer.appendingPathComponent("b.jsonl")); try Data("x".utf8).write(to: older.appendingPathComponent("a.jsonl"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 86400 * 4)], ofItemAtPath: newer.appendingPathComponent("b.jsonl").path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now)], ofItemAtPath: older.appendingPathComponent("a.jsonl").path)
        XCTAssertEqual(AgentScanHealth.newestCodexLog(root: directory.appendingPathComponent("sessions").path) ?? 0, now, accuracy: 1, "the resumed older session is the newest write")
        // empty -> ok is a recovery
        let log = AppLog(component: "app", directory: directory.appendingPathComponent("recover-logs"), level: { .normal })
        let empty = AgentLogScanner.SourceReport(state: "empty", provider: "codex", linked: true, external: false, files: 0, unreadableFiles: 0, detail: nil)
        let ok = AgentLogScanner.SourceReport(state: "ok", provider: "codex", linked: true, external: false, files: 3, unreadableFiles: 0, detail: nil)
        let store = directory.appendingPathComponent("recover-state")
        _ = AgentScanHealth.record([empty], by: "app", now: now, directory: store, log: log)
        XCTAssertEqual(AgentScanHealth.record([ok], by: "app", now: now + 10, directory: store, log: log), ["recovered:codex"])
    }

    func testNewestCodexLogLooksAtTheNewestDayFolders() throws {
        let day = directory.appendingPathComponent("sessions/2026/12/13"), older = directory.appendingPathComponent("sessions/2026/12/09")
        for url in [day, older] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data("x".utf8).write(to: older.appendingPathComponent("a.jsonl")); try Data("x".utf8).write(to: day.appendingPathComponent("b.jsonl"))
        let stamp = Date(timeIntervalSince1970: now)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: day.appendingPathComponent("b.jsonl").path)
        XCTAssertEqual(AgentScanHealth.newestCodexLog(root: directory.appendingPathComponent("sessions").path) ?? 0, now, accuracy: 1)
        XCTAssertNil(AgentScanHealth.newestCodexLog(root: directory.appendingPathComponent("nothing").path))
    }

    // MARK: B1-15

    func testTestsLogToAThrowawayFolderNotTheRealLogs() throws {
        let real = AppLog.directory().path
        XCTAssertNotEqual(AppLog.shared.directoryPath, real)
        XCTAssertTrue(AppLog.shared.directoryPath.contains("quotapilot-test-logs"), AppLog.shared.directoryPath)
        XCTAssertEqual(AppLog.processDirectory(environment: [:], underTests: false).path, AppLog.directory(environment: [:]).path)
    }

    /// swift-corelibs-xctest (Linux, Windows) sets no XCTestConfigurationFilePath and the XCTestCase class is not found by name: the runner is
    /// recognised by its process, bundle or first argument. The inputs are injected so every platform's shape is exercised on any machine.
    func testTestRunnerIsRecognisedOnEveryPlatformsShape() {
        func detect(env: [String: String] = [:], args: [String] = [], name: String = "", bundle: String = "", loaded: Bool = false) -> Bool {
            AppLog.detectTestRunner(environment: env, arguments: args, processName: name, bundlePath: bundle, xctestClassLoaded: loaded)
        }
        XCTAssertTrue(detect(args: ["/work/.build/x86_64-unknown-linux-gnu/debug/QuotaPilotPackageTests.xctest"]), "Linux swift test")
        XCTAssertTrue(detect(name: "QuotaPilotPackageTests.xctest"), "Linux process name")
        XCTAssertTrue(detect(args: ["D:\\a\\q\\.build\\x86_64-unknown-windows-msvc\\debug\\QuotaPilotPackageTests.xctest"]), "Windows swift test")
        XCTAssertTrue(detect(args: ["C:\\x\\QuotaPilotPackageTests.xctest.exe"]), "Windows exe form")
        XCTAssertTrue(detect(bundle: "/Users/x/.build/debug/QuotaPilotPackageTests.xctest"), "macOS bundle")
        XCTAssertTrue(detect(name: "xctest"), "xcrun xctest")
        XCTAssertTrue(detect(env: ["XCTestConfigurationFilePath": "/tmp/c"]), "Xcode")
        XCTAssertTrue(detect(loaded: true), "XCTest loaded")
        XCTAssertTrue(detect(env: ["QUOTAPILOT_UNDER_TESTS": "1"]), "explicit switch")
        XCTAssertFalse(detect(env: ["QUOTAPILOT_UNDER_TESTS": "0"]))
        XCTAssertFalse(detect(args: ["/usr/local/bin/quotapilot", "status"], name: "quotapilot", bundle: "/usr/local/bin"), "the real program")
        XCTAssertFalse(detect(args: ["/Applications/QuotaPilot.app/Contents/MacOS/QuotaPilot"], name: "QuotaPilot", bundle: "/Applications/QuotaPilot.app"))
        XCTAssertTrue(AppLog.runningUnderTests, "this very process")
    }
}
