import XCTest
@testable import UsageCore

/// The quota companion's mood (0.10.0 C1). Boundaries: more than 50% left cruises, 20...50 alert, under 20 worried, 0 or a reached limit grounded.
final class CompanionMoodTests: XCTestCase {
    private let now = 1_000_000.0
    private func item(_ id: String, used: Double?, mins: Int? = 300, reached: Bool = false, estimate: Bool = false,
                      observed: Double? = nil, resets: Double? = 1_003_600, name: String? = nil) -> WindowItem {
        var w = WindowItem(id: id, name: name ?? (id.hasPrefix("claude") ? "Claude" : "Codex"),
                           window: QuotaWindow(usedPercent: used, windowDurationMins: mins, resetsAt: resets))
        w.limitReached = reached; w.isEstimate = estimate; w.observedAt = observed
        return w
    }
    private func mood(_ items: [WindowItem], resets: [CompanionReset] = [], mode: WindowsPerAgent = .all, ticked: [String] = []) -> CompanionState {
        Companion.state(items: items, ticked: ticked, mode: mode, resets: resets, now: now)
    }

    func testBoundaries() {
        let cases: [(Double, CompanionMood)] = [
            (0, .cruising), (49.9, .cruising), (50, .alert),       // exactly 50% left is alert, more than 50% left cruises
            (50.1, .alert), (79.9, .alert), (80, .alert),           // exactly 20% left is still alert
            (80.1, .worried), (99, .worried), (99.9, .worried),
            (100, .grounded)]                                      // 0% left
        for (used, expected) in cases {
            XCTAssertEqual(mood([item("codex:primary", used: used)]).mood, expected, "used \(used)")
        }
    }

    func testLimitReachedGroundsBelowFullUsage() {
        let s = mood([item("codex:primary", used: 40, reached: true)])
        XCTAssertEqual(s.mood, .grounded)
        XCTAssertEqual(s.leftPercent, 0)
    }

    func testReportsTheDecidingWindowAndItsResetTime() {
        let s = mood([item("codex:secondary", used: 20, mins: 10080, resets: 1_500_000), item("codex:primary", used: 85, resets: 1_002_000)])
        XCTAssertEqual(s.mood, .worried)
        XCTAssertEqual(s.windowID, "codex:primary")
        XCTAssertEqual(s.resetsAt, 1_002_000)
        XCTAssertEqual(s.leftPercent ?? -1, 15, accuracy: 0.001)
        let object = Companion.jsonObject(s)
        XCTAssertEqual(object["mood"] as? String, "worried")
        XCTAssertEqual(object["window"] as? String, "codex:primary")
        XCTAssertEqual(object["resetsAt"] as? Double, 1_002_000)
    }

    func testWindowsAreNeverAddedTogether() {
        // 5h 60% + weekly 60% would sum past 100, but each is 40% left: alert, not grounded.
        let s = mood([item("codex:primary", used: 60), item("codex:secondary", used: 60, mins: 10080)])
        XCTAssertEqual(s.mood, .alert)
        XCTAssertEqual(s.windowID, "codex:primary", "the shorter window wins a tie")
    }

    func testMixedAgentsTightestWins() {
        let s = mood([item("codex:primary", used: 10), item("claude:five_hour", used: 90)])
        XCTAssertEqual(s.mood, .worried)
        XCTAssertEqual(s.windowID, "claude:five_hour")
        XCTAssertEqual(s.agentName, "Claude")
    }

    func testTickedWindowChoosesItsAgentSoOtherAgentsAreNotConsidered() {
        let items = [item("codex:primary", used: 10), item("claude:five_hour", used: 95)]
        XCTAssertEqual(mood(items, ticked: ["codex:primary"]).mood, .cruising)
        XCTAssertEqual(mood(items).mood, .worried)
    }

    func testTightestModeDecidesTheSame() {
        let items = [item("codex:primary", used: 100), item("codex:secondary", used: 20, mins: 10080)]
        XCTAssertEqual(mood(items, mode: .tightest).mood, .grounded)
        XCTAssertEqual(mood(items, mode: .all).mood, .grounded)
    }

    func testEstimateNeverDecides() {
        XCTAssertEqual(mood([item("claude:five_hour:desktop", used: 99, estimate: true)]).mood, .unknown, "estimate only")
        let s = mood([item("claude:five_hour:desktop", used: 99, estimate: true), item("codex:primary", used: 10)])
        XCTAssertEqual(s.mood, .cruising)
        XCTAssertEqual(s.windowID, "codex:primary")
    }

