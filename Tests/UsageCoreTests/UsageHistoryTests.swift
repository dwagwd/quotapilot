import XCTest
@testable import UsageCore

final class UsageHistoryTests: XCTestCase {
    var directory: URL!
    var files: UsageHistoryFiles!
    let now: Double = 1_800_000_000
    let noEnv: [String: String] = [:]

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-history-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // MARK: helpers

    func obs(_ window: String = "codex:primary", t: Double, used: Double, reset: Double? = nil, dur: Int? = 300, account: String? = "acct") -> HistoryQuotaObservation {
        HistoryQuotaObservation(time: t, windowID: window, name: "Codex", durationMins: dur, usedPercent: used, resetsAt: reset, account: account)
    }
    func event(_ provider: String = "codex", t: Double, tokens: Double = 100, session: String? = "s1", project: String? = "/work/a", output: Double = 0,
               key: String? = nil) -> AgentTokenEvent {
        var e = AgentTokenEvent(provider: provider, timestamp: t, usage: TokenBreakdown(input: tokens, output: output), dedupeKey: key ?? "\(provider)|\(t)|\(session ?? "")|\(tokens)")
        e.session = session; e.project = project
        return e
    }
    func q(_ window: String = "codex:primary", _ t: Double, _ used: Double, reset: Double? = nil, dur: Int? = 300, acct: String? = "a") -> HistoryRecord {
        .quota(t: t, agent: AgentRouter.agentID(windowID: window), account: acct, window: window, name: "W", durationMins: dur, used: used, resetsAt: reset)
    }
    func tok(_ agent: String = "codex", _ t: Double, _ session: String, input: Double = 100, cwd: String? = nil, output: Double = 0) -> HistoryRecord {
        .tokenBucket(t: t, agent: agent, session: session, directory: cwd, model: nil, usage: TokenBreakdown(input: input, output: output), calls: 1)
    }
    func record(_ quota: [HistoryQuotaObservation] = [], _ events: [AgentTokenEvent] = [], at: Double? = nil, retention: HistoryRetention = HistoryRetention()) -> HistoryRecordResult {
        UsageHistoryRecorder.record(quota: quota, tokenEvents: events, now: at ?? now, files: files, retention: retention, environment: noEnv)
    }

    // MARK: recording

    func testQuotaSamplesAreDeduplicatedAndHeartbeat() {
        XCTAssertEqual(record([obs(t: now - 100, used: 10)], at: now - 100).quotaRecords, 1)
        XCTAssertEqual(record([obs(t: now - 40, used: 10)], at: now - 40).quotaRecords, 0, "same reading, no heartbeat yet")
        XCTAssertEqual(record([obs(t: now - 30, used: 11)], at: now - 30).quotaRecords, 1, "changed")
        XCTAssertEqual(record([obs(t: now + 600, used: 11)], at: now + 600).quotaRecords, 1, "heartbeat after 10 minutes")
        XCTAssertEqual(record([obs(t: now - 500, used: 12)], at: now + 601).quotaRecords, 0, "older than the last sample")
        XCTAssertEqual(UsageHistoryStore.load(files).count, 3)
    }

    func testInvalidQuotaIsNotRecorded() {
        let bad = [obs(t: now, used: 120), obs("codex:secondary", t: now + 1000, used: 5), obs("codex:x", t: now, used: .nan), obs("codex:ok", t: now, used: 7)]
        XCTAssertEqual(record(bad).quotaRecords, 1, "out of range, future-dated and NaN readings are refused")
        XCTAssertEqual(UsageHistoryStore.load(files).map(\.win), ["codex:ok"])
    }

