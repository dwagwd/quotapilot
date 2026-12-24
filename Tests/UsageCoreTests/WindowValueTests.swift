import XCTest
@testable import UsageCore

/// The window dollar estimate (docs/SPEC-0.13.0.md, section 3). Times in the fixtures are seconds after `base`.
final class WindowValueTests: XCTestCase {
    typealias Segment = QuotaValue.Segment
    let now: Double = 1_800_000_000
    var base: Double { now - 20_000 }
    let window = "claude:five_hour:300", model = "claude-sonnet-5-5"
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
        XCTAssertEqual(QuotaValue.boundaries(readings, resets: [9000, 9030], minutes: 300), [.init(time: 9000, reason: .reset)])
    }
    func testF6AnAccountSeenOnlyInTheOtherWindow() throws {
        let own = [(0.0, 0.0), (600, 5), (1200, 10), (1800, 15)].map { reading($0.0, $0.1, reset: 9000, window: "codex:300", agent: "codex", account: "a") }
        let other = [reading(900, 40, reset: 90_000, window: "codex:10080", minutes: 10080, agent: "codex", account: "b")]
        let value = try only(filled(own) + other, window: "codex:300")
        XCTAssertEqual(value.cut, segments([(0, 600), (1200, 1800)]))
        XCTAssertEqual(value.dropped, [.account: 1])
        XCTAssertEqual(try only(filled(own), window: "codex:300").cut.count, 3)
        // A Claude reading without an account, where one is expected, is no less uncertain.
        let claude = f2.map { reading($0.0, $0.1, reset: 9000, account: "a") }
        let unnamed = [reading(900, 40, reset: 90_000, window: "claude:seven_day:10080", minutes: 10080)]
        XCTAssertEqual(try only(filled(claude) + unnamed).cut.count, 2, "3.4")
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
        func reasons(_ readings: [R], _ minutes: Int) -> [QuotaValue.Boundary] { QuotaValue.boundaries(readings, resets: [], minutes: minutes) }
        XCTAssertEqual(reasons([R(0, 9), R(60, 8.5)], 300), [.init(time: 60, reason: .drop)])
        XCTAssertEqual(reasons([R(0, 1), R(3600, 2)], 300), [])
        XCTAssertEqual(reasons([R(0, 1), R(3601, 2)], 300), [.init(time: 3601, reason: .gap)])
        XCTAssertEqual(reasons([R(0, 1, reset: 9000), R(3601, 2, reset: 9000)], 300), [], "both ends name the same cycle")
        XCTAssertEqual(reasons([R(0, 1, reset: 9000), R(60, 2, reset: 18_000)], 300), [.init(time: 60, reason: .reset)], "the cycle changed early")
        XCTAssertEqual(reasons([R(0, 1), R(86_400, 2)], 10080), [])
        XCTAssertEqual(reasons([R(0, 1), R(86_401, 2)], 10080), [.init(time: 86_401, reason: .gap)])
    }
    func testAWeeklyDropMarksTheSameMomentAWeekLater() {
        let week = 7 * 86_400.0
        let readings = [(0.0, 50.0), (3600, 1), (week - 7200, 2), (week + 7200, 8), (week + 9000, 14)].map { QuotaValue.Reading($0.0, $0.1) }
        let found = QuotaValue.boundaries(readings, resets: [], minutes: 10080)
        XCTAssertTrue(found.contains(.init(time: week + 7200, reason: .reset)))
        XCTAssertFalse(found.contains(.init(time: week + 9000, reason: .reset)))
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
        XCTAssertFalse(json.contains("org") || json.contains(file.anchors[0].organization), "3.5")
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
                                       window: account == "b" && other ? "claude:seven_day:10080" : window, account: account))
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
