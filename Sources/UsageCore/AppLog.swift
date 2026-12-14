import Foundation

/// QuotaPilot's own small local log, the same on macOS, Windows and Linux: a few rotating files of about 1 MB in the per-user state
/// folder (`logs/`). It records what the program did (which Codex program was chosen, that the app server exited and with what code, an
/// update check, a setting that was changed by name) so a problem such as "Codex keeps disconnecting" can be traced. It never records a
/// key, token, login file, prompt or account id: every line goes through `LogRedactor` and callers pass names, codes and counts only.
public enum LogLevel: String, Codable, CaseIterable {
    case normal, debug
    public static func parse(_ text: String) -> LogLevel? { LogLevel(rawValue: text.trimmingCharacters(in: .whitespaces).lowercased()) }
}

public enum LogRedactor {
    /// Removes what must never reach a log or copied diagnostics. Applied to every line when written and again when read back.
    public static func redact(_ text: String, home: String? = nil) -> String {
        var out = text
        // Home folder first, so the user name never appears (Windows and POSIX forms alike).
        for h in homeForms(home) where !h.isEmpty { out = replaceCaseInsensitive(out, h, "~") }
        let rules: [(String, String)] = [
            // Authorization headers and `key=value` / `key: value` pairs for anything secret-like.
            (#"(?i)\b(authorization|api[_-]?key|x-api-key|secret|password|passwd|token|access[_-]?token|refresh[_-]?token|id[_-]?token|cookie|session[_-]?key)\b(["']?\s*[:=]\s*["']?)((?:bearer|basic|token|digest)\s+)?[^\s"',;&]+"#, "$1$2[redacted]"),
            (#"(?i)\bbearer\s+[A-Za-z0-9._~+/=-]{8,}"#, "Bearer [redacted]"),
            // Well-known key shapes (OpenAI, Anthropic, DeepSeek, GitHub, AWS, Slack) and JWTs.
            (#"\bsk-[A-Za-z0-9_-]{6,}"#, "[redacted-key]"),
            (#"\b(?:ghp|gho|ghu|ghs|github_pat)_[A-Za-z0-9_]{10,}"#, "[redacted-key]"),
            (#"\bAKIA[0-9A-Z]{12,}"#, "[redacted-key]"),
            (#"\bxox[abprs]-[A-Za-z0-9-]{8,}"#, "[redacted-key]"),
            (#"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]*)?"#, "[redacted-token]"),
            // Account, organization and request ids (UUIDs), e-mail addresses.
            (#"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"#, "[id]"),
            (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[email]"),
            // Any long unbroken token-like string is treated as a secret.
            (#"\b(?=[A-Za-z0-9_-]*\d)(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{32,}\b"#, "[redacted]"),
        ]
        for (pattern, template) in rules {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        return out
    }

    private static func homeForms(_ home: String?) -> [String] {
        guard let home, home.count > 3 else { return [] }
        let trimmed = home.hasSuffix("/") || home.hasSuffix("\\") ? String(home.dropLast()) : home
        return Array(Set([trimmed, trimmed.replacingOccurrences(of: "\\", with: "/"), trimmed.replacingOccurrences(of: "/", with: "\\")]))
            .sorted { $0.count > $1.count }
    }
    private static func replaceCaseInsensitive(_ text: String, _ target: String, _ replacement: String) -> String {
        text.replacingOccurrences(of: target, with: replacement, options: .caseInsensitive)
    }
}

public final class AppLog {
    /// `logs` inside the per-user state folder: `%LOCALAPPDATA%\QuotaPilot\logs`, `$XDG_STATE_HOME/quotapilot/logs`, or
    /// `~/Library/Application Support/QuotaPilot/logs`.
    public static func directory(environment: [String: String] = ProcessInfo.processInfo.environment,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        Portable.stateDirectory(environment: environment, home: home).appendingPathComponent("logs", isDirectory: true)
    }

    /// The process that writes (`cli` or `app`); the tray writes `tray.log` itself. One file name per process keeps rotation race free.
    public static var shared = AppLog(component: "cli", directory: AppLog.processDirectory())

    /// Where this process logs: the state folder's `logs`, except under a test runner (XCTest loaded, `QUOTAPILOT_HOME` unset), which
    /// gets a throwaway folder so tests never write to the real log.
    static func processDirectory(environment: [String: String] = ProcessInfo.processInfo.environment, underTests: Bool = AppLog.runningUnderTests) -> URL {
        if underTests, (environment["QUOTAPILOT_HOME"] ?? "").isEmpty {
            return FileManager.default.temporaryDirectory.appendingPathComponent("quotapilot-test-logs-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        return directory(environment: environment)
    }
    static var runningUnderTests: Bool {
        detectTestRunner(environment: ProcessInfo.processInfo.environment, arguments: CommandLine.arguments, processName: ProcessInfo.processInfo.processName,
                         bundlePath: Bundle.main.bundlePath, xctestClassLoaded: NSClassFromString("XCTestCase") != nil)
    }
    /// Whether this process is a test runner. `QUOTAPILOT_UNDER_TESTS` is the explicit switch (set it for any other runner). The rest are
    /// signals of the process itself: `XCTestConfigurationFilePath` and the XCTest class being loaded (macOS), and, because
    /// swift-corelibs-xctest on Linux and Windows sets neither, the name of the process, its bundle or its first argument: `swift test` runs
    /// `<Package>PackageTests.xctest` there and `xcrun xctest` runs `xctest`.
    static func detectTestRunner(environment: [String: String], arguments: [String], processName: String, bundlePath: String, xctestClassLoaded: Bool) -> Bool {
        if let flag = environment["QUOTAPILOT_UNDER_TESTS"]?.lowercased(), !flag.isEmpty, !["0", "false", "no", "off"].contains(flag) { return true }
        if environment["XCTestConfigurationFilePath"] != nil || xctestClassLoaded { return true }
        func isRunner(_ path: String) -> Bool {
            let name = (path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "").lowercased()
            return name.hasSuffix(".xctest") || name.hasSuffix(".xctest.exe") || name == "xctest" || name == "xctest.exe"
        }
        return isRunner(processName) || isRunner(bundlePath) || (arguments.first.map(isRunner) ?? false)
    }
    /// The stored level (`quotapilot config log-level`), supplied by the program that knows where settings live.
    public static var storedLevel: () -> LogLevel? = { nil }

    /// `QUOTAPILOT_DEBUG=1` (or any value other than empty, 0, false, off) means debug.
    public static func level(environment: [String: String] = ProcessInfo.processInfo.environment, stored: LogLevel?) -> LogLevel {
        if let raw = environment["QUOTAPILOT_DEBUG"]?.lowercased(), !raw.isEmpty, !["0", "false", "off", "no"].contains(raw) { return .debug }
        return stored ?? .normal
    }

    public let component: String
    private let directoryURL: URL
    private let maxBytes: Int
    private let keep: Int
    private let home: String
    private let levelProvider: () -> LogLevel
    private let lock = NSLock()
    private let now: () -> Date

    public init(component: String, directory: URL = AppLog.directory(), maxBytes: Int = 1_000_000, keep: Int = 4,
                home: String = FileManager.default.homeDirectoryForCurrentUser.path,
                level: (() -> LogLevel)? = nil, now: @escaping () -> Date = Date.init) {
        self.component = component; directoryURL = directory; self.maxBytes = maxBytes; self.keep = max(1, keep); self.home = home; self.now = now
        levelProvider = level ?? { AppLog.level(stored: AppLog.storedLevel()) }
    }

    public var fileURL: URL { directoryURL.appendingPathComponent(component + ".log") }
    public var directoryPath: String { directoryURL.path }

    public func info(_ event: String, _ fields: [String: String] = [:]) { write("INFO", event, fields) }
    public func warn(_ event: String, _ fields: [String: String] = [:]) { write("WARN", event, fields) }
    public func error(_ event: String, _ fields: [String: String] = [:]) { write("ERROR", event, fields) }
    /// Written only when the level is debug.
    public func debug(_ event: String, _ fields: [String: String] = [:]) { if levelProvider() == .debug { write("DEBUG", event, fields) } }

    private static func stamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.string(from: date)
    }

    private func write(_ severity: String, _ event: String, _ fields: [String: String]) {
        var line = "\(Self.stamp(now())) \(severity) \(component) \(event)"
        for key in fields.keys.sorted() {
            let value = fields[key] ?? ""
            line += " \(key)=" + (value.contains(where: { $0 == " " || $0 == "\"" }) ? "\"" + value.replacingOccurrences(of: "\"", with: "'") + "\"" : value)
        }
        line = LogRedactor.redact(line, home: home).replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        if line.count > 600 { line = String(line.prefix(600)) + "…" }
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: fileURL.path))?[.size] as? Int, size + line.utf8.count + 1 > maxBytes { rotate() }
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data)
        } else { try? data.write(to: fileURL) }
    }

    private func rotate() {
        let fm = FileManager.default
        try? fm.removeItem(at: directoryURL.appendingPathComponent("\(component).log.\(keep - 1)"))
        if keep > 1 {
            for i in stride(from: keep - 2, through: 1, by: -1) {
                try? fm.moveItem(at: directoryURL.appendingPathComponent("\(component).log.\(i)"), to: directoryURL.appendingPathComponent("\(component).log.\(i + 1)"))
            }
            try? fm.moveItem(at: fileURL, to: directoryURL.appendingPathComponent("\(component).log.1"))
        } else { try? fm.removeItem(at: fileURL) }
    }

    /// QuotaPilot's own log files only: `cli`, `app` and `tray`, with their numbered rotations. Nothing else in the folder is ever read.
    static let components = ["cli", "app", "tray"]
    static func isLogFileName(_ name: String) -> Bool {
        for c in components {
            if name == c + ".log" { return true }
            if name.hasPrefix(c + ".log."), let n = Int(name.dropFirst(c.count + 5)), n > 0, String(n) == String(name.dropFirst(c.count + 5)) { return true }
        }
        return false
    }
    static func logFileNames(in directory: URL) -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: directory.path)) ?? []).filter { name in
            guard isLogFileName(name), let attributes = try? fm.attributesOfItem(atPath: directory.appendingPathComponent(name).path) else { return false }
            return attributes[.type] as? FileAttributeType == .typeRegular   // never a link or a device
        }
    }
    /// At most the last 2 MB of the file are ever read (files rotate at about 1 MB).
    static func boundedRead(_ url: URL, limit: Int = 2_000_000) -> String? {
        #if os(Windows)
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        #else
        // Open without following a link (a file swapped for a symlink after the listing is refused) and check the opened descriptor.
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { close(descriptor); return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        #endif
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: size > UInt64(limit) ? size - UInt64(limit) : 0)
        guard let data = try? handle.read(upToCount: limit) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The newest `count` lines of every process's log together (`cli`, `app`, `tray`), oldest first, redacted again on the way out.
    public static func tail(_ count: Int, directory: URL = AppLog.directory(), home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        var lines: [String] = []
        for name in logFileNames(in: directory) {
            guard let text = boundedRead(directory.appendingPathComponent(name)) else { continue }
            lines += text.split(separator: "\n").map(String.init)
        }
        // ISO-8601 stamps sort as text.
        return Array(lines.filter { !$0.isEmpty }.sorted().suffix(max(0, count))).map { LogRedactor.redact($0, home: home) }
    }
}

extension WidgetSettings {
    /// The names of the settings that differ from `old` (top-level keys of the stored settings), for the log. Values are never returned.
    public func changedNames(from old: WidgetSettings) -> [String] {
        func object(_ s: WidgetSettings) -> [String: Any] {
            (try? JSONEncoder().encode(s)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        }
        // Portable comparison (no Objective-C `isEqual` on Linux and Windows): equal when their sorted JSON is equal.
        func same(_ x: Any, _ y: Any) -> Bool {
            guard let dx = try? JSONSerialization.data(withJSONObject: [x], options: [.sortedKeys]),
                  let dy = try? JSONSerialization.data(withJSONObject: [y], options: [.sortedKeys]) else { return false }
            return dx == dy
        }
        let a = object(old), b = object(self)
        return Set(a.keys).union(b.keys).filter { key in
            guard let x = a[key], let y = b[key] else { return (a[key] == nil) != (b[key] == nil) }
            return !same(x, y)
        }.sorted()
    }
}
