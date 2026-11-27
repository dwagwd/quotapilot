import Foundation

// Steady burn (docs/steady-burn.md): how far each plan window is ahead of or behind an even burn until its reset,
// a pace level per agent that scripts can gate on, and the policy that level allows. Pure functions over the
// readings the router already uses; nothing here fetches, sends or starts anything.

public enum PaceLevel: String, Codable, CaseIterable, Comparable {
    case pause, throttle, normal, surge
    public static func < (a: PaceLevel, b: PaceLevel) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

/// User-tunable pacing settings; every field is optional so older settings files decode unchanged.
public struct PaceSettings: Codable, Equatable {
    /// Percent of each agent's long (weekly) window that automation never spends (kept for interactive work).
    public var reserve: [String: Double]? = nil
    public init() {}

    /// Extra reserve on the orchestrator's agent, so automatic build and review work leaves it room to plan and judge.
    public var orchestratorReserve: Double? = nil
    public static let defaultReserve: Double = 10
    public static let defaultOrchestratorReserve: Double = 10
    public func reservePercent(_ agent: String) -> Double {
        min(50, max(0, reserve?[agent] ?? PaceSettings.defaultReserve))
    }
    /// The same settings with the orchestrator reserve added to the orchestrator's agent (capped at 50%).
    public func withOrchestrator(_ agent: String?) -> PaceSettings {
        guard let agent, PaceEngine.agents.contains(agent) else { return self }
        var next = self, all = reserve ?? [:]
        all[agent] = min(50, reservePercent(agent) + max(0, orchestratorReserve ?? PaceSettings.defaultOrchestratorReserve))
        next.reserve = all
        return next
    }
}

public enum PaceThresholds {
    /// Windows up to this length count as short (the 5-hour windows); longer ones as long (weekly, 7-day).
    public static let shortWindowMinutes = 360
    public static let shortPause: Double = 5, shortThrottle: Double = 20, shortSurge: Double = 40
    public static let longThrottleRatio: Double = 0.75, longSurgeRatio: Double = 1.25
    /// Within this many hours of a long reset, unspent usable quota would expire: surge if at least `useItMinUsable` is left.
    public static let useItHours: Double = 24, useItMinUsable: Double = 10
}

public struct WindowPace: Equatable {
    public let id: String
    public let provider: String
    public let isShort: Bool
    public let used: Double
    public let remaining: Double
    /// Long windows only: remaining minus the reserve.
    public let usable: Double?
    /// Long windows only: usable ÷ (share of time left × (100 − reserve)); 1 = even burn to the reserve at reset.
    public let ratio: Double?
    /// Long windows with an observed rate: usable quota that would still be left (expire) at reset at that rate.
    public let projectedWaste: Double?
    public let resetsAt: Double?
    public let level: PaceLevel
    public let why: String
    /// The window is QuotaPilot's estimate, not the tool's reading.
    public var estimated: Bool = false
}

public struct AgentPace: Equatable {
    public let provider: String
    public let level: PaceLevel
    /// No usable reading (or no reset time): the level is a safe guess, never `surge`.
    public let conservative: Bool
    public let windows: [WindowPace]
    /// For `pause`: when the window that caused it resets.
    public let resumeAt: Double?
    /// The long window's ratio, used by the steady router (nil when there is no long window).
    public var longRatio: Double? { windows.first { !$0.isShort }?.ratio }
    /// Some window is an estimate (published numbers or learned capacity), so the level is never `surge`.
    public var estimated: Bool { windows.contains { $0.estimated } }
}

public struct PacePolicy: Equatable {
    /// Highest priority tier allowed to start work (1 = most important; 0 = none).
    public let maxTier: Int
    public let maxParallel: Int
    public let effort: String
    public let taskSize: String

    public static func of(_ level: PaceLevel, agent: String) -> PacePolicy {
        let codex = agent == "codex"
        switch level {
        case .surge: return PacePolicy(maxTier: 3, maxParallel: codex ? 2 : 3, effort: "high", taskSize: "milestone+")
        case .normal: return PacePolicy(maxTier: 3, maxParallel: codex ? 1 : 2, effort: "medium", taskSize: "milestone")
        case .throttle: return PacePolicy(maxTier: 1, maxParallel: 1, effort: "medium", taskSize: "small")
        case .pause: return PacePolicy(maxTier: 0, maxParallel: 0, effort: "medium", taskSize: "none")
        }
    }
}

public enum PaceEngine {
    public static let agents = AgentRouter.agents

