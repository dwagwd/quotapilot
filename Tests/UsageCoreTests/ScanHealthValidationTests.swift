import XCTest
@testable import UsageCore
@testable import UsageTransport

/// QP-A-11: damaged or misplaced scan-health files are refused, never trusted and never a crash, and the legacy cleanup removes plain files only.
final class ScanHealthValidationTests: XCTestCase {
    private var directory: URL!
    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-scanhealth-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func source(_ provider: String = "codex", state: String = "ok", files: Int = 3, detail: String? = nil) -> AgentLogScanner.SourceReport {
        .init(state: state, provider: provider, linked: false, external: false, files: files, unreadableFiles: 0, detail: detail)
    }
    private func write(_ status: AgentScanStatus, as component: String) throws {
        try JSONEncoder().encode(status).write(to: AgentScanHealth.statusFile(directory, by: component))
    }

    func testAGoodFileLoadsAndIsPrivate() throws {
        AgentScanHealth.record([source()], by: "app", now: 100, directory: directory, log: AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal }))
        XCTAssertEqual(AgentScanHealth.load(directory, by: "app")?.sources.first?.provider, "codex")
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: AgentScanHealth.statusFile(directory, by: "app").path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        #endif
    }

    func testTheOtherProgramsFileCopiedOverIsRefusedAndDoctorKeepsWorking() throws {
        let app = AgentScanStatus(at: 100, by: "app", sources: [source()])
        try write(app, as: "app"); try write(app, as: "cli")   // the app's status copied over the CLI's: both say "app"
        XCTAssertNotNil(AgentScanHealth.load(directory, by: "app"))
        XCTAssertNil(AgentScanHealth.load(directory, by: "cli"))
        XCTAssertEqual(AgentScanHealth.loadAll(directory).map(\.by), ["app"])
        var report = DoctorReport.make(version: "t", environment: [:], home: "/home/dan", overrides: .none, fs: .real, windows: false)
        report.scanStatuses = [app, app]   // even two statuses with the same component cannot trap the JSON
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: report.json()))
    }

    func testFutureSchemaMalformedAndOutOfRangeValuesAreRefused() throws {
        var future = AgentScanStatus(at: 100, by: "app", sources: [source()]); future.v = 2
        try write(future, as: "app"); XCTAssertNil(AgentScanHealth.load(directory, by: "app"))
        for bad in [AgentScanStatus(at: .nan, by: "app", sources: []), AgentScanStatus(at: -1, by: "app", sources: []),
                    AgentScanStatus(at: 1, by: "app", sources: [source("bad provider/x")]), AgentScanStatus(at: 1, by: "app", sources: [source(state: "mystery")]),
                    AgentScanStatus(at: 1, by: "app", sources: [source(files: -5)]), AgentScanStatus(at: 1, by: "app", sources: [source(files: Int.max)]),
                    AgentScanStatus(at: 1, by: "app", sources: [source(detail: String(repeating: "x", count: 500))]),
                    AgentScanStatus(at: 1, by: "app", sources: [source(detail: "line\nbreak")]),
                    AgentScanStatus(at: 1, by: "app", sources: [source(), source()]),
                    AgentScanStatus(at: 1, by: "app", sources: Array(repeating: 0, count: 17).map { source("p\($0)") })] {
            XCTAssertFalse(AgentScanHealth.valid(bad, by: "app"))
        }
        try Data("{not json".utf8).write(to: AgentScanHealth.statusFile(directory, by: "app")); XCTAssertNil(AgentScanHealth.load(directory, by: "app"))
        try Data(repeating: 0x20, count: 200_000).write(to: AgentScanHealth.statusFile(directory, by: "app")); XCTAssertNil(AgentScanHealth.load(directory, by: "app"), "too big")
    }

    func testADirectoryOrALinkAtTheStatusNameIsNotRead() throws {
        let file = AgentScanHealth.statusFile(directory, by: "cli")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        XCTAssertNil(AgentScanHealth.load(directory, by: "cli"))
    }

    func testTheLegacyCleanupRemovesAPlainFileOnly() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        let legacy = directory.appendingPathComponent("agent-scan.json")
        try Data("{}".utf8).write(to: legacy)
        AgentScanHealth.record([source()], by: "app", now: 1, directory: directory, log: log)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path), "a plain legacy file is removed")
        // A folder under that name, with content, survives (and nothing is removed recursively).
        try? FileManager.default.removeItem(at: AgentScanHealth.statusFile(directory, by: "app"))
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: legacy.appendingPathComponent("precious.txt"))
        AgentScanHealth.record([source()], by: "cli", now: 2, directory: directory, log: log)
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("precious.txt").path))
    }

    func testAnUnlistedFolderCountOutOfRangeIsRefused() {
        for count in [-1, 10_000_001, Int.max] {
            var bad = source(); bad.unlistedFolders = count
            XCTAssertFalse(AgentScanHealth.valid(AgentScanStatus(at: 1, by: "app", sources: [bad]), by: "app"))
        }
        var good = source(); good.unlistedFolders = 2
        XCTAssertTrue(AgentScanHealth.valid(AgentScanStatus(at: 1, by: "app", sources: [good]), by: "app"))
    }

    /// `stats` warns and names `doctor`, which reads the saved file: the counts must be there at once, not after the refresh time.
    func testAChangedCountIsSavedAtOnceAndAPartialSourceIsLoggedOnce() {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func record(_ report: AgentLogScanner.SourceReport, _ now: Double) -> [String] {
            AgentScanHealth.record([report], by: "cli", now: now, directory: directory, log: log)
        }
        func saved() -> AgentLogScanner.SourceReport? { AgentScanHealth.load(directory, by: "cli")?.sources.first }
        XCTAssertEqual(record(source(), 100), [])
        var partial = source(); partial.unlistedFolders = 2
        XCTAssertEqual(record(partial, 101), ["partial:codex"])
        XCTAssertEqual(saved()?.unlistedFolders, 2)
        partial.unreadableFiles = 1
        XCTAssertEqual(record(partial, 102), [], "not repeated")
        XCTAssertEqual(saved()?.unreadableFiles, 1)
        XCTAssertEqual(record(source(), 103), [])
        XCTAssertNil(saved()?.unlistedFolders)
        // One unreadable file is enough, and a source that becomes readable again but not whole says both.
        var oneFile = source(); oneFile.unreadableFiles = 1
        XCTAssertEqual(record(oneFile, 104), ["partial:codex"])
        var failed = source(state: "unreadable"); failed.unlistedFolders = 2
        XCTAssertEqual(record(failed, 105), ["problem:codex"])
        XCTAssertEqual(record(partial, 106), ["recovered:codex", "partial:codex"])
    }

    func testAShorterScanKeepsTheCountsOfALongerOne() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func record(_ report: AgentLogScanner.SourceReport, _ now: Double, hours: Double) -> [String] {
            AgentScanHealth.record([report], by: "cli", now: now, window: hours * 3600, directory: directory, log: log)
        }
        func unreadable() -> Int? { AgentScanHealth.load(directory, by: "cli")?.sources.first?.unreadableFiles }
        var partial = source(); partial.unreadableFiles = 3
        XCTAssertEqual(record(partial, 1_000, hours: 720), ["partial:codex"])
        XCTAssertEqual(record(source(), 2_000, hours: 24), [])
        XCTAssertEqual(unreadable(), 3, "24 hours say nothing about the older files")
        XCTAssertEqual(record(source(), 1_000 + 86_000, hours: 24), [])
        XCTAssertEqual(unreadable(), 3, "a refreshed file keeps the time of the count")
        XCTAssertEqual(record(source(), 1_000 + 86_400, hours: 24), [])
        XCTAssertEqual(unreadable(), 0, "not for ever")
        XCTAssertEqual(record(partial, 100_000, hours: 720), ["partial:codex"])
        XCTAssertEqual(record(source(), 100_100, hours: 720), [])
        XCTAssertEqual(unreadable(), 0, "as long a scan replaces the counts")
        var more = source(); more.unreadableFiles = 1
        XCTAssertEqual(record(more, 100_200, hours: 1), ["partial:codex"])
        XCTAssertEqual(record(source(state: "denied"), 100_300, hours: 1), ["problem:codex"], "a problem is never hidden")
    }

    /// Each count is kept for itself, and a longer scan with the same counts is saved at once (all within the 15 minutes between refreshes).
    func testCountsOfALongerScanSurviveOtherAndEqualCounts() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func record(_ report: AgentLogScanner.SourceReport, _ now: Double, hours: Double) {
            AgentScanHealth.record([report], by: "cli", now: now, window: hours * 3600, directory: directory, log: log)
        }
        func counts() throws -> [Int] {
            let saved = try XCTUnwrap(AgentScanHealth.load(directory, by: "cli")?.sources.first)
            return [saved.unreadableFiles, saved.unlistedFolders ?? 0]
        }
        var files = source(), folders = source()
        files.unreadableFiles = 3; folders.unlistedFolders = 1
        record(files, 1_000, hours: 720)
        record(folders, 1_100, hours: 24)
        XCTAssertEqual(try counts(), [3, 1], "a new kind of count does not clear the other")
        record(source(), 1_200, hours: 24)
        XCTAssertEqual(try counts(), [3, 1])
        record(source(), 1_300, hours: 720)
        XCTAssertEqual(try counts(), [0, 0])

        record(files, 2_000, hours: 24)
        record(files, 2_100, hours: 720)
        record(source(), 2_200, hours: 24)
        XCTAssertEqual(try counts(), [3, 0], "the longer scan saw the same counts")

        // Found by a short scan shortly before the day of the longer one is over: it still counts for a day.
        record(files, 200_000, hours: 720)
        record(folders, 286_000, hours: 24)
        record(source(), 286_500, hours: 1)
        XCTAssertEqual(try counts(), [3, 1])
        record(source(), 286_000 + 86_400, hours: 1)
        XCTAssertEqual(try counts(), [0, 0])
    }

    /// 24 hours do not open the older files, so they say nothing about files that a longer scan could not read.
    func testAShorterScanDoesNotEndAnUnreadableSource() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func record(_ report: AgentLogScanner.SourceReport, _ now: Double, hours: Double) -> [String] {
            AgentScanHealth.record([report], by: "cli", now: now, window: hours * 3600, directory: directory, log: log)
        }
        func saved() throws -> AgentLogScanner.SourceReport { try XCTUnwrap(AgentScanHealth.load(directory, by: "cli")?.sources.first) }
        var all = source(state: "unreadable"); all.files = 3; all.unreadableFiles = 3
        var short = source(); short.files = 3
        XCTAssertEqual(record(all, 1_000, hours: 720), ["problem:codex"])
        XCTAssertEqual(record(short, 1_060, hours: 24), [])
        XCTAssertEqual(try saved().state, "unreadable")
        XCTAssertEqual(try saved().unreadableFiles, 3)
        // The short scan is refused a recent file too: the longer scan's span still holds.
        XCTAssertEqual(record(all, 1_120, hours: 24), [])
        XCTAssertEqual(record(short, 1_180, hours: 24), [])
        XCTAssertEqual(try saved().unreadableFiles, 3)
        // A new file can be read: no longer all of them, so the source is partial, with the count kept.
        short.files = 4
        XCTAssertEqual(record(short, 1_240, hours: 24), ["recovered:codex", "partial:codex"])
        XCTAssertEqual(try saved().unreadableFiles, 3)
        // Only a scan as long clears the count.
        XCTAssertEqual(record(short, 1_300, hours: 720), [])
        XCTAssertEqual(try saved().unreadableFiles, 0)
        // Two of three files gone: the count of a partial source does not make it unreadable as a whole.
        var partial = source(); partial.files = 4; partial.unreadableFiles = 3
        XCTAssertEqual(record(partial, 2_000, hours: 720), ["partial:codex"])
        short.files = 2
        XCTAssertEqual(record(short, 2_060, hours: 24), [])
        XCTAssertEqual(try saved().state, "ok")
    }

    /// The same counts found again by a scan as long start their day anew, also between two refreshes of the file.
    func testCountsFoundAgainStartTheirDayAnew() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        func record(_ report: AgentLogScanner.SourceReport, _ now: Double, hours: Double) {
            AgentScanHealth.record([report], by: "cli", now: now, window: hours * 3600, directory: directory, log: log)
        }
        func unreadable() -> Int? { AgentScanHealth.load(directory, by: "cli")?.sources.first?.unreadableFiles }
        var partial = source(); partial.unreadableFiles = 3
        record(partial, 1_000, hours: 720)
        record(source(), 87_000, hours: 24)
        record(partial, 87_100, hours: 720)
        record(source(), 87_401, hours: 24)
        XCTAssertEqual(unreadable(), 3)
        record(source(), 87_100 + 86_400, hours: 24)
        XCTAssertEqual(unreadable(), 0)
    }

    /// Version 0.12.0 saved the counts but did not log them.
    func testASourceSavedAsPartialByAnOlderVersionIsLoggedOnce() throws {
        let log = AppLog(component: "t", directory: directory.appendingPathComponent("logs"), level: { .normal })
        var partial = source(); partial.unreadableFiles = 3
        try write(AgentScanStatus(at: 100, by: "cli", sources: [partial]), as: "cli")
        func record(_ now: Double) -> [String] { AgentScanHealth.record([partial], by: "cli", now: now, window: 3600, directory: directory, log: log) }
        XCTAssertEqual(record(101), ["partial:codex"])
        XCTAssertEqual(record(102), [])
    }

    func testIncompleteSourcesJSONHoldsCountsOnly() throws {
        var partial = source(); partial.unlistedFolders = 2
        let row = try XCTUnwrap(UsageBreakdown.json(incomplete: UsageBreakdown.incompleteSources([partial, source("claude")])).first)
        XCTAssertEqual(Set(row.keys), ["provider", "state", "unreadableFiles", "unlistedFolders"])
        XCTAssertEqual(row["unlistedFolders"] as? Int, 2)
    }

    /// A day folder that becomes unreadable between two full walks is counted by the next quick scan.
    func testAQuickScanCountsAnUnlistableDayFolder() throws {
        #if os(Windows)
        throw XCTSkip("POSIX permissions")
        #else
        let now = 1_800_000_000.0
        let parts = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: Date(timeIntervalSince1970: now))
        let root = directory.appendingPathComponent("sessions")
        let day = root.appendingPathComponent(String(format: "%04d/%02d/%02d", parts.year!, parts.month!, parts.day!))
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try Data().write(to: day.appendingPathComponent("a.jsonl"))
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: day.path) }
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: { _ in nil })])
        _ = scanner.scan(windowStart: 0, now: now)
        XCTAssertNil(scanner.lastSourceReports.first?.unlistedFolders)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: day.path)
        try XCTSkipIf((try? FileManager.default.contentsOfDirectory(atPath: day.path)) != nil, "permissions are not enforced")
        _ = scanner.scan(windowStart: 0, now: now + 60)
        XCTAssertEqual(scanner.lastSourceReports.first?.unlistedFolders, 1)
        #endif
    }
}
