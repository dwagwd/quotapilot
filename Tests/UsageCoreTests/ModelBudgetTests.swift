import XCTest
@testable import UsageCore

final class ModelBudgetTests: XCTestCase {
    let now: Double = 1_800_000_000
    var directory: URL!
    var files: UsageHistoryFiles!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-budget-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // MARK: helpers

    func q(_ window: String = "codex:primary", _ t: Double, _ used: Double, reset: Double? = nil, dur: Int? = 300, acct: String? = "a") -> HistoryRecord {
        .quota(t: t, agent: AgentRouter.agentID(windowID: window), account: acct, window: window, name: "W", durationMins: dur, used: used, resetsAt: reset)
    }
    func tok(_ agent: String = "codex", _ t: Double, _ session: String = "s", model: String? = "gpt-6.2-sol", input: Double = 1_000_000, cached: Double = 0,
             output: Double = 0, calls: Int = 1, tier: String? = nil) -> HistoryRecord {
        .tokenBucket(t: t, agent: agent, session: session, directory: nil, model: model,
                     usage: TokenBreakdown(input: input, cacheRead: cached, output: output), calls: calls, tier: tier)
    }

    /// `count` clean intervals of `delta` percentage points, 5 minutes apart from `from`, each with one bucket of `input` tokens on `model`.
    func series(window: String = "codex:primary", dur: Int = 300, acct: String? = "a", count: Int = 8, delta: Double = 1, input: Double = 1_000_000,
                model: String? = "gpt-6.2-sol", from: Double? = nil) -> (quota: [HistoryRecord], tokens: [HistoryRecord]) {
        let start = from ?? now - 86400
        let reset = start + Double(dur) * 60 * 10
        var quota = [q(window, start, 0, reset: reset, dur: dur, acct: acct)], tokens: [HistoryRecord] = []
        for i in 1...count {
            quota.append(q(window, start + Double(i) * 300, delta * Double(i), reset: reset, dur: dur, acct: acct))
            tokens.append(tok("codex", start + Double(i - 1) * 300 + 60, "s", model: model, input: input))
        }
        return (quota, tokens)
    }
    func intervals(_ s: (quota: [HistoryRecord], tokens: [HistoryRecord])) -> [QuotaInterval] {
        UsageAttribution.attribute(quota: s.quota, tokens: s.tokens).intervals
    }

    // MARK: rate table

    func testRateTableValuesAndCacheWriteIsFree() throws {
        XCTAssertEqual(BudgetRates.sourceURL, "https://help.openai.com/en/articles/20001106")
        XCTAssertEqual(BudgetRates.readDate, "2026-12-14")
        let million = TokenBreakdown(input: 1_000_000, cacheRead: 1_000_000, cacheWrite: 1_000_000, output: 1_000_000)
        let astra = try XCTUnwrap(BudgetRates.credits(for: million, model: "gpt-6.2-astra"))
        XCTAssertEqual(astra.credits, 200 + 10 + 1000, accuracy: 1e-9, "cache writes are not charged")
        XCTAssertEqual(try XCTUnwrap(BudgetRates.credits(for: million, model: "gpt-6-luna")).credits, 2.5 + 0.25 + 12.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(BudgetRates.credits(for: million, model: "gpt-5.2")).credits, 43.75 + 4.375 + 350, accuracy: 1e-9)
        XCTAssertEqual(BudgetRates.table.count, 13)
        for rate in BudgetRates.table { XCTAssertEqual(ModelIdentity.canonical(rate.id), rate.id, "ids are stored in canonical form") }
    }

    func testLookupIgnoresDotsDashesCaseAndPrefixes() throws {
        for spelling in ["gpt-6.2-sol", "GPT-6.2-Sol", "gpt-6-2-sol", "openai/gpt-6.2-sol", "gpt-6.2-sol-20261201", "gpt-6.2-sol-latest"] {
            let match = try XCTUnwrap(BudgetRates.rate(for: spelling), spelling)
            XCTAssertEqual(match.rate.id, "gpt-6-2-sol"); XCTAssertFalse(match.assumed)
        }
        XCTAssertEqual(BudgetRates.rate(for: "gpt-5.3-codex")?.rate.id, "gpt-5-3-codex")
        XCTAssertEqual(BudgetRates.rate(for: "gpt-6-astra")?.rate.input, 250)
    }

