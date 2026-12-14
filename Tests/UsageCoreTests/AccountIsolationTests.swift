import XCTest
@testable import UsageCore

/// Account isolation of the per-model budget (QP-A-1, -2, -3, -5, -17 of docs/REVIEW-2026-12-14-astra-0.10.0.md): one `CodexAccountTimeline` gates
/// every consumer. The fixtures here are adversarial two-account histories; the same one is read through the analysis, `status --json` (cold
/// and warm cache), the standalone `budget` command (text, JSON, both window filters) and the doctor lines, and no model, token count, timestamp
/// or estimate of one account may appear in another's output.
final class AccountIsolationTests: XCTestCase {
    let now: Double = 1_800_000_000
    var directory: URL!
    var files: UsageHistoryFiles!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-acct-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // MARK: helpers

    func hashed(_ raw: String) -> String { HistoryKeys.account(raw, salt: files.salt() ?? "")! }
    var a: String { hashed("account-A") }
    var b: String { hashed("account-B") }

    func q(_ window: String, _ t: Double, _ used: Double, reset: Double, dur: Int, acct: String?, limit: Bool = false) -> HistoryRecord {
        .quota(t: t, agent: "codex", account: acct, window: window, name: "W", durationMins: dur, used: used, resetsAt: reset, limitReached: limit)
    }
    func tok(_ t: Double, model: String, input: Double = 1_000_000, calls: Int = 1, acct: String? = nil) -> HistoryRecord {
        .tokenBucket(t: t, agent: "codex", session: "s", directory: nil, model: model, usage: TokenBreakdown(input: input), calls: calls, account: acct)
    }
    /// Eight one-point spans a day or two ago for one account and window (1M Sol input tokens each: 20 percent per 1,000 credits).
    func calibrated(_ window: String = "codex:primary", dur: Int = 300, acct: String?, from start: Double, model: String = "gpt-6.2-sol") -> [HistoryRecord] {
        var records = [q(window, start, 0, reset: start + 20000, dur: dur, acct: acct)]
        for i in 1...8 {
            records.append(q(window, start + Double(i) * 300, Double(i), reset: start + 20000, dur: dur, acct: acct))
            records.append(tok(start + Double(i - 1) * 300 + 60, model: model))
        }
        return records
    }
    func seed(_ records: [HistoryRecord]) { XCTAssertTrue(UsageHistoryStore.append(records, to: files)) }

