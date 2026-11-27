import Foundation

// Automatic quota detection for plans whose tools report no quota (docs/steady-burn.md, "Detecting quotas without a
// budget"). Read only: everything here works on local log lines and published plan numbers; nothing is fetched or sent.
//
// Ladder, most reliable first:
//   1. The tool's own quota readings (Codex app-server, Claude usage endpoint or status line, Antigravity status line,
//      Cursor Teams Admin API) — handled elsewhere; exact.
//   2. A limit message in the tool's own log that names the reset ("Your quota will reset after 3h12m5s"): exact reset,
//      the window counts as exhausted until then.
//   3. Published per-plan numbers plus local counts (Gemini: requests per user per day). The Google plan itself is not on
//      disk, so the lowest published tier is assumed and raised automatically when a day goes past it without a limit.
//   4. Capacity learned from a limit hit: what was used in the window up to the hit (xAI: one weekly pool).
//   5. Manual entry, only where none of the above exists.

/// A rate-limit or quota message seen in an agent's local log.
public struct LimitHit: Codable, Equatable {
    public let provider: String
    public let at: Double
    /// Reset time when the message names one.
    public let resetsAt: Double?
    public init(provider: String, at: Double, resetsAt: Double?) { self.provider = provider; self.at = at; self.resetsAt = resetsAt }
}

public enum LimitHitParser {
    /// Markers of a plan limit (not a transient overload). Formats are public error texts; not verified on every CLI version.
    static let markers = ["resource_exhausted", "exhausted your capacity", "quota exceeded", "usage limit", "rate limit exceeded",
                          "rate_limit_exceeded", "weekly limit", "\"code\":429", "\"status\":429", "status 429", "http 429"]

    /// Parses one log line. `fallbackTime` is used when the line carries no timestamp of its own.
    public static func parse(provider: String, line: String, fallbackTime: Double? = nil) -> LimitHit? {
        let lower = line.lowercased()
        guard markers.contains(where: { lower.contains($0) }) else { return nil }
        var time: Double? = nil
        if let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] {
            time = timestamp(object["timestamp"]) ?? timestamp(object["ts"]) ?? timestamp(object["time"])
        }
        guard let at = time ?? fallbackTime else { return nil }
        return LimitHit(provider: provider, at: at, resetsAt: resetAfter(lower).map { at + $0 })
    }

    /// "reset after 113h0m4s", "resets in 2h 5m", "retry after 3600s" → seconds.
    public static func resetAfter(_ text: String) -> Double? {
        let pattern = #"(?:reset|resets|retry)\s+(?:after|in)\s+((?:\d+\s*[dhms]\s*)+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        var seconds = 0.0
        let parts = try! NSRegularExpression(pattern: #"(\d+)\s*([dhms])"#)
        let span = String(text[range])
        for part in parts.matches(in: span, range: NSRange(span.startIndex..., in: span)) {
            guard let n = Range(part.range(at: 1), in: span).flatMap({ Double(span[$0]) }),
                  let u = Range(part.range(at: 2), in: span).map({ span[$0] }) else { continue }
            seconds += n * (u == "d" ? 86400 : u == "h" ? 3600 : u == "m" ? 60 : 1)
        }
        return seconds > 0 && seconds <= 31 * 86400 ? seconds : nil
    }

    static func timestamp(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { let v = n.doubleValue; return v > 1e12 ? v / 1000 : v }
        guard let s = value as? String else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d.timeIntervalSince1970 }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)?.timeIntervalSince1970
    }
}

/// Capacity learned from limit hits, per provider (kept in the state directory).
public struct LearnedQuota: Codable, Equatable {
    /// Tokens used in the window when the limit was hit (the lowest seen, to stay conservative).
    public var capacityTokens: Double
    public var windowSeconds: Double
    public var learnedAt: Double
    public var samples: Int
}

public enum QuotaEstimator {
    /// Published Gemini requests per user per day (Gemini Code Assist quotas page, checked 2026-11-15).
    public static let geminiDailyTiers: [Double] = [1000, 1500, 2000]
    /// xAI's paid plans share one weekly pool across products (xAI FAQ, June 2026).
    public static let grokWindowSeconds: Double = 7 * 86400

