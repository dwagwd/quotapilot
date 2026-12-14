import Foundation

/// A per-installation random value that keeps public identifiers (the opaque ids of unknown windows) stable between processes. It is
/// independent of history recording: it lives in its own private file (mode 0600) in the per-user state folder, which `QUOTAPILOT_HOME`
/// moves for tests and trials, and is created once. Nothing else is derived from it but the hashes of public window ids.
public enum InstallSalt {
    static func fileURL(directory: URL) -> URL { directory.appendingPathComponent("install-salt") }

    /// The folder of this process: the state folder, except under a test runner (XCTest loaded, `QUOTAPILOT_HOME` unset), which gets a
    /// throwaway folder so tests never create the real file.
    static func processDirectory(environment: [String: String] = ProcessInfo.processInfo.environment, underTests: Bool = AppLog.runningUnderTests) -> URL {
        if underTests, (environment["QUOTAPILOT_HOME"] ?? "").isEmpty {
            return FileManager.default.temporaryDirectory.appendingPathComponent("quotapilot-test-salt-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        return Portable.stateDirectory(environment: environment)
    }

    static func lockURL(directory: URL) -> URL { directory.appendingPathComponent("install-salt.lock") }

    /// Test seam: a salt injected for the whole process, so a test never reads or creates a file (set it in `setUp`, nil it in `tearDown`).
    static var injected: String?
    private static let processSalt: String = value()

    /// The salt of this process: the injected one (tests), else the installation's, read once.
    static func processValue() -> String { injected ?? processSalt }

    private static func read(_ url: URL) -> String? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= 32 ? trimmed : nil
    }

    /// The salt of the installation whose state folder is `directory`: read when the file holds a usable value. Otherwise the initialisation
    /// is serialised across processes by a dedicated lock file (never a directory, nothing is ever removed), the file is read again under the
    /// lock (another process may have just made it), and a missing, empty or malformed file is published atomically (a temporary file of mode
    /// 0600 renamed into place), so a reader never sees a partial value. When the folder or the lock is unusable the value is random for
    /// this process only.
    public static func value(directory: URL? = nil, beforePublish: (() -> Void)? = nil) -> String {
        let directory = directory ?? processDirectory()
        let url = fileURL(directory: directory)
        if let good = read(url) { return good }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fresh = UUID().uuidString + UUID().uuidString
        let result = HistoryLock.with(lockURL(directory: directory), timeout: 10, legacyDirectory: false) { () -> String in
            if let good = read(url) { return good }
            beforePublish?()
            Portable.writePrivate(Data(fresh.utf8), to: url)
            return fresh
        }
        return result ?? read(url) ?? fresh
    }
}
