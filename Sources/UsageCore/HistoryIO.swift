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

/// Cross-process lock on a lock file, released by the system when the holder's handle closes, which includes its death, so there is no
/// stale lock to take over and no way to delete another holder's lock, however long the holder works. POSIX: `flock`. Windows:
/// `LockFileEx` on the first byte.
enum HistoryLock {
    /// A lock directory of an older build is left alone while it could belong to a live holder. Outside Windows (where only a dev build
    /// ever made one) it goes at once; on Windows, 0.9.15 took over locks older than 60 seconds, so one older than ten minutes is dead's.
    static func legacyLockMayBeRemoved(_ url: URL, now: Date, windows: Bool = HistoryLock.isWindows) -> Bool {
        guard windows else { return true }
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return true }
        return now.timeIntervalSince(modified) > 600
    }
    #if os(Windows)
    static let isWindows = true
    #else
    static let isWindows = false
    #endif

    /// `legacyDirectory: false` is for a lock that no earlier build ever made as a directory (the budget cache lock): a directory at its
    /// path is somebody's data, never removed, and the lock is simply not taken (nil).
    static func with<T>(_ url: URL, timeout: Double = 5, legacyDirectory: Bool = true, beforeAcquire: (() -> Void)? = nil, _ body: () -> T) -> T? {
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let deadline = Date().addingTimeInterval(timeout)
        // Earlier builds used a lock directory here (0.9.15 on Windows, a dev build elsewhere). On Windows an old process may still hold
        // it, so wait until its owner removes it, and take it over only when it is old enough to be a dead holder's. A lock that was never
        // a directory (`legacyDirectory: false`) has no cleanup code at all: whatever is at its path, a directory included, is left alone
        // and opening it as a lock file simply fails (nil), however late it appears.
        if legacyDirectory {
            var isDirectory: ObjCBool = false
            while fm.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                if legacyLockMayBeRemoved(url, now: Date()) { try? fm.removeItem(at: url); break }
                if Date() >= deadline { return nil }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        beforeAcquire?()
        #if os(Windows)
        let handle = url.path.withCString(encodedAs: UTF16.self) {
            // GENERIC_READ | GENERIC_WRITE, shared with every other opener, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL.
            CreateFileW($0, DWORD(0xC0000000), DWORD(0x1 | 0x2 | 0x4), nil, DWORD(4), DWORD(0x80), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        // LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY on one byte at offset 0.
        while !LockFileEx(handle, DWORD(0x2 | 0x1), 0, 1, 0, &overlapped) {
            if Date() >= deadline { return nil }
            Thread.sleep(forTimeInterval: 0.05)
        }
        defer { _ = UnlockFileEx(handle, 0, 1, 0, &overlapped) }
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