    func testTwoWritersDoNotDoubleRecord() {
        let sample = [obs(t: now, used: 20, reset: now + 3600)]
        let events = [event(t: now - 30), event(t: now - 20)]
        XCTAssertEqual(record(sample, events).tokenRecords, 1)
        let again = record(sample, events)
        XCTAssertEqual(again.quotaRecords, 0)
        XCTAssertEqual(again.tokenRecords, 0)
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isTokens).count, 1)
    }

    func testTokensAreBucketedPerMinuteAndSessionAndHashed() throws {
        let events = [event(t: now - 90, tokens: 100, session: "rollout-A"), event(t: now - 85, tokens: 50, session: "rollout-A"),
                      event(t: now - 80, tokens: 70, session: "rollout-B"), event("claude", t: now - 10, tokens: 30, session: "uuid-C", project: "-Volumes-x")]
        XCTAssertEqual(record([], events).tokenRecords, 3)
        let tokens = UsageHistoryStore.load(files).filter(\.isTokens)
        XCTAssertEqual(tokens.count, 3)
        let a = try XCTUnwrap(tokens.first { $0.sess == HistoryKeys.session(agent: "codex", raw: "rollout-A", salt: files.salt()!) })
        XCTAssertEqual(a.inp, 150)
        XCTAssertEqual(a.calls, 2)
        XCTAssertEqual(a.t.truncatingRemainder(dividingBy: 60), 0)
        let text = try String(contentsOf: files.records)
        for secret in ["rollout-A", "rollout-B", "uuid-C", "/work/a", "-Volumes-x"] { XCTAssertFalse(text.contains(secret), secret) }
    }

    func testStreamedCallBooksOnlyItsGrowth() {
        _ = record([], [event(t: now - 50, tokens: 100, output: 10, key: "call")])
        XCTAssertEqual(record([], [event(t: now - 50, tokens: 100, output: 40, key: "call")]).tokenRecords, 1)
        let sum = UsageHistoryStore.load(files).filter(\.isTokens).reduce(0.0) { $0 + ($1.out ?? 0) }
        XCTAssertEqual(sum, 40)
    }

    func testEventsOlderThanTheWatermarkOverlapAreIgnored() {
        _ = record([], [event(t: now - 10, key: "new")])
        XCTAssertEqual(record([], [event(t: now - 5000, key: "ancient")]).tokenRecords, 0)
        XCTAssertEqual(record([], [event(t: now - 700, key: "late")]).tokenRecords, 1, "inside the 15 minute overlap")
    }

    func testFirstRunBootstrapIsBounded() {
        XCTAssertEqual(record([], [event(t: now - 9 * 86400, key: "old"), event(t: now - 3 * 86400, key: "mid")]).tokenRecords, 1)
    }

    func testDisabledRecordsNothing() {
        files.setEnabled(false)
        XCTAssertEqual(record([obs(t: now, used: 1)]).skipped, "disabled")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.records.path))
        files.setEnabled(true)
        XCTAssertEqual(record([obs(t: now, used: 1)]).quotaRecords, 1)
        XCTAssertEqual(UsageHistoryRecorder.record(quota: [obs(t: now + 1, used: 2)], tokenEvents: [], now: now + 1, files: files, environment: ["QUOTAPILOT_HISTORY": "0"]).skipped, "disabled")
    }

    func testLockIsExclusiveAndReleasedAfterwards() {
        let inner = HistoryLock.with(files.lock, timeout: 5) { () -> Int? in
            let started = Date()
            let second = HistoryLock.with(files.lock, timeout: 0.2) { 1 }
            XCTAssertNil(second, "a second holder is refused while the first holds it")
            XCTAssertLessThan(Date().timeIntervalSince(started), 2)
            return 7
        }
        XCTAssertEqual(inner, 7)
        XCTAssertEqual(HistoryLock.with(files.lock, timeout: 0.2) { 1 }, 1, "free again after release")
    }

    func testLongHolderDoesNotLoseItsLockToAnotherProcessOrDeleteIt() {
        // An old lock file (the holder is slow, or died) is not "stale": whoever holds the flock owns it, nobody deletes the file.
        let result = HistoryLock.with(files.lock, timeout: 1) { () -> Bool in
            let old = Date().addingTimeInterval(-3600)
            try? FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: files.lock.path)
            return HistoryLock.with(files.lock, timeout: 0.2) { true } == nil
        }
        XCTAssertEqual(result, true)
    }

    func testInteractiveRecordingUnderAHeldLockSkipsQuicklyAndTheDefaultStaysLong() {
        // The CLI's status path passes `interactiveLockTimeout`; the background default stays long for concurrent writers.
        XCTAssertLessThanOrEqual(UsageHistoryRecorder.interactiveLockTimeout, 5, "tray waits 60 s for `status`; a stuck lock must not eat it")
        XCTAssertGreaterThanOrEqual(UsageHistoryRecorder.lockTimeout, 30)
        let started = Date()
        let result = HistoryLock.with(files.lock, timeout: 5) { () -> HistoryRecordResult in
            // Another process holds the lock while the interactive recorder tries (flock conflicts per open file description).
            UsageHistoryRecorder.record(quota: [obs(t: now, used: 1)], tokenEvents: [], now: now, files: files, environment: noEnv,
                                        lockTimeout: min(UsageHistoryRecorder.interactiveLockTimeout, 0.5))
        }
        XCTAssertEqual(result?.skipped, "locked")
        XCTAssertEqual(result?.quotaRecords, 0)
        XCTAssertLessThan(Date().timeIntervalSince(started), 6)
    }

    func testConcurrentWritersNeverLoseOrTearRecords() {
        let group = DispatchGroup()
        for writer in 0..<4 {
            group.enter()
            DispatchQueue.global().async {
                for i in 0..<10 {
                    let t = self.now + Double(writer * 1000 + i)
                    _ = UsageHistoryRecorder.record(quota: [self.obs("codex:w\(writer)", t: t, used: Double(i)), self.obs("codex:w\(writer)", t: t, used: Double(i))], tokenEvents: [], now: t + 10, files: self.files, environment: self.noEnv)
                }
                group.leave()
            }
        }
        group.wait()
        let records = UsageHistoryStore.load(files)
        XCTAssertEqual(records.count, 40, "every sample once, none torn")
        let lines = (try? String(contentsOf: files.records))?.split(separator: "\n").count
        XCTAssertEqual(lines, 40)
    }

    func testAppendRepairsAMissingTrailingNewline() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "{\"v\":1,\"k\":\"q\",\"t\":1,\"agent\":\"codex\"".write(to: files.records, atomically: true, encoding: .utf8)   // torn line
        XCTAssertTrue(UsageHistoryStore.append([q("codex:primary", now, 5)], to: files))
        let records = UsageHistoryStore.load(files)
        XCTAssertEqual(records.count, 1, "the new record is intact; the torn line is skipped")
        XCTAssertEqual(records.first?.used, 5)
    }

    func testFailedCompactionBacksOffAndTheHardCapIsEnforced() throws {
        var retention = HistoryRetention(); retention.maxBytes = 3000; retention.compactBytes = 1000; retention.minCompactInterval = 1000
        let big = (0..<60).map { tok("codex", now - 3600 + Double($0) * 10, "s\($0)") }
        UsageHistoryStore.append(big, to: files)
        XCTAssertGreaterThan(UsageHistoryStore.fileSize(files), 3000)
        // Make the rewrite fail: its temporary file name is taken by a directory.
        let blocker = directory.appendingPathComponent("usage-history.jsonl.tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        let before = UsageHistoryStore.fileSize(files)
        XCTAssertFalse(record([obs(t: now, used: 1)], at: now, retention: retention).compacted, "rewrite fails")
        try FileManager.default.removeItem(at: blocker)
        XCTAssertFalse(record([obs(t: now + 30, used: 2)], at: now + 30, retention: retention).compacted, "not retried within the back-off")
        XCTAssertGreaterThanOrEqual(UsageHistoryStore.fileSize(files), before)
        XCTAssertFalse(record([obs(t: now + 1800, used: 3)], at: now + 1800, retention: retention).compacted, "the back-off is an hour")
        // After the back-off the file is over the hard cap, so it is compacted even though the normal interval has not passed.
        let result = record([obs(t: now + 3700, used: 4)], at: now + 3700, retention: retention)
        XCTAssertTrue(result.compacted)
        XCTAssertLessThanOrEqual(UsageHistoryStore.fileSize(files), 3000)
    }

    func testShortOrEmptySaltFileIsNotUsedAndNotOverwritten() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "".write(to: files.saltFile, atomically: true, encoding: .utf8)
        XCTAssertNil(files.salt(), "a damaged salt is an error, not a throwaway value")
        XCTAssertEqual(try String(contentsOf: files.saltFile), "", "the damaged file is left alone")
        try "short".write(to: files.saltFile, atomically: true, encoding: .utf8)
        XCTAssertNil(files.salt())
        // A complete file is used as it is.
        let good = String(repeating: "a", count: 40)
        try good.write(to: files.saltFile, atomically: true, encoding: .utf8)
        XCTAssertEqual(files.salt()!, good)
    }

    #if !os(Windows)
    func testLockDirectoryFromADevBuildIsReplaced() throws {
        try FileManager.default.createDirectory(at: files.lock, withIntermediateDirectories: true)
        XCTAssertEqual(HistoryLock.with(files.lock, timeout: 0.5) { 1 }, 1)
        var isDirectory: ObjCBool = true
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.lock.path, isDirectory: &isDirectory))
        XCTAssertFalse(isDirectory.boolValue)
    }
    #endif

    func testTokenWatermarksArePerAgent() {
        // A busy agent's newest event must not make an older, still unrecorded event of a quiet agent look too old.
        _ = record([], [event("claude", t: now - 10, key: "c1")])
        _ = record([], [event("codex", t: now - 2000, key: "x1")])
        XCTAssertEqual(UsageHistoryStore.load(files).filter { $0.isTokens && $0.agent == "codex" }.count, 1)
        _ = record([], [event("claude", t: now - 5, key: "c2")])
        XCTAssertEqual(record([], [event("codex", t: now - 400, key: "x2")]).tokenRecords, 1, "codex is judged against codex's own newest event")
    }

    func testStateIsSavedBeforeRecordsSoACrashDoesNotDuplicate() throws {
        _ = record([obs(t: now, used: 4)], [event(t: now - 30, key: "k")])
        let state = try JSONDecoder().decode(UsageHistoryState.self, from: Data(contentsOf: files.state))
        XCTAssertEqual(state.tokenWatermarks["codex"], now - 30)
        XCTAssertNotNil(state.lastQuota["codex:primary"])
    }

    func testTwoWritersWithTheSameAccountIdentityShareOneSeries() {
        // The transport hands every writer the same identity string for an account; recorded twice, it is one series.
        let identity = Portable.sha256Hex("account-id")
        let app = obs(t: now, used: 10, account: identity), cli = obs(t: now + 5, used: 10, account: identity)
        XCTAssertEqual(record([app]).quotaRecords, 1)
        XCTAssertEqual(record([cli], at: now + 5).quotaRecords, 0)
        _ = record([obs(t: now + 60, used: 12, account: identity)], at: now + 60)
        let result = UsageAttribution.attribute(quota: UsageHistoryStore.load(files), tokens: [])
        XCTAssertEqual(result.intervals.first?.deltaPercent, 2, "the samples join into one series, not skipped as different accounts")
    }

    func testBridgeSnapshotsUseTheirOwnTime() throws {
        let providers = directory.appendingPathComponent("providers", isDirectory: true)
        try FileManager.default.createDirectory(at: providers, withIntermediateDirectories: true)
        let json = #"{"provider":"claude","account":"me@example.com","updatedAt":\#(now - 600),"limits":{"rateLimitsByLimitId":{"claude":{"limitId":"claude","limitName":"Claude","primary":{"usedPercent":42,"windowDurationMins":300,"resetsAt":\#(now + 3000)},"secondary":null}}}}"#
        try json.write(to: providers.appendingPathComponent("claude.json"), atomically: true, encoding: .utf8)
        let observations = HistoryQuotaObservation.fromBridges(directory: providers, now: now)
        let first = try XCTUnwrap(observations.first)
        XCTAssertEqual(first.time, now - 600)
        XCTAssertEqual(first.agent, "claude")
        XCTAssertEqual(record(observations).quotaRecords, 1)
        XCTAssertEqual(record(observations, at: now + 30).quotaRecords, 0, "the same snapshot read again adds nothing")
        XCTAssertFalse(try String(contentsOf: files.records).contains("example.com"))
    }

    // MARK: rotation

    func testCompactionThinsOldQuotaButKeepsResetBoundaries() {
        let old = now - 20 * 86400
        var records: [HistoryRecord] = []
        // Ten minutes apart for 5 hours: used climbs, resets at old+9000, climbs again.
        for i in 0..<30 { records.append(q("codex:primary", old + Double(i) * 600, Double(i) * 2, reset: old + 9000)) }
        for i in 30..<40 { records.append(q("codex:primary", old + Double(i) * 600, Double(i - 29), reset: old + 27000)) }
        let thinned = UsageHistoryStore.compacted(records, now: now)
        XCTAssertLessThan(thinned.count, records.count)
        XCTAssertTrue(thinned.contains { $0.t == old + 29 * 600 }, "last sample before the reset is kept")
        XCTAssertTrue(thinned.contains { $0.t == old + 30 * 600 }, "first sample after the reset is kept")
        // Attribution still sees the reset on thinned data.
        let result = UsageAttribution.attribute(quota: thinned, tokens: [])
        XCTAssertTrue(result.intervals.contains { $0.kind == .reset })
    }

    func testCompactionMergesOldTokensPerHourAndKeepsRecentOnes() {
        let old = now - 30 * 86400
        let records = [tok("codex", old + 5, "s", input: 10), tok("codex", old + 125, "s", input: 20), tok("codex", old + 4000, "s", input: 5),
                       tok("codex", now - 3600, "s", input: 7), tok("codex", now - 3540, "s", input: 8)]
        let result = UsageHistoryStore.compacted(records, now: now)
        let oldMerged = result.filter { $0.t < now - 14 * 86400 }
        XCTAssertEqual(oldMerged.count, 2)
        XCTAssertEqual(oldMerged.map { $0.inp ?? 0 }.sorted(), [5, 30])
        XCTAssertEqual(oldMerged.first { $0.inp == 30 }?.calls, 2)
        XCTAssertEqual(result.filter { $0.t >= now - 14 * 86400 }.count, 2, "recent records are untouched")
    }

    func testCompactionDropsExpiredAndEnforcesTheSizeCeiling() {
        var retention = HistoryRetention(); retention.keepDays = 60
        XCTAssertTrue(UsageHistoryStore.compacted([q("codex:primary", now - 90 * 86400, 5)], now: now, retention: retention).isEmpty)
        retention.maxBytes = 5000
        let many = (0..<400).map { tok("codex", now - Double($0) * 60, "session-\($0)") }
        let kept = UsageHistoryStore.compacted(many, now: now, retention: retention)
        XCTAssertLessThan(kept.count, many.count)
        XCTAssertLessThanOrEqual(kept.reduce(0) { $0 + (UsageHistoryStore.encode($1)?.utf8.count ?? 0) + 1 }, 5000)
        XCTAssertEqual(kept.last?.t, many.first?.t, "the newest records survive")
    }

    func testRecorderCompactsWhenTheFileIsLarge() {
        var retention = HistoryRetention(); retention.compactBytes = 2000; retention.minCompactInterval = 1000
        let old = now - 40 * 86400
        let oldRecords = (0..<80).map { tok("codex", old + Double($0) * 60, "s") }
        UsageHistoryStore.append(oldRecords, to: files)
        XCTAssertGreaterThan(UsageHistoryStore.fileSize(files), 2000)
        _ = record([obs(t: now - 5000, used: 1)], at: now - 5000, retention: retention)   // sets lastCompactAt
        let result = record([obs(t: now, used: 2)], retention: retention)
        XCTAssertTrue(result.compacted)
        XCTAssertLessThan(UsageHistoryStore.load(files).filter(\.isTokens).count, 80)
    }

    // MARK: attribution

    func testDeltaIsSplitByTokenShareAndAgent() throws {
        let t0 = now
        let quota = [q("codex:primary", t0, 10, reset: t0 + 18000), q("codex:primary", t0 + 300, 18, reset: t0 + 18000)]
        let tokens = [tok("codex", t0 + 60, "A", input: 300), tok("codex", t0 + 120, "B", input: 100), tok("claude", t0 + 120, "C", input: 9000),
                      tok("codex", t0 + 600, "D", input: 500)]
        let result = UsageAttribution.attribute(quota: quota, tokens: tokens, options: { var o = AttributionOptions(); o.weights = .raw; return o }())
        let interval = try XCTUnwrap(result.intervals.first)
        XCTAssertEqual(interval.deltaPercent, 8, accuracy: 1e-9)
        let pieces = Dictionary(uniqueKeysWithValues: interval.pieces.map { ($0.session ?? "-", $0.percent) })
        XCTAssertEqual(pieces["A"] ?? 0, 6, accuracy: 1e-9)
        XCTAssertEqual(pieces["B"] ?? 0, 2, accuracy: 1e-9)
        XCTAssertNil(pieces["C"], "claude tokens do not use a codex window")
        XCTAssertNil(pieces["D"], "after the interval")
        XCTAssertEqual(interval.unattributedPercent, 0)
        XCTAssertEqual(interval.pieces.reduce(0) { $0 + $1.percent }, interval.deltaPercent, accuracy: 1e-9)
    }

    func testDefaultWeightsDiscountCacheReads() throws {
        let t0 = now
        let quota = [q("codex:primary", t0, 0, reset: t0 + 18000), q("codex:primary", t0 + 300, 10, reset: t0 + 18000)]
        let cacheHeavy = HistoryRecord.tokenBucket(t: t0 + 60, agent: "codex", session: "cache", directory: nil, model: nil, usage: TokenBreakdown(cacheRead: 100_000), calls: 1)
        let writer = tok("codex", t0 + 120, "writer", input: 5000, output: 5000)
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [cacheHeavy, writer]).intervals.first)
        let pieces = Dictionary(uniqueKeysWithValues: interval.pieces.map { ($0.session ?? "-", $0.percent) })
        // weights: cache 100000*0.1 = 10000; writer 5000 + 25000 = 30000
        XCTAssertEqual(pieces["cache"] ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertEqual(pieces["writer"] ?? 0, 7.5, accuracy: 1e-9)
    }

    func testNoTokensMeansUnattributed() throws {
        let quota = [q("codex:primary", now, 10, reset: now + 18000), q("codex:primary", now + 120, 13, reset: now + 18000)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: []).intervals.first)
        XCTAssertEqual(interval.unattributedPercent, 3, accuracy: 1e-9)
        XCTAssertTrue(interval.pieces.isEmpty)
        let rows = UsageSummary.rows([interval], by: .session)
        XCTAssertEqual(rows.first?.group, UsageSummary.unattributedGroup)
    }

    func testGapsAreCoarseThenSkipped() {
        let quota = [q("codex:primary", now, 10, reset: now + 90000), q("codex:primary", now + 3600, 20, reset: now + 90000),
                     q("codex:primary", now + 3600 + 8 * 3600, 30, reset: now + 90000)]
        let tokens = [tok("codex", now + 600, "A"), tok("codex", now + 3600 + 4 * 3600, "A")]
        let result = UsageAttribution.attribute(quota: quota, tokens: tokens)
        XCTAssertEqual(result.intervals.count, 1)
        XCTAssertTrue(result.intervals[0].coarse, "one hour apart is coarse")
        XCTAssertEqual(result.skippedGapPercent, 10, accuracy: 1e-9, "eight hours apart is not attributed")
    }

    func testResetMidIntervalStartsAtTheOldResetTime() throws {
        let t0 = now
        let resetAt = t0 + 200
        let quota = [q("codex:primary", t0, 90, reset: resetAt), q("codex:primary", t0 + 400, 6, reset: resetAt + 18000)]
        // Tokens before the reset belong to the old window and must not take part; those after it do.
        let tokens = [tok("codex", t0 + 60, "before", input: 1000), tok("codex", t0 + 300, "after", input: 100)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens).intervals.first)
        XCTAssertEqual(interval.kind, .reset)
        XCTAssertEqual(interval.deltaPercent, 6, accuracy: 1e-9)
        XCTAssertEqual(interval.start, resetAt)
        XCTAssertEqual(interval.pieces.map { $0.session }, ["after"])
        XCTAssertFalse(interval.resetEstimated)
    }

    func testResetWithUnknownOldBoundaryIsEstimated() throws {
        let quota = [q("claude:five_hour", now, 80, reset: nil), q("claude:five_hour", now + 120, 3, reset: now + 18000)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [tok("claude", now + 60, "c")]).intervals.first)
        XCTAssertEqual(interval.kind, .reset)
        XCTAssertTrue(interval.resetEstimated)
        XCTAssertEqual(interval.deltaPercent, 3, accuracy: 1e-9)
    }

    func testCorrectionsAndAccountChangesAreIgnored() {
        let corrected = [q("codex:primary", now, 30, reset: now + 18000), q("codex:primary", now + 120, 20, reset: now + 18000)]
        let result = UsageAttribution.attribute(quota: corrected, tokens: [tok("codex", now + 60, "A")])
        XCTAssertTrue(result.intervals.isEmpty)
        XCTAssertEqual(result.discardedCorrections, 1)
        let switched = [q("codex:primary", now, 10, reset: now + 18000, acct: "a"), q("codex:primary", now + 120, 40, reset: now + 18000, acct: "b")]
        XCTAssertTrue(UsageAttribution.attribute(quota: switched, tokens: []).intervals.isEmpty)
    }

    func testWindowsAreAttributedIndependently() {
        let quota = [q("codex:primary", now, 10, reset: now + 18000), q("codex:primary", now + 120, 12, reset: now + 18000),
                     q("codex:secondary", now, 40, reset: now + 500000, dur: 10080), q("codex:secondary", now + 120, 41, reset: now + 500000, dur: 10080)]
        let result = UsageAttribution.attribute(quota: quota, tokens: [tok("codex", now + 60, "A")])
        XCTAssertEqual(result.intervals.count, 2)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: result.intervals.map { ($0.windowID, $0.deltaPercent) })["codex:secondary"] ?? 0, 1, accuracy: 1e-9)
    }

    func testModelScopedWindowsOnlyCountThatModel() throws {
        var spark = tok("codex", now + 60, "S", input: 100); spark.model = "gpt-5.3-codex-spark"
        var main = tok("codex", now + 60, "M", input: 900); main.model = "gpt-5.5"
        let quota = [q("codex_spark:primary", now, 10, reset: now + 18000), q("codex_spark:primary", now + 120, 14, reset: now + 18000)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [spark, main], options: { var o = AttributionOptions(); o.weights = .raw; return o }()).intervals.first)
        XCTAssertTrue(interval.modelScoped)
        XCTAssertEqual(interval.pieces.map(\.session), ["S"])
        XCTAssertEqual(interval.pieces.first?.percent ?? 0, 4, accuracy: 1e-9)
        let none = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [main]).intervals.first)
        XCTAssertEqual(none.unattributedPercent, 4, accuracy: 1e-9, "no session of that model: not attributable")
        let plain = try XCTUnwrap(UsageAttribution.attribute(quota: [q("codex:primary", now, 10, reset: now + 18000), q("codex:primary", now + 120, 14, reset: now + 18000)], tokens: [spark, main]).intervals.first)
        XCTAssertFalse(plain.modelScoped)
        XCTAssertEqual(plain.pieces.count, 2)
    }

    func testTagLabelIsFoundWhenOptionsComeFirst() {
        XCTAssertEqual(TagCommand.labelArgument(["--agent", "codex", "--here", "Sol review"]), "Sol review")
        XCTAssertEqual(TagCommand.labelArgument(["Sol", "--agent", "codex"]), "Sol")
        XCTAssertNil(TagCommand.labelArgument(["--agent", "codex"]))
    }

    func testDatesWithoutATimeAreLocalMidnight() throws {
        let parsed = try XCTUnwrap(HistoryCommand.parseSince("2020-06-15", now: now))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
        XCTAssertEqual(parsed, calendar.date(from: DateComponents(year: 2020, month: 6, day: 15))!.timeIntervalSince1970)
    }

    // MARK: tags

    func testTagLabelsUseTheMostSpecificTag() {
        let dirA = HistoryKeys.directory("/work/a", salt: "s")
        let tags = [HistoryTag(label: "all", start: 0), HistoryTag(label: "codex", start: 10, agent: "codex"),
                    HistoryTag(label: "codex-a", start: 5, agent: "codex", dir: dirA), HistoryTag(label: "ended", start: 20, end: 30)]
        XCTAssertEqual(HistoryTags.label(agent: "codex", dir: dirA, at: 100, in: tags), "codex-a")
        XCTAssertEqual(HistoryTags.label(agent: "codex", dir: "other", at: 100, in: tags), "codex")
        XCTAssertEqual(HistoryTags.label(agent: "claude", dir: nil, at: 100, in: tags), "all")
        XCTAssertEqual(HistoryTags.label(agent: "claude", dir: nil, at: 25, in: tags), "ended", "latest start among equals")
        XCTAssertEqual(HistoryTags.label(agent: "claude", dir: nil, at: -5, in: tags), HistoryTags.untagged)
    }

    func testTagsStartStopAndSplitTasks() throws {
        let t0 = now
        HistoryTags.start("Sol review", agent: "codex", now: t0 - 10, files: files)
        let quota = [q("codex:primary", t0, 10, reset: t0 + 18000), q("codex:primary", t0 + 300, 20, reset: t0 + 18000)]
        let tokens = [tok("codex", t0 + 60, "A", input: 100, output: 0)]
        var tags = HistoryTags.load(files)
        var interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: tokens, tags: tags).intervals.first)
        XCTAssertEqual(interval.pieces.first?.task, "Sol review")
        // Starting another label with the same scope ends the first.
        HistoryTags.start("builder", agent: "codex", now: t0 + 100, files: files)
        tags = HistoryTags.load(files)
        XCTAssertEqual(tags.filter { $0.end == nil }.map(\.label), ["builder"])
        let more = tokens + [tok("codex", t0 + 120, "A", input: 100)]
        interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: more, tags: tags).intervals.first)
        let byTask = Dictionary(uniqueKeysWithValues: UsageSummary.rows([interval], by: .task).map { ($0.group, $0.percent) })
        XCTAssertEqual(byTask["Sol review"] ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(byTask["builder"] ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(HistoryTags.stop(now: t0 + 500, files: files), 1)
        XCTAssertTrue(HistoryTags.load(files).allSatisfy { $0.end != nil })
    }

    func testTagLabelsAreCleaned() {
        XCTAssertNil(HistoryTags.cleanLabel("  \n "))
        XCTAssertEqual(HistoryTags.cleanLabel("  Sol\nreview "), "Solreview")
        XCTAssertEqual(HistoryTags.cleanLabel(String(repeating: "x", count: 200))?.count, 64)
    }

    // MARK: grouping

    func testHourGroupingSplitsAnIntervalByTime() throws {
        let hour = (now / 3600).rounded(.down) * 3600
        let start = hour + 3000, end = hour + 3000 + 1200   // 600 s in the first hour, 600 s in the next
        let quota = [q("codex:primary", start, 10, reset: end + 18000), q("codex:primary", end, 14, reset: end + 18000)]
        let interval = try XCTUnwrap(UsageAttribution.attribute(quota: quota, tokens: [tok("codex", start + 100, "A")], options: { var o = AttributionOptions(); o.coarseGap = 5000; return o }()).intervals.first)
        let rows = UsageSummary.rows([interval], by: .hour)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.percent).reduce(0, +), 4, accuracy: 1e-9)
        XCTAssertEqual(rows[0].percent, 2, accuracy: 1e-9)
        XCTAssertEqual(rows.map(\.group), [String(Int64(hour)), String(Int64(hour + 3600))])
    }

    // MARK: forecast

    func testForecastProjectsTheRecentPaceToTheReset() throws {
        let reset = now + 3 * 3600
        let samples = stride(from: 0, through: 3600, by: 300).map { q("codex:primary", now - 3600 + Double($0), 20 + Double($0) / 3600 * 20, reset: reset) }
        let f = try XCTUnwrap(UsageForecasts.forecasts(quota: samples, now: now).first)
        XCTAssertEqual(f.status, "fresh")
        XCTAssertEqual(f.usedPercent, 40, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(f.ratePerHour), 20, accuracy: 0.01)
        XCTAssertEqual(f.rateBasis, .recent)
        XCTAssertEqual(f.outlook, .exhausts)
        XCTAssertEqual(try XCTUnwrap(f.exhaustsAt), now + 3 * 3600, accuracy: 5, "40% + 20 %/h hits 100% in three hours, at the reset")
        let slow = stride(from: 0, through: 3600, by: 300).map { q("codex:primary", now - 3600 + Double($0), 10 + Double($0) / 3600 * 5, reset: reset) }
        let ok = try XCTUnwrap(UsageForecasts.forecasts(quota: slow, now: now).first)
        XCTAssertEqual(ok.outlook, .onTrack)
        XCTAssertEqual(try XCTUnwrap(ok.leftAtReset), 100 - (15 + 5 * 3), accuracy: 0.1)
        XCTAssertNil(ok.exhaustsAt)
    }

    func testForecastEvenBurnReference() throws {
        let dur = 300, reset = now + 1800   // 4.5 of 5 hours elapsed
        let f = try XCTUnwrap(UsageForecasts.forecasts(quota: [q("codex:primary", now, 30, reset: reset, dur: dur)], now: now).first)
        XCTAssertEqual(try XCTUnwrap(f.elapsedShare), 0.9, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(f.evenBurnPercent), 90, accuracy: 1e-4)
        XCTAssertEqual(try XCTUnwrap(f.aheadOfEvenBurn), -60, accuracy: 1e-4)
        XCTAssertEqual(f.rateBasis, .cycle, "one sample: the average since the window began")
        XCTAssertEqual(try XCTUnwrap(f.cycleAveragePerHour), 30 / 4.5, accuracy: 1e-6)
    }

    func testStaleAndPassedResetHaveNoForecast() throws {
        let stale = try XCTUnwrap(UsageForecasts.forecasts(quota: [q("codex:primary", now - 5 * 3600, 30, reset: now + 3600)], now: now).first)
        XCTAssertEqual(stale.status, "stale")
        XCTAssertNil(stale.projectedUsedAtReset)
        let passed = try XCTUnwrap(UsageForecasts.forecasts(quota: [q("codex:primary", now - 600, 30, reset: now - 10)], now: now).first)
        XCTAssertEqual(passed.status, "reset")
        XCTAssertNil(passed.outlook)
    }

    func testForecastUsesOnlyTheCurrentCycle() throws {
        let samples = [q("codex:primary", now - 7200, 90, reset: now - 3600), q("codex:primary", now - 3000, 5, reset: now + 15000),
                       q("codex:primary", now - 1200, 8, reset: now + 15000), q("codex:primary", now, 11, reset: now + 15000)]
        let f = try XCTUnwrap(UsageForecasts.forecasts(quota: samples, now: now).first)
        XCTAssertEqual(f.usedPercent, 11)
        XCTAssertEqual(try XCTUnwrap(f.ratePerHour), 6 / 3000 * 3600 * 1, accuracy: 3, "pace from the new cycle's samples only")
    }

    // MARK: paths

    func testHistoryFilesLiveInThePerOSStateFolder() {
        let home = URL(fileURLWithPath: "/home/user", isDirectory: true)
        let linux = Portable.stateDirectory(environment: ["XDG_STATE_HOME": "/xdg"], home: home)
        let windows = Portable.stateDirectory(environment: ["LOCALAPPDATA": "C:\\Users\\u\\AppData\\Local"], home: home)
        #if os(macOS)
        XCTAssertEqual(linux.path, "/home/user/Library/Application Support/QuotaPilot")
        #elseif os(Windows)
        XCTAssertTrue(windows.path.hasSuffix("QuotaPilot"))
        #else
        XCTAssertEqual(linux.path, "/xdg/quotapilot")
        XCTAssertEqual(Portable.stateDirectory(environment: [:], home: home).path, "/home/user/.local/state/quotapilot")
        #endif
        _ = windows
        let history = UsageHistoryFiles(directory: linux)
        XCTAssertEqual(history.records.lastPathComponent, "usage-history.jsonl")
        XCTAssertEqual(history.records.deletingLastPathComponent().path, linux.path)
        XCTAssertEqual(history.tags.deletingLastPathComponent().path, linux.path)
    }

    func testEncodedDirectoriesMatchClaudeFolderNames() {
        #if os(Windows)
        XCTAssertEqual(HistoryKeys.encodedDirectory("C:\\Work\\App"), "c--work-app")
        XCTAssertEqual(HistoryKeys.directory("C:\\Work\\App", salt: "s"), HistoryKeys.directory("c:\\work\\app", salt: "s"), "Windows paths ignore case")
        #else
        XCTAssertEqual(HistoryKeys.encodedDirectory("/Volumes/External/coding"), "-Volumes-External-coding")
        #endif
        XCTAssertEqual(HistoryKeys.directory("/Volumes/External/coding", salt: "s"), HistoryKeys.directory("-Volumes-External-coding", salt: "s"))
        XCTAssertEqual(HistoryKeys.directory("/work/a/", salt: "s"), HistoryKeys.directory("/work/a", salt: "s"))
        XCTAssertNil(HistoryKeys.directory("", salt: "s"))
        XCTAssertEqual(HistoryKeys.session(agent: "codex", raw: nil, salt: "s"), "-")
        XCTAssertNotEqual(HistoryKeys.session(agent: "codex", raw: "x", salt: "s"), HistoryKeys.session(agent: "claude", raw: "x", salt: "s"))
    }

    func testHashesUseAPerInstallSalt() throws {
        let one = files.salt()!
        XCTAssertGreaterThanOrEqual(one.count, 32)
        XCTAssertEqual(files.salt()!, one, "stable once created")
        let other = UsageHistoryFiles(directory: directory.appendingPathComponent("other", isDirectory: true))
        XCTAssertNotEqual(other.salt()!, one)
        XCTAssertNotEqual(HistoryKeys.session(agent: "codex", raw: "x", salt: one), HistoryKeys.session(agent: "codex", raw: "x", salt: other.salt()!))
        XCTAssertNotEqual(HistoryKeys.account("a", salt: one), HistoryKeys.account("a", salt: "different"))
        let attrs = try FileManager.default.attributesOfItem(atPath: files.saltFile.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        // The salt never leaves the state folder: not in the history file, not in an export.
        _ = record([obs(t: now, used: 3)], [event(t: now - 10)])
        XCTAssertFalse(try String(contentsOf: files.records).contains(one))
        let export = HistoryCommand.run(["export", "--format", "json"], files: files, now: now, environment: noEnv).stdout
        XCTAssertFalse(export.contains(one))
        XCTAssertFalse(export.contains("\"account\""), "no account identifier in an export")
    }

    // MARK: scanner session metadata

    func testScannerStampsSessionAndProjectWithoutReadingContent() throws {
        let home = directory.appendingPathComponent("home", isDirectory: true)
        let claudeFolder = home.appendingPathComponent(".claude/projects/-work-a", isDirectory: true)
        let codexFolder = home.appendingPathComponent(".codex/sessions/2026/12/01", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codexFolder, withIntermediateDirectories: true)
        let real = Date().timeIntervalSince1970
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: real - 60))
        let claudeLine = #"{"type":"assistant","timestamp":"\#(stamp)","uuid":"u1","message":{"id":"m1","model":"claude-opus-4","usage":{"input_tokens":10,"output_tokens":5}}}"# + "\n"
        try claudeLine.write(to: claudeFolder.appendingPathComponent("11111111-aaaa.jsonl"), atomically: true, encoding: .utf8)
        let meta = #"{"timestamp":"\#(stamp)","type":"session_meta","payload":{"id":"x","cwd":"/work/b","instructions":"SECRET PROMPT"}}"#
        let tokenLine = #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":20,"output_tokens":4},"total_token_usage":{"total_tokens":24}}}}"#
        try (meta + "\n" + tokenLine + "\n").write(to: codexFolder.appendingPathComponent("rollout-2026-12-01-abc.jsonl"), atomically: true, encoding: .utf8)
        let scanner = AgentLogScanner(sources: AgentLogScanner.defaultSources(home: home))
        let events = scanner.scan(windowStart: real - 3600, now: real)
        let claude = try XCTUnwrap(events.first { $0.provider == "claude" })
        XCTAssertEqual(claude.session, "11111111-aaaa")
        XCTAssertEqual(claude.project, "-work-a")
        let codex = try XCTUnwrap(events.first { $0.provider == "codex" })
        XCTAssertEqual(codex.session, "rollout-2026-12-01-abc")
        XCTAssertEqual(codex.project, "/work/b")
        XCTAssertEqual(HistoryKeys.directory(codex.project, salt: "s"), HistoryKeys.directory("/work/b", salt: "s"))
        _ = record([], events, at: real)
        XCTAssertFalse(try String(contentsOf: files.records).contains("SECRET"))
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isTokens).count, 2)
    }

    // MARK: CLI

    func seedHistory() {
        let t0 = now - 3600
        var records: [HistoryRecord] = []
        for i in 0...12 { records.append(q("codex:primary", t0 + Double(i) * 300, 10 + Double(i) * 2, reset: now + 7200, acct: "a")) }
        records.append(q("claude:five_hour", t0, 5, reset: now + 9000))
        records.append(q("claude:five_hour", now, 9, reset: now + 9000))
        for i in 0..<12 { records.append(tok("codex", t0 + Double(i) * 300 + 60, i % 3 == 0 ? "sessionB" : "sessionA", input: 1000, cwd: HistoryKeys.directory("/work/a", salt: files.salt()!))) }
        UsageHistoryStore.append(records, to: files)
        HistoryTags.start("builder", agent: "codex", now: t0 - 100, files: files)
    }

    func testHistoryJSONHasTheDocumentedSchema() throws {
        seedHistory()
        let out = HistoryCommand.run(["--json", "--by", "task", "--since", "2h"], files: files, now: now, environment: noEnv)
        XCTAssertEqual(out.code, 0, out.stderr)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])
        XCTAssertEqual(object["schema"] as? String, "quotapilot.history/1")
        XCTAssertEqual(Set(object.keys), ["schema", "generatedAt", "range", "filters", "by", "weights", "weightingUnits", "recording", "windows", "rows", "coverage", "openTags"])
        XCTAssertEqual(object["by"] as? String, "task")
        let windows = try XCTUnwrap(object["windows"] as? [[String: Any]])
        let codex = try XCTUnwrap(windows.first { $0["windowId"] as? String == "codex:primary" })
        XCTAssertEqual(Set(codex.keys), ["agent", "windowId", "name", "durationMins", "label", "observedAt", "usedPercent", "resetsAt", "status", "ratePerHour",
                                         "rateBasis", "cycleAveragePerHour", "forecast", "consumedPercent", "unattributedPercent"])
        XCTAssertEqual(codex["label"] as? String, "5h")
        XCTAssertEqual(codex["usedPercent"] as? Double, 34)
        XCTAssertEqual(codex["consumedPercent"] as? Double, 24)
        let forecast = try XCTUnwrap(codex["forecast"] as? [String: Any])
        XCTAssertEqual(Set(forecast.keys), ["projectedUsedAtReset", "leftAtReset", "exhaustsAt", "outlook", "elapsedShare", "evenBurnPercent", "aheadOfEvenBurn"])
        let rows = try XCTUnwrap(object["rows"] as? [[String: Any]])
        let row = try XCTUnwrap(rows.first { $0["windowId"] as? String == "codex:primary" })
        XCTAssertEqual(Set(row.keys), ["agent", "windowId", "label", "group", "percent", "shareOfWindow", "weight", "credits", "apiCostUSD", "weighting", "tokens", "intervals"])
        XCTAssertEqual(row["group"] as? String, "builder")
        XCTAssertEqual(row["percent"] as? Double, 24)
        XCTAssertEqual(row["shareOfWindow"] as? Double, 1)
        let coverage = try XCTUnwrap(object["coverage"] as? [String: Any])
        XCTAssertEqual(Set(coverage.keys), ["intervals", "coarseIntervals", "resetIntervals", "weightings", "skippedGapPercent", "discardedCorrections"])
        XCTAssertEqual((object["openTags"] as? [[String: Any]])?.count, 1)
    }

    func testHistoryFiltersAndGroupings() throws {
        seedHistory()
        func rows(_ args: [String]) throws -> [[String: Any]] {
            let out = HistoryCommand.run(args + ["--json"], files: files, now: now, environment: noEnv)
            XCTAssertEqual(out.code, 0, out.stderr)
            return try XCTUnwrap((JSONSerialization.jsonObject(with: Data(out.stdout.utf8)) as? [String: Any])?["rows"] as? [[String: Any]])
        }
        let bySession = try rows(["--by", "session", "--agent", "codex", "--window", "5h", "--since", "2h"])
        XCTAssertEqual(Set(bySession.compactMap { $0["group"] as? String }), ["sessionA", "sessionB"])
        XCTAssertEqual(bySession.reduce(0.0) { $0 + ($1["percent"] as? Double ?? 0) }, 24, accuracy: 0.01)
        XCTAssertTrue(bySession.allSatisfy { $0["agent"] as? String == "codex" })
        XCTAssertTrue(try rows(["--window", "wk"]).isEmpty)
        XCTAssertTrue(try rows(["--agent", "claude", "--by", "session"]).allSatisfy { ($0["agent"] as? String) == "claude" })
        XCTAssertFalse(try rows(["--by", "hour"]).isEmpty)
    }

    func testHistoryCSVHeaderAndRows() {
        seedHistory()
        let out = HistoryCommand.run(["--csv", "--by", "task", "--agent", "codex"], files: files, now: now, environment: noEnv)
        let lines = out.stdout.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "agent,window,window_label,by,group,percent,share_of_window,weight,input,cache_read,cache_write,output,reasoning,intervals,credits,api_cost_usd,weighting")
        XCTAssertTrue(lines.dropFirst().contains { $0.hasPrefix("codex,codex:primary,5h,task,builder,24") }, out.stdout)
    }

    func testExportWritesJSONAndCSVFiles() throws {
        seedHistory()
        let jsonFile = directory.appendingPathComponent("export.json").path, csvFile = directory.appendingPathComponent("export.csv").path
        XCTAssertEqual(HistoryCommand.run(["export", "--format", "json", "--out", jsonFile, "--since", "2h"], files: files, now: now, environment: noEnv).code, 0)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: jsonFile))) as? [String: Any])
        XCTAssertEqual(object["schema"] as? String, "quotapilot.history.export/1")
        XCTAssertNotNil(object["intervals"] as? [[String: Any]])
        XCTAssertFalse((object["quotaSamples"] as? [[String: Any]] ?? []).isEmpty)
        XCTAssertFalse((object["tokenBuckets"] as? [[String: Any]] ?? []).isEmpty)
        let interval = try XCTUnwrap((object["intervals"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(interval.keys), ["agent", "windowId", "label", "start", "end", "kind", "deltaPercent", "coarse", "resetEstimated", "modelScoped", "unattributedPercent", "weighting", "credits", "assumedRate", "fastTier", "pieces"])
        XCTAssertEqual(HistoryCommand.run(["export", "--format", "csv", "--out", csvFile], files: files, now: now, environment: noEnv).code, 0)
        let csv = try String(contentsOfFile: csvFile)
        XCTAssertTrue(csv.hasPrefix("start,end,agent,window,window_label,kind,delta_percent,coarse,session,directory,task,percent,weight,input,cache_read,cache_write,output,unit_weight,weighting\n"))
        XCTAssertGreaterThan(csv.split(separator: "\n").count, 2)
        let attrs = try FileManager.default.attributesOfItem(atPath: csvFile)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(HistoryCommand.run(["export"], files: files, now: now, environment: noEnv).code, 2, "export needs a format")
        XCTAssertTrue(HistoryCommand.run(["export", "--format", "csv"], files: files, now: now, environment: noEnv).stdout.hasPrefix("start,end"))
    }

    func testHistoryTextAndEmptyStates() {
        let empty = HistoryCommand.run([], files: files, now: now, environment: noEnv)
        XCTAssertEqual(empty.code, 0)
        XCTAssertTrue(empty.stdout.contains("nothing recorded yet"))
        let emptyJSON = HistoryCommand.run(["--json"], files: files, now: now, environment: noEnv)
        XCTAssertTrue(emptyJSON.stdout.contains("quotapilot.history/1"))
        seedHistory()
        let text = HistoryCommand.run(["--by", "task"], files: files, now: now, environment: noEnv).stdout
        XCTAssertTrue(text.contains("Codex 5h"), text)
        XCTAssertTrue(text.contains("builder"), text)
        XCTAssertTrue(text.contains("pace"), text)
    }

    func testHistoryRejectsBadArguments() {
        for args in [["--since", "soon"], ["--window", "fortnight"], ["--by", "color"], ["--json", "--csv"], ["--bogus"], ["frobnicate"], ["--agent"]] {
            let out = HistoryCommand.run(args, files: files, now: now, environment: noEnv)
            XCTAssertEqual(out.code, 2, args.joined(separator: " "))
            XCTAssertTrue(out.stderr.contains("usage:"))
        }
    }

    func testOnOffAndStatusCommands() {
        XCTAssertEqual(HistoryCommand.run(["off"], files: files, now: now, environment: noEnv).code, 0)
        XCTAssertFalse(files.isEnabled(environment: noEnv))
        XCTAssertTrue(HistoryCommand.run(["status"], files: files, now: now, environment: noEnv).stdout.contains("recording: off"))
        _ = HistoryCommand.run(["on"], files: files, now: now, environment: noEnv)
        XCTAssertTrue(files.isEnabled(environment: noEnv))
    }

    func testTagCommand() throws {
        let started = TagCommand.run(["Sol review", "--agent", "codex", "--here"], files: files, now: now, currentDirectory: "/work/a", environment: noEnv)
        XCTAssertEqual(started.code, 0, started.stderr)
        var tags = HistoryTags.load(files)
        XCTAssertEqual(tags.first?.label, "Sol review")
        XCTAssertEqual(tags.first?.agent, "codex")
        XCTAssertEqual(tags.first?.dir, HistoryKeys.directory("/work/a", salt: files.salt()!))
        XCTAssertTrue(TagCommand.run(["list"], files: files, now: now, environment: noEnv).stdout.contains("open   Sol review"))
        // The environment supplies the label when none is given.
        XCTAssertEqual(TagCommand.run([], files: files, now: now + 5, environment: ["QUOTAPILOT_TASK": "from env"]).code, 0)
        tags = HistoryTags.load(files)
        XCTAssertEqual(tags.last?.label, "from env")
        XCTAssertEqual(TagCommand.run(["stop"], files: files, now: now + 10, environment: noEnv).stdout, "ended 2 tags\n")
        XCTAssertEqual(TagCommand.run(["stop"], files: files, now: now + 11, environment: noEnv).stdout, "no open tag\n")
        XCTAssertEqual(TagCommand.run([], files: files, now: now, environment: noEnv).code, 2)
        let json = TagCommand.run(["list", "--json"], files: files, now: now, environment: noEnv).stdout
        XCTAssertTrue(json.contains("quotapilot.tags/1"))
    }
}