    func testFamilyFallbackIsFlaggedAndUnknownModelsHaveNoRate() throws {
        let sol = try XCTUnwrap(BudgetRates.rate(for: "gpt-6.4-sol"))
        XCTAssertEqual(sol.rate.id, "gpt-6-2-sol"); XCTAssertTrue(sol.assumed, "the newest known Sol is used and flagged")
        XCTAssertEqual(BudgetRates.rate(for: "gpt-7-astra")?.rate.id, "gpt-6-3-astra")
        XCTAssertEqual(BudgetRates.rate(for: "gpt-5.4-codex")?.rate.id, "gpt-5-3-codex")
        XCTAssertEqual(BudgetRates.rate(for: "gpt-6.5-luna")?.rate.id, "gpt-6-luna")
        XCTAssertNil(BudgetRates.rate(for: "claude-opus-5-5"))
        XCTAssertNil(BudgetRates.rate(for: "gpt-6.4-mystery"))
        XCTAssertNil(BudgetRates.rate(for: "<synthetic>"))
        XCTAssertNil(BudgetRates.rate(for: nil))
        let usage = TokenBreakdown(input: 1_000_000)
        XCTAssertEqual(BudgetRates.credits(for: usage, model: "gpt-6.4-sol")?.assumedRate, true)
        XCTAssertEqual(BudgetRates.credits(for: usage, model: "gpt-6.2-sol")?.assumedRate, false)
        XCTAssertNil(BudgetRates.credits(for: usage, model: "no-such-model"))
    }

    func testFastTierDoublesAndOtherTiersDoNot() throws {
        let usage = TokenBreakdown(input: 1_000_000)
        func credits(_ tier: String?) -> BudgetCredits? { BudgetRates.credits(for: usage, model: "gpt-6.2-sol", serviceTier: tier) }
        XCTAssertEqual(credits(nil)?.credits, 50)
        XCTAssertEqual(credits("default")?.credits, 50)
        XCTAssertEqual(credits("flex")?.credits, 50, "anything else counts 1x")
        XCTAssertEqual(credits("fast")?.credits, 100); XCTAssertEqual(credits("fast")?.fast, true)
        XCTAssertEqual(credits("Priority")?.credits, 100)
        XCTAssertEqual(credits("default")?.fast, false)
        XCTAssertNil(BudgetRates.normalizedTier("default")); XCTAssertEqual(BudgetRates.normalizedTier(" FAST "), "fast")
    }

    // MARK: attribution

