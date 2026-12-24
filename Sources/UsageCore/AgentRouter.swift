import Foundation

/// Card layouts: the original detailed card, one text line per agent, or one small bar per quota window.
public enum CardStyle: String, Codable, CaseIterable { case detailed, compact, bars }

/// Optional parts of each agent line on the card.
public enum CardField: String, Codable, CaseIterable { case countdown, quotaRate, tokens, outputSpeed, model, effort, total }

/// Optional system readings for the card.
public enum SystemField: String, Codable, CaseIterable { case cpu, gpu, temperature, memory, disk }

/// Formats a system line such as `CPU 54% · GPU 8% · 64°C · RAM 78% · Disk 96%`. Missing readings are skipped.
public func systemLine(cpu: Double?, gpu: Double?, temperatureC: Double?, memory: Double?, disk: Double?,
                       fields: Set<SystemField>, fahrenheit: Bool) -> String {
    var parts: [String] = []
    func pct(_ v: Double) -> String { String(format: "%.0f%%", v) }
    // A selected reading that is not available yet shows "—" so the line keeps its shape.
    if fields.contains(.cpu) { parts.append("CPU " + (cpu.map(pct) ?? "—")) }
    if fields.contains(.gpu) { parts.append("GPU " + (gpu.map(pct) ?? "—")) }
    if fields.contains(.temperature) {
        parts.append(temperatureC.map { fahrenheit ? String(format: "%.0f°F", $0 * 9 / 5 + 32) : String(format: "%.0f°C", $0) } ?? (fahrenheit ? "—°F" : "—°C"))
    }
    if fields.contains(.memory) { parts.append("RAM " + (memory.map(pct) ?? "—")) }
    if fields.contains(.disk) { parts.append("Disk " + (disk.map(pct) ?? "—")) }
    return parts.joined(separator: " · ")
}

public enum RouterMode: String, Codable, CaseIterable {
    case auto, preferCodex, preferClaude
    /// Settings written by a newer or hand-edited file may hold a value this build does not know; that must not make the
    /// whole settings object undecodable, so an unknown value reads as `auto`.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = RouterMode(rawValue: raw) ?? .auto
    }
}

/// The router mode as the user sees it: Automatic, or one named agent first. Stored values stay backward compatible:
/// `auto`, `preferCodex`, `preferClaude` are what 0.9.x wrote and still read; any other agent is `prefer:<id>`.
public enum RouterPreference: Equatable {
    case auto
    case prefer(String)

    /// Agent ids are lowercase words such as `codex`, `antigravity`, `local-ollama`.
    public static func isValidAgentID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 40 && id.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_" || $0 == "." }
    }

    /// Parses `auto`, `preferCodex`, `preferClaude` and `prefer:<agent>`; nil for anything else.
    public init?(raw: String) {
        let text = raw.trimmingCharacters(in: .whitespaces)
        if text == "auto" { self = .auto; return }
        if text == "preferCodex" { self = .prefer("codex"); return }
        if text == "preferClaude" { self = .prefer("claude"); return }
        if text.hasPrefix("prefer:") {
            let id = String(text.dropFirst("prefer:".count)).lowercased()
            guard Self.isValidAgentID(id) else { return nil }
            self = .prefer(id); return
        }
        return nil
    }

    /// The stored/printed form: the legacy names for Codex and Claude, `prefer:<id>` for the rest.
    public var raw: String {
        switch self {
        case .auto: return "auto"
        case .prefer("codex"): return "preferCodex"
        case .prefer("claude"): return "preferClaude"
        case .prefer(let id): return "prefer:" + id
        }
    }

    public var agent: String? { if case .prefer(let id) = self { return id } else { return nil } }
}

public struct AgentHeadroom: Equatable {
    public let provider: String
    /// Remaining percentage of the agent's tightest window, after counting windows that reset soon as full.
    public let headroom: Double
    public let limitingWindow: String?
    public let resetsAt: Double?
}

public struct RouterDecision: Equatable {
    public let agent: String?
    public let reason: String
    public let agents: [AgentHeadroom]
}

/// An agent the router can be pointed at. `hasQuota` agents have quota windows and take part in Automatic;
/// the others (token logs or a balance only, such as DeepSeek) can be chosen in a rule or as "first" but never by Automatic.
public struct RoutableAgent: Equatable {
    public let id: String
    public let name: String
    public let detected: Bool
    public let hasQuota: Bool
}

