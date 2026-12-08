import XCTest
@testable import UsageCore

/// "Windows per agent: Each window / Tightest only". The C# tray holds the same cases (`WindowsPerAgentTests`).
final class WindowsPerAgentTests: XCTestCase {
    private func item(_ id: String, used: Double?, mins: Int?, name: String = "Agent") -> WindowItem {
        WindowItem(id: id, name: name, window: QuotaWindow(usedPercent: used, windowDurationMins: mins, resetsAt: 1_000))
    }
    private let fiveHour = "codex:primary", weekly = "codex:secondary"
    private var codex: [WindowItem] {
        [item("codex:secondary", used: 20, mins: 10080, name: "Codex"), item("codex:primary", used: 100, mins: 300, name: "Codex")]
    }
    private var claude: [WindowItem] { [item("claude:seven_day:desktop", used: 61, mins: 10080, name: "Claude")] }
    private func ids(_ groups: [[WindowItem]]) -> [[String]] { groups.map { $0.map(\.id) } }

    func testAllShowsEveryWindowShortestFirst() {
        let groups = QuotaWindowSelection.groups(items: codex + claude, ticked: [], current: nil, mode: .all)
        XCTAssertEqual(ids(groups), [["codex:primary", "codex:secondary"], ["claude:seven_day:desktop"]])
    }

    func testTightestKeepsOneWindowPerAgent() {
        let groups = QuotaWindowSelection.groups(items: codex + claude, ticked: [], current: nil, mode: .tightest)
        XCTAssertEqual(ids(groups), [["codex:primary"], ["claude:seven_day:desktop"]])
    }

    /// The user's case: only the weekly window is ticked, yet the exhausted 5-hour window must show.
    func testTickingOneWindowChoosesTheAgent() {
        for mode in WindowsPerAgent.allCases {
            let groups = QuotaWindowSelection.groups(items: codex + claude, ticked: ["codex:secondary"], current: "codex:secondary", mode: mode)
            XCTAssertEqual(ids(groups), mode == .all ? [["codex:primary", "codex:secondary"]] : [["codex:primary"]], "\(mode)")
        }
    }

    func testUntickedAgentStaysHiddenAndSelectedAgentAlwaysShows() {
        let groups = QuotaWindowSelection.groups(items: codex + claude, ticked: ["claude:seven_day:desktop"], current: "codex:secondary", mode: .all)
        XCTAssertEqual(ids(groups), [["codex:primary", "codex:secondary"], ["claude:seven_day:desktop"]])
        let only = QuotaWindowSelection.groups(items: codex + claude, ticked: ["claude:seven_day:desktop"], current: nil, mode: .all)
        XCTAssertEqual(ids(only), [["claude:seven_day:desktop"]])
    }

    /// A ticked window the backend no longer reports still chooses its agent.
    func testTickedWindowThatIsGoneStillChoosesTheAgent() {
        let groups = QuotaWindowSelection.groups(items: codex, ticked: ["codex:old_secondary"], current: nil, mode: .all)
        XCTAssertEqual(ids(groups), [["codex:primary", "codex:secondary"]])
    }

    func testAgentWithOneWindow() {
        for mode in WindowsPerAgent.allCases {
            XCTAssertEqual(ids(QuotaWindowSelection.groups(items: claude, ticked: [], current: nil, mode: mode)), [["claude:seven_day:desktop"]])
        }
    }

    func testTightestTieGoesToTheShorterWindow() {
        let tie = [item("codex:secondary", used: 40, mins: 10080), item("codex:primary", used: 40, mins: 300)]
        XCTAssertEqual(QuotaWindowSelection.tightest(tie)?.id, "codex:primary")
        XCTAssertEqual(QuotaWindowSelection.tightest(tie.reversed())?.id, "codex:primary")
        // An unknown duration counts as the longest.
        let unknown = [item("a:x", used: 40, mins: nil), item("a:y", used: 40, mins: 60)]
        XCTAssertEqual(QuotaWindowSelection.tightest(unknown)?.id, "a:y")
    }

    func testStaleWindowsLoseUnlessEveryWindowIsStale() {
        let group = [item("claude:five_hour:primary", used: 95, mins: 300), item("claude:seven_day:primary", used: 30, mins: 10080)]
        XCTAssertEqual(QuotaWindowSelection.tightest(group, isStale: { $0.id == "claude:five_hour:primary" })?.id, "claude:seven_day:primary")
        XCTAssertEqual(QuotaWindowSelection.tightest(group, isStale: { _ in true })?.id, "claude:five_hour:primary")
        XCTAssertEqual(QuotaWindowSelection.tightest(group)?.id, "claude:five_hour:primary")
    }

    func testInvalidPercentagesAreNotTightest() {
        let group = [item("a:x", used: nil, mins: 60), item("a:y", used: 150, mins: 120), item("a:z", used: 3, mins: 300)]
        XCTAssertEqual(QuotaWindowSelection.tightest(group)?.id, "a:z")
        let none = [item("a:y", used: nil, mins: 300), item("a:x", used: nil, mins: 60)]
        XCTAssertEqual(QuotaWindowSelection.tightest(none)?.id, "a:x", "no percentage anywhere: the shortest window")
        XCTAssertNil(QuotaWindowSelection.tightest([]))
    }

    func testAnEstimateNeverBeatsAnExactReading() {
        var estimate = item("claude:seven_day:desktop", used: 95, mins: 10080); estimate.isEstimate = true
        let exact = item("claude:five_hour:primary", used: 92, mins: 300)
        XCTAssertEqual(QuotaWindowSelection.tightest([exact, estimate])?.id, exact.id)
        XCTAssertEqual(QuotaWindowSelection.tightest([estimate, exact], isStale: { $0.id == exact.id })?.id, exact.id, "even a stale exact reading")
        XCTAssertEqual(QuotaWindowSelection.tightest([estimate])?.id, estimate.id, "an estimate wins only when nothing exact exists")
    }

