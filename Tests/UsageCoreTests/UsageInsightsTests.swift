import XCTest
@testable import UsageCore

/// `stats --by` and daily model usage (docs/SPEC-usage-monitor.md, B and C).
final class UsageInsightsTests: XCTestCase {
    let now: Double = 1_800_000_000

    func event(_ key: String, project: String, session: String, output: Double, at: Double? = nil, subagent: Bool = false,
               input: Double = 0, provider: String = "claude") -> AgentTokenEvent {
        var event = AgentTokenEvent(provider: provider, timestamp: at ?? now - 100, usage: TokenBreakdown(input: input, output: output),
                                    dedupeKey: key, model: "claude-sonnet-5-5")
        event.project = project; event.session = session; event.subagent = subagent
        return event
    }

    func testRowsAddUpAndCountARepeatedCallOnce() {
        let events = [event("a", project: "/x/app", session: "one", output: 10), event("a", project: "/x/app", session: "one", output: 30),
                      event("b", project: "/y/site", session: "two", output: 5), event("old", project: "/y/site", session: "two", output: 99, at: now - 10_000)]
        for grouping in UsageBreakdown.Grouping.allCases {
            let rows = UsageBreakdown.rows(events, by: grouping, since: now - 3600)
            XCTAssertEqual(rows.reduce(0) { $0 + $1.usage.total }, 35, "B1 \(grouping)")
        }
    }
    func testSessionRowsHaveContextAndSubagentShare() throws {
        let events = [event("a", project: "/x/app", session: "one", output: 10, at: now - 200, input: 80),
                      event("b", project: "/x/app", session: "one", output: 10, at: now - 100, subagent: true, input: 500)]
        let row = try XCTUnwrap(UsageBreakdown.rows(events, by: .session, since: now - 3600).first)
        XCTAssertEqual(row.contextTokens, 80, "a subagent's prompt is not the session's context")
        XCTAssertEqual(try XCTUnwrap(row.subagentShare), 510.0 / 600, accuracy: 1e-9)
    }
    func testProjectNamesAndTheOtherRow() {
        XCTAssertEqual(UsageBreakdown.projectName("/Users/me/code/my-app"), "my-app")
        XCTAssertEqual(UsageBreakdown.projectName("C:\\work\\tool"), "tool")
        XCTAssertEqual(UsageBreakdown.projectName("-Users-me-code-app"), "app")
        XCTAssertEqual(UsageBreakdown.projectName(nil), "(unknown)")
        let events = (1...5).map { event("k\($0)", project: "/p/\($0)", session: "s\($0)", output: Double($0)) }
        let rows = UsageBreakdown.rows(events, by: .project, since: now - 3600, limit: 2)
        XCTAssertEqual(rows.map(\.key), ["claude  5", "claude  4", "other (3)"])
        XCTAssertEqual(rows.last?.usage.total, 6)
    }

    func testClaudeProjectNameComesFromTheLoggedDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("-tmp-project-animal-hospital", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{\"type\":\"summary\"}\n{\"cwd\":\"/tmp/project animal hospital\"}\n".utf8).write(to: folder.appendingPathComponent("a.jsonl"))
        var event = AgentTokenEvent(provider: "claude", timestamp: 1, usage: TokenBreakdown(input: 1), dedupeKey: "k")
        event.project = "-tmp-project-animal-hospital"; event.session = "a"
        var other = event
        other.session = "b"
        try Data("{\"cwd\":\"/tmp/project/animal/hospital\"}\n".utf8).write(to: folder.appendingPathComponent("b.jsonl"))
        let two = UsageBreakdown.resolvingClaudeProjects([event, other], root: root)
        XCTAssertEqual(two.map(\.project), ["/tmp/project animal hospital", "/tmp/project/animal/hospital"], "one folder name, two paths")
        var gone = event
        gone.project = "-tmp-no-such"
        let resolved = UsageBreakdown.resolvingClaudeProjects([event, gone], root: root)
        XCTAssertEqual(UsageBreakdown.projectName(resolved[0].project), "project animal hospital")
        XCTAssertEqual(resolved[1].project, "-tmp-no-such")
    }