/// Columns of the text output: a cell is padded, never cut, so a long name ("Grok Build TUI") keeps every letter and a gap after it.
public enum TextColumn {
    /// The column width for `cells`: at least `minimum`, and room for the longest cell plus a gap.
    public static func width(_ cells: [String], minimum: Int, gap: Int = 1) -> Int { max(minimum, (cells.map(\.count).max() ?? 0) + gap) }
    public static func pad(_ cell: String, to width: Int) -> String { cell + String(repeating: " ", count: max(1, width - cell.count)) }
}

public enum AgentCatalog {
    public static let names: [String: String] = [
        "codex": "Codex", "claude": "Claude", "gemini": "Gemini", "grok": "Grok Build TUI", "antigravity": "Antigravity", "cursor": "Grok Build",
        "deepseek": "DeepSeek", "kimi": "Kimi", "glm": "GLM", "qwen": "Qwen", "minimax": "MiniMax", "gpt": "GPT"]
    public static func displayName(_ id: String) -> String {
        if let known = names[id] { return known }
        if id.hasPrefix("local:") || id.hasPrefix("local-") { return String(id.dropFirst(6)) }
        return id.prefix(1).uppercased() + id.dropFirst()
    }
    /// A window name as it is shown. Cursor became Grok Build on 2026-11-30; the id stays `cursor`, and readings and history written before
    /// that still hold the old name, so it is replaced when shown and the stored files are left alone.
    public static func currentWindowName(_ name: String, windowID: String) -> String {
        guard windowID.hasPrefix("cursor:"), name == "Cursor" || name.hasPrefix("Cursor ") else { return name }
        return displayName("cursor") + name.dropFirst("Cursor".count)
    }
    /// Ids the command line accepts for `config rule <task> <id>` and the lists offer: exactly the catalog.
    public static var knownIDs: [String] { names.keys.sorted() }
    public static func isKnown(_ id: String) -> Bool { names[id] != nil }
    /// Agents that report quota windows, so Automatic and "<agent> first" can rank them.
    public static let quotaAgents: [String] = ["codex", "claude", "antigravity", "cursor"]
    /// Ids `config mode prefer:<id>` accepts (an agent without quota numbers cannot be ranked, so it is a rule-only choice).
    public static func isQuotaAgent(_ id: String) -> Bool { quotaAgents.contains(id) }

    /// Home-relative markers that an agent is installed, whether or not it logged anything lately. Detection must not flip
    /// back and forth with the token-log lookback, so this is what "detected" means for agents without quota windows.
    private static let installMarkers: [String: [String]] = [
        "gemini": [".gemini"], "grok": [".grok"], "antigravity": [".gemini/antigravity-cli"],
        "cursor": ["Applications/Grok Build.app", "Applications/Cursor.app", ".cursor"], "claude": [".claude"], "codex": [".codex"]]
    private static let absoluteMarkers: [String: [String]] = ["cursor": ["/Applications/Grok Build.app", "/Applications/Cursor.app"]]

    /// Agents found installed on this machine, by marker folders only (no log reading). Same rule on macOS and in the CLI.
    public static func installedAgents(home: String, environment: [String: String] = ProcessInfo.processInfo.environment,
                                       exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Set<String> {
        var found = Set<String>()
        // The Grok Build TUI's documented GROK_HOME override moves its folder.
        if let custom = environment["GROK_HOME"], !custom.isEmpty, exists(custom) { found.insert("grok") }
        // So does Gemini CLI's GEMINI_CLI_HOME, which holds a `.gemini` folder.
        if let custom = environment["GEMINI_CLI_HOME"], !custom.isEmpty, exists(custom + "/.gemini") { found.insert("gemini") }
        for (id, markers) in installMarkers where markers.contains(where: { exists(home + "/" + $0) }) { found.insert(id) }
        for (id, paths) in absoluteMarkers where paths.contains(where: exists) { found.insert(id) }
        return found
    }
}

/// Chooses which agent should take delegated work. Every window counts (5-hour and weekly), the tightest one
/// decides an agent's headroom, and a window that resets within `soonSeconds` counts as replenished unless it is
/// already exhausted (work routed now cannot use quota that has not come back yet).
/// Any agent that has quota windows takes part (Codex, Claude, Antigravity, Grok Build, ...); agents without quota data
/// are routable only when a rule or the "first" mode names them.
public enum AgentRouter {
    public static let minimumHeadroom: Double = 10
    public static let soonSeconds: Double = 1800
    /// Always offered in the lists, detected or not, so the long-standing choices never disappear.
    public static let agents = ["codex", "claude"]
    /// The agents the skills can hand work to. Automatic ranks only these; any other agent is used only when a rule
    /// or "<agent> first" names it.
    public static let dispatchable: Set<String> = ["codex", "claude"]
    /// Quota windows whose id starts with one of these belong to that agent; every other window id is a Codex limit-id
    /// bucket (`codex`, `codex_spark`, `spark`, ...) and counts toward the single agent `codex`.
    static let otherQuotaProviders: Set<String> = ["claude", "antigravity", "cursor", "grok"]