    func testStaleReadingIsUnknownButAFreshOneStillDecides() {
        let stale = item("claude:five_hour", used: 30, observed: now - 10_000)
        XCTAssertEqual(mood([stale]).mood, .unknown)
        let pastReset = item("claude:five_hour", used: 30, observed: now - 10, resets: now - 1)
        XCTAssertEqual(mood([pastReset]).mood, .unknown, "a reset time already past makes a passive reading stale")
        let s = mood([stale, item("codex:primary", used: 70, observed: now - 10)])
        XCTAssertEqual(s.mood, .alert)
        XCTAssertEqual(s.windowID, "codex:primary")
    }

    func testNoDataAndUnusablePercent() {
        let none = mood([])
        XCTAssertEqual(none, CompanionState(mood: .unknown))
        XCTAssertEqual(mood([item("codex:primary", used: nil)]).mood, .unknown)
        XCTAssertEqual(mood([item("codex:primary", used: 140)]).mood, .unknown, "an out-of-range percent is no reading")
        let object = Companion.jsonObject(none)
        XCTAssertTrue(object["window"] is NSNull)
        XCTAssertTrue(object["resetsAt"] is NSNull)
    }

    func testResetInsideAndOutsideTheWindow() {
        let items = [item("codex:primary", used: 2), item("codex:secondary", used: 60, mins: 10080)]
        for (age, expected) in [(0.0, CompanionMood.celebrating), (299, .celebrating), (300, .celebrating), (300.5, .alert), (3_600, .alert)] {
            let s = mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now - age)])
            XCTAssertEqual(s.mood, expected, "reset \(age)s ago")
        }
        let celebrating = mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now - 60)])
        XCTAssertEqual(celebrating.windowID, "codex:primary")
        XCTAssertEqual(celebrating.resetsAt, 1_003_600)
    }

    func testResetMatchesTrackerKeyAndOnlyShownWindows() {
        let items = [item("codex:primary", used: 2), item("claude:five_hour", used: 10)]
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "codex:primary|abc123", at: now - 5)]).mood, .celebrating)
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "gemini:primary", at: now - 5)]).mood, .cruising, "unknown window")
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "claude:five_hour", at: now - 5)], ticked: ["codex:primary"]).mood, .cruising,
                       "a reset of an agent the card does not show")
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now + 600)]).mood, .cruising, "a reset from the future is ignored")
    }

    func testGroundedBeatsCelebrating() {
        let items = [item("codex:primary", used: 1), item("codex:secondary", used: 100, mins: 10080)]
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now - 5)]).mood, .grounded)
    }

    func testCelebratingNeedsNoFreshReadingOfOtherWindows() {
        let items = [item("codex:primary", used: 0, observed: now - 20)]
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now - 20)]).mood, .celebrating)
    }

    func testStatusJSONGainsOnlyTheCompanionKey() throws {
        // Additive: the object has exactly the three documented keys, all JSON-serialisable.
        let object = Companion.jsonObject(mood([item("codex:primary", used: 30)]))
        XCTAssertEqual(Set(object.keys), ["mood", "window", "resetsAt"])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: object))
    }

    func testEveryLanguageHasEveryMoodLine() {
        for code in WidgetLanguage.allCases.filter({ $0 != .system }).map(\.rawValue) {
            for m in CompanionMood.allCases {
                let text = L10n.table["companion." + m.rawValue]?[code, default: ""] ?? ""
                XCTAssertFalse(text.isEmpty, "\(m) \(code)")
                if m != .unknown { for p in ["{agent}", "{window}"] { XCTAssertTrue(text.contains(p), "\(m) \(code) \(p)") } }
                if [.cruising, .alert, .worried].contains(m) { XCTAssertTrue(text.contains("{left}"), "\(m) \(code)") }
                if code != "en" { XCTAssertNotEqual(text, L10n.table["companion." + m.rawValue]?["en"], "\(m) \(code)") }
            }
        }
    }

    func testLineIsFilledIn() {
        let s = mood([item("codex:primary", used: 28)])
        XCTAssertEqual(L10n(.english).companionLine(s, windowLabel: "5h"), "Pilot is cruising: Codex 5h has 72% left.")
        XCTAssertEqual(L10n(.english).companionLine(CompanionState(mood: .unknown), windowLabel: ""), "Pilot is resting: no fresh quota reading yet.")
        XCTAssertFalse(L10n(.german).companionLine(s, windowLabel: "5h").contains("{"))
    }

    func testCLICompanionCommand() throws {
        let cli = Bundle(for: CompanionMoodTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("quotapilot binary not built next to the tests") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("companion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let process = Process(); process.executableURL = cli; process.arguments = ["companion", "--json"]
        var env = ProcessInfo.processInfo.environment
        env["QUOTAPILOT_HOME"] = home.path; env["HOME"] = home.path; env["CODEX_HOME"] = home.path + "/.codex"
        process.environment = env
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = Pipe()
        try process.run(); process.waitUntilExit()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: pipe.fileHandleForReading.readDataToEndOfFile()) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["mood", "window", "resetsAt"])
    }
}
