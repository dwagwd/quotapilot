import XCTest
import Foundation
@testable import UsageCore
@testable import UsageTransport

/// Grok Build (github.com/xai-org/grok-build). Fixtures follow what its source writes: `~/.grok/logs/unified.jsonl` entries
/// (`xai-grok-telemetry` `LogEntry`) with `shell.turn.inference_done` lines from `xai-grok-shell` turn.rs, and the documented
/// `GROK_HOME` override. Its limits and credit balance are not written locally (`/usage` asks the account), so there is no quota reader.
final class GrokBuildTests: XCTestCase {
    // MARK: Grok Build (xai-org/grok-build): the log lines and the GROK_HOME override, as documented in its source

    /// Two complete `unified.jsonl` entries as `xai-grok-telemetry` writes them (`LogEntry`: ts, src, pid, ver, lvl, sid, msg, ctx), the first from a
    /// call that reported no usage (every token field null), the second a normal call with a fractional `tokens_per_sec`.
    private let grokBuildLines = [
        #"{"ts":"2026-12-05T10:00:01.250Z","src":"shell","pid":4242,"ver":"0.1.211","lvl":"info","sid":"019b-aaaa","msg":"shell.turn.inference_done","ctx":{"loop_index":0,"model_elapsed_ms":900,"elapsed_since_turn_start_ms":950,"ttft_ms":null,"itl_p50_ms":null,"attempts":1,"prompt_tokens":null,"cached_prompt_tokens":null,"completion_tokens":null,"reasoning_tokens":null,"tokens_per_sec":null}}"#,
        #"{"ts":"2026-12-05T10:00:09.500Z","src":"shell","pid":4242,"ver":"0.1.211","lvl":"info","sid":"019b-aaaa","msg":"shell.turn.inference_done","ctx":{"loop_index":1,"model_elapsed_ms":8000,"elapsed_since_turn_start_ms":9100,"ttft_ms":600,"itl_p50_ms":12,"attempts":1,"prompt_tokens":20000,"cached_prompt_tokens":15000,"completion_tokens":800,"reasoning_tokens":300,"tokens_per_sec":108.1}}"#,
        #"{"ts":"2026-12-05T10:00:10.000Z","src":"grok-pager","pid":4300,"ver":"0.1.211","lvl":"info","msg":"pager.render","ctx":{"prompt_tokens":99999}}"#,
    ]

    func testGrokBuildLogLinesAsTheShellWritesThem() throws {
        XCTAssertNil(AgentLogParser.grokEvent(grokBuildLines[0]), "a call without usage counts for nothing")
        let event = try XCTUnwrap(AgentLogParser.grokEvent(grokBuildLines[1]))
        XCTAssertEqual(event.usage.input, 5_000, "prompt_tokens is the whole prompt; the cached part is counted apart")
        XCTAssertEqual(event.usage.cacheRead, 15_000)
        XCTAssertEqual(event.usage.output, 800)
        XCTAssertEqual(event.usage.reasoning, 300)
        XCTAssertEqual(event.dedupeKey, "grok|019b-aaaa|1|2026-12-05T10:00:09.500Z")
        XCTAssertEqual(event.timestamp, AgentLogParser.timestamp("2026-12-05T10:00:09.500Z"))
        XCTAssertNil(AgentLogParser.grokEvent(grokBuildLines[2]), "other messages never count, whatever their context holds")
    }

    #if !os(Windows)
    func testGrokHomeOverrideMovesTheLogFolder() throws {
        let home = URL(fileURLWithPath: "/home/someone", isDirectory: true)
        XCTAssertEqual(AgentLogScanner.grokHome(home: home, environment: [:]).path, "/home/someone/.grok")
        XCTAssertEqual(AgentLogScanner.grokHome(home: home, environment: ["GROK_HOME": ""]).path, "/home/someone/.grok", "empty means unset, as in Grok Build")
        XCTAssertEqual(AgentLogScanner.grokHome(home: home, environment: ["GROK_HOME": "/data/grok"]).path, "/data/grok")
        let grokSource = { (env: [String: String]) in AgentLogScanner.defaultSources(home: home, environment: env).first { $0.provider == "grok" }! }
        XCTAssertEqual(grokSource([:]).root.path, "/home/someone/.grok/logs")
        XCTAssertEqual(grokSource(["GROK_HOME": "/data/grok"]).root.path, "/data/grok/logs")
        // The override reaches the sources the apps really use, too.
        let overridden = AgentLogScanner.defaultSources(home: home, overrides: .none, environment: ["GROK_HOME": "/data/grok"], fs: LocatorFileSystem(exists: { _ in false }, entries: { _ in [] }))
        XCTAssertEqual(overridden.first { $0.provider == "grok" }?.root.path, "/data/grok/logs")
    }