    func testEqualTokensOnAstraAndLunaSplitBy80To1() throws {
        let t0 = now
        let quota = [q("codex:primary", t0, 10, reset: t0 + 18000), q("codex:primary", t0 + 300, 91, reset: t0 + 18000)]
        let tokens = [tok("codex", t0 + 60, "astra", model: "gpt-6.2-astra", input: 100_000, output: 10_000),
                      tok("codex", t0 + 120, "luna", model: "gpt-6-luna", input: 100_000, output: 10_000)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens).intervals.first)
        XCTAssertEqual(interval.weighting, .rateCard)
        let pieces = Dictionary(uniqueKeysWithValues: interval.pieces.map { ($0.session ?? "-", $0.percent) })
        XCTAssertEqual(pieces["astra"] ?? 0, 80.0, accuracy: 1e-9, "Astra gets 80/81 of the delta")
        XCTAssertEqual(pieces["luna"] ?? 0, 1.0, accuracy: 1e-9)
        let expected: Double = 30 + 0.375
        XCTAssertEqual(interval.credits, expected, accuracy: 1e-9)
        XCTAssertFalse(interval.assumedRate); XCTAssertFalse(interval.fastTier)
        XCTAssertEqual(interval.account, "a")
    }

    func testIntervalFallsBackToTokenWeightsWhenOneBucketHasNoRate() throws {
        let t0 = now
        let quota = [q("codex:primary", t0, 0, reset: t0 + 18000), q("codex:primary", t0 + 300, 8, reset: t0 + 18000)]
        let tokens = [tok("codex", t0 + 60, "A", model: "gpt-6.2-astra", input: 300), tok("codex", t0 + 120, "B", model: nil, input: 100)]
        var raw = AttributionOptions(); raw.weights = .raw
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens, options: raw).intervals.first)
        XCTAssertEqual(interval.weighting, .tokens); XCTAssertEqual(interval.credits, 0)
        let pieces = Dictionary(uniqueKeysWithValues: interval.pieces.map { ($0.session ?? "-", $0.percent) })
        XCTAssertEqual(pieces["A"] ?? 0, 6, accuracy: 1e-9, "units never mix: the whole interval uses the token weights")
        XCTAssertEqual(pieces["B"] ?? 0, 2, accuracy: 1e-9)
    }

    func testRateWeightingCanBeTurnedOffAndFamilyAndFastAreFlagged() throws {
        let t0 = now
        let quota = [q("codex:primary", t0, 0, reset: t0 + 18000), q("codex:primary", t0 + 300, 10, reset: t0 + 18000)]
        let tokens = [tok("codex", t0 + 60, "A", model: "gpt-6.4-sol", input: 1_000_000, tier: "fast"), tok("codex", t0 + 120, "B", model: "gpt-6.2-sol", input: 1_000_000)]
        let on = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens).intervals.first)
        XCTAssertEqual(on.weighting, .rateCard); XCTAssertTrue(on.assumedRate); XCTAssertTrue(on.fastTier)
        let pieces = Dictionary(uniqueKeysWithValues: on.pieces.map { ($0.session ?? "-", $0.percent) })
        XCTAssertEqual(pieces["A"] ?? 0, 10 * 2.0 / 3, accuracy: 1e-9, "fast counts double")
        var options = AttributionOptions(); options.rateCardWeighting = false
        XCTAssertEqual(try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens, options: options).intervals.first).weighting, .tokens)
    }

    func testOtherAgentsUseApiPriceRatioWhenEveryBucketIsPriced() throws {
        let opus = try XCTUnwrap(ModelPrices.price(for: "claude-opus-5-5")), haiku = try XCTUnwrap(ModelPrices.price(for: "claude-haiku-5-5"))
        let t0 = now
        let quota = [q("claude:five_hour", t0, 0, reset: t0 + 18000), q("claude:five_hour", t0 + 300, 10, reset: t0 + 18000)]
        let usage = TokenBreakdown(input: 100_000, output: 20_000)
        func bucket(_ t: Double, _ session: String, _ model: String?) -> HistoryRecord {
            .tokenBucket(t: t, agent: "claude", session: session, directory: nil, model: model, usage: usage, calls: 1)
        }
        let priced = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [bucket(t0 + 60, "O", "claude-opus-5-5"), bucket(t0 + 120, "H", "claude-haiku-5-5")]).intervals.first)
        XCTAssertEqual(priced.weighting, .apiPrice); XCTAssertEqual(priced.credits, 0, "no credits outside Codex")
        let costO = UsageReport.cost(usage, opus), costH = UsageReport.cost(usage, haiku)
        let shares = Dictionary(uniqueKeysWithValues: priced.pieces.map { ($0.session ?? "-", $0.percent) })
        XCTAssertEqual(shares["O"] ?? 0, 10 * costO / (costO + costH), accuracy: 1e-9)
        let mixed = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [bucket(t0 + 60, "O", "claude-opus-5-5"), bucket(t0 + 120, "X", nil)]).intervals.first)
        XCTAssertEqual(mixed.weighting, .tokens, "an unpriced bucket sends the whole interval back to the token weights")
        var off = AttributionOptions(); off.apiPriceWeighting = false
        XCTAssertEqual(try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [bucket(t0 + 60, "O", "claude-opus-5-5")], options: off).intervals.first).weighting, .tokens)
    }

    // MARK: recorder and service tier

    func testServiceTierParsedFromTurnContextAndThreadSettings() {
        let settings = #"{"timestamp":"2026-12-13T17:27:36.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_id":"t","thread_settings":{"model":"gpt-6.3-astra","service_tier":"Fast"}}}"#
        let turn = #"{"timestamp":"2026-12-13T17:27:37.000Z","type":"turn_context","payload":{"model":"gpt-6.3-astra","service_tier":"default"}}"#
        let none = #"{"timestamp":"2026-12-13T17:27:37.000Z","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#
        let null = #"{"timestamp":"2026-12-13T17:27:37.000Z","type":"turn_context","payload":{"model":"x","service_tier":null}}"#
        let other = #"{"timestamp":"2026-12-13T17:27:37.000Z","type":"response_item","payload":{"text":"service_tier turn_context","service_tier":"fast"}}"#
        XCTAssertEqual(AgentLogParser.codexServiceTier(settings), "fast")
        XCTAssertEqual(AgentLogParser.codexServiceTier(turn), "default")
        XCTAssertNil(AgentLogParser.codexServiceTier(none)); XCTAssertNil(AgentLogParser.codexServiceTier(null))
        XCTAssertNil(AgentLogParser.codexServiceTier(other), "only turn_context and thread_settings_applied lines count")
    }

    private func codexTokens(_ time: String, total: Int) -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(total)},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":600,"output_tokens":100,"reasoning_output_tokens":10}}}}"#
    }
    private func scanner(_ root: URL) -> AgentLogScanner {
        AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])
    }

    /// QP-A-20: a settings line that changes the model and the tier together changes both for the token events that follow it, before any `turn_context`.
    func testSettingsEventChangesModelAndTierTogetherForwardAndBackward() throws {
        func scanModels(_ lines: [String], big: Bool = false) throws -> [(String?, String?)] {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
            var all = lines
            if big { all.insert(#"{"type":"response_item","pad":""# + String(repeating: "a", count: 5 * 1_048_576) + #""}"#, at: 1) }
            try (all.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent("r.jsonl"), atomically: true, encoding: .utf8)
            return scanner(root).scan(windowStart: 0).sorted { $0.timestamp < $1.timestamp }.map { ($0.model, $0.serviceTier) }
        }
        let start = #"{"timestamp":"2026-12-13T17:00:00.000Z","type":"turn_context","payload":{"model":"gpt-6.3-astra","service_tier":"default"}}"#
        let change = #"{"timestamp":"2026-12-13T17:05:00.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6-luna","service_tier":"fast"}}}"#
        let lines = [start, codexTokens("2026-12-13T17:00:05.000Z", total: 1100), change, codexTokens("2026-12-13T17:05:05.000Z", total: 2200)]
        let forward = try scanModels(lines)
        XCTAssertEqual(forward.map { $0.0 }, ["gpt-6.3-astra", "gpt-6-luna"]); XCTAssertEqual(forward.map { $0.1 }, ["default", "fast"])
        // The same sequence read from the end (a big file): the settings line is found as context for the token line after it.
        let backward = try scanModels(lines, big: true)
        XCTAssertEqual(backward.map { $0.0 }, ["gpt-6.3-astra", "gpt-6-luna"]); XCTAssertEqual(backward.map { $0.1 }, ["default", "fast"])
        XCTAssertEqual(AgentLogParser.codexModelEvent(change)?.model, "gpt-6-luna")
        XCTAssertNil(AgentLogParser.codexModelEvent(#"{"timestamp":"2026-12-13T17:05:00.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"service_tier":"fast"}}}"#), "a tier-only change names no model")
    }

    /// QP-A-18: a runaway line with no newline is bounded in both directions, never re-read while idle, and the valid record after it is still found.
    func testAnOverlongUnterminatedLineIsBoundedAndTheNextRecordRecovered() throws {
        let saved = AgentLogScanner.maxLineBytes
        AgentLogScanner.maxLineBytes = 64 * 1024
        defer { AgentLogScanner.maxLineBytes = saved }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("r.jsonl")
        let turn = #"{"timestamp":"2026-12-13T17:00:00.000Z","type":"turn_context","payload":{"model":"gpt-6.3-astra"}}"#
        // First read (backward): an unterminated line of 300 KB at the end of the file.
        try (turn + "\n" + codexTokens("2026-12-13T17:00:05.000Z", total: 1100) + "\n" + String(repeating: "x", count: 300 * 1024)).write(to: file, atomically: true, encoding: .utf8)
        let s = scanner(root)
        XCTAssertEqual(s.scan(windowStart: 0).count, 1, "the complete lines before the runaway tail are read")
        let first = s.lastScanBytes
        XCTAssertLessThanOrEqual(first, 2 * 4 * 1_048_576, "the probe for the last newline is bounded")
        // Idle scans read nothing more; the file grows by appending to the same line: still discarded, nothing re-read.
        XCTAssertEqual(s.scan(windowStart: 0).count, 0); XCTAssertEqual(s.lastScanBytes, 0, "an idle scan rereads nothing")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd(); try handle.write(contentsOf: Data(String(repeating: "y", count: 200 * 1024).utf8))
        XCTAssertEqual(s.scan(windowStart: 0).count, 0)
        XCTAssertLessThanOrEqual(s.lastScanBytes, 200 * 1024 + 16, "only the appended bytes are read, and none are kept")
        // The runaway line ends and a valid record follows: it is recovered.
        try handle.write(contentsOf: Data(("\n" + codexTokens("2026-12-13T17:10:00.000Z", total: 2200) + "\n").utf8)); try handle.close()
        let recovered = s.scan(windowStart: 0)
        XCTAssertEqual(recovered.count, 1); XCTAssertEqual(recovered.first?.model, "gpt-6.3-astra")
        XCTAssertEqual(s.scan(windowStart: 0).count, 0)

        // Forward from the start (file first seen small, then a long line grows): memory stays bounded by the limit.
        let other = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: other) }
        let f2 = other.appendingPathComponent("r.jsonl")
        try (turn + "\n").write(to: f2, atomically: true, encoding: .utf8)
        let s2 = scanner(other); _ = s2.scan(windowStart: 0)
        let h2 = try FileHandle(forWritingTo: f2); try h2.seekToEnd()
        try h2.write(contentsOf: Data(String(repeating: "z", count: 500 * 1024).utf8))
        XCTAssertEqual(s2.scan(windowStart: 0).count, 0)
        XCTAssertEqual(s2.scan(windowStart: 0).count, 0); XCTAssertEqual(s2.lastScanBytes, 0)
        try h2.write(contentsOf: Data(("\n" + codexTokens("2026-12-13T17:20:00.000Z", total: 900) + "\n").utf8)); try h2.close()
        XCTAssertEqual(s2.scan(windowStart: 0).count, 1)
    }

    func testScannerTracksTierPerFileForwardAndBackward() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: root) }
        let fast = #"{"timestamp":"2026-12-13T17:00:00.000Z","type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"service_tier":"fast"}}}"#
        let standard = #"{"timestamp":"2026-12-13T17:10:00.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol","service_tier":"default"}}"#
        let file = root.appendingPathComponent("rollout.jsonl")
        try ([fast, codexTokens("2026-12-13T17:00:05.000Z", total: 1100), standard, codexTokens("2026-12-13T17:10:05.000Z", total: 2200)].joined(separator: "\n") + "\n")
            .write(to: file, atomically: true, encoding: .utf8)
        let s = scanner(root)
        XCTAssertEqual(s.scan(windowStart: 0).sorted { $0.timestamp < $1.timestamp }.map(\.serviceTier), ["fast", "default"], "a later `default` ends fast")
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd(); try handle.write(contentsOf: Data((codexTokens("2026-12-13T17:20:00.000Z", total: 3300) + "\n").utf8)); try handle.close()
        XCTAssertEqual(s.scan(windowStart: 0).map(\.serviceTier), ["default"], "an incremental read keeps the file's tier")

        // Backward read: the tier line is in an older chunk than the token line.
        let big = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: big, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: big) }
        let filler = #"{"type":"response_item","pad":""# + String(repeating: "a", count: 5 * 1_048_576) + #""}"#
        try [fast, filler, codexTokens("2026-12-13T17:00:05.000Z", total: 1100)].joined(separator: "\n").appending("\n")
            .write(to: big.appendingPathComponent("big.jsonl"), atomically: true, encoding: .utf8)
        XCTAssertEqual(scanner(big).scan(windowStart: 0).map(\.serviceTier), ["fast"])
    }

    func testRecorderKeepsTierOnBucketsAndOmitsStandard() throws {
        func event(_ t: Double, key: String, tier: String?) -> AgentTokenEvent {
            var e = AgentTokenEvent(provider: "codex", timestamp: t, usage: TokenBreakdown(input: 100), dedupeKey: key, model: "gpt-6.2-sol")
            e.session = "s"; e.project = "/w"; e.serviceTier = tier
            return e
        }
        let result = UsageHistoryRecorder.record(quota: [], tokenEvents: [event(now - 100, key: "a", tier: "fast"), event(now - 90, key: "b", tier: "default"),
                                                                           event(now - 80, key: "c", tier: nil), event(now - 70, key: "d", tier: "FAST")],
                                                 now: now, files: files, environment: [:])
        XCTAssertEqual(result.tokenRecords, 2, "fast and standard calls of one minute are separate buckets")
        let records = UsageHistoryStore.load(files).filter(\.isTokens)
        XCTAssertEqual(Set(records.map { $0.tier ?? "-" }), ["fast", "-"])
        XCTAssertEqual(records.first { $0.tier == "fast" }?.calls, 2)
        XCTAssertEqual(records.first { $0.tier == nil }?.calls, 2)
        let text = try String(contentsOf: files.records, encoding: .utf8)
        XCTAssertEqual(text.components(separatedBy: "\"tier\"").count - 1, 1, "standard buckets carry no tier field")
    }

    func testOldRecordsWithoutTierDecodeAndCompactionKeepsTiersApart() throws {
        let old = #"{"agent":"codex","calls":1,"cr":0,"cw":0,"cwd":"d","inp":5,"k":"t","model":"gpt-6.2-sol","out":0,"sess":"s","t":1000,"v":1}"#
        XCTAssertNil(try JSONDecoder().decode(HistoryRecord.self, from: Data(old.utf8)).tier)
        let base = now - 30 * 86400
        let records = [tok("codex", base + 10, model: "gpt-6.2-sol", input: 100, tier: "fast"), tok("codex", base + 70, model: "gpt-6.2-sol", input: 100, tier: "fast"),
                       tok("codex", base + 130, model: "gpt-6.2-sol", input: 100), tok("codex", base + 190, model: "gpt-6.2-sol", input: 100)]
        let kept = UsageHistoryStore.compacted(records, now: now).filter(\.isTokens)
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(kept.first { $0.tier == "fast" }?.inp, 200)
        XCTAssertEqual(kept.first { $0.tier == nil }?.inp, 200)
        let roundTrip = try JSONDecoder().decode(HistoryRecord.self, from: Data(try XCTUnwrap(UsageHistoryStore.encode(kept[0])).utf8))
        XCTAssertEqual(roundTrip.tier, kept[0].tier)
    }

    // MARK: calibration

    func testCalibrationNeedsEightCleanIntervalsAndFivePoints() throws {
        let seven = BudgetCalibration.calibrate(intervals: intervals(series(count: 7, delta: 1)), now: now)
        XCTAssertEqual(seven.count, 1)
        XCTAssertEqual(seven[0].state, .notEnoughData); XCTAssertNil(seven[0].percentPer1000Credits); XCTAssertEqual(seven[0].intervals, 7)
        let small = BudgetCalibration.calibrate(intervals: intervals(series(count: 8, delta: 0.5)), now: now)   // 4 points in total
        XCTAssertEqual(small[0].state, .notEnoughData); XCTAssertEqual(small[0].totalDeltaPercent, 4, accuracy: 1e-9)
        let ready = try XCTUnwrap(BudgetCalibration.calibrate(intervals: intervals(series(count: 8, delta: 1)), now: now).first)
        XCTAssertEqual(ready.state, .ready); XCTAssertEqual(ready.intervals, 8)
        XCTAssertEqual(ready.totalDeltaPercent, 8, accuracy: 1e-9); XCTAssertEqual(ready.totalCredits, 8 * 50, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(ready.percentPer1000Credits), 8.0 / 400 * 1000, accuracy: 1e-9, "sum of deltas over sum of credits")
        XCTAssertEqual(try XCTUnwrap(ready.spread), 0, accuracy: 1e-9); XCTAssertFalse(ready.rough)
        XCTAssertEqual(ready.window, .fiveHour)
        let five = BudgetCalibration.calibrate(intervals: intervals(series(count: 5, delta: 1)), now: now)
        XCTAssertEqual(five[0].state, .notEnoughData, "five intervals are below the interval minimum even at 5 points")
    }

    func testSpreadIsTheMedianAbsoluteDeviationOfPerIntervalRatios() throws {
        // Ratios (percent per 1,000 credits, 50 credits per interval): 20 x3, 60 x3, 5 x3 -> median 20, deviations 0 x3, 40 x3, 15 x3 -> MAD 15.
        let plan: [(delta: Double, input: Double)] = [(1, 1e6), (3, 1e6), (0.25, 1e6), (1, 1e6), (3, 1e6), (0.25, 1e6), (1, 1e6), (3, 1e6), (0.25, 1e6)]
        var quota = [q("codex:primary", now - 86400, 0, reset: now, dur: 300)], tokens: [HistoryRecord] = [], used = 0.0
        for (i, step) in plan.enumerated() {
            used += step.delta
            quota.append(q("codex:primary", now - 86400 + Double(i + 1) * 300, used, reset: now, dur: 300))
            tokens.append(tok("codex", now - 86400 + Double(i) * 300 + 60, input: step.input))
        }
        let calibration = try XCTUnwrap(BudgetCalibration.calibrate(intervals: UsageAttribution.attribute(quota: quota, tokens: tokens).intervals, now: now).first)
        XCTAssertEqual(calibration.state, .ready)
        XCTAssertEqual(try XCTUnwrap(calibration.spread), 15, accuracy: 1e-9)
        XCTAssertTrue(calibration.rough, "a deviation above half the typical ratio is rough")
        XCTAssertEqual(try XCTUnwrap(calibration.percentPer1000Credits), 12.75 / 450 * 1000, accuracy: 1e-9)
    }

    func testCalibrationSeparatesAccountsAndWindows() throws {
        let a5 = series(window: "codex:primary", dur: 300, acct: "a", count: 8, delta: 1, from: now - 86400)
        let b5 = series(window: "codex:primary", dur: 300, acct: "b", count: 8, delta: 2, from: now - 3 * 86400)
        let aWeek = series(window: "codex:secondary", dur: 10080, acct: "a", count: 8, delta: 1, input: 2_000_000, from: now - 86400)
        let result = BudgetCalibration.calibrate(intervals: intervals(a5) + intervals(b5) + intervals(aWeek), now: now)
        XCTAssertEqual(result.count, 3)
        func find(_ id: String, _ acct: String) throws -> BudgetCalibration { try XCTUnwrap(result.first { $0.windowID == id && $0.account == acct }) }
        XCTAssertEqual(try find("codex:primary", "a").percentPer1000Credits ?? 0, 20, accuracy: 1e-9)
        XCTAssertEqual(try find("codex:primary", "b").percentPer1000Credits ?? 0, 40, accuracy: 1e-9)
        XCTAssertEqual(try find("codex:secondary", "a").percentPer1000Credits ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(try find("codex:secondary", "a").window, .weekly)
    }

    func testCalibrationIgnoresCoarseUnattributedUnratedOldAndEstimatedResetIntervals() throws {
        let start = now - 86400
        var s = series(count: 8, delta: 1, from: start)
        let reset = start + 180_000
        // One interval with no local tokens (unattributed), then one 40 minutes long with tokens (coarse).
        s.quota.append(q("codex:primary", start + 2700, 9, reset: reset, dur: 300))
        s.quota.append(q("codex:primary", start + 5100, 10, reset: reset, dur: 300))
        s.tokens.append(tok("codex", start + 2900))
        let all = intervals(s)
        XCTAssertEqual(all.count, 10)
        XCTAssertEqual(BudgetCalibration.calibrate(intervals: all, now: now)[0].intervals, 8, "coarse and unattributed intervals do not count")
        let unrated = series(count: 8, delta: 1, model: "mystery-model")
        XCTAssertEqual(BudgetCalibration.calibrate(intervals: intervals(unrated), now: now).first?.intervals ?? 0, 0, "token-weighted intervals carry no credits")
        // Outside the 14-day lookback.
        let old = series(count: 8, delta: 1, from: now - 20 * 86400)
        XCTAssertTrue(BudgetCalibration.calibrate(intervals: intervals(old), now: now).isEmpty)
    }

    func testCalibrationAcrossAResetUsesTheKnownResetAndSkipsGuessedOnes() throws {
        // Seven ordinary intervals plus one interval across a reset whose time is known.
        let start = now - 86400
        var s = series(count: 7, delta: 1, from: start)
        let reset1 = start + 300 * 7 + 100
        s.quota = s.quota.map { var r = $0; r.reset = reset1; return r }
        let t7 = start + 7 * 300
        s.quota.append(q("codex:primary", t7 + 300, 1, reset: reset1 + 18000, dur: 300))
        s.tokens.append(tok("codex", t7 + 200, input: 1_000_000))
        let result = UsageAttribution.attribute(quota: s.quota, tokens: s.tokens)
        let reset = try XCTUnwrap(result.intervals.last)
        XCTAssertEqual(reset.kind, .reset); XCTAssertEqual(reset.start, reset1, accuracy: 1e-9); XCTAssertFalse(reset.resetEstimated)
        XCTAssertEqual(BudgetCalibration.calibrate(intervals: result.intervals, now: now)[0].intervals, 8)
        XCTAssertFalse(BudgetCalibration.isClean(QuotaInterval(agent: "codex", windowID: "codex:primary", windowName: nil, durationMins: 300, start: 0, end: 10,
                                                             kind: .reset, deltaPercent: 1, coarse: false, modelScoped: false, resetEstimated: true,
                                                             unattributedPercent: 0, pieces: [], weighting: .rateCard, credits: 5)))
    }

    // MARK: budget of the current window

    func ready(_ percentPer1000: Double, account: String? = "a") -> BudgetCalibration {
        BudgetCalibration(account: account, windowID: "codex:primary", window: .fiveHour, state: .ready, intervals: 10, totalDeltaPercent: 20, totalCredits: 1,
                          percentPer1000Credits: percentPer1000, spread: 1, rough: false, assumedIntervals: 0, fastIntervals: 0, calibratedAt: now - 3600)
    }
    func window(used: Double, dur: Int = 300, startedAt: Double? = nil) -> BudgetWindowState {
        let begin = startedAt ?? now - 3600
        return BudgetWindowState(windowID: "codex:primary", account: "a", durationMins: dur, usedPercent: used, resetsAt: begin + Double(dur) * 60, observedAt: now - 10)
    }

    func testCurrentWindowIsSplitByModelWithUnexplainedRemainder() throws {
        // 10 % per 1,000 credits. Astra: 1M input = 200 credits (2 %); Sol: 1M input = 50 credits (0.5 %); Luna: 0.01 %.
        let tokens = [tok("codex", now - 1800, model: "gpt-6.2-astra", input: 1_000_000, calls: 4), tok("codex", now - 1200, model: "gpt-6.2-sol", input: 1_000_000, calls: 2),
                      tok("codex", now - 600, model: "gpt-6-luna", input: 400_000, calls: 1),
                      tok("codex", now - 7200, model: "gpt-6.2-astra", input: 5_000_000, calls: 9)]   // before the window started: not in the split
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 10), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertTrue(budget.estimate)
        XCTAssertEqual(budget.byModel.map(\.model), ["gpt-6-2-astra", "gpt-6-2-sol", "gpt-6-luna"])
        XCTAssertEqual(budget.byModel[0].credits ?? 0, 200, accuracy: 1e-9); XCTAssertEqual(budget.byModel[0].percent ?? 0, 2, accuracy: 1e-9)
        XCTAssertEqual(budget.byModel[1].percent ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(budget.byModel[2].percent ?? 0, 0.01, accuracy: 1e-9)
        XCTAssertEqual(budget.byModel[0].calls, 4)
        XCTAssertEqual(try XCTUnwrap(budget.explainedPercent), 2.51, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(budget.unexplainedPercent), 7.49, accuracy: 1e-9, "not from this computer")
        XCTAssertFalse(budget.scaledToUsed)
        XCTAssertEqual(budget.remainingPercent, 90, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(budget.remainingCredits), 9000, accuracy: 1e-6)
    }

    func testSharesAreScaledDownWhenTheyExceedTheUsedPercent() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-astra", input: 1_000_000)]   // 200 credits -> 2 % at 10 per 1,000
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 1), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertTrue(budget.scaledToUsed)
        XCTAssertEqual(budget.byModel[0].percent ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(budget.unexplainedPercent ?? -1, 0, accuracy: 1e-9)
    }

    func testRemainingTurnsAndTokensPerModelFromMedianCreditsPerCall() throws {
        // Sol over the last days: buckets of 1 call at 50 credits, 1 call at 100, 2 calls at 500 total (250 each) -> medians of 50, 100, 250 -> 100.
        let tokens = [tok("codex", now - 5 * 86400, model: "gpt-6.2-sol", input: 1_000_000, calls: 1),
                      tok("codex", now - 4 * 86400, model: "gpt-6.2-sol", input: 2_000_000, calls: 1),
                      tok("codex", now - 3 * 86400, model: "gpt-6.2-sol", input: 10_000_000, calls: 2),
                      tok("codex", now - 20 * 86400, model: "gpt-6.2-astra", input: 1_000_000, calls: 1),    // older than 14 days: no outlook
                      tok("codex", now - 86400, model: "gpt-6-luna", input: 1_000_000, calls: 1)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 50), calibration: ready(10), tokens: tokens, now: now))
        XCTAssertEqual(try XCTUnwrap(budget.remainingCredits), 5000, accuracy: 1e-6)         // 50 % left at 10 % per 1,000 credits
        XCTAssertEqual(budget.outlook.map(\.model), ["gpt-6-2-sol", "gpt-6-luna"], "most calls first; unseen-lately models are left out")
        let sol = budget.outlook[0]
        XCTAssertEqual(sol.medianCreditsPerCall, 100, accuracy: 1e-9); XCTAssertEqual(sol.sampleCalls, 4)
        XCTAssertEqual(sol.turnsLeft, 50)
        XCTAssertEqual(sol.tokensLeft, 5000 * 13_000_000 / 650, accuracy: 1e-3, "remaining credits times the model's tokens per credit")
        let luna = budget.outlook[1]
        XCTAssertEqual(luna.medianCreditsPerCall, 2.5, accuracy: 1e-9); XCTAssertEqual(luna.turnsLeft, 2000)
    }

    func testNoCalibrationMeansNoConversion() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000)]
        let notReady = BudgetCalibration(account: "a", windowID: "codex:primary", window: .fiveHour, state: .notEnoughData, intervals: 3, totalDeltaPercent: 2,
                                         totalCredits: 100, percentPer1000Credits: nil, spread: nil, rough: false, assumedIntervals: 0, fastIntervals: 0, calibratedAt: nil)
        for calibration in [nil, notReady] {
            let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 10), calibration: calibration, tokens: tokens, now: now))
            XCTAssertNil(budget.remainingCredits); XCTAssertNil(budget.explainedPercent); XCTAssertNil(budget.unexplainedPercent)
            XCTAssertTrue(budget.outlook.isEmpty); XCTAssertNil(budget.byModel[0].percent)
            XCTAssertEqual(budget.byModel[0].credits ?? 0, 50, accuracy: 1e-9, "credits are still known from the rate card")
            XCTAssertEqual(budget.remainingPercent, 90, accuracy: 1e-9)
        }
        XCTAssertNil(ModelBudget.compute(window: window(used: 10, dur: 600), calibration: nil, tokens: tokens, now: now), "not a 5-hour or weekly window")
    }

    func testFastTierAndUnratedModelsInTheCurrentWindow() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000, tier: "fast"), tok("codex", now - 500, model: "mystery", input: 123),
                      tok("codex", now - 400, model: "gpt-6.4-sol", input: 1_000_000)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 20), calibration: ready(10), tokens: tokens, now: now))
        let sol = try XCTUnwrap(budget.byModel.first { $0.model == "gpt-6-2-sol" })
        XCTAssertEqual(sol.credits ?? 0, 100, accuracy: 1e-9); XCTAssertTrue(sol.fast); XCTAssertFalse(sol.assumedRate)
        let assumed = try XCTUnwrap(budget.byModel.first { $0.model == "gpt-6-4-sol" })
        XCTAssertTrue(assumed.assumedRate); XCTAssertEqual(assumed.credits ?? 0, 50, accuracy: 1e-9)
        let mystery = try XCTUnwrap(budget.byModel.first { $0.model == "other" }, "a model that cannot be named is Other model")
        XCTAssertNil(mystery.displayName)
        XCTAssertNil(mystery.credits); XCTAssertNil(mystery.percent)
        XCTAssertEqual(budget.unratedTokens, 123)
    }

    func testBudgetStructsEncodeToJSON() throws {
        let tokens = [tok("codex", now - 600, model: "gpt-6.2-sol", input: 1_000_000, calls: 1)]
        let budget = try XCTUnwrap(ModelBudget.compute(window: window(used: 10), calibration: ready(10), tokens: tokens, now: now))
        let data = try JSONEncoder().encode(budget)
        XCTAssertEqual(try JSONDecoder().decode(ModelBudget.self, from: data), budget)
    }

    func testAllBuildsTheBudgetOfCurrentCodexWindowsFromHistory() throws {
        // Eight clean intervals a day ago for the 5-hour window, then a current reading with a live reset time.
        var s = series(count: 8, delta: 1, from: now - 86400)
        s.quota = s.quota.map { var r = $0; r.reset = now - 86400 + 20000; return r }
        s.quota.append(q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: "a"))
        s.tokens.append(tok("codex", now - 1800, model: "gpt-6.2-sol", input: 2_000_000, calls: 3))
        let history = s.quota + s.tokens
        let all = ModelBudget.all(history: history, now: now)
        XCTAssertEqual(all.count, 1)
        let budget = try XCTUnwrap(all.first)
        XCTAssertEqual(budget.calibration?.state, .ready)
        XCTAssertEqual(budget.byModel.first?.model, "gpt-6-2-sol")
        XCTAssertEqual(try XCTUnwrap(budget.byModel.first?.percent), 2.0, accuracy: 1e-9)   // 100 credits at 20 % per 1,000
        XCTAssertEqual(budget.remainingPercent, 95, accuracy: 1e-9)
        XCTAssertTrue(ModelBudget.all(history: s.quota + s.tokens, now: now + 10_000).isEmpty, "a window whose reset passed is not shown")
    }
}
