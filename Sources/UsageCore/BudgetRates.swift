import Foundation

// Per-model budget (docs/PLAN-model-budget.md): on ChatGPT/Codex the models draw the shared 5-hour and weekly allowance at very
// different speeds. OpenAI publishes the relative cost of each model as a credit rate card; this file holds it. The rates are used as
// ratios only (the size of a Plus/Pro allowance in credits is not published; `BudgetCalibration` learns it from the account's own readings).

/// Credits per one million tokens of one model, Standard mode.
public struct BudgetRate: Equatable, Codable {
    /// Canonical id (`ModelIdentity.canonical`): lowercase, dots as dashes, for example `gpt-6-2-sol`.
    public let id: String
    public let input: Double
    public let cacheRead: Double
    public let output: Double
    /// Codex does not charge for cache writes, so there is no rate for them (they count 0).
    init(_ id: String, _ input: Double, _ cacheRead: Double, _ output: Double) {
        self.id = id; self.input = input; self.cacheRead = cacheRead; self.output = output
    }

    /// Standard-mode credits for `usage`. Cache writes are not charged. Reasoning tokens are already part of `output`.
    public func credits(_ usage: TokenBreakdown) -> Double {
        (usage.input * input + usage.cacheRead * cacheRead + usage.output * output) / 1_000_000
    }
}

/// A rate found for a model id, and how sure the match is.
public struct BudgetRateMatch: Equatable {
    public let rate: BudgetRate
    /// The id had no rate of its own: the newest known model of the same family was used instead (`gpt-6.4-sol` takes the newest Sol).
    public let assumed: Bool
}

/// Credits of some usage under the rate card.
public struct BudgetCredits: Equatable {
    public let credits: Double
    /// The rate came from the family fallback, not from the model's own entry.
    public let assumedRate: Bool
    /// Fast service tier: counted at `BudgetRates.fastMultiplier` times Standard.
    public let fast: Bool
}

public enum BudgetRates {
    /// Where the rates come from and when they were read (shown with every figure that depends on them).
    public static let sourceURL = "https://help.openai.com/en/articles/20001106"
    public static let sourceTitle = "ChatGPT Rate Card (Business, Enterprise/Edu credit-based pricing)"
    public static let readDate = "2026-12-14"
    /// Fast mode is "usually 2x Standard" (the rate card page). A higher reasoning effort does not change the rate.
    public static let fastMultiplier = 2.0

    /// Credits per 1M tokens (input / cached input / output), Standard mode, read 2026-12-14. Cache writes are not charged by Codex.
    public static let table: [BudgetRate] = [
        BudgetRate("gpt-6-3-astra", 200, 10, 1000),
        BudgetRate("gpt-6-2-astra", 200, 10, 1000),
        BudgetRate("gpt-6-2-sol", 50, 2.5, 250),
        BudgetRate("gpt-6-1-sol", 50, 2.5, 250),
        BudgetRate("gpt-6-1-terra", 25, 1.25, 125),
        BudgetRate("gpt-6-astra", 250, 25, 1250),
        BudgetRate("gpt-6-sol", 50, 5, 250),
        BudgetRate("gpt-6-luna", 2.5, 0.25, 12.5),
        BudgetRate("gpt-5-6-sol", 125, 12.5, 750),
        BudgetRate("gpt-5-6-terra", 50, 5, 300),
        BudgetRate("gpt-5-6-luna", 5, 0.5, 30),
        BudgetRate("gpt-5-3-codex", 43.75, 4.375, 350),
        BudgetRate("gpt-5-2", 43.75, 4.375, 350),
    ]

