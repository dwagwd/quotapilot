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

    /// Files written by the published 0.11.1 command line (`Tests/Fixtures/before-grok-build`), not by this version.
    /// Renamed there, because git ignores the real names (`cursor.json`, `*.jsonl`) to keep personal data out.
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/before-grok-build/" + name))
    }

    func testSettingsWrittenBy0_11_1LoadAndCanBeReadByItAgain() throws {
        let old = try fixture("cli-config.json")
        let settings = try JSONDecoder().decode(WidgetSettings.self, from: old)
        XCTAssertEqual(settings.routerPreference, .prefer("cursor"))
        XCTAssertEqual(settings.taskAssignments[.web], "cursor"); XCTAssertEqual(settings.taskAssignments[.review], "grok")
        XCTAssertEqual(settings.taskAssignments[.plan], "gemini"); XCTAssertTrue(settings.options.bridges)
        // Saved again by this version: every key and value 0.11.1 wrote is still there, so going back loses nothing.
        let before = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? NSDictionary)
        let after = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? NSDictionary)
        for (key, value) in before { XCTAssertEqual(after[key] as? NSObject, value as? NSObject, "\(key)") }
    }

    func testReadingWrittenFor0_11_1KeepsItsNumbers() throws {
        let snapshot = try JSONDecoder().decode(ProviderSnapshot.self, from: fixture("reading.json"))
        let item = try XCTUnwrap(snapshot.windows().first)
        XCTAssertEqual(snapshot.windows().count, 1)
        XCTAssertEqual(item.id, "cursor:spend:primary"); XCTAssertEqual(item.name, "Grok Build")
        XCTAssertEqual(item.window.usedPercent, 25); XCTAssertEqual(item.window.windowDurationMins, 43200); XCTAssertEqual(item.window.resetsAt, 1_798_925_593)
    }

    func testHistoryWrittenBy0_11_1KeepsItsNumbersAndItsBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("old-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = UsageHistoryFiles(directory: directory), old = try fixture("history-records.txt")
        try old.write(to: files.records)
        let text = HistoryCommand.run([], files: files, now: 1_798_025_600, environment: [:]).stdout
        XCTAssertTrue(text.contains("  Grok Build 30d used 25%"), text); XCTAssertFalse(text.lowercased().contains("cursor"), text)
        XCTAssertEqual(try Data(contentsOf: files.records), old, "reading does not rewrite the file")
    }

    func testBothAgentsAreToldApartInEveryLanguageOfTheRouterLists() {
        for language in WidgetLanguage.allCases {
            let l = L10n(language)
            for key in ["router.preferAgent", "router.notDetected"] {
                let shown = ["cursor", "grok"].map { l.text(key).replacingOccurrences(of: "{0}", with: AgentCatalog.displayName($0)) }
                XCTAssertNotEqual(shown[0], shown[1], "\(language) \(key)")
                XCTAssertTrue(shown[0].contains("Grok Build") && !shown[0].contains("TUI") && shown[1].contains("Grok Build TUI"), "\(language) \(shown)")
            }
        }
    }
}