    func block(_ raw: String, cache: Bool = false, live: [LiveWindowReading] = []) -> [String: Any] {
        BudgetReport.statusBlock(files: files, now: now, scope: .live(raw), useCache: cache, live: live)
    }
    func windows(_ block: [String: Any]) -> [[String: Any]] { (block["windows"] as? [[String: Any]]) ?? [] }
    func text(_ block: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: block, options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }
    func standalone(_ args: [String] = []) throws -> (text: String, json: [String: Any]) {
        let plain = BudgetCommand.run(args, files: files, now: now, environment: [:])
        let json = BudgetCommand.run(args + ["--json"], files: files, now: now, environment: [:])
        return (plain.stdout, try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.stdout.utf8)) as? [String: Any]))
    }
    func models(_ block: [String: Any]) -> Set<String> {
        Set(windows(block).flatMap { ($0["byModel"] as? [[String: Any]] ?? []).compactMap { $0["model"] as? String } })
    }

    /// Account A used the 5-hour window and Luna; B (the live account now) reports only the weekly one. A's Luna activity lies inside B's
    /// weekly window and before B's first reading, and one bucket lies between A's last and B's first reading.
    func seedSwitchToWeeklyOnly() {
        var r = calibrated(acct: a, from: now - 2 * 86400)
        r += [q("codex:primary", now - 10800, 0, reset: now + 7200, dur: 300, acct: a), q("codex:primary", now - 3600, 4, reset: now + 7200, dur: 300, acct: a)]
        r += [tok(now - 7200, model: "gpt-6-luna", input: 3_000_000, calls: 7)]                  // A's, bracketed by A's readings
        r += [tok(now - 2700, model: "gpt-6-luna", input: 5_000_000, calls: 9)]                  // between A's last and B's first reading: nobody's
        r += [q("codex:secondary", now - 1800, 3, reset: now + 5 * 86400, dur: 10080, acct: b), q("codex:secondary", now - 300, 4, reset: now + 5 * 86400, dur: 10080, acct: b)]
        r += [tok(now - 1200, model: "gpt-6.1-terra", input: 2_000_000, calls: 2)]               // B's, bracketed by B's readings
        seed(r)
    }

    // MARK: QP-A-1 the timeline gates every consumer

    func testASwitchToAnAccountWithADifferentWindowNeverInheritsTheOthersActivity() throws {
        seedSwitchToWeeklyOnly()
        for pass in ["cold", "warm"] {
            let live = block("account-B", cache: true)
            XCTAssertEqual(live["account"] as? String, "match", pass)
            XCTAssertEqual(windows(live).map { $0["id"] as? String }, ["codex:secondary"], pass)
            XCTAssertEqual(models(live), ["gpt-6-1-terra"], "\(pass): only B's own bucket is in B's weekly split")
            let all = text(live)
            for foreign in ["gpt-6-luna", "3000000", "5000000", String(Int(now - 7200)), String(Int(now - 2700))] { XCTAssertFalse(all.contains(foreign), "\(pass): \(foreign)") }
            XCTAssertEqual(live["newestTokenAt"] as? Double, now - 1200 - 0 - (now - 1200).truncatingRemainder(dividingBy: 60), "newest activity is B's own bucket")
        }
        // The same history seen as A: A's 5-hour window with A's Luna only; B's weekly window is not A's.
        let asA = block("account-A")
        XCTAssertEqual(windows(asA).map { $0["id"] as? String }, ["codex:primary"])
        XCTAssertEqual(models(asA), ["gpt-6-luna"], "the bucket between the two accounts' readings is nobody's, B's Terra is B's")
        XCTAssertFalse(text(asA).contains("terra"))
    }

    func testTheNewestTokenTimeIsTheAccountsOwnNotTheNewestOfAll() throws {
        seedSwitchToWeeklyOnly()
        seed([tok(now - 100, model: "gpt-6-luna")])          // after B's last reading: not confirmed as anyone's
        let live = block("account-B")
        let owned = try XCTUnwrap(live["newestTokenAt"] as? Double)
        XCTAssertLessThan(owned, now - 600, "the unconfirmed newest bucket does not move B's activity time")
    }

    func testInterleavedReadingsOfAnotherWindowTaintTheIntervalsTheyCut() throws {
        // A's 5-hour series, with B's weekly reading dropped into the middle of the third span (same minute as A's bucket).
        var r = calibrated(acct: a, from: now - 86400)
        let start = now - 86400
        r += [q("codex:secondary", start + 2 * 300 + 90, 9, reset: now + 86400, dur: 10080, acct: b)]
        r += [tok(start + 2 * 300 + 60, model: "gpt-6-2-astra", input: 9_000_000)]          // sits where B's reading cuts the minute
        r += [q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: a), tok(now - 1800, model: "gpt-6.2-sol", input: 2_000_000, calls: 3)]
        seed(r)
        let timeline = CodexAccountTimeline(quota: UsageHistoryStore.load(files).filter(\.isQuota))
        let cut = tok(start + 2 * 300 + 60, model: "gpt-6-2-astra")
        XCTAssertNil(timeline.legacyOwner(bucketStart: cut.t), "A before it and B after it: nobody's")
        let asA = block("account-A")
        XCTAssertFalse(text(asA).contains("astra"), "an ambiguous bucket is in no account's split, calibration or outlook")
        let calibration = try XCTUnwrap(windows(asA).first.flatMap { $0["calibration"] as? [String: Any] })
        XCTAssertLessThan(calibration["samples"] as? Int ?? 99, 8, "the cut interval is not a clean sample any more")
    }

    func testASameMinuteSwitchBelongsToNobody() {
        let timeline = CodexAccountTimeline(quota: [q("codex:primary", 1000, 1, reset: 9000, dur: 300, acct: "A"), q("codex:primary", 1030, 2, reset: 9000, dur: 300, acct: "B"),
                                                    q("codex:primary", 1200, 3, reset: 9000, dur: 300, acct: "B")])
        XCTAssertNil(timeline.legacyOwner(bucketStart: 1020), "the reading of B at 1030 is inside the minute that started at 1020")
        XCTAssertNil(timeline.legacyOwner(bucketStart: 960), "A before it, B at 1030 inside: not A's alone")
        XCTAssertEqual(timeline.legacyOwner(bucketStart: 1080), "B")
        XCTAssertNil(timeline.legacyOwner(bucketStart: 1200), "nothing at or after the end of the bucket confirms it")
        XCTAssertNil(timeline.legacyOwner(bucketStart: 900), "before the first reading")
    }

    func testBlankIdentitiesAreNeverAnAccount() {
        XCTAssertNil(HistoryKeys.account("", salt: "salt")); XCTAssertNil(HistoryKeys.account("   \n", salt: "salt"))
        let timeline = CodexAccountTimeline(quota: [q("codex:primary", 1000, 1, reset: 9000, dur: 300, acct: ""), q("codex:primary", 1100, 1, reset: 9000, dur: 300, acct: "  ")])
        XCTAssertNil(timeline.latestAccount)
        XCTAssertFalse(timeline.owns(tok(1000, model: "gpt-6-luna", acct: nil), account: ""))
        XCTAssertFalse(timeline.owns(tok(1000, model: "gpt-6-luna", acct: ""), account: "  "))
        seed(calibrated(acct: nil, from: now - 86400) + [q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: nil)])
        let none = block("  ")
        XCTAssertEqual(none["account"] as? String, "unknown"); XCTAssertTrue(windows(none).isEmpty)
        XCTAssertEqual(try standalone().json["unavailable"] as? String, "accountUnknown", "a newest reading without an account shows nothing")
    }

    func testActivityAfterTheLastReadingIsAmbiguousUnlessItWasRecordedUnderAConfirmedAccount() {
        let timeline = CodexAccountTimeline(quota: [q("codex:primary", 1000, 1, reset: 9000, dur: 300, acct: "A"), q("codex:primary", 1300, 2, reset: 9000, dur: 300, acct: "A")])
        XCTAssertTrue(timeline.owns(tok(1100, model: "gpt-6-luna"), account: "A"))
        XCTAssertFalse(timeline.owns(tok(1500, model: "gpt-6-luna"), account: "A"), "after the last reading, unscoped")
        XCTAssertTrue(timeline.owns(tok(1500, model: "gpt-6-luna", acct: "A"), account: "A"), "recorded under the confirmed account")
        XCTAssertFalse(timeline.owns(tok(1500, model: "gpt-6-luna", acct: "A"), account: "B"))
        XCTAssertFalse(timeline.owns(tok(1100, model: "gpt-6-luna"), account: nil))
    }

    func testAnAtoBtoASequenceNeverCrossesAccounts() throws {
        var r = calibrated(acct: a, from: now - 3 * 86400, model: "gpt-6.2-sol")
        r += calibrated(acct: b, from: now - 2 * 86400, model: "gpt-6-2-astra")
        r += [q("codex:primary", now - 20000, 0, reset: now + 3000, dur: 300, acct: a), q("codex:primary", now - 600, 5, reset: now + 3000, dur: 300, acct: a)]
        r += [tok(now - 10000, model: "gpt-6.2-sol", input: 2_000_000, calls: 3)]
        seed(r)
        let asA = block("account-A"), history = UsageHistoryStore.load(files)
        XCTAssertEqual(windows(asA).first?["converted"] as? Bool, true)
        XCTAssertFalse(text(asA).contains("astra"), "B's calibration series and model never reach A")
        let calibrations = ModelBudget.analyze(history: history, now: now, account: .account(a)).windows.compactMap(\.calibration)
        XCTAssertTrue(calibrations.allSatisfy { $0.account == a })
        let asB = ModelBudget.analyze(history: history, now: now, account: .account(b))
        XCTAssertTrue(asB.windows.isEmpty, "B's newest reading of that window is old news: A reported it last")
        XCTAssertTrue(asB.otherAccountsSeen)
    }

    // MARK: QP-A-2 standalone budget and doctor

    func seedComplementaryWindows() {
        // A: a calibrated weekly window (older reading); B: a calibrated 5-hour window with the newest reading.
        var r = calibrated("codex:secondary", dur: 10080, acct: a, from: now - 86400, model: "gpt-6-luna")
        r += [q("codex:secondary", now - 7200, 6, reset: now + 5 * 86400, dur: 10080, acct: a), tok(now - 7500, model: "gpt-6-luna", input: 4_000_000, calls: 4)]
        r += calibrated("codex:primary", acct: b, from: now - 2 * 86400, model: "gpt-6.2-sol")
        r += [q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: b), tok(now - 1800, model: "gpt-6.2-sol", input: 2_000_000, calls: 3)]
        seed(r)
    }

    func testStandaloneBudgetShowsOnlyTheLatestRecordedAccount() throws {
        seedComplementaryWindows()
        for args in [[], ["--window", "5h"], ["--window", "weekly"]] {
            let out = try standalone(args)
            XCTAssertEqual(out.json["account"] as? String, "latestRecorded")
            let ids = windows(out.json).map { $0["id"] as? String }
            XCTAssertTrue(ids.allSatisfy { $0 == "codex:primary" }, "\(args): \(ids)")
            for foreign in ["gpt-6-luna", "4000000"] {
                XCTAssertFalse(out.text.contains(foreign), "\(args): text has \(foreign)")
                XCTAssertFalse(text(out.json).contains(foreign), "\(args): JSON has \(foreign)")
            }
        }
        XCTAssertTrue(try standalone(["--window", "weekly"]).text.contains("No current Codex weekly window"), "A's weekly window is not B's to show")
    }

    func testDoctorCalibrationLinesAreOfOneAccount() {
        seedComplementaryWindows()
        let lines = BudgetReport.calibrationStatuses(files: files, now: now)
        XCTAssertEqual(lines.map(\.windowID), ["codex:primary"], "the weekly calibration belongs to A")
        XCTAssertTrue(lines[0].ready)
    }

    func testAnAmbiguousNewestReadingShowsNothingStandalone() throws {
        seedComplementaryWindows()
        seed([q("codex:primary", now - 30, 6, reset: now + 3000, dur: 300, acct: a)])   // two accounts at the same newest minute? no: the newest is A's now
        XCTAssertEqual(try standalone().json["account"] as? String, "latestRecorded")
        seed([q("codex:secondary", now - 30, 7, reset: now + 5 * 86400, dur: 10080, acct: b)])   // same instant, two accounts
        let out = try standalone()
        XCTAssertEqual(out.json["unavailable"] as? String, "accountUnknown")
        XCTAssertTrue(windows(out.json).isEmpty)
        XCTAssertTrue(out.text.contains("names no single account"), out.text)
        XCTAssertTrue(BudgetReport.calibrationStatuses(files: files, now: now).isEmpty)
    }

    // MARK: QP-A-3 / recording

    func testTokensAreStampedOnlyAfterTheConfirmedAccountsRunBegan() throws {
        let event = { (t: Double, key: String) -> AgentTokenEvent in
            var e = AgentTokenEvent(provider: "codex", timestamp: t, usage: TokenBreakdown(input: 1000), dedupeKey: key, model: "gpt-6-luna"); e.session = "s"; return e
        }
        let now = self.now
        let obs = { (t: Double, account: String?) in HistoryQuotaObservation(time: t, windowID: "codex:primary", name: "W", durationMins: 300, usedPercent: 5, resetsAt: now + 3000, account: account) }
        // A reads at now-3000 and now-2000; B takes over at now-1000. Events from before B's first reading recorded in B's poll stay unstamped.
        UsageHistoryRecorder.record(quota: [obs(now - 3000, "A")], tokenEvents: [], tokenAccount: "A", now: now - 3000, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [obs(now - 1000, "B")], tokenEvents: [event(now - 1500, "k1"), event(now - 900, "k2")], tokenAccount: "B", now: now - 800, files: files, environment: [:])
        // k2 follows B's only reading so far: nothing confirms B after it yet, so it is not stamped (the timeline decides it). A later
        // reading of B confirms the next event, which is stamped.
        UsageHistoryRecorder.record(quota: [obs(now - 700, "B")], tokenEvents: [event(now - 750, "k5")], tokenAccount: "B", now: now - 690, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [], tokenEvents: [event(now - 300, "k3")], tokenAccount: "A", now: now - 200, files: files, environment: [:])   // not the confirmed account
        UsageHistoryRecorder.record(quota: [], tokenEvents: [event(now - 100, "k4")], tokenAccount: "  ", now: now - 50, files: files, environment: [:])   // blank identity
        let buckets = UsageHistoryStore.load(files).filter(\.isTokens)
        XCTAssertEqual(buckets.count, 5)
        let salt = try XCTUnwrap(files.salt())
        let stamped = buckets.filter { $0.acct != nil }
        XCTAssertEqual(stamped.count, 1)
        XCTAssertEqual(stamped.first?.acct, HistoryKeys.account("B", salt: salt))
        XCTAssertEqual(stamped.first.map { Int($0.t) }, Int(((now - 750) / 60).rounded(.down) * 60), "only an event that a later reading of B confirms")
    }

    // MARK: QP-A-5 a reached limit

    func seedReachedWindow(limit: Bool, used: Double = 80) {
        var r = calibrated(acct: a, from: now - 86400)
        r += [q("codex:primary", now - 60, used, reset: now + 3000, dur: 300, acct: a, limit: limit), tok(now - 1800, model: "gpt-6.2-sol", input: 2_000_000, calls: 3)]
        seed(r)
    }

    func testAReachedLimitLeavesNoCreditsOrTurnsOnAnySurface() throws {
        seedReachedWindow(limit: true)
        let live = block("account-A")
        let w = try XCTUnwrap(windows(live).first)
        XCTAssertEqual(w["limitReached"] as? Bool, true)
        XCTAssertEqual(w["remainingPercent"] as? Double, 0); XCTAssertTrue(w["remainingCredits"] is NSNull)
        XCTAssertEqual(w["converted"] as? Bool, false, "nothing is left to convert")
        XCTAssertEqual((w["outlook"] as? [Any])?.count, 0)
        XCTAssertTrue((w["notes"] as? [String])?.contains("limitReached") ?? false)
        let out = try standalone()
        let sw = try XCTUnwrap(windows(out.json).first)
        XCTAssertTrue(sw["remainingCredits"] is NSNull); XCTAssertEqual(sw["remainingPercent"] as? Double, 0)
        XCTAssertTrue(out.text.contains("the limit is reached"), out.text)
        XCTAssertFalse(out.text.contains("more turns"), out.text)
        XCTAssertFalse(out.text.contains("Left: 20.0%"), out.text)
        // The strict decoder and the shared invariants accept it, and the panel shows no remaining credits or turns.
        let decoded = try XCTUnwrap(BudgetReport.checkedBlock(live, now: now))
        XCTAssertNil(decoded.semanticProblem())
        let panel = try XCTUnwrap(BudgetPanel.make(decoded, l: L10n(.english), now: now))
        XCTAssertTrue(panel.windows[0].left?.lowercased().contains("limit reached") ?? false)
        XCTAssertTrue(panel.windows[0].outlook.isEmpty)
    }

    func testAWarmCacheIsNotServedOnceTheLiveReadingSaysTheLimitIsReachedOrTheWindowWasReset() throws {
        seedReachedWindow(limit: false)
        let first = block("account-A", cache: true)
        XCTAssertEqual(windows(first).first?["limitReached"] as? Bool, false)
        XCTAssertGreaterThan(windows(first).first?["remainingCredits"] as? Double ?? 0, 0)
        let again = block("account-A", cache: true)
        XCTAssertEqual(again["generatedAt"] as? Double, first["generatedAt"] as? Double)
        // The poll now says the limit is reached (history not yet showing it): the cached figures are not served.
        let reached = LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: now + 3000, limitReached: true)
        XCTAssertFalse(BudgetReport.liveAgrees(first, [reached]))
        XCTAssertFalse(BudgetReport.liveAgrees(first, [LiveWindowReading(id: "codex:primary", usedPercent: 3, resetsAt: now + 18000, limitReached: false)]), "an early reset")
        XCTAssertFalse(BudgetReport.liveAgrees(first, [LiveWindowReading(id: "codex:primary", usedPercent: 100, resetsAt: now + 3000, limitReached: false)]), "run out")
        XCTAssertTrue(BudgetReport.liveAgrees(first, [LiveWindowReading(id: "codex:primary", usedPercent: 81, resetsAt: now + 3010, limitReached: false)]))
        // The recorder keeps the flag, so the recomputed block shows it.
        seed([q("codex:primary", now - 30, 80, reset: now + 3000, dur: 300, acct: a, limit: true)])
        let recomputed = block("account-A", cache: true, live: [reached])
        XCTAssertEqual(windows(recomputed).first?["limitReached"] as? Bool, true)
        XCTAssertEqual(windows(recomputed).first?["converted"] as? Bool, false)
    }

    func testTheRecorderWritesTheLimitFlagAndAChangeOfItIsANewSample() throws {
        let now = self.now
        let obs = { (t: Double, limit: Bool) in HistoryQuotaObservation(time: t, windowID: "codex:primary", name: "W", durationMins: 300, usedPercent: 80, resetsAt: now + 3000, account: "A", limitReached: limit) }
        UsageHistoryRecorder.record(quota: [obs(now - 300, false)], tokenEvents: [], now: now - 290, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [obs(now - 200, false)], tokenEvents: [], now: now - 190, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [obs(now - 100, true)], tokenEvents: [], now: now - 90, files: files, environment: [:])
        let samples = UsageHistoryStore.load(files).filter(\.isQuota)
        XCTAssertEqual(samples.count, 2, "the identical middle reading is a heartbeat skip, the flag change is a sample")
        XCTAssertEqual(samples.map(\.limitReached), [false, true])
    }

    // MARK: QP-A-17 a partial account change still uses the cache

    func testAPartiallyMatchingHistoryIsCachedAndServedUnderTheLiveAccount() throws {
        var r = calibrated(acct: a, from: now - 86400)
        r += [q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: a)]
        r += calibrated("codex:secondary", dur: 10080, acct: b, from: now - 86400, model: "gpt-6-luna")
        r += [q("codex:secondary", now - 30, 6, reset: now + 5 * 86400, dur: 10080, acct: b), tok(now - 900, model: "gpt-6-luna", input: 1_000_000)]
        seed(r)
        let first = block("account-B", cache: true)
        XCTAssertEqual(first["account"] as? String, "match")
        XCTAssertEqual(windows(first).map { $0["id"] as? String }, ["codex:secondary"])
        let second = block("account-B", cache: true)
        XCTAssertEqual(second["generatedAt"] as? Double, first["generatedAt"] as? Double, "the partial result is cached like any other")
    }
}