    public static func agentID(windowID: String) -> String {
        let first = String(windowID.split(separator: ":").first ?? "")
        if first.isEmpty { return "" }
        return otherQuotaProviders.contains(first) ? first : "codex"
    }
    /// A provider name as the alert code has it (the first part of a window id) mapped to its agent.
    public static func agentID(provider: String) -> String { agentID(windowID: provider + ":x") }

    static func providerID(_ item: WindowItem) -> String { agentID(windowID: item.id) }

    /// Whether a window counts toward its agent's routing headroom. Codex model-only buckets (`codex_spark`, ...) are shown and
    /// alert on their own, but only the main Codex limit (id `codex`) decides whether work can go to Codex.
    public static func decidesHeadroom(windowID: String) -> Bool {
        let provider = agentID(windowID: windowID)
        if provider == "grok" { return false }  // Grok session usage and manually observed allowance are display-only.
        return provider != "codex" || windowID.split(separator: ":").first == "codex"
    }

    static func order(_ ids: [String]) -> [String] {
        ids.sorted { a, b in
            let ia = agents.firstIndex(of: a) ?? agents.count, ib = agents.firstIndex(of: b) ?? agents.count
            return ia != ib ? ia < ib : a < b
        }
    }

    public static func headroom(items: [WindowItem], now: Double) -> [AgentHeadroom] {
        var result: [String: AgentHeadroom] = [:]
        // Routing guard: an estimate (the Claude desktop app's anchors) is unknown to the router, never a number it ranks on.
        for item in items where !item.isEstimate && item.bridgeRoutingVerified && !item.isBridgeStale(now: now) {
            let provider = providerID(item)
            guard !provider.isEmpty, decidesHeadroom(windowID: item.id), let used = item.window.validUsedPercent else { continue }
            // An exhausted window blocks work now, however close its reset is: the agent stays unavailable
            // until a fresh reading below the limit arrives (a passed reset time alone is not recovery).
            let exhausted = item.limitReached || used >= 100
            if !exhausted, let reset = item.window.resetsAt, reset <= now { continue }
            var remaining = exhausted ? 0 : 100 - used
            if item.observedAt == nil, !exhausted, let reset = item.window.resetsAt, reset - now <= soonSeconds { remaining = 100 }
            if let current = result[provider], current.headroom <= remaining { continue }
            result[provider] = AgentHeadroom(provider: provider, headroom: remaining, limitingWindow: item.id, resetsAt: item.window.resetsAt)
        }
        return order(Array(result.keys)).compactMap { result[$0] }
    }

    /// The agents the user can pick in the router dropdowns: Codex and Claude always, every other catalog agent only when it
    /// is detected (it has quota windows, or `otherDetected` names it: installed, token logs, a balance and so on).
    /// Always a subset of the catalog, which is also what the command line accepts.
    public static func routableAgents(items: [WindowItem], otherDetected: Set<String> = []) -> [RoutableAgent] {
        let quota = Set(items.filter { !$0.isEstimate && $0.window.validUsedPercent != nil }.map(providerID).filter { AgentCatalog.isKnown($0) })
        let detected = quota.union(otherDetected.filter { AgentCatalog.isKnown($0) })
        let ids = order(Array(detected.union(agents)))
        return ids.map { RoutableAgent(id: $0, name: AgentCatalog.displayName($0), detected: detected.contains($0), hasQuota: quota.contains($0)) }
    }

