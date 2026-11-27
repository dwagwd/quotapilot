import Foundation

// Steady router and local-model lanes (docs/steady-burn.md sections 2 and 3).

/// Where a kind of task may run when local models are in the balance.
public enum LocalTaskRule: String, Codable, CaseIterable {
    /// Never local (the default).
    case cloud
    /// Local is overflow: used when the cloud plans are low, or ahead of an even burn while a local model is idle.
    case localAllowed
    /// Local first; a cloud agent only when no local model is ready.
    case localFirst
    /// Never leaves the machine: no cloud agent, even when no local model is ready.
    case localOnly
}

/// One local server QuotaPilot can hand work to.
public struct LocalLane: Equatable {
    public enum State: String, Codable { case ready, down }
    public let backend: LocalLLMBackend
    public let port: Int
    public let state: State
    /// Model id the server lists first (`/v1/models`), if any.
    public let model: String?
    public init(backend: LocalLLMBackend, port: Int, state: State, model: String?) {
        self.backend = backend; self.port = port; self.state = state; self.model = model
    }
    public var agentID: String { "local:" + backend.rawValue }
    /// Parameter count in billions parsed from the model id, when the id follows a known naming scheme.
    public var paramsB: Double? { LocalModelName.parse(model)?.paramsB }

    /// Whether this lane may take work: ready, and its model meets the minimum size when one is set.
    /// With a minimum set, a model of unknown size is not used (a tiny model must not get an implementation task).
    public func fits(minParamsB: Double?) -> Bool {
        guard state == .ready else { return false }
        guard let minParamsB, minParamsB > 0 else { return true }
        return (paramsB ?? 0) >= minParamsB
    }
}

public enum LocalLanes {
    /// Probes the configured (or default) port of every local backend on 127.0.0.1, or the host set for it.
    /// Only `/v1/models` is read; no prompt is sent. Callers probe only when some task rule allows local work.
    public static func probe(settings: LocalLLMSettings) -> [LocalLane] {
        LocalLLMBackend.allCases.compactMap { backend -> LocalLane? in
            let configured = settings.backends?[backend.rawValue] != nil
            if backend == .custom && !configured { return nil }
            let host = settings.upstreamHost(backend)
            let port = settings.upstreamPort(backend)
            guard LocalHTTP.portAnswers(host: host, port: port) else {
                return configured ? LocalLane(backend: backend, port: port, state: .down, model: nil) : nil
            }
            let model = LocalHTTP.get(host: host, port: port, path: "/v1/models", timeout: 1).flatMap { response -> String? in
                guard response.status == 200,
                      let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any],
                      let data = object["data"] as? [[String: Any]], let id = data.first?["id"] as? String else { return nil }
                return String(id.prefix(160))
            }
            return LocalLane(backend: backend, port: port, state: .ready, model: model)
        }
    }
}

extension AgentRouter {
    /// Steady mode: among cloud agents that are not paused and have the minimum headroom, the one furthest behind an
    /// even burn of its long window (highest pace ratio) gets the work, so no plan is left with quota expiring unused.
    public static func decideSteady(items: [WindowItem], now: Double, pace: PaceSettings = PaceSettings()) -> RouterDecision {
        let rooms = headroom(items: items, now: now)
        let paces = PaceEngine.evaluate(items: items, now: now, settings: pace)
        let candidates = rooms.filter { room in
            room.headroom >= minimumHeadroom && (paces.first { $0.provider == room.provider }?.level ?? .throttle) != .pause
        }
        func ratio(_ provider: String) -> Double { paces.first { $0.provider == provider }?.longRatio ?? 1 }
        guard let best = candidates.max(by: { (ratio($0.provider), $0.headroom) < (ratio($1.provider), $1.headroom) }) else {
            return RouterDecision(agent: nil, reason: rooms.isEmpty ? "noData" : "allLow", agents: rooms)
        }
        return RouterDecision(agent: best.provider, reason: candidates.count == 1 ? "onlyAvailable" : "behindPace", agents: rooms)
    }

    /// The agent for a kind of task with local models in the balance. Returns a cloud agent ("codex", "claude"),
    /// a local lane ("local:ollama", …), or nil. Task rules for cloud agents work as in `assign`; in steady mode the
    /// `auto` choice comes from `decideSteady`.
    public static func assignBalanced(_ kind: TaskKind, rules: [TaskKind: TaskAssignee], localRules: [TaskKind: LocalTaskRule],
                                      mode: RouterMode, items: [WindowItem], lanes: [LocalLane], minLocalParamsB: Double?,
                                      now: Double, pace: PaceSettings = PaceSettings()) -> (agent: String?, reason: String) {
        let rule = localRules[kind] ?? .cloud
        let lane = lanes.first { $0.fits(minParamsB: minLocalParamsB) }
        if rule == .localOnly { return lane.map { ($0.agentID, "localOnly") } ?? (nil, "localUnavailable") }
        if rule == .localFirst, let lane { return (lane.agentID, "localFirst") }
        let cloud = assign(kind, rules: rules, mode: mode, items: items, now: now, pace: pace)
        guard rule == .localAllowed, let lane else { return cloud }
        guard let agent = cloud.agent else { return (lane.agentID, "cloudLow") }
        let paces = PaceEngine.evaluate(items: items, now: now, settings: pace)
        let level = paces.first { $0.provider == agent }?.level ?? .normal
        if level <= .throttle { return (lane.agentID, "cloudThrottled") }
        // In steady mode, overflow to an idle local model when even the most under-used plan is ahead of pace.
        if mode == .steady, let ratio = paces.first(where: { $0.provider == agent })?.longRatio, ratio < 1 {
            return (lane.agentID, "cloudAheadOfPace")
        }
        return cloud
    }
}
