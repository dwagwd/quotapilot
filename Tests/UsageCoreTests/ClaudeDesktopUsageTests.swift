import XCTest
@testable import UsageCore

/// The Claude desktop app's `plan-usage-history.json` as a supplementary, approximate Claude source (docs/providers.md).
final class ClaudeDesktopUsageTests: XCTestCase {
    private let secretOrg = "org-secret-1234-abcd"
    private let now = 1_796_000_000.0
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-desktop-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func sample(_ t: Double, org: String? = nil, fh: Double?, sd: Double?) -> String {
        var u: [String] = []
        if let fh { u.append("\"fh\":\(fh)") }
        if let sd { u.append("\"sd\":\(sd)") }
        return "{\"t\":\(Int64(t * 1000)),\"org\":\"\(org ?? secretOrg)\",\"u\":{\(u.joined(separator: ","))}}"
    }
    private func file(_ samples: [String], version: Int = 2) -> Data {
        Data("{\"version\":\(version),\"samples\":[\(samples.joined(separator: ","))]}".utf8)
    }
    private func anchors(_ list: [(t: Double, fh: Double?, sd: Double?)]) -> [ClaudeDesktopUsage.Anchor] {
        ClaudeDesktopUsage.parse(file(list.map { sample($0.t, fh: $0.fh, sd: $0.sd) }), now: now)
    }
    private func statusReading(updatedAt: Double, fiveHourReset: Double? = nil) throws -> ClaudeStatusLine.Reading {
        let json = """
        {"provider":"claude","account":"abc","updatedAt":\(updatedAt),"limits":{"rateLimitsByLimitId":{
          "claude:five_hour":{"limitName":"Claude Code","primary":{"usedPercent":23.5,"resetsAt":\(fiveHourReset ?? updatedAt + 3600),"windowDurationMins":300}},
          "claude:seven_day":{"limitName":"Claude Code","primary":{"usedPercent":41.2,"resetsAt":\(updatedAt + 86400),"windowDurationMins":10080}}}}}
        """
        let dir = directory.appendingPathComponent("sl-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: dir.appendingPathComponent("claude.json"))
        return try XCTUnwrap(ClaudeStatusLine.latest(directory: dir, now: updatedAt))
    }

    // MARK: parser

    func testParsesVersionTwoInSecondsAndKeepsTwoPercentages() {
        let list = anchors([(now - 7200, 40, 51), (now - 3600, 9, 56), (now - 60, 70, nil)])
        XCTAssertEqual(list.map(\.time), [now - 7200, now - 3600, now - 60])
        XCTAssertEqual(list.map(\.fiveHour), [40, 9, 70])
        XCTAssertEqual(list.map(\.sevenDay), [51, 56, nil])
    }

    func testUnknownVersionIsIgnored() {
        for version in [1, 3, 99, 0] {
            XCTAssertEqual(ClaudeDesktopUsage.parse(file([sample(now - 60, fh: 10, sd: 20)], version: version), now: now), [], "version \(version)")
        }
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data(#"{"samples":[]}"#.utf8), now: now), [], "no version")
    }

    func testCorruptAndMissingFilesGiveNothing() throws {
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data("not json".utf8), now: now), [])
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data(), now: now), [])
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data("[1,2,3]".utf8), now: now), [])
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data(#"{"version":2,"samples":"x"}"#.utf8), now: now), [])
        XCTAssertEqual(ClaudeDesktopUsage.parse(Data(#"{"version":2,"samples":[1,"a",{"t":"x"},{"t":5,"org":"o"},{"t":5,"org":"o","u":{}}]}"#.utf8), now: now), [])
        XCTAssertEqual(ClaudeDesktopUsage.load(at: directory.appendingPathComponent("missing.json"), now: now), [])
        let truncated = directory.appendingPathComponent("cut.json")
        try Data(#"{"version":2,"samples":[{"t":1796"#.utf8).write(to: truncated)
        XCTAssertEqual(ClaudeDesktopUsage.load(at: truncated, now: now), [])
    }

    func testOutOfRangeAndFutureSamplesAreDropped() {
        let list = anchors([(now - 100, 150, -5), (now - 90, 30, nil), (now + 10_000, 40, 40)])
        XCTAssertEqual(list.map(\.time), [now - 90], "a value outside 0...100 is no value, and a sample from the future is not trusted")
    }

    func testMultipleOrganizationsKeepOnlyTheNewestSamplesOrganization() {
        let data = file([sample(now - 9000, org: "org-A", fh: 10, sd: 10), sample(now - 8000, org: "org-B", fh: 60, sd: 70),
                         sample(now - 7000, org: "org-A", fh: 20, sd: 12), sample(now - 100, org: "org-B", fh: 65, sd: 71)])
        let list = ClaudeDesktopUsage.parse(data, now: now)
        XCTAssertEqual(list.map(\.fiveHour), [60, 65], "only org-B, the organization of the newest sample")
        XCTAssertEqual(Set(list.map(\.organization)).count, 1)
    }

    func testRealFormatNumbersAsIntegersAndFractions() {
        let data = Data(#"{"version":2,"samples":[{"t":1796000000000,"org":"o","u":{"fh":0,"sd":64}},{"t":1796000100000,"org":"o","u":{"fh":12.5,"sd":64.25}}]}"#.utf8)
        let list = ClaudeDesktopUsage.parse(data, now: now + 1000)
        XCTAssertEqual(list.map(\.fiveHour), [0, 12.5]); XCTAssertEqual(list.last?.sevenDay, 64.25)
    }

    // MARK: per-OS path

    func testPathPerOperatingSystemAndOverride() {
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: [:], home: "/mac/home", platform: .macOS),
                       "/mac/home/Library/Application Support/Claude/plan-usage-history.json")
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: ["APPDATA": "C:\\Users\\a\\AppData\\Roaming"], home: "C:\\Users\\a", platform: .windows),
                       "C:\\Users\\a\\AppData\\Roaming\\Claude\\plan-usage-history.json")
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: [:], home: "C:\\Users\\a", platform: .windows),
                       "C:\\Users\\a\\AppData\\Roaming\\Claude\\plan-usage-history.json", "no APPDATA falls back to the default roaming folder")
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: [:], home: "/home/a", platform: .linux), "/home/a/.config/Claude/plan-usage-history.json")
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: ["XDG_CONFIG_HOME": "/cfg"], home: "/home/a", platform: .linux), "/cfg/Claude/plan-usage-history.json")
        XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: ["XDG_CONFIG_HOME": "relative"], home: "/home/a", platform: .linux),
                       "/home/a/.config/Claude/plan-usage-history.json", "a relative XDG_CONFIG_HOME is ignored")
        for platform in [ClaudeDesktopUsage.Platform.macOS, .windows, .linux] {
            XCTAssertEqual(ClaudeDesktopUsage.pathString(environment: [ClaudeDesktopUsage.pathEnvironmentKey: "/tmp/x.json"], home: "/h", platform: platform), "/tmp/x.json")
        }
    }

    // MARK: estimate

    private let calibrated: (fiveHour: Double?, sevenDay: Double?) = (100, 1000)

    func testCalibrationFromRecentAnchorsIsTheMedianTokensPerPercent() {
        // 10% -> 20% -> 30% -> 42%: each hour logged 1000 tokens, so 100, 100 and 1000/12 tokens per point.
        let list = anchors([(now - 4 * 3600, 10, 1), (now - 3 * 3600, 20, 2), (now - 2 * 3600, 30, 3), (now - 3600, 42, 4)])
        let tokens = (1...4).map { ClaudeDesktopUsage.WeightedTokens(time: now - Double(5 - $0) * 3600 + 60, weight: 1000) }
        let ratio = ClaudeDesktopUsage.tokensPerPercent(anchors: list, value: { $0.fiveHour }, maxGap: 5 * 3600, tokens: tokens)
        XCTAssertEqual(ratio, 100, "median of 100, 100 and 83.3")
        XCTAssertNil(ClaudeDesktopUsage.tokensPerPercent(anchors: Array(list.prefix(2)), value: { $0.fiveHour }, maxGap: 5 * 3600, tokens: tokens),
                     "one pair is not enough to calibrate")
        XCTAssertNil(ClaudeDesktopUsage.tokensPerPercent(anchors: list, value: { $0.fiveHour }, maxGap: 5 * 3600, tokens: []), "no tokens, no ratio")
    }

    func testEstimateAddsTokensSinceTheAnchorAndIsLabelledAsEstimate() throws {
        let list = anchors([(now - 3600, 30, 60)])
        let result = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: list, status: nil, now: now, tokensSince: { _ in 500 }, calibration: calibrated))
        let five = try XCTUnwrap(result.readings.first { $0.id == ClaudeDesktopUsage.fiveHourID })
        XCTAssertEqual(five.usedPercent, 35); XCTAssertEqual(five.anchorPercent, 30); XCTAssertEqual(five.kind, .estimate)
        let week = try XCTUnwrap(result.readings.first { $0.id == ClaudeDesktopUsage.sevenDayID })
        XCTAssertEqual(week.usedPercent, 60.5)
        XCTAssertEqual(result.asOf, now - 3600)
        XCTAssertTrue(result.windowItems().allSatisfy { $0.isEstimate }, "every display item is flagged as an estimate")
        XCTAssertTrue(result.windowItems().allSatisfy { $0.id.hasSuffix(":desktop") && $0.window.resetsAt == nil })
    }

    func testWithoutCalibrationOrNewTokensTheAnchorAloneIsShown() throws {
        let list = anchors([(now - 3600, 30, 60)])
        let plain = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: list, status: nil, now: now, tokensSince: { _ in 500 }, calibration: (nil, nil)))
        XCTAssertEqual(plain.readings.map(\.usedPercent), [30, 60]); XCTAssertEqual(plain.readings.map(\.kind), [.anchor, .anchor])
        let quiet = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: list, status: nil, now: now, tokensSince: { _ in 0 }, calibration: calibrated))
        XCTAssertEqual(quiet.readings.map(\.kind), [.anchor, .anchor])
    }

    func testEstimateNeverExceeds100AndOldAnchorsExpire() throws {
        let list = anchors([(now - 3600, 95, 99)])
        let capped = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: list, status: nil, now: now, tokensSince: { _ in 1_000_000 }, calibration: calibrated))
        XCTAssertEqual(capped.readings.map(\.usedPercent), [100, 100])
        // A five-hour anchor older than five hours says nothing about now; the seven-day one holds for a week.
        let old = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: anchors([(now - 6 * 3600, 30, 60)]), status: nil, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
        XCTAssertEqual(old.readings.map(\.id), [ClaudeDesktopUsage.sevenDayID])
        XCTAssertNil(ClaudeDesktopUsage.estimate(anchors: anchors([(now - 8 * 86400, 30, 60)]), status: nil, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
        XCTAssertNil(ClaudeDesktopUsage.estimate(anchors: [], status: nil, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
    }

    // MARK: the status line stays authoritative

    func testFreshStatusLineBeatsTheAnchorEvenWhenTheAnchorIsNewer() throws {
        let status = try statusReading(updatedAt: now - 60)
        let list = anchors([(now - 30, 80, 90)])
        XCTAssertNil(ClaudeDesktopUsage.estimate(anchors: list, status: status, now: now, tokensSince: { _ in 0 }, calibration: calibrated),
                     "the status line has both windows and is fresh: no estimate exists at all")
    }

    func testStaleStatusLineOlderThanTheAnchorGivesWayAndNewerOneDoesNot() throws {
        let stale = try statusReading(updatedAt: now - 1800)  // older than the 5 minute freshness, resets later
        XCTAssertTrue(stale.isStale(now: now))
        let newerAnchor = anchors([(now - 600, 80, 90)])
        let shown = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: newerAnchor, status: stale, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
        XCTAssertEqual(shown.readings.count, 2, "the anchor is newer than the stale status line")
        let olderAnchor = anchors([(now - 3600, 80, 90)])
        XCTAssertNil(ClaudeDesktopUsage.estimate(anchors: olderAnchor, status: stale, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)),
                     "a status-line reading newer than the anchor stays (greyed by the existing stale rule)")
    }

    func testAnchorFromBeforeAWindowResetIsNotUsed() throws {
        // The status line (written 2 h ago) says the five-hour window reset 1 h ago, so it keeps only the seven-day window.
        let status = try statusReading(updatedAt: now - 7200, fiveHourReset: now - 3600)
        XCTAssertEqual(ClaudeStatusLine.currentWindows(status, now: now).map(\.id), ["claude:seven_day:primary"])
        // An anchor older than the status line: the status line keeps the seven-day window, the old five-hour anchor describes the window that ended.
        XCTAssertNil(ClaudeDesktopUsage.estimate(anchors: anchors([(now - 8000, 12, 70)]), status: status, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
        // An anchor written after the reset is newer than the stale status line and is used for both windows.
        let shown = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: anchors([(now - 600, 12, 70)]), status: status, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil)))
        XCTAssertEqual(shown.readings.map(\.id), [ClaudeDesktopUsage.fiveHourID, ClaudeDesktopUsage.sevenDayID])
    }

    // MARK: the router and alerts never see an estimate

    func testRouterTreatsAnEstimateAsUnknown() throws {
        let list = anchors([(now - 600, 10, 10)])
        let estimate = try XCTUnwrap(ClaudeDesktopUsage.estimate(anchors: list, status: nil, now: now, tokensSince: { _ in 0 }, calibration: (nil, nil))).windowItems()
        let codex = WindowItem(id: "codex:primary", name: "Codex", window: QuotaWindow(usedPercent: 95, windowDurationMins: 300, resetsAt: now + 9000))
        let items = [codex] + estimate
        // Claude would look far emptier (10%) than Codex (95%) if the estimate counted.
        let decision = AgentRouter.decide(preference: .prefer("claude"), items: items, now: now)
        XCTAssertNil(decision.agents.first { $0.provider == "claude" }, "no headroom is derived from an estimate")
        XCTAssertNotEqual(decision.agent, "claude")
        XCTAssertEqual(AgentRouter.headroom(items: estimate, now: now), [])
        XCTAssertEqual(AgentRouter.decide(preference: .auto, items: estimate, now: now).reason, "noData")
        XCTAssertFalse(AgentRouter.routableAgents(items: estimate).first { $0.id == "claude" }?.hasQuota ?? false)
        let pick = AgentRouter.assign(.review, rules: [.review: "claude"], preference: .auto, items: items, now: now, known: [])
        XCTAssertNotEqual(pick.agent, "claude", "a rule for Claude cannot be satisfied by an estimate")
    }

    func testAnExactReadingStillRoutesNormally() {
        let exact = WindowItem(id: "claude:five_hour:primary", name: "Claude", window: QuotaWindow(usedPercent: 10, windowDurationMins: 300, resetsAt: now + 9000))
        XCTAssertEqual(AgentRouter.decide(preference: .prefer("claude"), items: [exact], now: now).agent, "claude")
    }

    // MARK: history

    func testAnchorsAreRecordedWithTheSourceTagAndNoOrganizationId() throws {
        let files = UsageHistoryFiles(directory: directory.appendingPathComponent("state", isDirectory: true))
        let list = anchors([(now - 7200, 20, 50), (now - 3600, 30, 52)])
        let observations = ClaudeDesktopUsage.historyObservations(list, now: now)
        XCTAssertEqual(observations.count, 4)
        XCTAssertTrue(observations.allSatisfy { $0.source == "claude-desktop-anchor" && $0.agent == "claude" })
        let result = UsageHistoryRecorder.record(quota: observations, tokenEvents: [], now: now, files: files, environment: [:])
        XCTAssertEqual(result.quotaRecords, 4)
        let records = try XCTUnwrap(UsageHistoryStore.readAll(files))
        XCTAssertTrue(records.allSatisfy { $0.src == ClaudeDesktopUsage.sourceTag && $0.isEstimate })
        // Nothing in the history, the dedupe state or the in-memory description carries the organization id.
        for name in [files.records, files.state] {
            let text = try String(contentsOf: name, encoding: .utf8)
            XCTAssertFalse(text.contains(secretOrg), name.lastPathComponent)
        }
        XCTAssertFalse(String(describing: list).contains(secretOrg)); XCTAssertFalse(String(describing: observations).contains(secretOrg))
        XCTAssertNotNil(records.first?.acct); XCTAssertNotEqual(records.first?.acct, secretOrg)
    }

    func testEstimatesStayOutOfPaceAndForecastsButAppearLabelledInTheExport() throws {
        let files = UsageHistoryFiles(directory: directory.appendingPathComponent("state2", isDirectory: true))
        let list = anchors([(now - 7200, 20, 50), (now - 3600, 30, 52)])
        _ = UsageHistoryRecorder.record(quota: ClaudeDesktopUsage.historyObservations(list, now: now), tokenEvents: [], now: now, files: files, environment: [:])
        let report = HistoryCommand.run(["--json", "--since", "6h"], files: files, now: now, environment: [:]).stdout
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(report.utf8)) as? [String: Any])
        XCTAssertEqual((object["windows"] as? [Any])?.count ?? 0, 0, "no forecast is made from estimates")
        let export = HistoryCommand.run(["export", "--format", "json", "--since", "6h"], files: files, now: now, environment: [:]).stdout
        let exported = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(export.utf8)) as? [String: Any])
        let samples = try XCTUnwrap(exported["estimateSamples"] as? [[String: Any]])
        XCTAssertEqual(samples.count, 4)
        XCTAssertTrue(samples.allSatisfy { $0["source"] as? String == "claude-desktop-anchor" && $0["estimate"] as? Bool == true })
        XCTAssertEqual((exported["quotaSamples"] as? [Any])?.count ?? 0, 0, "estimates are not mixed into the exact samples")
    }

    // MARK: end to end with a log folder and the saved calibration

    private func logLine(_ t: Double, id: String, output: Int) -> String {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let time = formatter.string(from: Date(timeIntervalSince1970: t))
        return #"{"type":"assistant","timestamp":"\#(time)","requestId":"req_\#(id)","message":{"id":"msg_\#(id)","model":"claude-opus-5","content":[],"usage":{"input_tokens":0,"cache_read_input_tokens":99999,"cache_creation_input_tokens":0,"output_tokens":\#(output)}}}"#
    }

    func testEstimatorCalibratesFromLogsAndSavesOnlyNumbers() throws {
        let logs = directory.appendingPathComponent("projects/p1", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        // Every anchor hour has 1000 output tokens: 10 points of five-hour use per 1000 tokens (100 tokens per point).
        var lines: [String] = []
        for hour in 1...3 { lines.append(logLine(now - Double(4 - hour) * 3600 - 1800, id: "h\(hour)", output: 1000)) }
        lines.append(logLine(now - 600, id: "after", output: 500))   // since the newest anchor
        lines.append(logLine(now - 600, id: "after", output: 500))   // a streaming repeat of the same call is one call
        try Data(lines.joined(separator: "\n").utf8).write(to: logs.appendingPathComponent("s.jsonl"))
        let anchorsFile = directory.appendingPathComponent("plan-usage-history.json")
        try file([sample(now - 4 * 3600, fh: 5, sd: 40), sample(now - 3 * 3600, fh: 15, sd: 41), sample(now - 2 * 3600, fh: 25, sd: 42), sample(now - 3000, fh: 35, sd: 43)]).write(to: anchorsFile)
        let root = directory.appendingPathComponent("projects", isDirectory: true)
        let estimator = ClaudeDesktopEstimator(anchorsURL: anchorsFile, stateDirectory: directory) {
            AgentLogScanner(sources: [.init(provider: "claude", root: root, parse: AgentLogParser.claudeEvent)])
        }
        let result = try XCTUnwrap(estimator.current(status: nil, now: now))
        let five = try XCTUnwrap(result.readings.first { $0.id == ClaudeDesktopUsage.fiveHourID })
        XCTAssertEqual(five.anchorPercent, 35)
        XCTAssertEqual(five.usedPercent, 40, accuracy: 0.01, "500 tokens since the anchor at 100 tokens per point; cache reads do not count")
        XCTAssertEqual(five.kind, .estimate)
        let saved = try String(contentsOf: directory.appendingPathComponent("claude-desktop-calibration.json"), encoding: .utf8)
        XCTAssertFalse(saved.contains(secretOrg)); XCTAssertTrue(saved.contains("anchorAt"))
        // A second run (a new process) reuses the saved calibration and reads only the logs since the anchor.
        let again = ClaudeDesktopEstimator(anchorsURL: anchorsFile, stateDirectory: directory) {
            AgentLogScanner(sources: [.init(provider: "claude", root: root, parse: AgentLogParser.claudeEvent)])
        }
        XCTAssertEqual(try XCTUnwrap(again.current(status: nil, now: now)).readings.first?.usedPercent ?? 0, 40, accuracy: 0.01)
        XCTAssertEqual(again.lastAnchors.count, 4)
        // With a fresh status line covering both windows nothing is computed or read.
        let fresh = try statusReading(updatedAt: now - 10)
        XCTAssertNil(again.current(status: fresh, now: now))
    }
}
