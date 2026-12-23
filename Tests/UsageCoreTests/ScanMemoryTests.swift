import XCTest
@testable import UsageCore
#if canImport(Darwin)
import Darwin

/// A command-line run has one autorelease pool that is drained only when it exits, so whatever a log read leaves in it stays
/// in memory (0.11.2: over 4 GB for a week of logs). These tests hold one pool around the whole scan, as such a run does.
final class ScanMemoryTests: XCTestCase {
    private let filler = 96, limit = 48   // MiB written, MiB the scan may leave behind

    private func footprint() throws -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        try XCTSkipIf(result != KERN_SUCCESS, "no memory information")
        return Int(info.phys_footprint)
    }
    private func call(_ total: Int) -> String {
        #"{"timestamp":"2026-12-13T00:00:0\#(total).000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"total_tokens":\#(total)},"last_token_usage":{"input_tokens":1000,"cached_input_tokens":0,"output_tokens":100}}}}"# + "\n"
    }
    private func append(_ texts: [String], fillerMiB: Int, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let line = Data((#"{"type":"response_item","pad":""# + String(repeating: "a", count: 1_048_576) + #""}"# + "\n").utf8)
        for _ in 0..<fillerMiB { try autoreleasepool { try handle.write(contentsOf: line) } }
        for text in texts { try handle.write(contentsOf: Data(text.utf8)) }
    }
    /// What `scan` still holds when it returns, measured before the surrounding pool is drained.
    private func growth(_ scan: () -> [AgentTokenEvent]) throws -> (mebibytes: Int, events: Int) {
        try autoreleasepool {
            let before = try footprint()
            let events = scan().count
            return ((try footprint() - before) / 1_048_576, events)
        }
    }

    func testReadingLogsDoesNotKeepTheirContentInMemory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("rollout.jsonl")
        try Data().write(to: file)
        let windowStart = ISO8601DateFormatter().date(from: "2026-12-10T00:00:00Z")!.timeIntervalSince1970
        let scanner = AgentLogScanner(sources: [.init(provider: "codex", root: root, parse: AgentLogParser.codexEvent, parseModel: AgentLogParser.codexModelEvent)])

        try append([call(1)], fillerMiB: filler, to: file)
        let first = try growth { scanner.scan(windowStart: windowStart) }
        XCTAssertEqual(first.events, 1)
        XCTAssertGreaterThanOrEqual(scanner.lastScanBytes, UInt64(filler) * 1_048_576, "the whole file was read")
        XCTAssertLessThan(first.mebibytes, limit, "first read, from the end backwards")

        try append([call(2)], fillerMiB: filler, to: file)
        let second = try growth { scanner.scan(windowStart: windowStart) }
        XCTAssertEqual(second.events, 1)
        XCTAssertGreaterThanOrEqual(scanner.lastScanBytes, UInt64(filler) * 1_048_576, "everything appended was read")
        XCTAssertLessThan(second.mebibytes, limit, "later read of what was appended")
    }
}
#endif