    func testCodexSessionsWithTheSameStartStayApart() {
        let events = [event("a", project: "/x/app", session: "rollout-2026-12-23T01-00-00-aaaaaaaa", output: 10, provider: "codex"),
                      event("b", project: "/x/app", session: "rollout-2026-12-23T02-00-00-bbbbbbbb", output: 20, provider: "codex")]
        let rows = UsageBreakdown.rows(events, by: .session, since: now - 3600)
        XCTAssertEqual(rows.map(\.key), ["codex  app  bbbbbbbb", "codex  app  aaaaaaaa"])
    }
    func testProjectsWithTheSameFolderNameStayApart() {
        let events = [event("a", project: "/x/app", session: "1", output: 30), event("b", project: "/y/app", session: "2", output: 5)]
        XCTAssertEqual(UsageBreakdown.rows(events, by: .project, since: now - 3600).map(\.key), ["claude  app", "claude  app (2)"])
        XCTAssertEqual(UsageBreakdown.projectName("C--Users-me-app"), "app")
    }
    func testDayRowsPutTheBiggestModelFirst() {
        var small = event("a", project: "/x", session: "1", output: 1)
        small.model = "zzz"
        let rows = UsageBreakdown.rows([small, event("b", project: "/x", session: "1", output: 9)], by: .day, since: now - 3600)
        XCTAssertEqual(rows.map(\.usage.total), [9, 1])
    }

