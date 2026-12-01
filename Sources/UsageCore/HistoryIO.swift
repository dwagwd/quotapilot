import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WinSDK)
import WinSDK
#endif

/// File operations the usage history needs to be safe with several writers (the app, the CLI, the tray's CLI polls).
enum HistoryIO {
    /// Appends with `O_APPEND`, so concurrent appenders never overwrite each other. Windows: seek to the end and write.
    static func append(_ data: Data, to url: URL) -> Bool {
        #if os(Windows)
        // FILE_APPEND_DATA only: every write goes to the end of the file, whatever other writers did meanwhile.
        let handle = url.path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(0x0004), DWORD(0x1 | 0x2 | 0x4), nil, DWORD(4), DWORD(0x80), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return false }
        defer { CloseHandle(handle) }
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var written: DWORD = 0
            return WriteFile(handle, base, DWORD(raw.count), &written, nil) && Int(written) == raw.count
        }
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
        // Write a temporary file, then move it into place only if nothing is there: readers never see a half-written file.
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        let temp = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".tmp-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: temp.path, contents: data) else { return false }
        if (try? FileManager.default.moveItem(at: temp, to: url)) != nil { return true }
        try? FileManager.default.removeItem(at: temp)
        return false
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
                    // Take over only the lock that was seen stale: if its owner or time changed, someone else just took it.
                    let seen = try? String(contentsOf: owner, encoding: .utf8)
                    guard (try? String(contentsOf: owner, encoding: .utf8)) == seen,
                          (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date == modified else { continue }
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
        // A dev build once used a lock directory here; remove it once and carry on.
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue { try? fm.removeItem(at: url) }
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
