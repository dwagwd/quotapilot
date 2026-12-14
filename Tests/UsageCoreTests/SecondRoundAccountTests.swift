import XCTest
@testable import UsageCore

/// Fix round 2 (docs/RECHECK-2026-12-14-astra-0.10.0.md): equal-timestamp ambiguity, stamps contradicted by later readings, provider-wide
/// account transitions, the budget cache lock, the macOS invalidation rule.
extension AccountIsolationTests {
    func testReadingsSharingABoundaryTimestampWithConflictingAccountsMakeTheBucketNobodys() throws {
        let start = (now / 300).rounded(.down) * 300 - 3600
        // Two windows read at the same instant before the bucket naming different accounts.
        seed([q("codex:primary", start - 60, 3, reset: now + 3000, dur: 300, acct: a), q("codex:secondary", start - 60, 3, reset: now + 9000, dur: 10080, acct: b),
              q("codex:primary", start + 400, 4, reset: now + 3000, dur: 300, acct: a), tok(start, model: "gpt-6-luna")])
        let timeline = CodexAccountTimeline(quota: UsageHistoryStore.load(files).filter(\.isQuota))
        XCTAssertNil(timeline.legacyOwner(bucketStart: start), "the readings just before the bucket disagree")
        // Conflicting accounts sharing the confirming timestamp after the bucket.
        resetDirectory()
        seed([q("codex:primary", start - 60, 3, reset: now + 3000, dur: 300, acct: a), q("codex:primary", start + 400, 4, reset: now + 3000, dur: 300, acct: a),
              q("codex:secondary", start + 400, 4, reset: now + 9000, dur: 10080, acct: b), tok(start, model: "gpt-6-luna")])
        let after = CodexAccountTimeline(quota: UsageHistoryStore.load(files).filter(\.isQuota))
        XCTAssertNil(after.legacyOwner(bucketStart: start), "the confirming readings disagree")
        // Agreement at both ends still owns it.
        resetDirectory()
        seed([q("codex:primary", start - 60, 3, reset: now + 3000, dur: 300, acct: a), q("codex:secondary", start - 60, 3, reset: now + 9000, dur: 10080, acct: a),
              q("codex:primary", start + 400, 4, reset: now + 3000, dur: 300, acct: a), q("codex:secondary", start + 400, 4, reset: now + 9000, dur: 10080, acct: a)])
        XCTAssertEqual(CodexAccountTimeline(quota: UsageHistoryStore.load(files).filter(\.isQuota)).legacyOwner(bucketStart: start), a)
    }

    func testAStampContradictedByAReadingInsideTheBucketIsNotTrusted() throws {
        let start = (now / 300).rounded(.down) * 300 - 3600
        let bucket = tok(start, model: "gpt-6-luna", acct: a)
        let agrees = CodexAccountTimeline(quota: [q("codex:primary", start + 20, 4, reset: now + 3000, dur: 300, acct: a)])
        XCTAssertTrue(agrees.owns(bucket, account: a))
        let contradicts = CodexAccountTimeline(quota: [q("codex:primary", start + 20, 4, reset: now + 3000, dur: 300, acct: a), q("codex:primary", start + 40, 4, reset: now + 3000, dur: 300, acct: b)])
        XCTAssertFalse(contradicts.owns(bucket, account: a), "B was read inside the bucket after the stamp")
        XCTAssertFalse(contradicts.owns(bucket, account: b))
    }

    func testAReturningAccountsTransitionIsRecordedEvenWhenItsWindowIsUnchangedWithinTheHeartbeat() throws {
        let now = self.now
        let obs = { (t: Double, account: String) in HistoryQuotaObservation(time: t, windowID: "codex:primary", name: "W", durationMins: 300, usedPercent: 5, resetsAt: now + 3000, account: account) }
        UsageHistoryRecorder.record(quota: [obs(now - 300, "A")], tokenEvents: [], now: now - 290, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [obs(now - 240, "B")], tokenEvents: [], now: now - 230, files: files, environment: [:])
        // A returns with exactly its old reading, inside the heartbeat of the window's last (B's) sample and A's earlier one.
        UsageHistoryRecorder.record(quota: [obs(now - 200, "A")], tokenEvents: [], now: now - 190, files: files, environment: [:])
        let samples = UsageHistoryStore.load(files).filter(\.isQuota)
        XCTAssertEqual(samples.count, 3)
        XCTAssertEqual(CodexAccountTimeline(quota: samples).latestAccount?.account, HistoryKeys.account("A", salt: files.salt() ?? ""))
    }