    public static func decide(mode: RouterMode, items: [WindowItem], now: Double) -> RouterDecision {
        decide(preference: mode == .auto ? .auto : .prefer(mode == .preferCodex ? "codex" : "claude"), items: items, now: now)
    }

    public static func decide(preference: RouterPreference, items: [WindowItem], now: Double) -> RouterDecision {
        let rooms = headroom(items: items, now: now)
        func usable(_ id: String) -> Bool { (rooms.first { $0.provider == id }?.headroom ?? 0) >= minimumHeadroom }
        // Automatic and the fallbacks only rank agents the skills can dispatch to.
        let candidates = rooms.filter { dispatchable.contains($0.provider) && usable($0.provider) }
        func best(excluding: String? = nil) -> AgentHeadroom? {
            // max(by:) keeps the first of equal values, and rooms are in a stable order (Codex, Claude, then by name).
            candidates.filter { $0.provider != excluding }.reduce(nil as AgentHeadroom?) { current, next in
                guard let current else { return next }
                return next.headroom > current.headroom ? next : current
            }
        }
        switch preference {
        case .prefer(let first):
            if usable(first) { return RouterDecision(agent: first, reason: "preferred", agents: rooms) }
            if let other = best(excluding: first) { return RouterDecision(agent: other.provider, reason: "preferredLow", agents: rooms) }
            return RouterDecision(agent: nil, reason: "allLow", agents: rooms)
        case .auto:
            guard let top = best() else {
                return RouterDecision(agent: nil, reason: rooms.contains { dispatchable.contains($0.provider) } ? "allLow" : "noData", agents: rooms)
            }
            return RouterDecision(agent: top.provider, reason: candidates.count == 1 ? "onlyAvailable" : "mostHeadroom", agents: rooms)
        }
    }
}

/// Kinds of work that can be routed to a specific agent.
public enum TaskKind: String, Codable, CaseIterable { case web, review, plan, implement }

/// Per-task preference of 0.9.x: a named agent, or `auto` to follow the quota router.
public enum TaskAssignee: String, Codable, CaseIterable { case auto, codex, claude }

extension AgentRouter {
    /// Legacy form: rules limited to Codex and Claude.
    public static func assign(_ kind: TaskKind, rules: [TaskKind: TaskAssignee], mode: RouterMode,
                              items: [WindowItem], now: Double) -> (agent: String?, reason: String) {
        assign(kind, rules: rules.mapValues(\.rawValue), preference: mode == .auto ? .auto : .prefer(mode == .preferCodex ? "codex" : "claude"),
               items: items, now: now, known: Set(agents))
    }

    /// The agent for a kind of task. `rules` holds `auto` or an agent id. The user's choice is used when it has quota
    /// headroom (an agent with no quota data is trusted when it is `known`, i.e. detected); otherwise the best other agent
    /// with room; a rule naming an agent that is no longer detected falls back to the quota router without changing
    /// the stored rule (reason `ruleMissing`).
    public static func assign(_ kind: TaskKind, rules: [TaskKind: String], preference: RouterPreference,
                              items: [WindowItem], now: Double, known: Set<String> = []) -> (agent: String?, reason: String) {
        let decision = decide(preference: preference, items: items, now: now)
        guard let preferred = rules[kind], preferred != "auto", !preferred.isEmpty else { return (decision.agent, "quota") }
        let rooms = headroom(items: items, now: now)
        if let room = rooms.first(where: { $0.provider == preferred }) {
            if room.headroom >= minimumHeadroom { return (preferred, "rule") }
            // The fallback follows the user's mode (a "<agent> first" choice still counts), not plain Automatic.
            if let other = decision.agent, other != preferred { return (other, "ruleLowQuota") }
            return (nil, "allLow")
        }
        // An explicitly chosen token-only agent can be used when detected. Quota-based agents need a fresh reading.
        if known.contains(preferred) {
            if AgentCatalog.isQuotaAgent(preferred) { return (decision.agent, "ruleQuotaUnavailable") }
            return (preferred, "rule")
        }
        return (decision.agent, "ruleMissing")
    }
}
