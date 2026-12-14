import XCTest
@testable import UsageCore

/// QP-A-10: the status cache is published under one cross-process lock (the freshness comparison and the replace are one step), written through a
/// retained exclusive handle, and read only from a small regular owner-only file opened without following a link.
final class BudgetCacheSafetyTests: XCTestCase {
    private var directory: URL!
    private var files: UsageHistoryFiles!
    private let now = 1_800_000_000.0

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("qp-cachesafe-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        files = UsageHistoryFiles(directory: directory)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    /// A block that passes the shared invariants (the first valid case of the shared fixture).
    private func block() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/budget-semantic.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let first = try XCTUnwrap((root["cases"] as? [[String: Any]])?.first)
        return try XCTUnwrap(first["block"] as? [String: Any])
    }
    private func storedAt() throws -> Double {
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: BudgetReport.cacheFile(files))) as? [String: Any])
        return try XCTUnwrap(object["at"] as? Double)
    }

    func testAnOlderComputationNeverReplacesANewerOneEvenWhenItIsPausedInsideTheLock() throws {
        let b = try block()
        let paused = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), done = DispatchGroup()
        // The older computation passed the freshness check (nothing was stored yet) and waits just before it publishes.
        done.enter()
        DispatchQueue.global().async {
            BudgetReport.store(b, files: self.files, key: "k", now: self.now, beforePublish: { paused.signal(); release.wait() })
            done.leave()
        }
        XCTAssertEqual(paused.wait(timeout: .now() + 5), .success)
        // The newer computation finishes meanwhile: it has to wait for the lock, so it cannot slip in between the check and the publication.
        done.enter()
        DispatchQueue.global().async { BudgetReport.store(b, files: self.files, key: "k", now: self.now + 10); done.leave() }
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: BudgetReport.cacheFile(files).path), "nothing is published while the first holds the lock")
        release.signal()
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(try storedAt(), now + 10, "the newest entry survives")
        // And the other order: a newer entry first, an older one afterwards.
        BudgetReport.store(b, files: files, key: "k", now: now + 20)
        BudgetReport.store(b, files: files, key: "k", now: now + 5)
        XCTAssertEqual(try storedAt(), now + 20)
        // Another key (another account) is replaced whatever its time.
        BudgetReport.store(b, files: files, key: "other", now: now + 1)
        XCTAssertEqual(try storedAt(), now + 1)
    }

    func testOnlyASmallPrivateRegularFileIsRead() throws {
        let file = BudgetReport.cacheFile(files)
        let data = Data("{}".utf8)
        try data.write(to: file)
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertNil(BudgetReport.readCacheFile(file), "group or world access")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(BudgetReport.readCacheFile(file), data)
        #endif
        try Data(count: BudgetReport.cacheMaxBytes + 1).write(to: file)
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #endif
        XCTAssertNil(BudgetReport.readCacheFile(file), "oversized")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        XCTAssertNil(BudgetReport.readCacheFile(file), "a folder")
    }

    #if !os(Windows)
    func testALinkOrAPipeAtTheCacheNameIsNeverFollowed() throws {
        let file = BudgetReport.cacheFile(files)
        let target = directory.appendingPathComponent("target.json")
        try Data("{\"secret\":1}".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: target.path)
        XCTAssertNil(BudgetReport.readCacheFile(file), "a symbolic link is not read")
        // A store replaces the link as a name; what it pointed to is never written.
        BudgetReport.store(try block(), files: files, key: "k", now: now)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "{\"secret\":1}")
        XCTAssertNotNil(BudgetReport.readCacheFile(file))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(mkfifo(file.path, 0o600), 0)
        XCTAssertNil(BudgetReport.readCacheFile(file), "a pipe is not read, and opening it does not block")
    }
    #endif

    func testAFailedWriteLeavesNoCacheAndNoTemporaryFile() throws {
        let missing = directory.appendingPathComponent("no-such-folder/x.json")
        XCTAssertFalse(Portable.writePrivate(Data("x".utf8), to: missing))
        BudgetReport.store(try block(), files: files, key: "k", now: now)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".tmp") }, [])
    }
}