    func testAnUnchangedConfirmationOfAIsKeptWhenADifferentWindowOfBAppearsAtTheSameTime() throws {
        let now = self.now
        let obs = { (t: Double, window: String, used: Double, account: String) in
            HistoryQuotaObservation(time: t, windowID: window, name: "W", durationMins: window == "codex:primary" ? 300 : 10080, usedPercent: used, resetsAt: now + 3000, account: account)
        }
        UsageHistoryRecorder.record(quota: [obs(now - 600, "codex:primary", 5, "A")], tokenEvents: [], now: now - 590, files: files, environment: [:])
        // A repeats the very reading within the heartbeat: no sample is appended, only the confirmation time moves.
        UsageHistoryRecorder.record(quota: [obs(now - 300, "codex:primary", 5, "A")], tokenEvents: [], now: now - 290, files: files, environment: [:])
        XCTAssertEqual(UsageHistoryStore.load(files).filter(\.isQuota).count, 1)
        // B reports another window at that same timestamp.
        UsageHistoryRecorder.record(quota: [obs(now - 300, "codex:secondary", 9, "B")], tokenEvents: [], now: now - 280, files: files, environment: [:])
        let samples = UsageHistoryStore.load(files).filter(\.isQuota)
        let timeline = CodexAccountTimeline(quota: samples)
        XCTAssertEqual(samples.filter { $0.t == now - 300 }.count, 2, "A's confirmation and B's switch are both persisted at that time")
        XCTAssertNil(timeline.latestAccount, "two accounts at the newest time: ambiguous")
        let span = tok(((now - 330) / 300).rounded(.down) * 300, model: "gpt-6-luna", acct: nil)
        let b = HistoryKeys.account("B", salt: files.salt() ?? "")
        XCTAssertFalse(timeline.owns(span, account: b), "tokens in that span are not attributed to B")
    }

    func testNothingIsStampedWithoutALaterReadingOfTheSameAccount() throws {
        let now = self.now
        let event = { (t: Double, key: String) -> AgentTokenEvent in
            var e = AgentTokenEvent(provider: "codex", timestamp: t, usage: TokenBreakdown(input: 1000), dedupeKey: key, model: "gpt-6-luna"); e.session = "s"; return e
        }
        let obs = { (t: Double, account: String) in HistoryQuotaObservation(time: t, windowID: "codex:primary", name: "W", durationMins: 300, usedPercent: 5, resetsAt: now + 3000, account: account) }
        // A was confirmed at now-1000; the person switched to B at some point before the scanner saw an event at now-500; B is not read until later.
        UsageHistoryRecorder.record(quota: [obs(now - 1000, "A")], tokenEvents: [], tokenAccount: "A", now: now - 990, files: files, environment: [:])
        UsageHistoryRecorder.record(quota: [], tokenEvents: [event(now - 500, "k1")], tokenAccount: "A", now: now - 400, files: files, environment: [:])
        XCTAssertTrue(UsageHistoryStore.load(files).filter(\.isTokens).allSatisfy { $0.acct == nil }, "A's last reading is older than the event")
    }

    func testTheBudgetCacheLockNeverDeletesADirectoryAtItsPath() throws {
        let lock = BudgetReport.cacheLock(files)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
        let keep = lock.appendingPathComponent("unrelated.txt")
        try Data("mine".utf8).write(to: keep)
        seed(calibrated(acct: a, from: now - 86400) + [q("codex:primary", now - 60, 5, reset: now + 3000, dur: 300, acct: a)])
        _ = block("account-A", cache: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "ordinary cache publication must not remove a directory")
        XCTAssertNil(HistoryLock.with(lock, timeout: 0.2, legacyDirectory: false) { 1 })
    }