    #endif

    func testScannerReadsGrokBuildTokensFromAFolderGivenByGrokHome() throws {
        let grokHome = FileManager.default.temporaryDirectory.appendingPathComponent("qp-grok-" + UUID().uuidString, isDirectory: true)
        let logs = grokHome.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: grokHome) }
        try (grokBuildLines.joined(separator: "\n") + "\n").write(to: logs.appendingPathComponent("unified.jsonl"), atomically: true, encoding: .utf8)
        let home = URL(fileURLWithPath: "/nonexistent-home", isDirectory: true)
        let grok = AgentLogScanner.defaultSources(home: home, environment: ["GROK_HOME": grokHome.path]).filter { $0.provider == "grok" }
        let scanner = AgentLogScanner(sources: grok)
        let start = try XCTUnwrap(AgentLogParser.timestamp("2026-12-05T00:00:00Z"))
        let events = scanner.scan(windowStart: start)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.provider, "grok")
        XCTAssertEqual(events.first?.usage.output, 800)
        var ledger = AgentTokenLedger()
        for event in events { ledger.add(event) }
        let total = try XCTUnwrap(ledger.summary(since: start, now: start + 86_400)["grok"])
        XCTAssertEqual(total.input, 5_000)
        XCTAssertEqual(total.cacheRead, 15_000)
        XCTAssertEqual(total.output, 800)
    }

    func testInstalledGrokBuildIsFoundByItsOverrideFolder() {
        XCTAssertEqual(AgentCatalog.installedAgents(home: "/h", environment: ["GROK_HOME": "/data/grok"], exists: { $0 == "/data/grok" }), ["grok"])
        XCTAssertEqual(AgentCatalog.installedAgents(home: "/h", environment: ["GROK_HOME": "/data/grok"], exists: { _ in false }), [])
        XCTAssertEqual(AgentCatalog.installedAgents(home: "/h", environment: [:], exists: { $0 == "/h/.grok" }), ["grok"])
    }

    func testDoctorChecksOnlyPathAndTheLogFileOfGrokBuild() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-home-" + UUID().uuidString, isDirectory: true)
        let custom = FileManager.default.temporaryDirectory.appendingPathComponent("qp-groktest-" + UUID().uuidString, isDirectory: true)
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("qp-state-" + UUID().uuidString, isDirectory: true)
        for dir in [home, custom.appendingPathComponent("logs"), state] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { for dir in [home, custom, state] { try? FileManager.default.removeItem(at: dir) } }
        let grokOnPath: (String) -> Bool = { URL(fileURLWithPath: $0).lastPathComponent == (AgentLocator.isWindowsHost ? "grok.exe" : "grok") }
        let fs = LocatorFileSystem(exists: { _ in false }, entries: { _ in [] })
        var report = DoctorReport.make(version: "test", environment: [:], home: home.path, overrides: .none, fs: fs, windows: false)
        let settings = WidgetSettings()
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/none"], now: 2_000_000_000, isRunnable: { _ in false })
        XCTAssertEqual(report.usageSources.first { $0.id == "grok" }?.state, "cliNotOnPath")
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/tools"], now: 2_000_000_000, isRunnable: grokOnPath)
        XCTAssertEqual(report.usageSources.first { $0.id == "grok" }?.state, "waitingForLog", "`grok` on PATH, no log yet")
        try "{}\n".write(to: custom.appendingPathComponent("logs/unified.jsonl"), atomically: true, encoding: .utf8)
        report.inspectUsageSources(settings: settings, stateDirectory: state, environment: ["PATH": "/tools", "GROK_HOME": custom.path], now: 2_000_000_000, isRunnable: grokOnPath)
        let found = try XCTUnwrap(report.usageSources.first { $0.id == "grok" })
        XCTAssertEqual(found.state, "logFound")
        XCTAssertTrue(found.fileExists)
        XCTAssertNotNil(found.lastWriteAt)
    }
}
