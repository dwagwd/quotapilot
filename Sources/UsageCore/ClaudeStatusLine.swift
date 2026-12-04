import Foundation

/// Claude quota comes only from Claude Code's official status-line JSON (`rate_limits.five_hour` and `rate_limits.seven_day`
/// with `used_percentage` and `resets_at`, https://code.claude.com/docs/en/statusline), which the bridge script copies into
/// `providers/claude.json`. QuotaPilot never reads the Claude Code login or token and never calls an Anthropic usage endpoint
/// for the Claude subscription.
public enum ClaudeStatusLine {
    /// A reading older than this is shown greyed with its time instead of as current.
    public static let freshFor = BridgeSnapshots.freshFor

    public struct Reading {
        public let snapshot: ProviderSnapshot
        public init(snapshot: ProviderSnapshot) { self.snapshot = snapshot }
        public var updatedAt: Double { snapshot.updatedAt }
        public func isStale(now: Double) -> Bool { now < snapshot.updatedAt || now - snapshot.updatedAt > ClaudeStatusLine.freshFor }
    }

    /// The last reading the status line wrote, however old (Claude Code only runs the status line while it is in use), or nil when
    /// nothing valid was ever written.
    public static func latest(directory: URL = Portable.stateDirectory().appendingPathComponent("providers", isDirectory: true),
                              now: Double = Date().timeIntervalSince1970, includeEmpty: Bool = false) -> Reading? {
        let path = directory.appendingPathComponent("claude.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              ((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 262144,
              let data = try? Data(contentsOf: path),
              let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: data),
              snapshot.isValid(now: now, expectedProvider: "claude"),
              includeEmpty || !snapshot.limits.windows().isEmpty,
              snapshot.limits.windows().allSatisfy({ $0.id.hasPrefix("claude:") }) else { return nil }
        return Reading(snapshot: snapshot)
    }

    /// A five-hour reading older than this is unknown, even if its reset time lies ahead (the status line only runs while Claude
    /// Code is in use, so an old file says nothing about now). A seven-day reading stays valid until its own reset passes.
    public static let fiveHourMaxAge: Double = 6 * 3600
    /// A window that reports no reset time cannot be checked against one, so it falls back to this age.
    public static let undatedMaxAge: Double = 6 * 3600

    /// The windows of a reading that still describe the present: a window whose reset time has passed is dropped, a five-hour window
    /// older than `fiveHourMaxAge` is dropped, a seven-day window is kept until its reset. Dropped windows are unknown, never shared.
    public static func currentWindows(_ reading: Reading, now: Double) -> [WindowItem] {
        let age = now - reading.snapshot.updatedAt
        return reading.snapshot.windows().filter { item in
            if age < 0 { return false }  // a snapshot dated in the future cannot be trusted
            if let reset = item.window.resetsAt {
                if reset <= now { return false }
                return item.id.hasPrefix("claude:five_hour") ? age <= fiveHourMaxAge : true
            }
            return age <= (item.id.hasPrefix("claude:five_hour") ? fiveHourMaxAge : undatedMaxAge)
        }
    }
}
