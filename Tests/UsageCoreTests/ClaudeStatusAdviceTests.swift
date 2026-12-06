import XCTest
@testable import UsageCore

/// What `quotapilot status` and the apps say about Claude Code's status line. The Windows PC of the report has `~\.claude` with 500 old log
/// files, Codex limits that read fine and a Claude Code that runs on another computer: "connect the status line" cannot work there.
/// The C# tray tests (`ClaudeAdviceTests`) hold the same table.
final class ClaudeStatusAdviceTests: XCTestCase {
    typealias Case = (installed: Bool, recent: Bool, slot: ClaudeStatusAdvice.Slot, reading: Bool, expected: ClaudeStatusAdvice.State)

    func testTheStateFollowsTheFacts() {
        let table: [Case] = [
            (false, false, .free, false, .notInstalled), (false, true, .bridge, true, .notInstalled),
            (true, false, .free, true, .connected), (true, true, .bridge, true, .connected),
            (true, false, .free, false, .remote), (true, false, .bridge, false, .remote), (true, false, .occupied, false, .remote),
            (true, true, .occupied, false, .occupied), (true, true, .bridge, false, .waiting),
            (true, true, .free, false, .available), (true, true, .command, false, .available),
        ]
        for row in table {
            XCTAssertEqual(ClaudeStatusAdvice.state(installed: row.installed, recentSessions: row.recent, slot: row.slot, hasReading: row.reading), row.expected, "\(row)")
        }
    }

    func testTheSkipReasonIsAFixedCode() {
        XCTAssertEqual(ClaudeStatusAdvice.skipReason(installed: false, slot: .free), "notInstalled")
        XCTAssertEqual(ClaudeStatusAdvice.skipReason(installed: true, slot: .bridge), "alreadyConnected")
        XCTAssertEqual(ClaudeStatusAdvice.skipReason(installed: true, slot: .occupied), "statusLineOccupied")
        XCTAssertNil(ClaudeStatusAdvice.skipReason(installed: true, slot: .free))
        XCTAssertNil(ClaudeStatusAdvice.skipReason(installed: true, slot: .command))
    }