    func testAReachedLimitCountsAsFull() {
        var limited = item("codex:primary", used: 40, mins: 300); limited.limitReached = true
        var noPercent = item("codex:primary", used: nil, mins: 300); noPercent.limitReached = true
        let other = item("codex:secondary", used: 90, mins: 10080)
        XCTAssertEqual(QuotaWindowSelection.tightest([other, limited])?.id, "codex:primary")
        XCTAssertEqual(QuotaWindowSelection.tightest([other, noPercent])?.id, "codex:primary")
    }

    /// Collapse and expand return the card to the same place and never leave the screen.
    func testCardFrameKeepsItsTopRightCornerAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let detailed = CGRect(x: 1100, y: 600, width: 260, height: 146)
        let collapsed = anchoredCardFrame(old: detailed, size: CGSize(width: 330, height: 32), screens: [screen])
        XCTAssertEqual(collapsed.maxX, detailed.maxX); XCTAssertEqual(collapsed.maxY, detailed.maxY)
        for _ in 0..<5 {
            let wide = anchoredCardFrame(old: detailed, size: CGSize(width: 330, height: 32), screens: [screen])
            let back = anchoredCardFrame(old: wide, size: detailed.size, screens: [screen])
            XCTAssertEqual(back, detailed)
        }
        let nearEdge = CGRect(x: 1180, y: 600, width: 260, height: 146)
        let grown = anchoredCardFrame(old: nearEdge, size: CGSize(width: 340, height: 146), screens: [screen])
        XCTAssertLessThanOrEqual(grown.maxX, screen.maxX)
        let off = anchoredCardFrame(old: CGRect(x: 100, y: 600, width: 260, height: 146), size: CGSize(width: 340, height: 146), screens: [screen])
        XCTAssertGreaterThanOrEqual(off.minX, screen.minX)
    }

    func testWindowsAreNeverAddedTogether() {
        // 100% + 20% must not become a "total": the tightest window is shown as it is.
        XCTAssertEqual(QuotaWindowSelection.tightest(codex)?.window.validUsedPercent, 100)
    }

    // MARK: Settings

    func testSettingDefaultsToAllAndOldFilesDecode() throws {
        XCTAssertEqual(WidgetSettings().windowsPerAgentMode, .all)
        var object = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(WidgetSettings())) as? [String: Any])
        object.removeValue(forKey: "windowsPerAgent")
        let old = try JSONDecoder().decode(WidgetSettings.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(old.windowsPerAgent)
        XCTAssertEqual(old.windowsPerAgentMode, .all)
        var settings = WidgetSettings()
        settings.windowsPerAgentMode = .tightest
        XCTAssertEqual(try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings)).windowsPerAgentMode, .tightest)
        settings.windowsPerAgentMode = .all
        XCTAssertNil(settings.windowsPerAgent, "the default is not stored, so older apps see an unchanged file")
        var odd = WidgetSettings(); odd.windowsPerAgent = "banana"
        XCTAssertEqual(odd.windowsPerAgentMode, .all)
        XCTAssertEqual(WindowsPerAgent.parse(" Tightest "), .tightest)
        XCTAssertNil(WindowsPerAgent.parse("sum"))
    }

    func testEveryLanguageHasTheSettingTexts() {
        for code in WidgetLanguage.allCases.filter({ $0 != .system }).map(\.rawValue) {
            for key in ["windowsPerAgent", "windowsPerAgentAll", "windowsPerAgentTightest", "windowsPerAgentHelp"] {
                XCTAssertFalse(L10n.table[key]?[code, default: ""].isEmpty ?? true, "\(key) \(code)")
            }
            let help = L10n.table["windowsPerAgentHelp"]?[code, default: ""] ?? ""
            XCTAssertTrue(help.contains(L10n.table["windowsPerAgentTightest"]?[code, default: "?"] ?? "?"), "help quotes the current tightest label, \(code)")
            XCTAssertTrue(help.contains(L10n.table["windowsPerAgentAll"]?[code, default: "?"] ?? "?"), "help quotes the current each-window label, \(code)")
            XCTAssertFalse(L10n.table["windowsPerAgentHelp"]?[code, default: ""].contains("quotapilot status") ?? true, "the shared help must not promise the CLI status text, \(code)")
            if code != "en" { XCTAssertNotEqual(L10n.table["windowsPerAgentAll"]?[code], L10n.table["windowsPerAgentAll"]?["en"], code) }
        }
    }

    func testConfigCommandStoresTheSettingInTheIsolatedHome() throws {
        let cli = Bundle(for: WindowsPerAgentTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: cli.path), "the CLI is not built next to the tests")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-wpa-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func run(_ args: [String]) throws -> (Int32, String) {
            let process = Process(); process.executableURL = cli; process.arguments = args
            var env = ProcessInfo.processInfo.environment; env["QUOTAPILOT_HOME"] = home.path; process.environment = env
            let out = Pipe(); process.standardOutput = out; process.standardError = Pipe()
            try process.run(); process.waitUntilExit()
            return (process.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        XCTAssertTrue(try run(["config"]).1.contains("windows-per-agent: all"))
        XCTAssertEqual(try run(["config", "windows-per-agent", "tightest"]).0, 0)
        XCTAssertTrue(try run(["config"]).1.contains("windows-per-agent: tightest"))
        XCTAssertEqual(try run(["config", "windows-per-agent", "sum"]).0, 2)
    }
}
