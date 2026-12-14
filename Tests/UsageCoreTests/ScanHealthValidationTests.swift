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
}
