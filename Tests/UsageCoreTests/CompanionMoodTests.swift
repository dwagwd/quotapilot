import XCTest
@testable import UsageCore
@testable import UsageTransport

/// The quota companion's mood (0.10.0 C1). Boundaries: more than 50% left cruises, 20...50 alert, under 20 worried, a reached limit or exactly 100% used grounded.
final class CompanionMoodTests: XCTestCase {
    override func setUp() { super.setUp(); IsolatedInstallSalt.begin() }
    override func tearDown() { IsolatedInstallSalt.end(); super.tearDown() }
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
            // The mood is decided on the share left rounded to a whole percent (half away from zero), the number the line prints.
            (0, .cruising), (49.4, .cruising), (49.5, .cruising), (49.6, .alert), (50, .alert),   // 50.5% left is 51 (cruising); 50.4 is 50 (alert)
            (79.5, .alert), (80, .alert), (80.5, .alert), (80.6, .worried),                       // 19.5% left is 20 (alert); 19.4 is 19 (worried)
            (99, .worried), (99.4, .worried),
            (99.5, .worried), (99.6, .worried), (99.99, .worried), (100, .grounded)]                          // below 100% used it prints at least 1% left; only 100 grounds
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

    func testACelebrationNeedsAFreshExactReadingOfThatVeryWindow() {
        let reset = [CompanionReset(windowID: "codex:primary", at: now - 20)]
        XCTAssertEqual(mood([item("codex:primary", used: 0, estimate: true)], resets: reset).mood, .unknown, "an estimate is not a reading")
        XCTAssertEqual(mood([item("codex:primary", used: nil)], resets: reset).mood, .unknown, "no used share")
        XCTAssertEqual(mood([item("codex:primary", used: 0)], resets: reset).mood, .celebrating)
    }

    func testCelebratingNeedsNoFreshReadingOfOtherWindows() {
        let items = [item("codex:primary", used: 0, observed: now - 20)]
        XCTAssertEqual(mood(items, resets: [CompanionReset(windowID: "codex:primary", at: now - 20)]).mood, .celebrating)
    }

    func testCompanionObjectHasExactlyTheDocumentedKeys() throws {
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
        XCTAssertEqual(L10n(.english).companionLine(s), "Pilot is cruising: Codex 5h has 72% left.")
        XCTAssertEqual(L10n(.english).companionLine(CompanionState(mood: .unknown)), "Pilot has no signal: no fresh quota reading yet.")
        XCTAssertFalse(L10n(.german).companionLine(s).contains("{"))
    }

    /// What is printed and the mood always agree near a boundary.
    func testPrintedPercentMatchesTheMood() {
        for (used, text, expected) in [(99.5, "1% left", CompanionMood.worried), (49.6, "50% left", .alert), (49.4, "51% left", .cruising), (80.6, "19% left", .worried), (80.5, "20% left", .alert)] {
            let s = mood([item("codex:primary", used: used)])
            XCTAssertEqual(s.mood, expected, "used \(used)")
            XCTAssertTrue(L10n(.english).companionLine(s).contains(text), "used \(used): \(L10n(.english).companionLine(s))")
        }
        for used in [99.6, 99.99] {
            let near = mood([item("codex:primary", used: used)])
            XCTAssertEqual(near.mood, .worried, "\(used)")
            XCTAssertEqual(near.leftPercent, 1, "never 0% below 100% used")
        }
        XCTAssertEqual(mood([item("codex:primary", used: 100)]).leftPercent, 0)
    }

    func testLocalizedWindowTagAndGroundedCountdown() {
        let weekly = mood([item("codex:secondary", used: 100, mins: 10080, resets: now + 7_800)])
        XCTAssertTrue(L10n(.zhHant).companionLine(weekly, now: now).hasPrefix("Pilot 停飛了：Codex 週 已達上限。"))
        XCTAssertFalse(L10n(.english).companionLine(weekly, now: now).contains("wk wk"))
        XCTAssertEqual(L10n(.english).companionLine(weekly, now: now), "Pilot is grounded: Codex wk has reached its limit. Back in 02:10:00.")
        XCTAssertFalse(L10n(.english).companionLine(weekly).contains("Back in"), "no clock, no countdown")
        let unknownLength = mood([item("codex:primary", used: 30, mins: nil)])
        XCTAssertEqual(L10n(.english).companionLine(unknownLength), "Pilot is cruising: Codex has 70% left.")
        XCTAssertEqual(L10n(.german).companionWindowTag(300), "5" + L10n(.german).text("hourShort"))
    }

    func testTightestModeStillCelebratesAResetOfAHiddenWindow() {
        // Weekly just reset (0%), the 5-hour window is at 30%: tightest mode shows only the 5h window, the weekly reset still celebrates.
        let weeklyReset = [item("codex:primary", used: 30), item("codex:secondary", used: 0, mins: 10080, resets: 1_600_000)]
        let s = mood(weeklyReset, resets: [CompanionReset(windowID: "codex:secondary", at: now - 30)], mode: .tightest)
        XCTAssertEqual(s.mood, .celebrating)
        XCTAssertEqual(s.windowID, "codex:secondary")
        XCTAssertEqual(s.resetsAt, 1_600_000)
        // The 5-hour window reset (0%), the weekly one is at 40%.
        let fiveReset = [item("codex:primary", used: 0), item("codex:secondary", used: 40, mins: 10080)]
        XCTAssertEqual(mood(fiveReset, resets: [CompanionReset(windowID: "codex:primary", at: now - 30)], mode: .tightest).mood, .celebrating)
        // Without the reset the same readings are not celebrating, and the other agent stays out.
        XCTAssertEqual(mood(fiveReset, mode: .tightest).mood, .cruising)
        let other = [item("codex:primary", used: 5), item("claude:five_hour", used: 0)]
        XCTAssertEqual(mood(other, resets: [CompanionReset(windowID: "claude:five_hour", at: now - 30)], mode: .tightest, ticked: ["codex:primary"]).mood, .cruising)
    }

    func testNewestResetWinsAndCelebratingOverridesWorried() {
        let items = [item("codex:primary", used: 0), item("codex:secondary", used: 90, mins: 10080), item("claude:five_hour", used: 0)]
        let resets = [CompanionReset(windowID: "codex:primary", at: now - 200), CompanionReset(windowID: "claude:five_hour", at: now - 20)]
        let s = mood(items, resets: resets)
        XCTAssertEqual(s.mood, .celebrating, "celebrating overrides worried")
        XCTAssertEqual(s.windowID, "claude:five_hour", "the newest reset")
        XCTAssertEqual(mood(items, resets: resets.reversed()).windowID, "claude:five_hour", "input order does not matter")
    }

    func testCallerCanSupplyItsOwnStaleness() {
        let items = [item("codex:primary", used: 95, observed: now - 10)]
        XCTAssertEqual(Companion.state(items: items, now: now).mood, .worried)
        XCTAssertEqual(Companion.state(items: items, now: now, isStale: { _ in true }).mood, .unknown, "e.g. a failed Codex poll")
    }

    func testTickedWindowsFromTheSavedSettingsChooseTheAgents() throws {
        var settings = WidgetSettings(); settings.options.windowIDs = ["codex:primary"]
        let decoded = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        let items = [item("codex:primary", used: 10), item("claude:five_hour", used: 95)]
        XCTAssertEqual(Companion.state(items: items, ticked: decoded.options.windowIDs, now: now).mood, .cruising)
    }

    /// Runs the real command in a closed environment: a temporary state folder (the settings file sits where the CLI reads it), an explicit
    /// Codex path (a missing one means no Codex: there is no fallback to the apps), a minimal PATH, agent logs and the Claude desktop
    /// estimate off, and a deadline so a hang fails the test. Foundation ignores $HOME for the real home on macOS, so the command itself
    /// must not walk the agent folders (`companion` skips the estimate).
    private func runCLI(_ arguments: [String], timeout: TimeInterval = 40, codexScript: String? = nil) throws -> (out: Data, status: Int32, seconds: TimeInterval) {
        let cli = Bundle(for: CompanionMoodTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("quotapilot binary not built next to the tests") }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("companion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let state = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": home.path])
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        try Data(#"{"agentLogs":false,"claudeDesktop":false}"#.utf8).write(to: state.appendingPathComponent("cli-config.json"))
        var codex = home.path + "/no-such-codex"
        if let codexScript {
            codex = home.path + "/fake-codex"
            try Data(codexScript.utf8).write(to: URL(fileURLWithPath: codex))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: codex)
        }
        let process = Process(); process.executableURL = cli; process.arguments = arguments
        process.environment = ["QUOTAPILOT_HOME": home.path, "HOME": home.path, "CODEX_HOME": home.path + "/.codex", "CLAUDE_CONFIG_DIR": home.path + "/.claude",
                               "QUOTAPILOT_CODEX_PATH": codex, "PATH": "/usr/bin:/bin"]
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = Pipe()
        let started = Date()
        try process.run()
        var data = Data()
        let reader = DispatchQueue(label: "companion.cli.read"); let done = DispatchSemaphore(value: 0)
        reader.async { data = pipe.fileHandleForReading.readDataToEndOfFile(); done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut { process.terminate(); XCTFail("quotapilot \(arguments.joined(separator: " ")) did not finish in \(timeout) s") }
        process.waitUntilExit()
        return (data, process.terminationStatus, Date().timeIntervalSince(started))
    }

    /// A Codex program that exits at once must give a clean failure, not kill the command with SIGPIPE (exit 141, no output) when it
    /// writes its first request to the dead child. Repeated, because the race only loses some of the time.
    func testCodexThatExitsAtOnceIsACleanFailureNotSIGPIPE() throws {
        for run in 1...20 {
            let (out, status, _) = try runCLI(["companion", "--json"], codexScript: "#!/bin/sh\nexit 0\n")
            XCTAssertEqual(status, 0, "run \(run): exit status (141 means SIGPIPE)")
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any], "run \(run)")
            XCTAssertEqual(object["mood"] as? String, "unknown", "run \(run)")
            XCTAssertNotNil((object["errors"] as? [String: Any])?["codex"], "run \(run): the Codex failure is reported")
        }
    }

    func testAnExplicitMissingCodexPathMeansNoCodexAndNoFallbackToTheApps() {
        let env = ["QUOTAPILOT_CODEX_PATH": "/nonexistent/codex", "PATH": "/usr/bin"]
        #if !os(Windows)
        XCTAssertEqual(UsageClient.executableCandidates(environment: env, home: "/h"), ["/nonexistent/codex"])
        // Without the variable the discovery is unchanged: PATH entries and the app bundles are listed.
        let normal = UsageClient.executableCandidates(environment: ["PATH": "/usr/bin"], home: "/h")
        XCTAssertTrue(normal.contains("/usr/bin/codex"))
        XCTAssertTrue(normal.contains("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"))
        #endif
    }

    func testCLICompanionCommand() throws {
        let (out, _, seconds) = try runCLI(["companion", "--json"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any])
        XCTAssertEqual(object["mood"] as? String, "unknown", "no Codex, no Claude reading in the closed environment")
        XCTAssertTrue(Set(object.keys).isSuperset(of: ["mood", "window", "resetsAt"]))
        XCTAssertLessThan(seconds, 30)
        let (line, _, _) = try runCLI(["companion"])
        XCTAssertTrue(String(decoding: line, as: UTF8.self).hasPrefix("Pilot "))
    }
}