    /// Pace of one window. `ratePerHour` is the observed burn in percent per hour (from QuotaForecast's history), if known.
    public static func window(_ item: WindowItem, now: Double, settings: PaceSettings, ratePerHour: Double? = nil) -> WindowPace? {
        let provider = String(item.id.split(separator: ":").first ?? "")
        guard let rawUsed = item.window.validUsedPercent else { return nil }
        let minutes = item.window.windowDurationMins ?? 0
        let isShort = minutes > 0 && minutes <= PaceThresholds.shortWindowMinutes
        let reset = item.window.resetsAt.flatMap { $0.isFinite ? $0 : nil }
        let left = reset.map { max(0, $0 - now) }
        // Same rule as the router: a passed reset is not recovery until a fresh reading arrives,
        // except that a passed reset on a window that is not exhausted means its old reading no longer applies.
        let exhausted = item.limitReached || rawUsed >= 100
        let used = (!exhausted && left == 0) ? 0 : rawUsed
        let remaining = max(0, 100 - used)
        func make(_ level: PaceLevel, _ why: String, usable: Double? = nil, ratio: Double? = nil, waste: Double? = nil) -> WindowPace {
            var pace = WindowPace(id: item.id, provider: provider, isShort: isShort, used: used, remaining: remaining, usable: usable,
                                  ratio: ratio, projectedWaste: waste, resetsAt: reset, level: level, why: why)
            pace.estimated = item.estimated
            return pace
        }
        if exhausted { return make(.pause, "limitReached") }
        guard reset != nil, let left, minutes > 0 else { return make(.throttle, "resetUnknown") }
        if isShort {
            if remaining <= PaceThresholds.shortPause { return make(.pause, "shortExhausted") }
            if remaining < PaceThresholds.shortThrottle { return make(.throttle, "shortLow") }
            return make(remaining >= PaceThresholds.shortSurge ? .surge : .normal, "shortRemaining")
        }
        let reserve = settings.reservePercent(provider)
        let usable = remaining - reserve
        if usable <= 0 { return make(.pause, "reserveOnly", usable: usable) }
        let timeLeft = left / Double(minutes * 60)
        let ratio = usable / max(timeLeft * (100 - reserve), 0.01)
        let waste = ratePerHour.map { max(0, usable - max(0, $0) * left / 3600) }
        if left <= PaceThresholds.useItHours * 3600 && usable >= PaceThresholds.useItMinUsable {
            return make(.surge, "expiresSoon", usable: usable, ratio: ratio, waste: waste)
        }
        let level: PaceLevel = ratio < PaceThresholds.longThrottleRatio ? .throttle : ratio >= PaceThresholds.longSurgeRatio ? .surge : .normal
        return make(level, level == .throttle ? "aheadOfPace" : level == .surge ? "behindPace" : "onPace", usable: usable, ratio: ratio, waste: waste)
    }

    /// One pace per agent in `agents`; an agent without any reading is conservative `throttle`.
    /// Agents with any reading beyond the two routed ones (Gemini, Grok, Antigravity, Cursor…), in first-seen order.
    public static func agents(in items: [WindowItem]) -> [String] {
        var seen = agents
        for item in items {
            let provider = String(item.id.split(separator: ":").first ?? "")
            if !provider.isEmpty, !seen.contains(provider) { seen.append(provider) }
        }
        return seen
    }

    public static func evaluate(items: [WindowItem], now: Double, settings: PaceSettings = PaceSettings(),
                                rates: [String: Double] = [:], agents: [String]? = nil) -> [AgentPace] {
        (agents ?? Self.agents).map { agent in
            let windows = items.filter { $0.id.hasPrefix(agent + ":") }
                .compactMap { window($0, now: now, settings: settings, ratePerHour: rates[$0.id]) }
            guard !windows.isEmpty else {
                return AgentPace(provider: agent, level: .throttle, conservative: true, windows: [], resumeAt: nil)
            }
            var level = windows.map(\.level).min() ?? .throttle
            // Surge needs a long window that allows it: a healthy 5-hour reading alone says nothing about the week.
            if level == .surge && !windows.contains(where: { !$0.isShort }) { level = .normal }
            // An estimate is good enough to slow down or pause, not to spend harder.
            if level == .surge && windows.contains(where: { $0.estimated }) { level = .normal }
            let conservative = windows.contains { $0.why == "resetUnknown" }
            let resume = level == .pause ? windows.filter { $0.level == .pause }.compactMap(\.resetsAt).max() : nil
            return AgentPace(provider: agent, level: level, conservative: conservative, windows: windows, resumeAt: resume)
        }
    }

    public struct Gate: Equatable {
        public let go: Bool
        public let agent: String
        public let tier: Int
        public let level: PaceLevel
        public let conservative: Bool
        public let policy: PacePolicy
        public let resumeAt: Double?
        public let reason: String
    }

    /// Whether work of priority `tier` (1 = most important) may start on `agent` now.
    public static func gate(agent: String, tier: Int, paces: [AgentPace]) -> Gate {
        let pace = paces.first { $0.provider == agent }
            ?? AgentPace(provider: agent, level: .throttle, conservative: true, windows: [], resumeAt: nil)
        let policy = PacePolicy.of(pace.level, agent: agent)
        let go = tier <= policy.maxTier
        let reason = pace.level == .pause ? "paused" : go ? pace.level.rawValue : "tierNotAllowed"
        return Gate(go: go, agent: agent, tier: tier, level: pace.level, conservative: pace.conservative,
                    policy: policy, resumeAt: pace.resumeAt, reason: pace.conservative ? reason + "+conservative" : reason)
    }
}