    func testADirectoryAppearingAtTheCacheLockPathAtAnyMomentIsNeverRemoved() throws {
        let lock = BudgetReport.cacheLock(files)
        let keep = lock.appendingPathComponent("unrelated.txt")
        // The directory appears after every earlier check has passed, the moment the old code would have gone on to remove it.
        let result: Int? = HistoryLock.with(lock, timeout: 0.2, legacyDirectory: false, beforeAcquire: {
            try? FileManager.default.createDirectory(at: lock, withIntermediateDirectories: true)
            try? Data("mine".utf8).write(to: keep)
        }) { 1 }
        XCTAssertNil(result, "the lock is not taken")
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path), "and nothing at its path was removed")
    }

    func testCacheAgreementUsesEffectiveExhaustionAndNeedsEveryLiveWindow() throws {
        seedReachedWindow(limit: false)
        let first = block("account-A", cache: false)
        let window = try XCTUnwrap(windows(first).first)
        // A block that reconciliation made "reached" while the used share stayed below 100 agrees with a poll that says reached, flag or not.
        var reached = first
        var w = window; w["limitReached"] = true
        reached["windows"] = [w]
        XCTAssertTrue(BudgetReport.liveAgrees(reached, [LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: window["resetsAt"] as? Double, limitReached: true)]))
        // A live reading at 100 percent without the flag and a stored window at 100 percent with the flag are the same thing.
        var full = window; full["usedPercent"] = 100.0; full["limitReached"] = true
        var fullBlock = first; fullBlock["windows"] = [full]
        XCTAssertTrue(BudgetReport.liveAgrees(fullBlock, [LiveWindowReading(id: "codex:primary", usedPercent: 100, resetsAt: window["resetsAt"] as? Double, limitReached: false)]))
        // And the other way round: stored at 100 without the flag, the poll says the flag.
        var silent = window; silent["usedPercent"] = 100.0; silent["limitReached"] = false
        var silentBlock = first; silentBlock["windows"] = [silent]
        XCTAssertTrue(BudgetReport.liveAgrees(silentBlock, [LiveWindowReading(id: "codex:primary", usedPercent: 99, resetsAt: window["resetsAt"] as? Double, limitReached: true)]))
        // A live budget window the entry lacks: not served.
        var empty = first; empty["windows"] = [] as [[String: Any]]
        XCTAssertFalse(BudgetReport.liveAgrees(empty, [LiveWindowReading(id: "codex:primary", usedPercent: 10, resetsAt: now + 3000, limitReached: false)]))
        XCTAssertFalse(BudgetReport.liveAgrees(first, [LiveWindowReading(id: "codex:secondary", usedPercent: 10, resetsAt: now + 9000, limitReached: false)]))
        // A window that is not a budget window never blocks the cache.
        XCTAssertTrue(BudgetReport.liveAgrees(first, [LiveWindowReading(id: "claude:five_hour:primary", usedPercent: 10, resetsAt: nil, limitReached: false)]))
    }

    func testAResultStrippedByReconciliationIsNotCached() throws {
        seedReachedWindow(limit: false)
        // The poll says the window is on another cycle than the record: reconciliation leaves it out.
        let otherCycle = LiveWindowReading(id: "codex:primary", usedPercent: 3, resetsAt: now + 18000, limitReached: false)
        let stripped = block("account-A", cache: true, live: [otherCycle])
        XCTAssertTrue(windows(stripped).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BudgetReport.cacheFile(files).path), "a stripped result is never cached")
        // The next call, without that poll, computes from the history and shows the window.
        XCTAssertFalse(windows(block("account-A", cache: true)).isEmpty)
    }

    func testAvailabilityChangesThatInvalidateTheMacBlock() {
        let open = [LiveWindowReading(id: "codex:primary", usedPercent: 40, resetsAt: now + 3000, limitReached: false)]
        let reached = [LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: now + 3000, limitReached: true)]
        let ranOut = [LiveWindowReading(id: "codex:primary", usedPercent: 100, resetsAt: now + 3000, limitReached: false)]
        let reset = [LiveWindowReading(id: "codex:primary", usedPercent: 2, resetsAt: now + 18000, limitReached: false)]
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: open, current: reached))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: open, current: ranOut))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: reached, current: open))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: open, current: reset))
        XCTAssertFalse(BudgetLiveState.changesAvailability(previous: open, current: [LiveWindowReading(id: "codex:primary", usedPercent: 41, resetsAt: now + 3010, limitReached: false)]))
        XCTAssertFalse(BudgetLiveState.changesAvailability(previous: [], current: reached))
        let state = BudgetLiveState(); state.setAccount("x")
        let job = state.begin(now: now)
        XCTAssertNotNil(job)
        state.invalidate()
        XCTAssertFalse(state.finish(account: "x", generation: job!.generation, block: nil), "a running computation is obsolete")
        XCTAssertNotNil(state.begin(now: now + 1), "the minimum interval does not hold an invalidated state back")
    }

    func testInvalidationComparesWithTheDisplayedBlock() throws {
        seedReachedWindow(limit: false)
        let shown = try XCTUnwrap(BudgetReport.checkedBlock(block("account-A"), now: now))
        let reset = try XCTUnwrap(shown.windows.first { $0.id == "codex:primary" }?.resetsAt)
        let same = LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: reset, limitReached: false)
        XCTAssertFalse(BudgetLiveState.changesAvailability(previous: [same], current: [same], displayed: shown), "nothing changed")
        // A window the block does not show appears.
        let weekly = LiveWindowReading(id: "codex:secondary", usedPercent: 10, resetsAt: now + 9000, limitReached: false)
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [same], current: [same, weekly], displayed: shown), "new window")
        // A shown window vanishes from the poll, even when it was never in the previous poll.
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [], current: [], displayed: shown), "vanished window")
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [same], current: [], displayed: nil), "vanished window, nothing displayed")
        // A reset without a timestamp, on either side of the comparison.
        let noReset = LiveWindowReading(id: "codex:primary", usedPercent: 2, resetsAt: nil, limitReached: false)
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [same], current: [noReset], displayed: shown))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [noReset], current: [same], displayed: nil))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [], current: [noReset], displayed: shown), "the shown window no longer reports its reset")
        // Exhaustion against what is shown, with no previous reading of it (a window that left and came back).
        let ranOut = LiveWindowReading(id: "codex:primary", usedPercent: 100, resetsAt: reset, limitReached: false)
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [], current: [ranOut], displayed: shown))
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [], current: [LiveWindowReading(id: "codex:primary", usedPercent: 3, resetsAt: reset + 18000, limitReached: false)], displayed: shown))
    }

    func testTwoIdenticalPollsWithAnExcludedResetLessWindowDoNotInvalidate() throws {
        seedReachedWindow(limit: false)
        let shown = try XCTUnwrap(BudgetReport.checkedBlock(block("account-A"), now: now))
        let reset = try XCTUnwrap(shown.windows.first { $0.id == "codex:primary" }?.resetsAt)
        let primary = LiveWindowReading(id: "codex:primary", usedPercent: 80, resetsAt: reset, limitReached: false)
        let noReset = LiveWindowReading(id: "codex:secondary", usedPercent: 10, resetsAt: nil, limitReached: false)
        // The block was filtered to the primary window; the reset-less secondary is excluded from it. The same poll twice changes nothing.
        XCTAssertEqual(BudgetReport.restrictedToLive(shown, live: [primary, noReset])?.windows.map(\.id), ["codex:primary"])
        XCTAssertFalse(BudgetLiveState.changesAvailability(previous: [primary, noReset], current: [primary, noReset], displayed: shown))
        XCTAssertFalse(BudgetLiveState.changesAvailability(previous: [], current: [primary, noReset], displayed: shown), "a reset-less window is not new")
        // With a reset time it is new, as before.
        let withReset = LiveWindowReading(id: "codex:secondary", usedPercent: 10, resetsAt: now + 9000, limitReached: false)
        XCTAssertTrue(BudgetLiveState.changesAvailability(previous: [primary], current: [primary, withReset], displayed: shown))
    }

    func resetDirectory() { try? FileManager.default.removeItem(at: directory); try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
}
