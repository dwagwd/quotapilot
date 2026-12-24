import XCTest
@testable import UsageCore

/// The window dollar estimate (docs/SPEC-0.13.0.md, section 3). Times in the fixtures are seconds after `base`.
final class WindowValueTests: XCTestCase {
    typealias Segment = QuotaValue.Segment
    let now: Double = 1_800_000_000
    var base: Double { now - 20_000 }
    let window = "claude:five_hour:primary", model = "claude-sonnet-5-5"
    var perMillion: Double { ModelPrices.price(for: model, at: now)!.output }

    func reading(_ t: Double, _ used: Double, reset: Double? = nil, window: String? = nil, minutes: Int = 300, agent: String = "claude",
                 account: String? = nil, desktop: Bool = false) -> HistoryRecord {
        .quota(t: base + t, agent: agent, account: account, window: window ?? self.window, name: nil, durationMins: minutes, used: used,
               resetsAt: reset.map { base + $0 }, source: desktop ? ClaudeDesktopUsage.sourceTag : nil)
    }
    func tokens(_ t: Double, output: Double = 1_000_000, model: String? = nil, agent: String = "claude", account: String? = nil) -> HistoryRecord {
        .tokenBucket(t: base + t, agent: agent, session: "s", directory: "/secret/project", model: model ?? self.model,
                     usage: TokenBreakdown(output: output), calls: 1, account: account)
    }
    /// A million output tokens between each pair of readings.
    func filled(_ readings: [HistoryRecord]) -> [HistoryRecord] {
        readings + zip(readings, readings.dropFirst()).map { tokens(($0.t + $1.t) / 2 - base - 30, agent: $0.agent ?? "claude") }
    }
    func segments(_ pairs: [(Double, Double)], points: Double = 5) -> [Segment] {
        pairs.map { Segment(start: base + $0.0, end: base + $0.1, points: points) }
    }
    func only(_ history: [HistoryRecord], desktop: ClaudeDesktopUsage.File = .init(), window: String? = nil,
              file: StaticString = #filePath, line: UInt = #line) throws -> WindowValue {
        try XCTUnwrap(QuotaValue.windows(history: history, now: now, desktop: desktop).first { $0.windowID == window ?? self.window }, file: file, line: line)
    }
    func assertNoAmount(_ value: WindowValue, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(value.medianUSD, file: file, line: line); XCTAssertNil(value.lowUSD, file: file, line: line); XCTAssertNil(value.highUSD, file: file, line: line)
        let row = (QuotaValue.json([value])["windows"] as? [[String: Any]])?.first ?? [:]
        XCTAssertFalse(row.keys.contains { $0.hasSuffix("USD") }, "3.10", file: file, line: line)
        XCTAssertFalse(QuotaValue.text([value]).contains("$"), "3.10", file: file, line: line)
    }

    // MARK: Fixtures

    let f1: [(Double, Double)] = [(0, 0), (3900, 5), (4500, 10), (5100, 15), (5700, 20)]

    func testF1AKnownResetSurvivesAGap() throws {
        let value = try only(filled(f1.map { reading($0.0, $0.1, reset: $0.0 == 0 ? 4200 : nil) }))
        XCTAssertEqual(value.cut, segments([(4500, 5100), (5100, 5700)]))
        assertNoAmount(value)
    }
    func testF4TheSameReadingsWithALaterResetGiveAnAmount() throws {
        let value = try only(filled(f1.map { reading($0.0, $0.1, reset: $0.0 == 0 ? 9000 : nil) }))
        XCTAssertEqual(value.cut, segments([(3900, 4500), (4500, 5100), (5100, 5700)]))
        XCTAssertEqual(try XCTUnwrap(value.medianUSD), perMillion * 20, accuracy: 1e-9)
        XCTAssertEqual(value.dropped, [.gap: 1])
    }