    func testDailyModelUsageSplitsAtLocalMidnight() {
        var store = UsageStatsStore()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        _ = store.add(event("a", project: "/x", session: "1", output: 1, at: midnight - 3600))
        _ = store.add(event("b", project: "/x", session: "1", output: 2, at: midnight + 60))
        let days = store.dailyModelUsage(since: now - 3 * 86400, now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.usage.total), [1, 2])
        XCTAssertNotNil(days.first?.costUSD)
    }
    func testDailyModelUsageLeavesLocalAndUnpricedCostOut() {
        var store = UsageStatsStore()
        var local = event("a", project: "/x", session: "1", output: 5, provider: "local")
        local.model = "llama"
        var unknown = event("b", project: "/x", session: "1", output: 3)
        unknown.model = "made-up-model"
        _ = store.add(local); _ = store.add(unknown)
        let rows = store.dailyModelUsage(since: now - 86400, now: now)
        XCTAssertEqual(rows.map(\.usage.total).sorted(), [3, 5])
        XCTAssertNil(rows.first { $0.model == "made-up-model" }?.costUSD)
        XCTAssertEqual(rows.first { $0.model == "llama" }?.costUSD ?? 0, 0)
    }

    func testStoredWindowTitlesFollowThePresentLanguage() {
        let de = L10n(.german)
        XCTAssertEqual(de.relocalizedWindowTitle("Codex · Plus · 5 " + L10n(.zhHant).text("hourShort")), "Codex · Plus · " + de.duration(300))
        XCTAssertEqual(de.relocalizedWindowTitle("Codex · Plus · 1 " + L10n(.japanese).text("weekShort")), "Codex · Plus · " + de.duration(10080))
        XCTAssertEqual(de.relocalizedWindowTitle("Cursor · Pro"), "Cursor · Pro")
        XCTAssertEqual(de.relocalizedWindowTitle("Claude · Max 5x"), "Claude · Max 5x")
    }

    func testGrokKeepsItsSessionAndAHugeStoredTitleDoesNotCrash() {
        let line = #"{"msg":"shell.turn.inference_done","sid":"abc","ts":"2026-12-01T00:00:00Z","ctx":{"prompt_tokens":5,"completion_tokens":2}}"#
        XCTAssertEqual(AgentLogParser.grokEvent(line)?.session, "abc")
        let title = "Codex · \(Int.max) " + L10n(.english).text("weekShort")
        XCTAssertEqual(L10n(.german).relocalizedWindowTitle(title), title)
    }
    func testALocalDayStartsOnABucketEdgeInFractionalZones() throws {
        for zone in ["Asia/Kolkata", "Asia/Kathmandu"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
            var store = UsageStatsStore()
            for (name, t) in [("before", midnight - 60), ("after", midnight + 60)] {
                store.add(AgentTokenEvent(provider: "claude", timestamp: t, usage: TokenBreakdown(output: 1), dedupeKey: name,
                                          model: "claude-sonnet-5-5"), timeZone: calendar.timeZone)
            }
            let rows = store.dailyModelUsage(since: midnight - 86400, now: midnight + 3600, calendar: calendar)
            XCTAssertEqual(rows.map(\.usage.output), [1, 1], zone)
            XCTAssertEqual(rows.last?.day, midnight, zone)
        }
    }
    func testPriceTableDatesAreShownInTheLanguageOfTheApp() {
        XCTAssertEqual(L10n(.english).priceTableDates(reviewed: "2026-12-23", changed: "2026-12-01"),
                       "Bundled price table: last checked Dec 23, 2026 · last changed Dec 1, 2026")
        for language in WidgetLanguage.allCases {
            let text = L10n(language).priceTableDates
            XCTAssertFalse(text.contains("%@"), "\(language)")
            XCTAssertNotEqual(text, "priceDates", "\(language)")
        }
    }

    func testAFractionalZoneStartsItsDayAtLocalMidnight() {
        var store = UsageStatsStore()
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        store.add(event("late", project: "/x", session: "s", output: 7, at: midnight - 600), timeZone: zone)
        XCTAssertTrue(store.dailyModelUsage(since: midnight, now: now, calendar: calendar).isEmpty)
        XCTAssertTrue(store.statsInput(since: midnight, now: now).rows.isEmpty)
    }

    func testAFutureDatedCallIsNotCounted() {
        let events = [event("f", project: "/x", session: "s", output: 1, at: now + 90_000)]
        XCTAssertTrue(UsageBreakdown.rows(events, by: .day, since: now - 3600, until: now).isEmpty)
    }

    func testHourlyHistoryStaysHourlyWhenReadInAFractionalZone() {
        var store = UsageStatsStore()
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        store.add(event("old", project: "/x", session: "s", output: 7, at: midnight + 600), timeZone: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(store.statsInput(since: midnight, now: now).rows.map(\.usage.output), [7])
        XCTAssertFalse(store.dailyModelUsage(since: midnight, now: now, calendar: calendar).isEmpty)
    }

    func testActivityBeforeLocalMidnightIsNotToday() {
        var store = UsageStatsStore()
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
        store.add(event("late", project: "/x", session: "s", output: 7, at: midnight - 600), timeZone: zone)
        XCTAssertEqual(store.statsInput(since: midnight, now: now).activeSlots, 0)
    }

    func testARewriteDatedOutsideTheRangeChangesNothing() {
        let valid = event("m", project: "/x", session: "s", output: 10, at: now - 60)
        let future = event("m", project: "/x", session: "s", output: 100, at: now + 90_000)
        for events in [[valid, future], [future, valid]] {
            XCTAssertEqual(UsageBreakdown.rows(events, by: .day, since: now - 3600, until: now).map(\.usage.output), [10])
        }
    }

    /// 0.11.3 reads every bucket key with `Double` and deletes what it cannot read when it prunes.
    func testQuarterHourKeysStayNumbersThatAnOlderVersionKeeps() throws {
        var store = UsageStatsStore()
        let zone = TimeZone(identifier: "Asia/Kolkata")!
        store.add(event("a", project: "/x", session: "s", output: 1, at: now - 3600), timeZone: zone)
        store.add(event("b", project: "/x", session: "s", output: 2, at: now - 100), timeZone: TimeZone(identifier: "UTC")!)
        let data = try JSONEncoder().encode(store)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let keys = try XCTUnwrap(object["modelHours"] as? [String: [String: Any]]).values.flatMap(\.keys)
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys.filter { $0.hasSuffix(".0") }.count, 1)
        XCTAssertTrue(keys.allSatisfy { (Double($0) ?? 0) > now - 7200 })
    }

    func testHeadlineCurveAndDailyChartAgreeWhenTheRangeStartsInsideAnHour() {
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!, utc = TimeZone(identifier: "UTC")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = utc
        let hour = (now / 3600).rounded(.down) * 3600 - 36_000
        for recorded in [kolkata, utc] {
            var store = UsageStatsStore()
            store.add(event("early", project: "/x", session: "s", output: 3, at: hour + 60), timeZone: recorded)
            store.add(event("late", project: "/x", session: "s", output: 5, at: hour + 2700), timeZone: recorded)
            for since in [hour, hour + 1800] {
                let headline = store.statsInput(since: since, now: now).rows.reduce(0) { $0 + $1.usage.total }
                let daily = store.dailyModelUsage(since: since, now: now, calendar: calendar).reduce(0) { $0 + $1.usage.total }
                let curve = store.tokenSeries(since: since, now: now, bucket: 3600).reduce(0) { $0 + $1.tokens }
                XCTAssertEqual(daily, headline, recorded.identifier)
                XCTAssertEqual(curve, headline, recorded.identifier)
                XCTAssertEqual(headline, recorded == kolkata && since > hour ? 5 : 8, recorded.identifier)
            }
        }
    }

    func testOneSessionWithASubagentOfAnotherProviderStaysOneRow() {
        var main = event("a", project: "/x/app", session: "s1", output: 100, input: 0)
        var sub = event("b", project: "/x/app", session: "s1", output: 300, subagent: true, provider: "deepseek")
        main.logSource = "claude"; sub.logSource = "claude"
        sub.model = "deepseek-chat"
        for grouping in [UsageBreakdown.Grouping.session, .project] {
            let rows = UsageBreakdown.rows([main, sub], by: grouping, since: now - 3600)
            XCTAssertEqual(rows.map(\.usage.total), [400], "\(grouping)")
            XCTAssertTrue(rows[0].key.hasPrefix("claude  app"), rows[0].key)
        }
        XCTAssertEqual(UsageBreakdown.rows([main, sub], by: .session, since: now - 3600)[0].subagentShare, 0.75)
    }

    func testEveryProjectRowGetsItsOwnName() {
        let events = [event("a", project: "/a/app", session: "1", output: 30), event("b", project: "/b/app", session: "2", output: 20),
                      event("c", project: "/c/app (2)", session: "3", output: 10)]
        let keys = UsageBreakdown.rows(events, by: .project, since: now - 3600).map(\.key)
        XCTAssertEqual(Set(keys).count, 3, "\(keys)")
    }

    func testDailyCostNamesUnpricedTokensInsteadOfShowingZero() {
        let l = L10n(.english)
        func row(_ model: String, _ cost: Double?) -> DailyModelUsage {
            DailyModelUsage(day: 0, provider: "claude", model: model, usage: TokenBreakdown(output: 3), costUSD: cost)
        }
        let priced = row("claude-sonnet-5-5", 2), unpriced = row("made-up-model", nil), local = row("ollama/llama3.1:8b", nil)
        XCTAssertEqual(l.dailyCost([priced]), "≈" + l.usd(2))
        XCTAssertEqual(l.dailyCost([local]), l.text("statsLocal"))
        XCTAssertEqual(l.dailyCost([unpriced]), l.compact(3) + " " + l.text("statsNotPriced"))
        XCTAssertEqual(l.dailyCost([priced, unpriced, local]), "≈" + l.usd(2) + " + " + l.compact(3) + " " + l.text("statsNotPriced"))
    }

    func testLogsThatCouldNotBeReadAreNotReportedAsNoUsage() {
        func report(_ state: String, unreadable: Int = 0) -> AgentLogScanner.SourceReport {
            AgentLogScanner.SourceReport(state: state, provider: "claude", linked: false, external: false, files: 2, unreadableFiles: unreadable, detail: nil)
        }
        XCTAssertTrue(UsageBreakdown.incompleteSources([report("ok"), report("empty"), report("missing")]).isEmpty)
        let incomplete = UsageBreakdown.incompleteSources([report("denied"), report("ok", unreadable: 1), report("unreadable", unreadable: 2)])
        XCTAssertEqual(incomplete.count, 3)
        XCTAssertTrue(UsageBreakdown.warning(incomplete).contains("claude logs are partly unreadable (1 files)"))
        XCTAssertNotEqual(UsageBreakdown.text([], incomplete: true), UsageBreakdown.text([]))
    }

    func testAStoredUnknownWindowTitleFollowsThePresentLanguage() {
        for language in WidgetLanguage.allCases where language != .system {
            XCTAssertEqual(L10n(.german).relocalizedWindowTitle("Codex · " + L10n(language).text("cycleUnknown")),
                           "Codex · " + L10n(.german).text("cycleUnknown"), "\(language)")
        }
    }

    func testCallsWithoutAModelNameAreStillCounted() {
        var store = UsageStatsStore()
        _ = store.add(AgentTokenEvent(provider: "grok", timestamp: 1_800_000_000, usage: TokenBreakdown(input: 60, output: 40), dedupeKey: "g"))
        let input = store.statsInput(since: 1_799_990_000, now: 1_800_000_100)
        XCTAssertEqual(input.rows.count, 1)
        XCTAssertEqual(input.rows.first?.calls, 1)
    }

    func testAFolderThatCannotBeListedMarksTheTotalsIncomplete() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions")
        #else
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let open = root.appendingPathComponent("open"), closed = root.appendingPathComponent("closed")
        for folder in [open, closed] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path)
            try? FileManager.default.removeItem(at: root)
        }
        try Data().write(to: open.appendingPathComponent("a.jsonl"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        try XCTSkipIf((try? FileManager.default.contentsOfDirectory(atPath: closed.path)) != nil, "permissions are not enforced")
        let scanner = AgentLogScanner(sources: [.init(provider: "claude", root: root, parse: { _ in nil })])
        _ = scanner.scan(windowStart: 0, now: 1_800_000_000)
        let incomplete = UsageBreakdown.incompleteSources(scanner.lastSourceReports)
        XCTAssertEqual(incomplete.first?.unlistedFolders, 1)
        XCTAssertTrue(UsageBreakdown.warning(incomplete).contains("partly unreadable (1 folders)"))
        _ = scanner.scan(windowStart: 0, now: 1_800_000_060)
        XCTAssertEqual(scanner.lastSourceReports.first?.unlistedFolders, 1)
        #endif
    }
}
