import XCTest
@testable import UsageCore

/// Synthetic recordings in the format of Gemini CLI's `chatRecordingService.ts` (`google-gemini/gemini-cli`, main, 2026-12-25).
final class GeminiRecordingTests: XCTestCase {
    private var home = URL(fileURLWithPath: "/")
    private let start = 1_798_000_000.0

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-gemini-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func line(_ id: String, at offset: Double, model: String?, input: Int) -> String {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: start + offset))
        let name = model.map { #","model":"\#($0)""# } ?? ""
        return #"{"id":"\#(id)","timestamp":"\#(stamp)","type":"gemini","content":""\#(name),"tokens":{"input":\#(input),"output":10,"cached":0,"thoughts":0,"tool":0,"total":\#(input + 10)}}"# + "\n"
    }

    private func write(_ text: String, to path: String) throws {
        let url = home.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func scanner(_ environment: [String: String] = [:]) -> AgentLogScanner {
        AgentLogScanner(sources: AgentLogScanner.defaultSources(home: home, environment: environment).filter { $0.provider == "gemini" })
    }

    func testGeminiCLIHomeMovesTheRecordings() throws {
        let moved = home.appendingPathComponent("moved", isDirectory: true)
        try write(line("a", at: 60, model: "gemini-3.8-flash", input: 100), to: "moved/.gemini/tmp/work/chats/session-2026-12-23T00-00-aaaaaaaa.jsonl")
        XCTAssertEqual(scanner().scan(windowStart: start).count, 0)
        XCTAssertEqual(scanner(["GEMINI_CLI_HOME": ""]).scan(windowStart: start).count, 0, "empty means unset, as in Gemini CLI")
        XCTAssertEqual(scanner(["GEMINI_CLI_HOME": moved.path]).scan(windowStart: start).map(\.usage.input), [100])
        XCTAssertEqual(AgentCatalog.installedAgents(home: "/h", environment: ["GEMINI_CLI_HOME": "/data"], exists: { $0 == "/data/.gemini" }), ["gemini"])
        XCTAssertEqual(AgentCatalog.installedAgents(home: "/h", environment: ["GEMINI_CLI_HOME": "/data"], exists: { $0 == "/data" }), [])
    }

    func testASubagentCountsTowardItsParentSession() throws {
        let parent = "0a1b2c3d-1111-2222-3333-444455556666", orphan = "ffffffff-1111-2222-3333-444455556666"
        try write(line("a", at: 60, model: "gemini-3.8-flash", input: 100), to: ".gemini/tmp/work/chats/session-2026-12-23T00-00-0a1b2c3d.jsonl")
        try write(line("b", at: 90, model: "gemini-3.8-flash", input: 30), to: ".gemini/tmp/work/chats/\(parent)/child.jsonl")
        try write(line("c", at: 95, model: "gemini-3.8-flash", input: 7), to: ".gemini/tmp/work/chats/\(orphan)/child.jsonl")
        let events = scanner().scan(windowStart: start).sorted { $0.timestamp < $1.timestamp }
        XCTAssertEqual(events.map(\.usage.input), [100, 30, 7])
        XCTAssertEqual(events.map(\.session), ["session-2026-12-23T00-00-0a1b2c3d", "session-2026-12-23T00-00-0a1b2c3d", orphan])
        XCTAssertEqual(events.map(\.subagent), [false, true, true])
        XCTAssertEqual(Set(events.map(\.project)), ["work"])
    }

    func testAReplyWithoutAModelTakesTheLastOneNamed() throws {
        let path = ".gemini/tmp/work/chats/session-2026-12-23T00-00-aaaaaaaa.jsonl"
        let first = line("a", at: 60, model: "gemini-3.8-flash", input: 100) + line("b", at: 70, model: nil, input: 20)
        try write(first, to: path)
        let scan = scanner()
        let model = ModelIdentity.normalize("gemini-3.8-flash")
        XCTAssertEqual(scan.scan(windowStart: start).map(\.model), [model, model])
        // The same when the line arrives in a later scan.
        try write(first + line("c", at: 80, model: nil, input: 5), to: path)
        XCTAssertEqual(scan.scan(windowStart: start).map(\.model), [model])
    }

    /// A recording is read backwards in chunks of 4 MB: the model stands in an older chunk than the reply, before or inside the window.
    func testAReplyFindsItsModelInAnEarlierChunk() throws {
        let model = ModelIdentity.normalize("gemini-3.8-flash")
        func filler(at offset: Double) -> String {
            let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: start + offset))
            return String(repeating: #"{"id":"u","timestamp":"\#(stamp)","type":"user","content":"\#(String(repeating: "x", count: 100_000))"}"# + "\n", count: 45)
        }
        let path = ".gemini/tmp/work/chats/session-2026-12-23T00-00-aaaaaaaa.jsonl"
        try write(line("a", at: 60, model: "gemini-3.8-flash", input: 100) + filler(at: 65) + line("b", at: 70, model: nil, input: 20), to: path)
        XCTAssertEqual(scanner().scan(windowStart: start).sorted { $0.timestamp < $1.timestamp }.map(\.model), [model, model])
        // The newest chunk also holds a reply from before the window, so only the search for the model goes on.
        try write(line("a", at: -90, model: "gemini-3.8-flash", input: 100) + filler(at: -80) + line("old", at: -60, model: nil, input: 5)
                  + line("b", at: 70, model: nil, input: 20), to: path)
        let events = scanner().scan(windowStart: start)
        XCTAssertEqual(events.map(\.usage.input), [20])
        XCTAssertEqual(events.map(\.model), [model])
    }

    /// The first scan has nothing to look a model up for and stops at the newest chunk; the reply arrives later.
    func testALaterReplyFindsAModelTheFirstScanDidNotReach() throws {
        let model = ModelIdentity.normalize("gemini-3.8-flash")
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: start - 80))
        let filler = String(repeating: #"{"id":"u","timestamp":"\#(stamp)","type":"user","content":"\#(String(repeating: "x", count: 100_000))"}"# + "\n", count: 45)
        let path = ".gemini/tmp/work/chats/session-2026-12-23T00-00-aaaaaaaa.jsonl"
        let first = line("a", at: -90, model: "gemini-3.8-flash", input: 100) + filler + line("old", at: -60, model: nil, input: 5)
        try write(first, to: path)
        let scan = scanner()
        XCTAssertEqual(scan.scan(windowStart: start).count, 0)
        try write(first + line("b", at: 70, model: nil, input: 20), to: path)
        XCTAssertEqual(scan.scan(windowStart: start).map(\.model), [model])
        // Found once, it is carried on without another search.
        try write(first + line("b", at: 70, model: nil, input: 20) + line("c", at: 80, model: nil, input: 5), to: path)
        XCTAssertEqual(scan.scan(windowStart: start).map(\.model), [model])
        XCTAssertLessThan(scan.lastScanBytes, 100_000)
    }
}