    /// The desktop app's file: (seconds, organization, five hours, week).
    func desktopFile(_ samples: [(Double, String?, Double?, Double?)]) throws -> ClaudeDesktopUsage.File {
        let rows = samples.map { t, org, five, week -> [String: Any] in
            var usage: [String: Any] = [:]
            if let five { usage["fh"] = five }
            if let week { usage["sd"] = week }
            var row: [String: Any] = ["t": (base + t) * 1000, "u": usage]
            if let org { row["org"] = org }
            return row
        }
        return ClaudeDesktopUsage.parseFile(try JSONSerialization.data(withJSONObject: ["version": 2, "samples": rows]), now: now)
    }
    let f2: [(Double, Double)] = [(0, 0), (600, 5), (1200, 10), (1800, 15)]
    func desktopReadings(_ rows: [(Double, Double)]) -> [HistoryRecord] {
        filled(rows.map { reading($0.0, $0.1, window: ClaudeDesktopUsage.fiveHourID, desktop: true) })
    }
    func testF2AnotherOrganizationSeenOnlyInTheFile() throws {
        let file = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) } + [(900, "org-b", nil, 70)])
        let value = try only(desktopReadings(f2), desktop: file, window: ClaudeDesktopUsage.fiveHourID)
        XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]))
        assertNoAmount(value)
        for sample in [(900.0, "org-b" as String?, nil as Double?, nil as Double?), (900, nil, 7, nil)] {
            let odd = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) } + [sample])
            XCTAssertEqual(try only(desktopReadings(f2), desktop: odd, window: ClaudeDesktopUsage.fiveHourID).cut.count, 2, "no percentages, or no organization")
        }
    }
    func testF3OneOrganizationGivesAnEstimatedAmount() throws {
        let value = try only(desktopReadings(f2), desktop: try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) }), window: ClaudeDesktopUsage.fiveHourID)
        XCTAssertEqual(value.segments, 3)
        XCTAssertEqual(value.observedPercent, 15)
        XCTAssertNotNil(value.medianUSD)
        XCTAssertTrue(value.estimated, "3.13")
    }
    func testF5AResetRepeatedHalfAMinuteApartIsOneBoundary() {
        let readings = [QuotaValue.Reading(0, 1, reset: 9000), QuotaValue.Reading(600, 2, reset: 9030)]
        XCTAssertEqual(QuotaValue.resets(readings, reported: [9030, 9000, 9000], weekly: false), [.init(after: 9000.0.nextDown, time: 9030, reason: .reset)])
        XCTAssertEqual(QuotaValue.resets([], reported: [9000, 9061], weekly: false).count, 2)
    }
    /// The two times of one reset are 30 seconds apart, and a reading lies between them.
    func testASegmentStartingBetweenTwoTimesOfOneResetIsDropped() throws {
        let rows: [(Double, Double, Double?)] = [(0, 0, 9000), (600, 1, 9030), (9010, 2, nil), (9600, 7, nil), (10_200, 12, nil), (10_800, 17, nil)]
        let value = try only(filled(rows.map { reading($0.0, $0.1, reset: $0.2) }))
        XCTAssertEqual(value.cut, segments([(9600, 10_200), (10_200, 10_800)]))
        assertNoAmount(value)
    }
    func testF6AnAccountSeenOnlyInTheOtherWindow() throws {
        let own = [(0.0, 0.0), (600, 5), (1200, 10), (1800, 15)].map { reading($0.0, $0.1, reset: 9000, window: "codex:primary", agent: "codex", account: "a") }
        let other = [reading(900, 40, reset: 90_000, window: "codex:secondary", minutes: 10080, agent: "codex", account: "b")]
        let value = try only(filled(own) + other, window: "codex:primary")
        XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]))
        XCTAssertEqual(value.dropped, [.account: 1])
        XCTAssertEqual(try only(filled(own), window: "codex:primary").cut.count, 3)
        // A Claude reading without an account, where one is expected, is no less uncertain.
        let claude = f2.map { reading($0.0, $0.1, reset: 9000, account: "a") }
        let unnamed = [reading(900, 40, reset: 90_000, window: "claude:seven_day:primary", minutes: 10080)]
        XCTAssertEqual(try only(filled(claude) + unnamed).cut.count, 2, "3.4")
    }
    /// The way back to the account counts as much as the way out: desktop readings name no account.
    func testDesktopReadingsAcrossTheReturnToTheAccountAreDropped() throws {
        let rows: [(Double, Double)] = [(100, 0), (700, 5), (1300, 10), (1900, 15)]
        let file = try desktopFile(rows.map { ($0.0, "org-a", $0.1, nil) })
        for (window, minutes) in [("claude:five_hour:primary", 300), ("claude:seven_day:primary", 10080)] {
            let status = [reading(0, 30, window: window, minutes: minutes, account: "b"), reading(400, 2, window: window, minutes: minutes, account: "a")]
            let value = try only(desktopReadings(rows) + status, desktop: file, window: ClaudeDesktopUsage.fiveHourID)
            XCTAssertEqual(value.cut, segments([(700, 1300), (1300, 1900)]), window)
            assertNoAmount(value)
        }
    }
    func testSwitchesCoverTheWayThereAndBack() {
        func b(_ after: Double, _ time: Double) -> QuotaValue.Boundary { .init(after: after, time: time, reason: .account) }
        XCTAssertEqual(QuotaValue.switches([(0, false), (10, false)], reason: .account), [])
        XCTAssertEqual(QuotaValue.switches([(0, false), (10, true), (20, false)], reason: .account), [b(0, 10), b(10, 20)])
        XCTAssertEqual(QuotaValue.switches([(5, true), (5, false)], reason: .account), [b(5.0.nextDown, 5), b(5, .infinity)], "two accounts at one moment")
    }
    func testF7TwoSegmentsAreNotEnough() throws {
        let value = try only(filled([reading(0, 0, reset: 9000), reading(600, 20, reset: 9000), reading(1200, 40, reset: 9000)]))
        XCTAssertEqual(value.segments, 2)
        XCTAssertEqual(value.observedPercent, 40)
        assertNoAmount(value)
    }
    func testF8AndF9SegmentsWithoutAPriceOrWithoutTokens() throws {
        let readings = [0.0, 5, 10, 15, 20, 25].enumerated().map { reading(Double($0.offset) * 600, $0.element, reset: 9000) }
        let history = readings + [tokens(270), tokens(870), tokens(1470), tokens(2070, model: "made-up-model")]
        let value = try only(history)
        XCTAssertEqual(value.segments, 3)
        XCTAssertEqual(value.unpricedSegments, 1, "F8")
        XCTAssertEqual(value.skippedSegments, 1, "F9")
        XCTAssertEqual(try XCTUnwrap(value.medianUSD), perMillion * 20, accuracy: 1e-9)
        XCTAssertFalse(value.mostlyUnpriced, "a segment that is left out does not make the amount too low")
    }

    // MARK: Boundaries

    func testDropsAndGaps() {
        typealias R = QuotaValue.Reading
        func reasons(_ readings: [R], _ minutes: Int) -> [QuotaValue.Boundary] {
            QuotaValue.resets(readings, reported: [], weekly: minutes == 10080) + QuotaValue.gaps(readings, weekly: minutes == 10080)
        }
        XCTAssertEqual(reasons([R(0, 9), R(60, 8.5)], 300), [.init(after: 0, time: 60, reason: .drop)])
        XCTAssertEqual(reasons([R(0, 1), R(3600, 2)], 300), [])
        XCTAssertEqual(reasons([R(0, 1), R(3601, 2)], 300), [.init(after: 0, time: 3601, reason: .gap)])
        XCTAssertEqual(reasons([R(0, 1, reset: 9000), R(3601, 2, reset: 9000)], 300), [], "both ends name the same cycle")
        XCTAssertEqual(reasons([R(0, 1, reset: 9000), R(60, 2, reset: 18_000)], 300), [.init(after: 0, time: 60, reason: .reset)], "the cycle changed early")
        XCTAssertEqual(reasons([R(0, 1), R(86_400, 2)], 10080), [])
        XCTAssertEqual(reasons([R(0, 1), R(86_401, 2)], 10080), [.init(after: 0, time: 86_401, reason: .gap)])
    }
    func testAWeeklyDropMarksTheSameMomentAWeekLater() {
        let week = 7 * 86_400.0
        let readings = [(0.0, 50.0), (3600, 1), (week - 7200, 2), (week + 7200, 8), (week + 9000, 14)].map { QuotaValue.Reading($0.0, $0.1) }
        let found = QuotaValue.resets(readings, reported: [], weekly: true)
        XCTAssertTrue(found.contains(.init(after: week, time: week + 3600, reason: .reset)))
        XCTAssertEqual(QuotaValue.segments(readings, found, minutes: 10080).valid, [.init(start: week + 7200, end: week + 9000, points: 6)])
    }
    /// The evidence is older than the 14 days that are measured, or comes a week after the readings.
    func testWeeklyResetsOutsideTheMeasuredDaysStillEndSegments() throws {
        let day = 86_400.0, start = now - QuotaValue.lookbackDays * day - base   // of the 14 days, in fixture seconds
        let weekly = "codex:secondary"
        func value(_ rows: [(Double, Double, Double?)]) throws -> WindowValue {
            try only(filled(rows.map { reading($0.0, $0.1, reset: $0.2, window: weekly, minutes: 10080, agent: "codex", account: "a") }), window: weekly)
        }
        let at = start + 5 * day
        let measured: [(Double, Double, Double?)] = [(at - 300, 2, nil), (at + 900, 7, nil), (at + 1500, 12, nil), (at + 2100, 17, nil)]
        let expected = segments([(at + 900, at + 1500), (at + 1500, at + 2100)])
        XCTAssertEqual(try value(measured).cut.count, 3, "without evidence")
        let cases: [(String, [(Double, Double, Double?)])] = [
            ("an older drop", [(at - 7 * day, 85, nil), (at - 7 * day + 600, 1, nil)] + measured),
            ("an older reported reset", [(at - 7 * day - 600, 1, at - 7 * day + 100)] + measured),
            ("a later drop", measured + [(at + 7 * day, 30, nil), (at + 7 * day + 600, 1, nil)]),
        ]
        for (name, rows) in cases {
            let found = try value(rows)
            XCTAssertEqual(found.cut, expected, name)
            assertNoAmount(found)
        }
        // A drop somewhere in a whole week says nothing about the day of the reset, so nothing next to it is certain.
        XCTAssertEqual(try value([(at - 7 * day - 600, 85, nil)] + measured).cut, [])
    }
    /// WV-10: after a plan change the same id can stand for a window of another length.
    func testOnlyReadingsWithTheLatestLengthOfTheWindowCount() throws {
        let hour = 3600.0, end = now - base, day = 24 * hour
        func value(_ rows: [(Double, Int, Double)]) throws -> WindowValue {
            try only(filled(rows.map { reading($0.0, $0.2, window: "codex:primary", minutes: $0.1, agent: "codex", account: "a") }), window: "codex:primary")
        }
        func recent(_ minutes: Int) -> [(Double, Int, Double)] {
            [(end - 8 * hour, minutes, 0), (end - 2 * hour, minutes, 5), (end - hour, minutes, 10), (end, minutes, 15)]
        }
        let nowShort = try value([(end - 16 * day, 10080, 0)] + recent(300))
        XCTAssertEqual(nowShort.cut, segments([(end - 2 * hour, end - hour), (end - hour, end)]))
        assertNoAmount(nowShort)
        let nowWeekly = try value([(end - 16 * day, 300, 0)] + recent(10080))
        XCTAssertEqual(nowWeekly.cut, segments([(end - 8 * hour, end - 2 * hour), (end - 2 * hour, end - hour), (end - hour, end)]))
        XCTAssertNotNil(nowWeekly.lowUSD)
        for lengths in [[300, 300, 10080, 10080], [10080, 10080, 300, 300], [300, 10080, 300, 300]] {
            let changed = try value(zip(f2, lengths).map { ($0.0, $1, $0.1) })
            XCTAssertEqual(changed.cut, segments([(1200, 1800)]), "\(lengths)")
            assertNoAmount(changed)
        }
    }
    /// WV-11: a later change of the length does not hide a reset that another source of the same limit showed before.
    func testAResetSeenBeforeTheLengthChangedStillCounts() throws {
        let file = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) })
        let drop = [reading(800, 90), reading(900, 1), reading(1900, 2, minutes: 10080)]
        let early = [reading(800, 1, reset: 9000), reading(900, 1, reset: 15000), reading(1900, 2, minutes: 10080)]
        for others in [drop, early] {
            let value = try only(desktopReadings(f2) + others, desktop: file, window: ClaudeDesktopUsage.fiveHourID)
            XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]))
            assertNoAmount(value)
        }
    }
    func testAWindowWithoutReadingsInTheMeasuredDaysIsNotListed() {
        XCTAssertTrue(QuotaValue.windows(history: [reading(-15 * 86_400, 5), reading(-15 * 86_400 + 60, 9)], now: now).isEmpty)
    }
    func testDenseHistoriesStayFast() {
        let readings = (0..<20_000).map { QuotaValue.Reading(Double($0) * 60, $0 % 2 == 0 ? 90 : 1) }
        let begun = Date()
        XCTAssertEqual(QuotaValue.segments(readings, QuotaValue.resets(readings, reported: readings.map(\.time), weekly: true), minutes: 10080).valid, [])
        XCTAssertLessThan(Date().timeIntervalSince(begun), 10)
    }
    func testPercentagesAreComparedToAMillionthOfAPoint() throws {
        func count(_ rise: Double) -> Int { QuotaValue.segments([.init(0, 7.3), .init(60, 7.3 + rise)], [], minutes: 300).valid.count }
        XCTAssertEqual([4.99999, 4.9999995, 5, 5.1].map(count), [0, 1, 1, 1])
        func enough(_ rise: Double) throws -> Bool {
            let cut = (0..<3).map { Segment(start: base + Double($0) * 600, end: base + Double($0 + 1) * 600, points: rise) }
            return QuotaValue.value(cut, tokens: (0..<3).map { tokens(Double($0) * 600 + 270) }) { ModelPrices.price(for: $0, at: $1) }.low != nil
        }
        XCTAssertEqual(try [4.99999, 4.9999999, 5].map(enough), [false, true, true])
    }
    /// A token bucket belongs to the segment its midpoint falls in, also at the start of the 14 days.
    func testTheFirstMinuteFollowsTheMidpointRule() throws {
        let minute = now - QuotaValue.lookbackDays * 86_400 - base
        for (second, skipped) in [(1.0, 0), (29, 0), (30, 1), (59, 1)] {
            let readings = f2.map { reading(minute + second + $0.0, $0.1, reset: minute + 9000) }
            let history = readings + [tokens(minute), tokens(minute + 900), tokens(minute + 1500)]
            let value = try XCTUnwrap(QuotaValue.windows(history: history, now: now + second).first)
            XCTAssertEqual(value.cut.count, 3)
            XCTAssertEqual(value.skippedSegments, skipped, "second \(second)")
        }
        let onTheEdge = QuotaValue.value(segments([(0, 630), (630, 1230)]), tokens: [tokens(600)]) { ModelPrices.price(for: $0, at: $1) }
        XCTAssertEqual(onTheEdge.segments, 1, "a midpoint on the edge counts once")
    }
    func testASegmentLongerThanItsWindowIsDropped() {
        let readings = (0...7).map { QuotaValue.Reading(Double($0) * 3000, $0 == 7 ? 6 : 0) }
        XCTAssertEqual(QuotaValue.segments(readings, [], minutes: 300).dropped, [.tooLong: 1])
    }
    func testAMomentWithTwoPercentagesIsNotUsed() {
        let (readings, conflicts) = QuotaValue.usable([.init(0, 1), .init(60, 5), .init(60, 9), .init(120, 9), .init(120, 9, reset: 500)])
        XCTAssertEqual(readings, [.init(0, 1), .init(120, 9, reset: 500)])
        XCTAssertEqual(conflicts, [60])
    }
    func testAResetReportedByTheStatusLineAlsoEndsDesktopSegments() throws {
        let file = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) })
        let value = try only(desktopReadings(f2) + [reading(100, 3, reset: 900)], desktop: file, window: ClaudeDesktopUsage.fiveHourID)
        XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]))
        let evidence = [("a drop", [reading(800, 90), reading(900, 1)]), ("an early change", [reading(800, 1, reset: 19_000), reading(900, 2, reset: 19_900)])]
        for (name, status) in evidence {
            let value = try only(desktopReadings(f2) + status, desktop: file, window: ClaudeDesktopUsage.fiveHourID)
            XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]), name)
            assertNoAmount(value)
        }
    }

    // MARK: Desktop file (3.5 to 3.7)

    func testDesktopReadingsMustMatchTheFile() throws {
        let file = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) })
        func cut(_ change: (inout [HistoryRecord]) -> Void) throws -> Int {
            var history = desktopReadings(f2)
            change(&history)
            return try only(history, desktop: file, window: ClaudeDesktopUsage.fiveHourID).cut.count
        }
        XCTAssertEqual(try cut { $0[3].t += 0.0005; $0[3].used! += 0.0005 }, 3, "rounding")
        XCTAssertEqual(try cut { $0[1].t += 0.5 }, 1, "another time")
        XCTAssertEqual(try cut { $0[1].used! += 0.4 }, 1, "another percentage")
        XCTAssertEqual(try cut { $0.append(self.reading(-500, 0, window: ClaudeDesktopUsage.fiveHourID, desktop: true)) }, 3, "3.7: older than the file")
        XCTAssertTrue(QuotaValue.windows(history: desktopReadings(f2), now: now).isEmpty, "no file: nothing can be checked")
    }
    func testTheParserReturnsOnlyTimesOfOtherOrganizations() throws {
        let file = try desktopFile([(0, "org-a", 1, 1), (60, "org-b", 2, 2), (120, "org-a", 3, 3)])
        XCTAssertEqual(file.anchors.map(\.time), [base, base + 120])
        XCTAssertEqual(file.otherOrganizations, [base + 60])
        XCTAssertEqual(file.oldest, base)
        let history = desktopReadings([(0, 1), (120, 3)])
        let values = QuotaValue.windows(history: history, now: now, desktop: file)
        let json = String(decoding: try JSONSerialization.data(withJSONObject: QuotaValue.json(values)), as: UTF8.self)
        XCTAssertFalse(json.contains("org"), "3.5")
        XCTAssertEqual(Mirror(reflecting: file).children.compactMap(\.label), ["anchors", "otherOrganizations", "oldest"])
        XCTAssertEqual(Mirror(reflecting: file.anchors[0]).children.compactMap(\.label), ["time", "fiveHour", "sevenDay"], "no organization, not even a hash")
        XCTAssertFalse(String(reflecting: file).contains("org-"))
    }
    /// The newest sample decides whose file it is, also when it says nothing else.
    func testANewestSampleWithoutUsablePercentagesWithholdsTheOlderOrganization() throws {
        for (name, sample) in [("no percentages", (2400.0, "org-b" as String?, nil as Double?, nil as Double?)), ("invalid", (2400, "org-b", 150, -1)),
                               ("no organization", (2400, nil, 20, 20)), ("two at once", (1800, "org-b", 15, nil))] {
            let file = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) } + [sample])
            XCTAssertEqual(file.anchors, [], name)
            XCTAssertEqual(file.oldest, base, name)
            XCTAssertEqual(file.otherOrganizations.count, 4 + (name == "no organization" || name == "two at once" ? 1 : 0), name)
            XCTAssertTrue(QuotaValue.windows(history: desktopReadings(f2), now: now, desktop: file).isEmpty, name)
        }
        let same = try desktopFile(f2.map { ($0.0, "org-a", $0.1, nil) } + [(2400, "org-a", nil, nil)])
        XCTAssertEqual(same.anchors.count, 4)
        XCTAssertEqual(same.otherOrganizations, [])
    }

    // MARK: Amounts and output

    func testOnlyTheRangeIsShownWhenItIsWide() throws {
        let readings = (0...4).map { reading(Double($0) * 600, Double($0) * 5, reset: 9000) }
        func value(_ outputs: [Double]) throws -> WindowValue {
            try only(readings + outputs.enumerated().map { tokens(Double($0.offset) * 600 + 270, output: $0.element) })
        }
        let wide = try value([1e6, 1e6, 3e6, 3e6])
        XCTAssertNil(wide.medianUSD, "3.11")
        XCTAssertTrue(wide.enoughData)
        XCTAssertEqual(try XCTUnwrap(wide.lowUSD), perMillion * 20, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(wide.highUSD), perMillion * 60, accuracy: 1e-9)
        XCTAssertNotNil(try value([1e6, 1e6, 2e6, 2e6]).medianUSD, "twice is still shown")
    }
    func testUnpricedTokensInACountedSegmentAreFlagged() throws {
        let value = try only(filled(f2.map { reading($0.0, $0.1, reset: 9000) }) + [tokens(200, model: "made-up-model")])
        XCTAssertEqual(value.unpricedShare, 0.25, accuracy: 1e-9)
        XCTAssertTrue(value.mostlyUnpriced, "3.13")
        XCTAssertTrue(QuotaValue.text([value]).contains("too low"))
    }
    func testPricesAreThoseOfTheTimeOfUse() {
        let segments = (0..<3).map { Segment(start: Double($0) * 600, end: Double($0 + 1) * 600, points: 5) }
        let buckets = (0..<3).map { HistoryRecord.tokenBucket(t: Double($0) * 600 + 270, agent: "claude", session: "s", directory: nil, model: "m",
                                                               usage: TokenBreakdown(output: 1_000_000), calls: 1) }
        var asked: [Double] = []
        _ = QuotaValue.value(segments, tokens: buckets) { _, time in asked.append(time); return nil }
        XCTAssertEqual(asked, buckets.map(\.t))
    }
    func testOnlyPlanWideClaudeAndCodexWindowsAndNoPrivateFields() throws {
        for (id, agent) in [("claude:seven_day_opus:10080", "claude"), ("gemini:pro:1440", "gemini"), ("antigravity:x:300", "antigravity")] {
            XCTAssertTrue(QuotaValue.windows(history: filled(f2.map { reading($0.0, $0.1, reset: 9000, window: id, agent: agent) }), now: now).isEmpty, "3.15 \(id)")
        }
        let values = [try only(filled(f2.map { reading($0.0, $0.1, reset: 9000, account: "abcdef123456") }))]
        XCTAssertNotNil(values[0].medianUSD)
        let json = String(decoding: try JSONSerialization.data(withJSONObject: QuotaValue.json(values)), as: UTF8.self)
        for secret in ["abcdef123456", "secret", "project"] { XCTAssertFalse(json.contains(secret), "3.14") }
        XCTAssertTrue(json.contains("medianUSD"))
    }

    func testOtherTextInAWindowIDIsNeverShown() {
        for id in ["codex:/Users/example/secret-project", "codex:someone@example.com", "claude:five_hour:secret-project", "codex:", "codex"] {
            let agent = String(id.prefix { $0 != ":" })
            let history = filled(f2.map { reading($0.0, $0.1, reset: 9000, window: id, agent: agent, account: "a") })
            XCTAssertTrue(QuotaValue.windows(history: history, now: now).isEmpty, id)
        }
    }

    // MARK: Generated histories

    struct Generator: RandomNumberGenerator {   // SplitMix64
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    func testNoValidSegmentContainsARevealedResetOrSwitch() {
        var random = Generator(state: 20_261_225), valid = 0
        for series in 0..<1000 {
            var history: [HistoryRecord] = [], revealed: [Double] = []
            var t = 0.0, percent = 0.0, reset = Double.random(in: 1000...18_000, using: &random), account = "a", told = false
            while t < 60_000 {
                t += Double.random(in: 0..<1, using: &random) < 0.08 ? Double.random(in: 3000...20_000, using: &random) : Double.random(in: 60...900, using: &random)
                while t >= reset {
                    if told { revealed.append(reset) }
                    reset += Double.random(in: 1000...18_000, using: &random); percent = 0; told = false
                }
                if Double.random(in: 0..<1, using: &random) < 0.05 { account = account == "a" ? "b" : "a" }
                percent = min(100, percent + Double.random(in: 0...4, using: &random))
                let names = Double.random(in: 0..<1, using: &random) < 0.4
                told = told || names
                if account == "b" { revealed.append(t) }
                let other = Double.random(in: 0..<1, using: &random) < 0.5
                history.append(reading(t - 60_000, account == "b" ? 50 : percent, reset: names && account == "a" ? reset - 60_000 : nil,
                                       window: account == "b" && other ? "claude:seven_day:primary" : window, account: account))
                if names && account == "b" { told = false }
            }
            history.append(reading(20_000 - 1, 0, account: "a"))
            for value in QuotaValue.windows(history: history, now: now) where value.windowID == window {
                valid += value.cut.count
                for segment in value.cut {
                    let inside = revealed.map { $0 - 60_000 + base }.filter { $0 > segment.start && $0 <= segment.end }
                    XCTAssertTrue(inside.isEmpty, "series \(series)")
                }
            }
        }
        XCTAssertGreaterThan(valid, 1000, "the property is not checked on empty results")
    }

    func testAKnownValueIsFoundFromWholePercentages() throws {
        var random = Generator(state: 7), history: [HistoryRecord] = []
        let days = 13.0, price = perMillion
        for cycle in 0..<Int(days * 86_400 / 18_000) {
            let start = -days * 86_400 + Double(cycle) * 18_000 + 20_000
            var spent = 0.0
            for minute in stride(from: 0.0, to: 18_000, by: 300) {
                history.append(reading(start + minute, min(100, (spent / 200 * 100).rounded()), reset: start + 18_000))
                let cost = Double.random(in: 0...4, using: &random)
                history.append(tokens(start + minute + 120, output: cost / price * 1_000_000))
                spent += cost
            }
        }
        let value = try only(history)
        XCTAssertGreaterThan(value.segments, 50)
        XCTAssertEqual(try XCTUnwrap(value.medianUSD), 200, accuracy: 40, "3.9")
        let begun = Date()
        _ = QuotaValue.windows(history: history, now: now)
        XCTAssertLessThan(Date().timeIntervalSince(begun), 5, "under one second in a release build")
    }
}