    /// Start of the current Gemini day. Google documents a daily limit but not its reset hour; midnight Pacific is the
    /// common reading and is used as an estimate (a limit message with a reset time overrides it).
    public static func pacificMidnight(before now: Double) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone(secondsFromGMT: -8 * 3600)!
        return calendar.startOfDay(for: Date(timeIntervalSince1970: now)).timeIntervalSince1970
    }

    /// The Gemini daily tier: the published number for a known plan, else the lowest tier that every past day without a
    /// limit message fits under (a day of 1,200 requests with no limit means at least the 1,500 tier). A day that hit
    /// the limit pins the tier nearest to its count.
    public static func geminiDailyLimit(planID: String?, pastDays: [(calls: Double, hitLimit: Bool)]) -> Double {
        let byPlan: [String: Double] = ["free_tier": 1000, "oauth_personal": 1000, "google_ai_pro": 1500, "standard_tier": 1500,
                                        "google_ai_ultra": 2000, "enterprise_tier": 2000]
        if let planID, let known = byPlan[planID], planID != "oauth_personal" { return known }
        if let hit = pastDays.filter(\.hitLimit).map(\.calls).max() {
            return geminiDailyTiers.min { abs($0 - hit) < abs($1 - hit) } ?? geminiDailyTiers[0]
        }
        let busiest = pastDays.map(\.calls).max() ?? 0
        return geminiDailyTiers.first { $0 > busiest } ?? geminiDailyTiers.last!
    }

    /// Estimated Gemini daily window from local request counts.
    public static func geminiWindow(callsToday: Double, dailyLimit: Double, latestHit: LimitHit?, now: Double) -> WindowItem {
        let start = pacificMidnight(before: now)
        var reset = start + 86400
        var used = min(100, max(0, callsToday / max(dailyLimit, 1) * 100))
        var limited = false
        if let hit = latestHit, hit.at >= start || (hit.resetsAt ?? 0) > now {
            limited = (hit.resetsAt ?? reset) > now
            if let r = hit.resetsAt, r > now { reset = r }
            if limited { used = 100 }
        }
        return WindowItem(id: "gemini:estimated_day", name: "Gemini (estimated)",
                          window: QuotaWindow(usedPercent: used, windowDurationMins: 1440, resetsAt: reset),
                          planType: nil, limitReached: limited, estimated: true)
    }

    /// Learns (or tightens) a capacity from a limit hit: `tokensBeforeHit` were used in the window that ended in the hit.
    public static func learn(_ current: LearnedQuota?, tokensBeforeHit: Double, windowSeconds: Double, at: Double) -> LearnedQuota? {
        guard tokensBeforeHit > 0 else { return current }
        guard var q = current else {
            return LearnedQuota(capacityTokens: tokensBeforeHit, windowSeconds: windowSeconds, learnedAt: at, samples: 1)
        }
        q.capacityTokens = min(q.capacityTokens, tokensBeforeHit)
        q.windowSeconds = windowSeconds; q.learnedAt = at; q.samples += 1
        return q
    }

    /// Estimated window from a learned capacity: tokens used in the last `windowSeconds` against it. A limit message
    /// still in force marks it exhausted until its reset.
    public static func learnedWindow(provider: String, learned: LearnedQuota, tokensInWindow: Double, latestHit: LimitHit?,
                                     now: Double) -> WindowItem {
        var used = min(100, max(0, tokensInWindow / max(learned.capacityTokens, 1) * 100))
        // Rolling pool: the oldest usage in it drops out at the latest one window after it; the conservative reset is
        // one full window from now unless a limit message names a time.
        var reset = now + learned.windowSeconds
        var limited = false
        if let hit = latestHit, let r = hit.resetsAt, r > now { reset = r; limited = true; used = 100 }
        else if let hit = latestHit, hit.resetsAt == nil, now - hit.at < 3600 { limited = true; used = 100 }
        return WindowItem(id: provider + ":estimated", name: provider.capitalized + " (estimated)",
                          window: QuotaWindow(usedPercent: used, windowDurationMins: Int(learned.windowSeconds / 60), resetsAt: reset),
                          planType: nil, limitReached: limited, estimated: true)
    }
}

/// Learned capacities on disk (`learned-quota.json`, mode 0600), keyed by provider.
public enum LearnedQuotaStore {
    public static func url(in directory: URL = Portable.stateDirectory()) -> URL { directory.appendingPathComponent("learned-quota.json") }
    public static func load(_ url: URL = url()) -> [String: LearnedQuota] {
        guard let data = try? Data(contentsOf: url), data.count <= 65536 else { return [:] }
        return (try? JSONDecoder().decode([String: LearnedQuota].self, from: data)) ?? [:]
    }
    public static func save(_ map: [String: LearnedQuota], to url: URL = url()) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension QuotaEstimator {
    /// Estimated windows for Gemini and Grok from the token ledger (calls and tokens from local logs), the limit messages
    /// seen in those logs, the Gemini sign-in type, and the learned capacities. Returns the windows and the updated
    /// learned capacities (the caller saves them). Providers without any local usage get no window.
    public static func estimate(ledger: AgentTokenLedger, hits: [LimitHit], geminiPlan: String?, learned: [String: LearnedQuota],
                                now: Double) -> (windows: [WindowItem], learned: [String: LearnedQuota]) {
        var windows: [WindowItem] = []
        var learned = learned
        func calls(_ provider: String, _ from: Double, _ to: Double) -> Double {
            Double(ledger.statsInput(since: from, now: to).rows.filter { $0.provider == provider }.reduce(0) { $0 + $1.calls })
        }
        func tokens(_ provider: String, _ from: Double, _ to: Double) -> Double {
            ledger.summary(since: from, now: to)[provider]?.total ?? 0
        }
        // Gemini: published requests per day.
        let today = pacificMidnight(before: now)
        let geminiHits = hits.filter { $0.provider == "gemini" }.sorted { $0.at < $1.at }
        if calls("gemini", now - 8 * 86400, now) > 0 || !geminiHits.isEmpty {
            var past: [(calls: Double, hitLimit: Bool)] = []
            for back in 1...7 {
                let start = today - Double(back) * 86400, end = start + 86400
                let n = calls("gemini", start, end - 1)
                if n > 0 { past.append((n, geminiHits.contains { $0.at >= start && $0.at < end })) }
            }
            let limit = geminiDailyLimit(planID: geminiPlan, pastDays: past)
            windows.append(geminiWindow(callsToday: calls("gemini", today, now), dailyLimit: limit, latestHit: geminiHits.last, now: now))
        }
        // Grok: one weekly pool; capacity learned from a limit hit.
        let grokHits = hits.filter { $0.provider == "grok" }.sorted { $0.at < $1.at }
        for hit in grokHits where hit.at > (learned["grok"]?.learnedAt ?? 0) {
            learned["grok"] = learn(learned["grok"], tokensBeforeHit: tokens("grok", hit.at - grokWindowSeconds, hit.at),
                                    windowSeconds: grokWindowSeconds, at: hit.at)
        }
        if let q = learned["grok"] {
            windows.append(learnedWindow(provider: "grok", learned: q, tokensInWindow: tokens("grok", now - q.windowSeconds, now),
                                         latestHit: grokHits.last, now: now))
        }
        return (windows, learned)
    }
}