    private static let byID: [String: BudgetRate] = Dictionary(table.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// The newest known rate of each family, worked out once.
    private static let newestByFamily: [String: BudgetRate] = {
        var best: [String: (rate: BudgetRate, version: (Int, Int))] = [:]
        for rate in table {
            guard let f = family(rate.id) else { continue }
            if let old = best[f.name], (old.version.0, old.version.1) >= (f.major, f.minor) { continue }
            best[f.name] = (rate, (f.major, f.minor))
        }
        return best.mapValues(\.rate)
    }()

    /// Family of a canonical id and its version as (major, minor): `gpt-6-2-sol` is (`sol`, 6, 2), `gpt-6-luna` (`luna`, 6, 0),
    /// `gpt-5-3-codex` (`codex`, 5, 3). nil for ids that do not follow the pattern.
    static func family(_ id: String) -> (name: String, major: Int, minor: Int)? {
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "gpt", let major = Int(parts[1]) else { return nil }
        if parts.count == 3, ["astra", "sol", "terra", "luna", "codex"].contains(parts[2]) { return (parts[2], major, 0) }
        if parts.count == 4, let minor = Int(parts[2]), ["astra", "sol", "terra", "luna", "codex"].contains(parts[3]) { return (parts[3], major, minor) }
        // `gpt-5-3-codex-max` and similar: the family is the first family word after the version.
        if parts.count > 4, let minor = Int(parts[2]), parts[3] == "codex" { return ("codex", major, minor) }
        return nil
    }

    /// The rate for a model id as found in a log. Matching is tolerant like `ModelPrices` (case, vendor prefixes, date and `-latest`
    /// suffixes, dots versus dashes). An id without an entry of its own takes the newest known model of its family (`astra`, `sol`,
    /// `terra`, `luna`, `codex`) and is flagged `assumed`. nil for anything else: the caller must then fall back to other weights.
    public static func rate(for model: String?) -> BudgetRateMatch? {
        guard let id = ModelIdentity.canonical(model) else { return nil }
        if let exact = byID[id] { return BudgetRateMatch(rate: exact, assumed: false) }
        guard let wanted = family(id), let newest = newestByFamily[wanted.name] else { return nil }
        return BudgetRateMatch(rate: newest, assumed: true)
    }

    /// Service tier as stored in the history: `fast` for the tiers that cost double (`fast`, `priority`), nil for everything else (Standard).
    /// Nothing else is kept, so a free-form tier string can never carry text into the history, the cache or any output (QP-A-4).
    public static func normalizedTier(_ raw: String?) -> String? { isFast(tier: raw) ? "fast" : nil }

    /// True for the tiers that cost double: `fast` and `priority`. Any other tier counts as Standard.
    public static func isFast(tier raw: String?) -> Bool {
        guard let tier = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return false }
        return tier == "fast" || tier == "priority"
    }

    /// Credits `usage` costs on `model` (and service tier), or nil when the model has no rate (not even a family one).
    public static func credits(for usage: TokenBreakdown, model: String?, serviceTier: String? = nil) -> BudgetCredits? {
        guard let match = rate(for: model) else { return nil }
        let fast = isFast(tier: serviceTier)
        return BudgetCredits(credits: match.rate.credits(usage) * (fast ? fastMultiplier : 1), assumedRate: match.assumed, fast: fast)
    }
}

/// Remembers, per model string, the canonical id and the rate, so a loop over many buckets of a few models does the id clean-up
/// (several regular expressions) and the table lookup once per model and not once per bucket. Use one per pass; it is a value type.
public struct BudgetRateCache {
    private var entries: [String: (id: String?, match: BudgetRateMatch?)] = [:]
    public init() {}

    private mutating func entry(_ model: String?) -> (id: String?, match: BudgetRateMatch?) {
        let key = model ?? "\u{0}"
        if let found = entries[key] { return found }
        let made = (id: ModelIdentity.canonical(model), match: BudgetRates.rate(for: model))
        entries[key] = made
        return made
    }

    private var publicIDs: [String: String] = [:]
    /// `ModelIdentity.publicID(model)`, remembered per model string.
    public mutating func publicID(_ model: String?) -> String {
        let key = model ?? "\u{0}"
        if let found = publicIDs[key] { return found }
        let made = ModelIdentity.publicID(model)
        publicIDs[key] = made
        return made
    }

    /// `ModelIdentity.canonical(model)`.
    public mutating func canonical(_ model: String?) -> String? { entry(model).id }

    /// `BudgetRates.credits(for:model:serviceTier:)`.
    public mutating func credits(for usage: TokenBreakdown, model: String?, serviceTier: String? = nil) -> BudgetCredits? {
        guard let match = entry(model).match else { return nil }
        let fast = BudgetRates.isFast(tier: serviceTier)
        return BudgetCredits(credits: match.rate.credits(usage) * (fast ? BudgetRates.fastMultiplier : 1), assumedRate: match.assumed, fast: fast)
    }
}
