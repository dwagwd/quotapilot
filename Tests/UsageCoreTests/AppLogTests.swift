import XCTest
@testable import UsageCore

final class AppLogTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("applog-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testRedactionRemovesFakeSecrets() {
        let secrets = [
            "sk" + "-proj-AbCdEf1234567890abcdefghijklmnop",
            "sk" + "-ant-api03-ZZZZZZZZZZZZZZZZZZZZZZZZZZ",
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop",
            "ghp" + "_0123456789abcdefghijABCDEFGHIJ012345",
            "AKIAABCDEFGHIJKLMNOP",
            "0123456789abcdef0123456789abcdef0123abcd",   // long hex: a secret-shaped token
        ]
        for secret in secrets {
            let out = LogRedactor.redact("codex failed key=\(secret) done", home: nil)
            XCTAssertFalse(out.contains(secret), "leaked: \(secret)")
        }
        let line = LogRedactor.redact("Authorization: Bearer abc.def.ghi-123456 and password=hunter2 and token: tok_12345678 account 123e4567-e89b-12d3-a456-426614174000 mail dan@example.com", home: nil)
        for leaked in ["abc.def.ghi-123456", "hunter2", "tok_12345678", "123e4567-e89b-12d3-a456-426614174000", "dan@example.com"] { XCTAssertFalse(line.contains(leaked), leaked) }
        // Ordinary diagnostics survive.
        XCTAssertEqual(LogRedactor.redact("exit=1 ready=false code=serviceStopped", home: nil), "exit=1 ready=false code=serviceStopped")
    }

    func testHomeFolderBecomesTilde() {
        XCTAssertEqual(LogRedactor.redact("path=C:\\Users\\Dan\\.codex\\x", home: "C:\\Users\\Dan"), "path=~\\.codex\\x")
        XCTAssertEqual(LogRedactor.redact("path=c:/users/dan/.codex", home: "C:\\Users\\Dan"), "path=~/.codex")
        XCTAssertEqual(LogRedactor.redact("/home/dan/Library/x", home: "/home/dan"), "~/Library/x")
    }

    func testWrittenLinesAreRedactedAndNeverHoldTheSecret() throws {
        let log = AppLog(component: "cli", directory: dir, home: "/home/dan", level: { .normal })
        log.info("provider.connect", ["path": "/home/dan/bin/codex", "note": "token=sk" + "-live-SECRETSECRETSECRET1234", "auth": "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sigsigsigsig"])
        let text = try String(contentsOf: log.fileURL)
        XCTAssertTrue(text.contains("~/bin/codex"))
        XCTAssertFalse(text.contains("SECRETSECRET")); XCTAssertFalse(text.contains("/home/dan")); XCTAssertFalse(text.contains("eyJhbGci"))
    }

    func testDebugLinesOnlyAtDebugLevelAndEnvironmentSwitch() throws {
        var level = LogLevel.normal
        let log = AppLog(component: "cli", directory: dir, level: { level })
        log.debug("quiet"); log.info("loud")
        level = .debug; log.debug("detail")
        let text = try String(contentsOf: log.fileURL)
        XCTAssertFalse(text.contains("quiet")); XCTAssertTrue(text.contains("loud")); XCTAssertTrue(text.contains("detail"))
        XCTAssertEqual(AppLog.level(environment: ["QUOTAPILOT_DEBUG": "1"], stored: .normal), .debug)
        XCTAssertEqual(AppLog.level(environment: ["QUOTAPILOT_DEBUG": "0"], stored: .normal), .normal)
        XCTAssertEqual(AppLog.level(environment: [:], stored: .debug), .debug)
        XCTAssertEqual(AppLog.level(environment: [:], stored: nil), .normal)
    }

    func testRotationKeepsAFewSmallFiles() throws {
        let log = AppLog(component: "cli", directory: dir, maxBytes: 600, keep: 3, level: { .normal })
        for i in 0..<60 { log.info("event.\(i)", ["pad": String(repeating: "x", count: 40)]) }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(files, ["cli.log", "cli.log.1", "cli.log.2"])
        for f in files { XCTAssertLessThanOrEqual(try Data(contentsOf: dir.appendingPathComponent(f)).count, 700) }
        let tail = AppLog.tail(5, directory: dir, home: "/nonexistent")
        XCTAssertEqual(tail.count, 5); XCTAssertTrue(tail.last!.contains("event.59"))
    }

    func testTailMergesProcessesAndRedactsAgain() throws {
        let a = AppLog(component: "cli", directory: dir, level: { .normal }), b = AppLog(component: "app", directory: dir, level: { .normal })
        a.info("one"); Thread.sleep(forTimeInterval: 0.01); b.info("two")
        // A line written by an older version that did not redact: reading it back still hides the secret.
        try ("2026-12-02T00:00:00.000Z INFO tray old key=sk" + "-oldoldoldoldoldold1234\n").write(to: dir.appendingPathComponent("tray.log"), atomically: true, encoding: .utf8)
        let lines = AppLog.tail(10, directory: dir)
        XCTAssertEqual(lines.count, 3); XCTAssertTrue(lines[0].contains("tray")); XCTAssertFalse(lines.joined().contains("oldoldold"))
        XCTAssertTrue(lines[1].contains(" cli one")); XCTAssertTrue(lines[2].contains(" app two"))
    }

    #if !os(Windows)
    func testBoundedReadRefusesALinkSwappedInAfterTheListing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("applog-link-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let secret = dir.appendingPathComponent("secret.txt"); try "do not read".write(to: secret, atomically: true, encoding: .utf8)
        let plain = dir.appendingPathComponent("cli.log"); try "line".write(to: plain, atomically: true, encoding: .utf8)
        XCTAssertEqual(AppLog.boundedRead(plain), "line")
        try FileManager.default.removeItem(at: plain)
        try FileManager.default.createSymbolicLink(at: plain, withDestinationURL: secret)
        XCTAssertNil(AppLog.boundedRead(plain), "a link is never followed, even when the listing saw a regular file first")
    }
    #endif

    func testChangedNamesReportKeysNeverValues() {
        var a = WidgetSettings(), b = a
        b.logLevelValue = .debug; b.codexPath = "/secret/path"
        XCTAssertEqual(b.changedNames(from: a), ["codexPath", "logLevel"])
        a = b; XCTAssertEqual(b.changedNames(from: a), [])
    }

    func testLogDirectoryPerOperatingSystem() {
        let home = URL(fileURLWithPath: "/home/u")
        #if os(Linux)
        XCTAssertEqual(AppLog.directory(environment: ["XDG_STATE_HOME": "/state"], home: home).path, "/state/quotapilot/logs")
        #elseif os(macOS)
        XCTAssertEqual(AppLog.directory(environment: [:], home: home).path, "/home/u/Library/Application Support/QuotaPilot/logs")
        #endif
    }
}
