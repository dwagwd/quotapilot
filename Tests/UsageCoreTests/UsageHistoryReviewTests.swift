import XCTest
@testable import UsageCore

/// Regression tests for the Codex Astra review of 0.9.15 (docs/REVIEW-ASTRA-2026-12-01-usage-history.md, QP-01..QP-10).
final class UsageHistoryReviewTests: XCTestCase {
    var directory: URL!
    var files: UsageHistoryFiles!
    let now: Double = 1_800_000_000
    let noEnv: [String: String] = [:]

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-history-review-" + UUID().uuidString, isDirectory: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() {
        // Tests below take file permissions away; give them back so the folder can be removed.
        for name in ["usage-history.jsonl", "usage-history-state.json"] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: directory.appendingPathComponent(name).path)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try? FileManager.default.removeItem(at: directory)
    }

    func obs(_ window: String = "codex:primary", t: Double, used: Double, reset: Double? = nil) -> HistoryQuotaObservation {
        HistoryQuotaObservation(time: t, windowID: window, name: "Codex", durationMins: 300, usedPercent: used, resetsAt: reset, account: "acct")
    }
    func event(_ provider: String = "codex", t: Double, tokens: Double = 100, session: String? = "s1", project: String? = "/work/a", key: String) -> AgentTokenEvent {
        var e = AgentTokenEvent(provider: provider, timestamp: t, usage: TokenBreakdown(input: tokens), dedupeKey: key)
        e.session = session; e.project = project
        return e
    }
    @discardableResult
    func record(_ quota: [HistoryQuotaObservation] = [], _ events: [AgentTokenEvent] = [], at: Double? = nil, retention: HistoryRetention = HistoryRetention()) -> HistoryRecordResult {
        UsageHistoryRecorder.record(quota: quota, tokenEvents: events, now: at ?? now, files: files, retention: retention, environment: noEnv)
    }
    func q(_ window: String = "codex:primary", _ t: Double, _ used: Double, reset: Double? = nil) -> HistoryRecord {
        .quota(t: t, agent: AgentRouter.agentID(windowID: window), account: "a", window: window, name: "W", durationMins: 300, used: used, resetsAt: reset)
    }
    func tok(_ t: Double, session: String = "s", cwd: String? = nil, input: Double = 100) -> HistoryRecord {
        .tokenBucket(t: t, agent: "codex", session: session, directory: cwd, model: nil, usage: TokenBreakdown(input: input), calls: 1)
    }
    var totalTokens: Double { UsageHistoryStore.load(files).filter(\.isTokens).reduce(0) { $0 + $1.tokens.total } }

    // MARK: QP-01

    #if !os(Windows)
    func testHistoryOffReportsFailureWhenTheMarkerCannotBeWritten() throws {
        try XCTSkipIf(getuid() == 0, "root ignores permissions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        let out = HistoryCommand.run(["off"], files: files, now: now, environment: noEnv)
        XCTAssertEqual(out.code, 1, "a marker that was not written is not 'off'")
        XCTAssertFalse(out.stdout.contains("is off"))
        XCTAssertTrue(files.isEnabled(environment: noEnv))
    }
    #endif

    func testHistoryOffWaitsForARecorderThatIsAlreadyPastItsCheck() {
        let started = DispatchSemaphore(value: 0), finished = expectation(description: "holder done")
        let lock = NSLock()
        var holderDone = false
        DispatchQueue.global().async {
            // Holds the history lock the way a recorder in the middle of a write does.
            _ = HistoryLock.with(self.files.lock, timeout: 5) {
                started.signal()
                Thread.sleep(forTimeInterval: 0.6)
                lock.lock(); holderDone = true; lock.unlock()
            }
            finished.fulfill()
        }
        started.wait()
        XCTAssertTrue(files.setEnabled(false))
        lock.lock(); let done = holderDone; lock.unlock()
        XCTAssertTrue(done, "off returned only after the writer in progress finished")
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(record([obs(t: now + 1, used: 2)], at: now + 1).skipped, "disabled")
        XCTAssertEqual(UsageHistoryStore.load(files).count, 0, "nothing is written once off has returned")
    }

    func testRecorderRechecksTheSwitchAfterTakingTheLock() {
        // Off is switched while the recorder waits for the lock: the recorder must see it.
        let released = DispatchSemaphore(value: 0), holding = DispatchSemaphore(value: 0)
        var result = HistoryRecordResult()
        DispatchQueue.global().async {
            _ = HistoryLock.with(self.files.lock, timeout: 5) { holding.signal(); released.wait() }
        }
        holding.wait()
        let done = expectation(description: "recorder")
        DispatchQueue.global().async {
            result = UsageHistoryRecorder.record(quota: [self.obs(t: self.now, used: 1)], tokenEvents: [], now: self.now, files: self.files, environment: self.noEnv)
            done.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.2)   // the recorder passed the first check and now waits for the lock
        FileManager.default.createFile(atPath: files.disabledMarker.path, contents: Data())
        released.signal()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(result.skipped, "disabled")
        XCTAssertEqual(UsageHistoryStore.load(files).count, 0)
    }

    func testHistoryOffIsNotReportedWhenAnOnRemovedTheMarkerWhileItWaited() {
        let started = DispatchSemaphore(value: 0), finished = expectation(description: "off returned")
        var reported: Bool?
        DispatchQueue.global().async {
            _ = HistoryLock.with(self.files.lock, timeout: 5) { started.signal(); Thread.sleep(forTimeInterval: 0.8) }
        }
        started.wait()
        DispatchQueue.global().async { reported = self.files.setEnabled(false); finished.fulfill() }
        Thread.sleep(forTimeInterval: 0.3)
        files.setEnabled(true)   // runs while off waits for the lock
        wait(for: [finished], timeout: 6)
        XCTAssertEqual(reported, false, "recording is on, so off must not say it is off")
        XCTAssertTrue(files.isEnabled(environment: noEnv))
    }

    // MARK: QP-02

    #if !os(Windows)
    func testAppendFailureIsReplayedOnceAndNeverLostOrDoubled() throws {
        try XCTSkipIf(getuid() == 0, "root ignores permissions (the Linux CI container runs as root)")
        record([obs(t: now - 100, used: 5)], [event(t: now - 90, key: "a")], at: now - 90)
        XCTAssertEqual(totalTokens, 100)
        // The history file becomes unwritable: the append fails after the state advanced.
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: files.records.path)
        let failed = record([obs(t: now - 50, used: 6)], [event(t: now - 40, key: "b")], at: now - 40)
        XCTAssertEqual(failed.skipped, "append-failed")
        XCTAssertEqual(failed.tokenRecords, 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: files.records.path)
        // The same events again (the logs are scanned again): the failed batch is completed, not skipped and not doubled.
        record([obs(t: now - 50, used: 6)], [event(t: now - 40, key: "b")], at: now - 30)
        record([obs(t: now - 50, used: 6)], [event(t: now - 40, key: "b")], at: now - 20)
        XCTAssertEqual(totalTokens, 200, "exactly once each")
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isQuota).count, 2)
    }

    func testTwoIdenticalBatchesInOneMinuteAreToldApartWhenTheSecondAppendFails() throws {
        try XCTSkipIf(getuid() == 0, "root ignores permissions (the Linux CI container runs as root)")
        // Same minute, same session, same numbers, different calls: the replay must not take the first batch for the second.
        record([], [event(t: now - 50, tokens: 100, key: "a")], at: now - 40)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: files.records.path)
        XCTAssertEqual(record([], [event(t: now - 45, tokens: 100, key: "b")], at: now - 35).skipped, "append-failed")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: files.records.path)
        record([], [], at: now - 30)
        XCTAssertEqual(totalTokens, 200, "the second batch is appended, not mistaken for the first")
        record([], [], at: now - 20)
        XCTAssertEqual(totalTokens, 200)
    }
    #endif

    func testStateWriteFailureAppendsNothingAndLaterRetryRecordsOnce() throws {
        record([], [event(t: now - 90, key: "a")], at: now - 90)
        // The state's temporary file name is taken by a directory: the state cannot be saved.
        let blocker = directory.appendingPathComponent("usage-history-state.json.tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: true)
        let failed = record([], [event(t: now - 40, key: "b")], at: now - 40)
        XCTAssertEqual(failed.skipped, "state-write-failed")
        XCTAssertEqual(totalTokens, 100, "nothing was appended without a saved state")
        try FileManager.default.removeItem(at: blocker)
        record([], [event(t: now - 40, key: "b")], at: now - 30)
        record([], [event(t: now - 40, key: "b")], at: now - 20)
        XCTAssertEqual(totalTokens, 200)
    }

    func testAFailedFinalStateSaveDoesNotCompactAwayTheBatchIds() throws {
        var retention = HistoryRetention(); retention.compactBytes = 1; retention.minCompactInterval = 0
        record([], [event(t: now - 5000, key: "seed")], at: now - 4990, retention: retention)
        XCTAssertEqual(totalTokens, 100)
        // Second run: the pending save (1) works, the append works, the final save (2) fails, and a compaction would be due.
        UsageHistoryRecorder.failStateSaveNumber = 2
        defer { UsageHistoryRecorder.failStateSaveNumber = nil }
        let later = now + 90_000
        let result = record([], [event(t: later - 30, tokens: 7, key: "next")], at: later, retention: retention)
        UsageHistoryRecorder.failStateSaveNumber = nil
        XCTAssertEqual(result.skipped, "state-write-failed")
        XCTAssertFalse(result.compacted, "no compaction while the saved state still points at the batch")
        let batch = try XCTUnwrap(UsageHistoryStore.load(files).first { $0.inp == 7 })
        XCTAssertNotNil(batch.bid, "the batch id is still in the file")
        // The next run recognises the batch as written, does not append it again, and may compact.
        record([], [], at: later + 1, retention: retention)
        XCTAssertEqual(totalTokens, 107)
    }

    func testInterruptedAppendIsCompletedWithoutDuplicatingRecordsAlreadyWritten() throws {
        // A run that saved its pending batch and wrote only part of it before it died.
        record([], [event(t: now - 200, key: "a")], at: now - 200)
        var state = try JSONDecoder().decode(UsageHistoryState.self, from: Data(contentsOf: files.state))
        let first = HistoryRecord.tokenBucket(t: now - 180, agent: "codex", session: "x", directory: nil, model: nil, usage: TokenBreakdown(input: 7), calls: 1)
        let second = HistoryRecord.tokenBucket(t: now - 120, agent: "codex", session: "x", directory: nil, model: nil, usage: TokenBreakdown(input: 9), calls: 1)
        state.pending = .init(records: [first, second])
        XCTAssertTrue(state.save(files))
        XCTAssertTrue(UsageHistoryStore.append([first], to: files))
        record([], [], at: now)
        XCTAssertEqual(totalTokens, 100 + 7 + 9)
        record([], [], at: now + 1)
        XCTAssertEqual(totalTokens, 116, "replayed once")
        let after = try JSONDecoder().decode(UsageHistoryState.self, from: Data(contentsOf: files.state))
        XCTAssertNil(after.pending)
    }

    func testUnreadableStateIsRebuiltFromTheHistoryNotFromNothing() throws {
        record([obs(t: now - 100, used: 5)], [event(t: now - 90, key: "a")], at: now - 90)
        try "{ not json".write(to: files.state, atomically: true, encoding: .utf8)
        let again = record([obs(t: now - 100, used: 5)], [event(t: now - 90, key: "a"), event(t: now - 80, key: "new")], at: now - 20)
        XCTAssertNil(again.skipped)
        XCTAssertEqual(totalTokens, 100, "the first event is not booked a second time; an event inside the rebuilt floor is dropped rather than doubled")
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isQuota).count, 1)
    }

    // MARK: QP-03

    #if !os(Windows)
    func testCompactionNeverReplacesAnUnreadableHistoryWithAnEmptyFile() throws {
        try XCTSkipIf(getuid() == 0, "root ignores permissions (the Linux CI container runs as root)")
        var retention = HistoryRetention(); retention.maxBytes = 3000; retention.compactBytes = 1000
        let records = (0..<80).map { tok(now - 3600 + Double($0) * 10, session: "s\($0)") }
        XCTAssertTrue(UsageHistoryStore.append(records, to: files))
        let before = try Data(contentsOf: files.records)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: files.records.path)
        XCTAssertFalse(UsageHistoryStore.compactFile(files, now: now, retention: retention, tags: []))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: files.records.path)
        XCTAssertEqual(try Data(contentsOf: files.records), before, "byte for byte as it was")
    }
    #endif

    func testAnOversizedLineIsSkippedWithoutBeingHeldAndTheRestIsRead() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let good = UsageHistoryStore.encode(q("codex:primary", now, 5))!
        var data = Data((good + "\n").utf8)
        data.append(Data(repeating: 0x41, count: UsageHistoryStore.maxLineBytes * 3))   // one huge line, no newline for a while
        data.append(Data(("\n" + good + "\n").utf8))
        try data.write(to: files.records)
        XCTAssertEqual(UsageHistoryStore.readAll(files)?.count, 2)
    }

    func testAHugeFileIsReadFromItsTailOnly() throws {
        let records = (0..<200).map { tok(now - 86400 + Double($0), session: "s\($0)") }
        XCTAssertTrue(UsageHistoryStore.append(records, to: files))
        let read = try XCTUnwrap(UsageHistoryStore.readAll(files, maxReadBytes: 4000))
        XCTAssertLessThan(read.count, 200)
        XCTAssertGreaterThan(read.count, 5)
        XCTAssertEqual(read.last?.sess, "s199", "the newest records are the ones kept")
    }

    // MARK: QP-04

    func testAnOlderBuildsLockDirectoryIsNotRemovedWhileItCouldBeLive() throws {
        try FileManager.default.createDirectory(at: files.lock, withIntermediateDirectories: true)
        XCTAssertFalse(HistoryLock.legacyLockMayBeRemoved(files.lock, now: Date(), windows: true), "a fresh directory may have a live owner")
        XCTAssertTrue(HistoryLock.legacyLockMayBeRemoved(files.lock, now: Date().addingTimeInterval(3600), windows: true), "an hour old: its owner is gone")
        XCTAssertTrue(HistoryLock.legacyLockMayBeRemoved(files.lock, now: Date(), windows: false), "only a dev build made one elsewhere")
        #if os(Windows)
        XCTAssertNil(HistoryLock.with(files.lock, timeout: 0.3) { 1 }, "the new lock does not run beside an old holder")
        #endif
    }

    func testLockHeldFarLongerThanAnyStalenessLimitIsNeverTakenOver() {
        let result = HistoryLock.with(files.lock, timeout: 1) { () -> Bool in
            Thread.sleep(forTimeInterval: 1.5)
            try? FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-86400)], ofItemAtPath: files.lock.path)
            return HistoryLock.with(files.lock, timeout: 0.3) { true } == nil
        }
        XCTAssertEqual(result, true, "the owner is alive, so nobody enters")
        XCTAssertEqual(HistoryLock.with(files.lock, timeout: 0.3) { 1 }, 1, "released when the owner is done")
    }

    // MARK: QP-05

    func testAQuietAgentsOldEventIsNotCountedTwice() {
        let old = event(t: now - 48 * 3600, tokens: 500, key: "old")
        record([], [old], at: now - 48 * 3600 + 60)
        let first = totalTokens
        XCTAssertEqual(first, 500)
        // A busy agent works for two days; the quiet one never reports again, and its old log is scanned over and over.
        for step in 1...3 {
            let later = now - 24 * 3600 + Double(step) * 3600
            record([], [event("claude", t: later - 5, key: "c\(step)")], at: later)
            record([], [old], at: later + 1)
        }
        XCTAssertEqual(UsageHistoryStore.load(files).filter { $0.isTokens && $0.agent == "codex" }.reduce(0) { $0 + $1.tokens.total }, 500)
        record([], [old], at: now)
        XCTAssertEqual(UsageHistoryStore.load(files).filter { $0.isTokens && $0.agent == "codex" }.reduce(0) { $0 + $1.tokens.total }, 500)
    }

    // MARK: QP-06

    func testCompactionKeepsTaskAndQuotaIntervalOfMergedTokens() {
        let hour = ((now - 30 * 86400) / 3600).rounded(.down) * 3600
        let session = "sess"
        let dirHash = "dir"
        // Same session, same hour: task A at :05, task B at :45; the quota rises at :20 and again at :50.
        let tokens = [tok(hour + 300, session: session, cwd: dirHash), tok(hour + 2700, session: session, cwd: dirHash)]
        let quota = [q("codex:primary", hour, 0, reset: hour + 18000), q("codex:primary", hour + 1200, 10, reset: hour + 18000),
                     q("codex:primary", hour + 3000, 30, reset: hour + 18000), q("codex:primary", hour + 3600, 30, reset: hour + 18000)]
        let tags = [HistoryTag(label: "A", start: hour, end: hour + 1800, agent: "codex", dir: dirHash),
                    HistoryTag(label: "B", start: hour + 1800, end: nil, agent: "codex", dir: dirHash)]
        func byTask(_ records: [HistoryRecord]) -> [String: Double] {
            let result = UsageAttribution.attribute(quota: records.filter(\.isQuota), tokens: records.filter(\.isTokens), tags: tags)
            return Dictionary(UsageSummary.rows(result.intervals, by: .task).map { ($0.group, $0.percent) }, uniquingKeysWith: +)
        }
        let before = byTask(quota + tokens)
        // Default retention (recheck): thinning must not change the answer either; the :20 sample has tokens on both sides, so it stays.
        let compact = UsageHistoryStore.compacted(quota + tokens, now: now, tags: tags)
        XCTAssertTrue(compact.contains { $0.isQuota && $0.t == hour + 1200 })
        XCTAssertEqual(compact.filter(\.isTokens).count, 2, "buckets of different tasks and quota steps stay apart")
        let after = byTask(compact)
        XCTAssertEqual(Set(after.keys), Set(before.keys))
        for (task, percent) in before { XCTAssertEqual(after[task] ?? -1, percent, accuracy: 1e-9, task) }
    }

    func testThinningStillDropsQuotaSamplesThatNoTokenDependsOn() {
        let hour = ((now - 30 * 86400) / 3600).rounded(.down) * 3600
        let quota = (0..<6).map { q("codex:primary", hour + Double($0) * 300, Double($0), reset: hour + 18000) }
        let thinned = UsageHistoryStore.compacted(quota, now: now).filter(\.isQuota)
        XCTAssertLessThan(thinned.count, quota.count)
        XCTAssertEqual(thinned.first?.t, hour); XCTAssertEqual(thinned.last?.t, hour + 1500)
    }

    func testCompactionStillMergesBucketsOfTheSameTaskAndInterval() {
        let hour = ((now - 30 * 86400) / 3600).rounded(.down) * 3600
        let records = (0..<10).map { tok(hour + Double($0) * 60, session: "s") }
        XCTAssertEqual(UsageHistoryStore.compacted(records, now: now).filter(\.isTokens).count, 1)
    }

    // MARK: QP-07

    func testTagRunEndsOnlyItsOwnTag() throws {
        let one = HistoryTags.start("review", agent: nil, dir: "dirA", now: now, files: files)
        let two = HistoryTags.start("review", agent: nil, dir: "dirB", now: now + 1, files: files)
        XCTAssertNotNil(one); XCTAssertNotNil(two)
        XCTAssertEqual(HistoryTags.stop(id: try XCTUnwrap(one).id, now: now + 60, files: files), 1)
        let tags = HistoryTags.load(files)
        XCTAssertNotNil(tags.first { $0.dir == "dirA" }?.end)
        XCTAssertNil(tags.first { $0.dir == "dirB" }?.end, "the other job's tag is still open")
        XCTAssertEqual(HistoryTags.label(agent: "codex", dir: "dirB", at: now + 120, in: tags), "review")
        XCTAssertEqual(HistoryTags.stop(id: try XCTUnwrap(one).id, now: now + 90, files: files), 0, "ending it twice does nothing")
    }

    func testTagCommandReportsTheStartedTagID() {
        let out = TagCommand.run(["review", "--agent", "codex"], files: files, now: now)
        XCTAssertNotNil(out.tagID)
        XCTAssertEqual(HistoryTags.load(files).first?.id, out.tagID)
    }

    // MARK: QP-08

    func testDamagedSaltStopsRecordingAndTaggingByDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "short".write(to: files.saltFile, atomically: true, encoding: .utf8)
        XCTAssertEqual(record([obs(t: now, used: 1)], [event(t: now - 5, key: "k")]).skipped, "salt-unavailable")
        XCTAssertEqual(record([obs(t: now + 1, used: 2)], at: now + 1).skipped, "salt-unavailable")
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.records.path), "no record with a throwaway identifier")
        let tag = TagCommand.run(["review", "--here"], files: files, now: now, currentDirectory: "/work/a")
        XCTAssertEqual(tag.code, 1)
        XCTAssertTrue(tag.stderr.contains("salt"))
        XCTAssertTrue(HistoryTags.load(files).isEmpty, "no tag with a mismatching directory hash")
        XCTAssertEqual(try String(contentsOf: files.saltFile), "short", "the file is left alone")
    }

    // MARK: QP-09

    func testStateFileHoldsNoRawSessionIdsOrDedupeKeys() throws {
        let raw = "grok|SECRET-SESSION-ID-123|0|2026-12-01T10:00:00Z"
        let grok = event("grok", t: now - 30, session: "SECRET-SESSION-ID-123", key: raw)
        XCTAssertEqual(record([], [grok]).tokenRecords, 1)
        XCTAssertEqual(record([], [grok], at: now + 1).tokenRecords, 0, "still counted once")
        XCTAssertEqual(totalTokens, 100)
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for url in urls where !url.lastPathComponent.hasSuffix(".lock") {
            let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
            XCTAssertFalse(text.contains("SECRET-SESSION-ID-123"), url.lastPathComponent)
        }
    }

    func testRawKeysFromAnOlderStateAreMigratedWithoutDoubleCounting() throws {
        let raw = "grok|SECRET-SESSION-ID-123|0|2026-12-01T10:00:00Z"
        let grok = event("grok", t: now - 30, session: "SECRET-SESSION-ID-123", key: raw)
        record([], [grok])
        // Put the state back the way 0.9.15 wrote it: version 1, the raw key.
        var state = try JSONDecoder().decode(UsageHistoryState.self, from: Data(contentsOf: files.state))
        var legacy = CountedCalls()
        _ = legacy.uncounted(grok)
        state.counted = legacy; state.owner = [:]; state.v = 1
        XCTAssertTrue(state.save(files))
        XCTAssertTrue(String(decoding: try Data(contentsOf: files.state), as: UTF8.self).contains("SECRET-SESSION-ID-123"))
        XCTAssertEqual(record([], [grok], at: now + 1).tokenRecords, 0, "the migrated key still recognises the call")
        XCTAssertEqual(totalTokens, 100)
        XCTAssertFalse(String(decoding: try Data(contentsOf: files.state), as: UTF8.self).contains("SECRET-SESSION-ID-123"))
    }

    func testTwoSamplesFromTheLastFiveMinutesAreNotARecentHour() {
        let reset = now + 3600
        let quota = [q("codex:primary", now - 300, 20, reset: reset), q("codex:primary", now, 30, reset: reset)]
        XCTAssertNotEqual(UsageForecasts.forecasts(quota: quota, now: now + 30).first?.rateBasis, .recent)
    }

    // MARK: QP-10

    func testTwoReadingsTwelveHoursApartAreNotARecentRate() {
        let reset = now + 3600
        let quota = [q("codex:primary", now - 12 * 3600, 20, reset: reset), q("codex:primary", now, 80, reset: reset)]
        let forecast = UsageForecasts.forecasts(quota: quota, now: now + 30).first
        XCTAssertNotNil(forecast)
        XCTAssertNotEqual(forecast?.rateBasis, .recent)
    }

    func testFiveMinuteSamplingStillGivesARecentRate() {
        let reset = now + 3600
        let quota = (0...12).map { q("codex:primary", now - Double(12 - $0) * 300, 20 + Double($0), reset: reset) }
        let forecast = UsageForecasts.forecasts(quota: quota, now: now + 30).first
        XCTAssertEqual(forecast?.rateBasis, .recent)
        XCTAssertEqual(try XCTUnwrap(forecast?.ratePerHour), 12, accuracy: 0.5)
    }

    func testASingleGapInsideTheLastHourIsNotARecentRate() {
        let reset = now + 3600
        let quota = [q("codex:primary", now - 3500, 10, reset: reset), q("codex:primary", now - 3200, 11, reset: reset),
                     q("codex:primary", now - 60, 50, reset: reset), q("codex:primary", now, 51, reset: reset)]
        XCTAssertNotEqual(UsageForecasts.forecasts(quota: quota, now: now + 30).first?.rateBasis, .recent)
    }
}
