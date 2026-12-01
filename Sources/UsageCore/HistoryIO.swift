import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

/// File operations the usage history needs to be safe with several writers (the app, the CLI, the tray's CLI polls).
enum HistoryIO {
    /// Appends with `O_APPEND`, so concurrent appenders never overwrite each other. Windows: seek to the end and write.
    static func append(_ data: Data, to url: URL) -> Bool {
        #if os(Windows)
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        return (try? handle.write(contentsOf: data)) != nil
        #else
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let written = write(fd, base + offset, raw.count - offset)
                if written < 0 { if errno == EINTR { continue }; return false }
                offset += written
            }
            return true
        }
        #endif
    }

    /// Creates the file only if it does not exist (`O_EXCL`); false when it already exists or cannot be written.
    static func createExclusive(_ data: Data, at url: URL) -> Bool {
        #if os(Windows)
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        return FileManager.default.createFile(atPath: url.path, contents: data)
        #else
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            return write(fd, base, raw.count) == raw.count
        }
        #endif
    }
}

/// Cross-process lock. POSIX: `flock` on a lock file, released by the system when the holder dies, so there is no stale lock to
/// take over and no way to delete another holder's lock. Windows: an atomically created directory with an owner token that only
/// its owner removes; a lock older than `staleAfter` is taken over by renaming it away first.
enum HistoryLock {
    static func with<T>(_ url: URL, timeout: Double = 5, staleAfter: Double = 60, _ body: () -> T) -> T? {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let deadline = Date().addingTimeInterval(timeout)
        #if os(Windows)
        let token = UUID().uuidString
        let owner = url.appendingPathComponent("owner")
        while true {
            do {
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
                try? token.write(to: owner, atomically: false, encoding: .utf8)
                break
            } catch {
                if let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                   Date().timeIntervalSince(modified) > staleAfter {
                    let aside = url.deletingLastPathComponent().appendingPathComponent("usage-history.lock.stale-" + UUID().uuidString)
                    if (try? fm.moveItem(at: url, to: aside)) != nil { try? fm.removeItem(at: aside); continue }
                }
                if Date() >= deadline { return nil }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        defer { if (try? String(contentsOf: owner, encoding: .utf8)) == token { try? fm.removeItem(at: url) } }
        return body()
        #else
        let fd = open(url.path, O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            if Date() >= deadline { return nil }
            Thread.sleep(forTimeInterval: 0.05)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return body()
        #endif
    }
}
