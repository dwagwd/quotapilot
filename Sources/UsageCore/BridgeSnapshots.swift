import Foundation

/// The other agents' quota windows that their status-line bridges wrote (`providers/<agent>.json` in the state folder): Antigravity and
/// Grok Build (id `cursor`, its name until 2026-11-30). Claude has its own reader (`ClaudeStatusLine`). Same checks as the macOS app: size cap, valid snapshot for that provider, every
/// window id prefixed with the agent. Windows past their reset are dropped, and a window that names no reset is dropped after six hours
/// (the status line only runs while the agent is in use, so an old file says nothing about now).
public enum BridgeSnapshots {
    public static let providers = ["antigravity", "cursor"]
    public static let undatedMaxAge: Double = 6 * 3600
    public static let freshFor: Double = 300

    public static func isFresh(observedAt: Double, now: Double) -> Bool {
        observedAt <= now && now - observedAt <= freshFor
    }

    public static func latest(provider: String, directory: URL = Portable.stateDirectory().appendingPathComponent("providers", isDirectory: true),
                              now: Double = Date().timeIntervalSince1970) -> ProviderSnapshot? {
        guard providers.contains(provider) else { return nil }
        let path = directory.appendingPathComponent(provider + ".json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path.path),
              ((attrs[.size] as? NSNumber)?.intValue ?? Int.max) <= 262144,
              let data = try? Data(contentsOf: path),
              let snapshot = try? JSONDecoder().decode(ProviderSnapshot.self, from: data),
              snapshot.isValid(now: now, expectedProvider: provider),
              snapshot.limits.windows().allSatisfy({ $0.id.hasPrefix(provider + ":") }) else { return nil }
        return snapshot
    }

    public static func currentWindows(_ snapshot: ProviderSnapshot, now: Double) -> [WindowItem] {
        let age = now - snapshot.updatedAt
        guard age >= 0 else { return [] }
        return snapshot.windows().filter { item in
            if let reset = item.window.resetsAt { return reset > now }
            return age <= undatedMaxAge
        }
    }

    /// Current windows of every bridge agent, each with the time of its reading.
    public static func windows(directory: URL = Portable.stateDirectory().appendingPathComponent("providers", isDirectory: true),
                               now: Double = Date().timeIntervalSince1970) -> [(provider: String, windows: [WindowItem], updatedAt: Double)] {
        providers.compactMap { provider in
            guard let snapshot = latest(provider: provider, directory: directory, now: now) else { return nil }
            let current = currentWindows(snapshot, now: now)
            return current.isEmpty ? nil : (provider, current, snapshot.updatedAt)
        }
    }
}
