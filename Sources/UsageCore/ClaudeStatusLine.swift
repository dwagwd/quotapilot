import Foundation

/// Claude quota comes only from Claude Code's official status-line JSON (`rate_limits.five_hour` and `rate_limits.seven_day`
/// with `used_percentage` and `resets_at`, https://code.claude.com/docs/en/statusline), which the bridge script copies into
/// `providers/claude.json`. QuotaPilot never reads the Claude Code login or token and never calls an Anthropic usage endpoint
/// for the Claude subscription.
public enum ClaudeStatusLine {
    /// A reading older than this is shown greyed with its time instead of as current.
    public static let freshFor: Double = 300

    public struct Reading {
        public let snapshot: ProviderSnapshot
        public var updatedAt: Double { snapshot.updatedAt }
        public func isStale(now: Double) -> Bool { now < snapshot.updatedAt || now - snapshot.updatedAt > ClaudeStatusLine.freshFor }
    }

    /// The last reading the status line wrote, however old (Claude Code only runs the status line while it is in use), or nil when
    /// nothing valid was ever written.
    public static func latest(directory: URL = Portable.stateDirectory().appendingPathComponent("providers", isDirectory: true),
                              now: Double = Date().timeIntervalSince1970) -> Reading? {
        let path = directory.appendingPathComponent("claude.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              ((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 262144,
              let data = try? Data(contentsOf: path),
              let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: data),
              snapshot.isValid(now: now, expectedProvider: "claude"),
              !snapshot.limits.windows().isEmpty,
              snapshot.limits.windows().allSatisfy({ $0.id.hasPrefix("claude:") }) else { return nil }
        return Reading(snapshot: snapshot)
    }
}
