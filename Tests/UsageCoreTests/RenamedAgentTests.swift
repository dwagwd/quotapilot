import XCTest
@testable import UsageCore

/// Data written by 0.11.1 and earlier, when the agent `cursor` was still called Cursor, on every path that puts a name in front of a person:
/// the new name is shown, the ids and the stored text stay as they are, and other agents keep their own names.
final class RenamedAgentTests: XCTestCase {
    private let now = 1_800_000_000.0

    func testStatisticsTitlesSavedUnderTheOldName() {
        var store = UsageStatsStore()
        for (id, title) in [("cursor:spend:primary", "Cursor · on-demand spend cap"), ("grok:session", "Grok"), ("codex:primary", "Codex")] {
            store.recordQuota(windowID: id, title: title, used: 10, resetsAt: nil, now: now - 3600)
        }
        XCTAssertEqual(store.shownTitle(windowID: "cursor:spend:primary"), "Grok Build · on-demand spend cap")
        XCTAssertEqual(store.shownTitle(windowID: "grok:session"), "Grok"); XCTAssertEqual(store.shownTitle(windowID: "codex:primary"), "Codex")
        XCTAssertEqual(store.shownTitle(windowID: "never:seen"), "never:seen")
        XCTAssertEqual(store.windowTitles["cursor:spend:primary"], "Cursor · on-demand spend cap", "the stored title is left alone")
    }

    func testHistoryTextShowsNamesAndJSONKeepsIds() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("renamed-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = UsageHistoryFiles(directory: directory)
        var records: [HistoryRecord] = []
        for (agent, window, name) in [("cursor", "cursor:spend:primary", "Cursor"), ("grok", "grok:session:primary", "Grok")] {
            for i in 0...6 {
                records.append(.quota(t: now - 3600 + Double(i) * 600, agent: agent, account: "a", window: window, name: name, durationMins: 10080, used: 10 + Double(i), resetsAt: now + 7200))
            }
        }
        UsageHistoryStore.append(records, to: files)
        let text = HistoryCommand.run([], files: files, now: now, environment: [:]).stdout
        let lines = text.split(separator: "\n").map(String.init)
        for name in ["Grok Build wk ", "Grok Build TUI wk "] {
            let line = try XCTUnwrap(lines.first { $0.hasPrefix("  " + name) }, text)
            XCTAssertTrue(line.contains(" used 16%"), "a gap after the whole name: \(line)")
        }
        XCTAssertFalse(text.contains("Cursor"), text)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(HistoryCommand.run(["--json"], files: files, now: now, environment: [:]).stdout.utf8)) as? [String: Any])
        let windows = try XCTUnwrap(object["windows"] as? [[String: Any]])
        XCTAssertEqual(Set(windows.compactMap { $0["agent"] as? String }), ["cursor", "grok"])
        XCTAssertEqual(Set(windows.compactMap { $0["windowId"] as? String }), ["cursor:spend:primary", "grok:session:primary"])
        XCTAssertTrue(try String(contentsOf: files.records, encoding: .utf8).contains("Cursor"), "stored records are not rewritten")
    }

    func testPinsAndRulesSavedUnderTheOldNameStillWork() throws {
        var settings = WidgetSettings()
        settings.pinnedProviders = ["cursor"]; settings.taskRules = ["web": "cursor", "plan": "gemini"]; settings.routerPreference = .prefer("cursor")
        let stored = try JSONEncoder().encode(settings)
        XCTAssertTrue(String(decoding: stored, as: UTF8.self).contains("cursor"))
        let read = try JSONDecoder().decode(WidgetSettings.self, from: stored)
        XCTAssertEqual(read, settings)
        func window(_ id: String, _ name: String) -> [WindowItem] {
            [WindowItem(id: id, name: name, window: QuotaWindow(usedPercent: 10, windowDurationMins: 300, resetsAt: nil))]
        }
        let sorted = sortQuotaGroups([window("codex:primary", "Codex"), window("grok:session", "Grok Build TUI"), window("cursor:spend:primary", "Grok Build")],
                                     sort: .detected, pinned: read.pinnedProviders ?? [], now: now)
        XCTAssertEqual(sorted.map { $0[0].name }, ["Grok Build", "Codex", "Grok Build TUI"], "the pin follows the id, not the name")
        XCTAssertEqual(read.taskAssignments[.web], "cursor"); XCTAssertEqual(read.taskAssignments[.plan], "gemini")
        XCTAssertEqual(read.routerPreference, .prefer("cursor"))
    }

    func testEveryAgentNameIsWholeAndHasAGapInTextColumns() {
        let names = AgentCatalog.knownIDs.map(AgentCatalog.displayName)
        XCTAssertEqual(Set(names).count, names.count, "no two agents share a name")
        for minimum in [8, 9, 14, 34] {
            let width = TextColumn.width(names, minimum: minimum)
            for name in names {
                let cell = TextColumn.pad(name, to: width)
                XCTAssertTrue(cell.hasPrefix(name + " ")); XCTAssertEqual(cell.count, width)
            }
        }
        XCTAssertEqual(TextColumn.width(["Codex", "Claude"], minimum: 8), 8, "short names keep the usual columns")
        XCTAssertEqual(TextColumn.pad("longer than it", to: 4), "longer than it ")
    }
}