    func testTheSlotIsReadFromTheStatusLineFieldOnly() {
        func slot(_ json: String?, _ provider: String = "claude") -> ClaudeStatusAdvice.Slot {
            ClaudeStatusAdvice.slot(settingsJSON: json.map { Data($0.utf8) }, provider: provider)
        }
        XCTAssertEqual(slot(nil), .free)
        XCTAssertEqual(slot("{}"), .free)
        XCTAssertEqual(slot(#"{"statusLine":{}}"#), .free)
        XCTAssertEqual(slot("not json"), .free)
        XCTAssertEqual(slot(#"{"statusLine":false}"#), .occupied)
        XCTAssertEqual(slot(#"{"statusLine":"echo hi"}"#), .occupied)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"static","text":"x"}}"#), .occupied)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"command","command":"echo hi"}}"#), .command)
        XCTAssertEqual(slot(#"{"statusLine":{"command":"echo hi"}}"#), .command)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"command","command":"python C:\\Users\\a\\AppData\\Local\\QuotaPilot\\bridges\\claude-statusline.py"}}"#), .bridge)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"command","command":"'/usr/bin/python3' '/home/a/.local/state/quotapilot/bridges/claude-statusline.py'"}}"#), .bridge)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"command","command":"python /x/bridges/antigravity-statusline.py"}}"#), .command)
        XCTAssertEqual(slot(#"{"statusLine":{"type":"command","command":"python /x/bridges/antigravity-statusline.py"}}"#, "antigravity"), .bridge)
    }

    // MARK: session files

    private func folder(old: Int, recent: Int) throws -> String {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("advice-" + UUID().uuidString)
        let project = root.appendingPathComponent("projects/p1")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        for i in 0..<old {
            let file = project.appendingPathComponent("old\(i).jsonl")
            try Data("{}".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-60 * 86400)], ofItemAtPath: file.path)
        }
        for i in 0..<recent { try Data("{}".utf8).write(to: project.appendingPathComponent("new\(i).jsonl")) }
        return root.appendingPathComponent("projects").path
    }

    func testFiveHundredOldLogFilesAreNotARunningClaudeCode() throws {
        let root = try folder(old: 500, recent: 0)
        XCTAssertFalse(ClaudeStatusAdvice.hasRecentSessions(root: root, now: Date().timeIntervalSince1970))
    }

    func testOneRecentSessionFileMeansItRunsHere() throws {
        let root = try folder(old: 3, recent: 1)
        XCTAssertTrue(ClaudeStatusAdvice.hasRecentSessions(root: root, now: Date().timeIntervalSince1970))
    }

    func testAMissingFolderHasNoSessions() {
        XCTAssertFalse(ClaudeStatusAdvice.hasRecentSessions(root: "/definitely/not/here", now: Date().timeIntervalSince1970))
    }

    func testOtherFilesAreNotSessions() throws {
        let root = try folder(old: 0, recent: 0)
        try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/projects-note.txt"))
        try Data("x".utf8).write(to: URL(fileURLWithPath: root + "/p1/notes.txt"))
        XCTAssertFalse(ClaudeStatusAdvice.hasRecentSessions(root: root, now: Date().timeIntervalSince1970))
    }

    // MARK: texts

    func testTheHintsExistInEveryLanguageAndSayWhereTheStatusLineWorks() {
        for language in WidgetLanguage.allCases where language != .system {
            let l = L10n(language)
            for key in ["claudeHintRemote", "claudeHintRemoteEstimate", "claudeHintWaiting", "claudeHintOccupied", "claudeStateWaiting", "claudeStateRemote", "claudeStateOccupied"] {
                XCTAssertNotEqual(l.text(key), key, "\(key) \(language.rawValue)")
                if language != .english { XCTAssertNotEqual(l.text(key), L10n(.english).text(key), "\(key) \(language.rawValue)") }
            }
        }
        let remote = L10n(.english).text("claudeHintRemote")
        XCTAssertTrue(remote.contains("only works where Claude Code itself runs"))
        XCTAssertFalse(remote.contains("estimate"), "the plain hint never promises an estimate that is not shown")
        XCTAssertTrue(remote.contains("QuotaPilot on the computer that runs Claude Code"))
        let withEstimate = L10n(.english).text("claudeHintRemoteEstimate")
        XCTAssertTrue(withEstimate.contains("desktop estimate is shown here"))
        XCTAssertTrue(withEstimate.contains("QuotaPilot on the computer that runs Claude Code"))
    }

    func testNoLanguageOfThePlainRemoteHintMentionsTheEstimate() {
        // The estimate clause is the only difference: the plain text is shorter in every language.
        for language in WidgetLanguage.allCases where language != .system {
            let l = L10n(language)
            XCTAssertLessThan(l.text("claudeHintRemote").count, l.text("claudeHintRemoteEstimate").count, language.rawValue)
            XCTAssertFalse(l.text("claudeHintRemote").isEmpty)
        }
    }

    func testTheStatusLineMentionsTheEstimateOnlyWhenOneIsShown() {
        let with = ClaudeStatusAdvice.statusLine(for: .remote, hasEstimate: true) ?? ""
        let without = ClaudeStatusAdvice.statusLine(for: .remote, hasEstimate: false) ?? ""
        XCTAssertTrue(with.contains("the desktop estimate is shown here"))
        XCTAssertFalse(without.contains("estimate"))
        XCTAssertTrue(without.hasSuffix("QuotaPilot on the computer that runs Claude Code shows the real quota."))
        XCTAssertNil(ClaudeStatusAdvice.statusLine(for: .connected, hasEstimate: true))
        XCTAssertNotNil(ClaudeStatusAdvice.statusLine(for: .available, hasEstimate: false))
    }

    func testARecentSessionIsFoundAmongThousandsOfOldOnesWhateverTheOrder() {
        // 6,000 old files list first (the old 5,000-file limit would have stopped there), one recent file last.
        let now = 2_000_000_000.0
        let old = (0..<6_000).map { LocatorFileSystem.Entry("old\($0).jsonl", false) }
        let tree: [String: [LocatorFileSystem.Entry]] = ["/r": [.init("p1", true)], "/r/p1": old + [.init("new.jsonl", false)]]
        let times: [String: Double] = ["/r/p1/new.jsonl": now - 3_600]
        let modified: (String) -> Double? = { times[$0] ?? now - 60 * 86400 }
        XCTAssertTrue(ClaudeStatusAdvice.hasRecentSessions(root: "/r", now: now, modified: modified, entries: { tree[$0] ?? [] }))
        XCTAssertFalse(ClaudeStatusAdvice.hasRecentSessions(root: "/r", now: now, fileLimit: 5000, modified: modified, entries: { tree[$0] ?? [] }),
                       "the old limit would have missed it: that is why the default is high")
        let allOld: (String) -> Double? = { _ in now - 60 * 86400 }
        XCTAssertFalse(ClaudeStatusAdvice.hasRecentSessions(root: "/r", now: now, modified: allOld, entries: { tree[$0] ?? [] }))
    }
}
