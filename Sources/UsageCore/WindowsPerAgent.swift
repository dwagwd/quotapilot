import Foundation

/// "Windows per agent": whether the card shows every quota window an agent reports (`all`, e.g. a 5-hour and a weekly limit side by
/// side) or only the one that is closest to running out (`tightest`). The windows are never added together: a 5-hour and a weekly
/// window are different limits, so the honest "what is left" for an agent is the tightest window, the one that stops you first.
/// Stored in the shared settings (`quotapilot config windows-per-agent all|tightest`); only what is shown changes, never the router,
/// the history or the alerts. The C# tray (`WindowsPerAgent`) holds the same rules and the same test cases.
public enum WindowsPerAgent: String, Codable, CaseIterable, Equatable {
    case all, tightest

    /// What every version before this setting showed (all of an agent's windows once the agent is chosen).
    public static let `default`: WindowsPerAgent = .all

    public static func parse(_ text: String?) -> WindowsPerAgent? {
        guard let text else { return nil }
        return WindowsPerAgent(rawValue: text.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

public extension WidgetSettings {
    /// An unknown or missing stored value reads as `all`.
    var windowsPerAgentMode: WindowsPerAgent {
        get { WindowsPerAgent.parse(windowsPerAgent) ?? .default }
        set { windowsPerAgent = newValue == .default ? nil : newValue.rawValue }
    }
}

public enum QuotaWindowSelection {
    static func provider(_ id: String) -> String { String(id.split(separator: ":").first ?? "") }

    /// How used a window is for ranking: 100 when the backend says the limit is reached, else the valid used percent (nil when unknown).
    static func effectiveUsed(_ item: WindowItem) -> Double? { item.limitReached ? 100 : item.window.validUsedPercent }

    /// The window of `group` that is closest to running out: highest used share (a reached limit counts as 100), preferring exact readings
    /// that are not stale; a stale exact reading beats an estimate, and an estimate only wins when nothing exact exists. The shorter
    /// window wins a tie. A window with no usable percentage is chosen only when none has one (then the shortest window).
    public static func tightest(_ group: [WindowItem], isStale: (WindowItem) -> Bool = { _ in false }) -> WindowItem? {
        let exact = group.filter { !$0.isEstimate }
        let base = exact.isEmpty ? group : exact
        let fresh = base.filter { !isStale($0) }
        let pool = fresh.isEmpty ? base : fresh
        func duration(_ item: WindowItem) -> Int { item.window.windowDurationMins ?? .max }
        let measured = pool.filter { effectiveUsed($0) != nil }
        let candidates = measured.isEmpty ? pool : measured
        return candidates.min { a, b in
            let ua = effectiveUsed(a) ?? -1, ub = effectiveUsed(b) ?? -1
            if ua != ub { return ua > ub }
            return duration(a) < duration(b)
        }
    }

    /// The agents to show, each with the windows to show, windows shortest first, agents in the order first seen.
    /// Ticking a window in Settings chooses its agent: every window that agent reports is then considered, so an unticked 5-hour limit
    /// cannot hide the limit that actually binds. The selected window's agent is always included. With nothing ticked every agent shows.
    /// `all` keeps every window of a chosen agent; `tightest` keeps one per agent (see `tightest(_:isStale:)`).
    public static func groups(items: [WindowItem], ticked: [String], current: String?, mode: WindowsPerAgent,
                              isStale: (WindowItem) -> Bool = { _ in false }) -> [[WindowItem]] {
        let chosen = Set(ticked.map(provider)).union(current.map { [provider($0)] } ?? [])
        let visible = ticked.isEmpty ? items : items.filter { chosen.contains(provider($0.id)) }
        var order: [String] = [], map: [String: [WindowItem]] = [:]
        for item in visible {
            let key = provider(item.id)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(item)
        }
        return order.compactMap { key -> [WindowItem]? in
            guard let group = map[key] else { return nil }
            let sorted = group.sorted { ($0.window.windowDurationMins ?? .max) < ($1.window.windowDurationMins ?? .max) }
            if mode == .all { return sorted }
            return tightest(sorted, isStale: isStale).map { [$0] }
        }
    }
}
