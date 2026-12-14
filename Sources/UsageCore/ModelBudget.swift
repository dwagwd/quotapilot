import Foundation

// Per-model budget (docs/PLAN-model-budget.md items 3 and 4): learn how many percent of a Codex window one credit costs on this
// account, then show the used percent of the current window split by model, what is left, and what that buys per model.
// Everything here is an estimate built from the account's own readings; it is never fed into routing. Pure functions over the
// recorded history, so every platform computes the same numbers.

/// The two Codex allowance windows the budget view covers.
public enum BudgetWindowKind: String, Codable, Equatable, CaseIterable {
    case fiveHour = "5h"
    case weekly

    /// 300 minutes is the 5-hour window and 10,080 the weekly one; any other length is not a budget window.
    public static func from(durationMins: Int?) -> BudgetWindowKind? {
        switch durationMins {
        case 300?: return .fiveHour
        case 10080?: return .weekly
        default: return nil
        }
    }
}

/// Median where each value counts `weight` times (a value is the smallest one that reaches half of the total weight).
private func weightedMedian(_ items: [(value: Double, weight: Double)]) -> Double? {
    let valid = items.filter { $0.value.isFinite && $0.weight > 0 && $0.weight.isFinite }.sorted { $0.value < $1.value }
    guard !valid.isEmpty else { return nil }
    let half = valid.reduce(0) { $0 + $1.weight } / 2
    var running = 0.0
    for item in valid { running += item.weight; if running >= half { return item.value } }
    return valid.last?.value
}

/// Sum that stops at the ends of `Int` instead of trapping (call counts come from files that may hold anything).
func saturatingAdd(_ a: Int, _ b: Int) -> Int {
    let (sum, overflow) = a.addingReportingOverflow(b)
    return overflow ? (b > 0 ? Int.max : Int.min) : sum
}

private func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted(), mid = sorted.count / 2
    return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
}

// MARK: Calibration

/// Percent of a window used per 1,000 credits, learned for one account and window from clean spans of the last 14 days.
///
/// A reading is rounded, so the interval in which it ticks up says little alone: tokens used in the flat intervals before the tick
/// belong to it. A *span* therefore starts after the previous tick (or after a gap) and ends at the next growth interval; its ratio is
/// that growth over the credits of every interval in it. A span with any interval that cannot be explained by local tokens (growth
/// with none, an unrated model, a coarse gap, an estimated reset) is dropped whole, and spans never cross a reset, an account change
/// or a hole in the samples.
public struct BudgetCalibration: Codable, Equatable {
    public enum State: String, Codable, Equatable { case ready, notEnoughData }

    /// Only intervals that ended in this many days count.
    public static let lookbackDays: Double = 14
    /// Fewer clean spans than this: not enough data.
    public static let minIntervals = 8
    /// Less total consumption (percentage points) than this: not enough data (small deltas are dominated by rounding of the reading).
    public static let minTotalDelta = 5.0
    /// The spread is "rough" when the median absolute deviation exceeds this share of the median ratio.
    public static let roughRelativeSpread = 0.5

    public let account: String?
    public let windowID: String
    public let window: BudgetWindowKind
    public let state: State
    /// Clean spans used (each ends in one growth interval).
    public let intervals: Int
    public let totalDeltaPercent: Double
    public let totalCredits: Double
    /// Sum of deltas over sum of credits, times 1,000. nil unless `state == .ready`.
    public let percentPer1000Credits: Double?
    /// Median absolute deviation of the per-span ratios (same unit as `percentPer1000Credits`). nil unless ready.
    public let spread: Double?
    /// The spread is large against the typical ratio: show the figures as rough.
    public let rough: Bool
    /// Spans that used a family fallback rate or fast tier (included, but flagged).
    public let assumedIntervals: Int
    public let fastIntervals: Int
    /// End of the newest interval used. nil without any.
    public let calibratedAt: Double?
    /// Flat intervals (the reading did not move) whose tokens are inside the spans.
    public var flatIntervals: Int = 0

    /// A usable conversion: ready, with a finite positive rate.
    public var usableRate: Double? {
        guard state == .ready, let rate = percentPer1000Credits, rate.isFinite, rate > 0 else { return nil }
        return rate
    }

    /// Calibrations for every account and window (5-hour or weekly) that has any span in the lookback, ordered by window id and account.
    /// `intervals` should come from an attribution made with `AttributionOptions.includeFlatIntervals`.
    public static func calibrate(intervals: [QuotaInterval], now: Double) -> [BudgetCalibration] {
        let since = now - lookbackDays * 86400
        struct Key: Hashable { var window: String, account: String, kind: BudgetWindowKind }
        var groups: [Key: [QuotaInterval]] = [:]
        for interval in intervals where interval.end >= since && interval.end <= now {
            guard let kind = BudgetWindowKind.from(durationMins: interval.durationMins) else { continue }
            groups[Key(window: interval.windowID, account: interval.account ?? "", kind: kind), default: []].append(interval)
        }
        return groups.map { key, list -> BudgetCalibration in
            struct Span { var delta: Double, credits: Double, end: Double, flats: Int, assumed: Bool, fast: Bool }
            var spans: [Span] = []
            var credits = 0.0, flats = 0, assumed = false, fast = false, lastEnd: Double?
            // After an interval that cannot be explained, or a hole in the samples, the flat stretch before the next tick is unknown, so
            // that tick is not a sample either (until a reset starts the count again).
            var tainted = false
            func clear() { credits = 0; flats = 0; assumed = false; fast = false }
            for interval in list.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
                if let lastEnd, abs(interval.start - lastEnd) > 1e-6 { clear(); tainted = true }
                // An unexplained tick ends its stretch (what follows is measured from its end); an unexplained flat interval spoils the stretch.
                guard let state = cleanState(interval) else { clear(); tainted = interval.deltaPercent <= 0; lastEnd = interval.end; continue }
                if interval.kind == .reset { clear(); tainted = false }
                if state == .flat {
                    if !tainted { credits += interval.credits; flats += 1; assumed = assumed || interval.assumedRate; fast = fast || interval.fastTier }
                } else {
                    if !tainted {
                        spans.append(Span(delta: interval.deltaPercent, credits: credits + interval.credits, end: interval.end, flats: flats,
                                          assumed: assumed || interval.assumedRate, fast: fast || interval.fastTier))
                    }
                    clear(); tainted = false
                }
                lastEnd = interval.end
            }
            let delta = spans.reduce(0) { $0 + $1.delta }, total = spans.reduce(0) { $0 + $1.credits }
            let ready = spans.count >= minIntervals && delta >= minTotalDelta && total > 0
            let ratios = spans.filter { $0.credits > 0 }.map { $0.delta / $0.credits * 1000 }
            let typical = median(ratios)
            let spread = typical.flatMap { m in median(ratios.map { abs($0 - m) }) }
            let rough = ready && (typical ?? 0) > 0 && (spread ?? 0) > roughRelativeSpread * (typical ?? 0)
            return BudgetCalibration(account: key.account.isEmpty ? nil : key.account, windowID: key.window, window: key.kind,
                                     state: ready ? .ready : .notEnoughData, intervals: spans.count, totalDeltaPercent: delta, totalCredits: total,
                                     percentPer1000Credits: ready ? delta / total * 1000 : nil, spread: ready ? spread : nil, rough: rough,
                                     assumedIntervals: spans.filter(\.assumed).count, fastIntervals: spans.filter(\.fast).count,
                                     calibratedAt: spans.map(\.end).max(), flatIntervals: spans.reduce(0) { $0 + $1.flats })
        }.sorted { ($0.windowID, $0.account ?? "", $0.window.rawValue) < ($1.windowID, $1.account ?? "", $1.window.rawValue) }
    }

    enum CleanState { case growth, flat }

    /// `growth`: consumption fully explained by rated local tokens. `flat`: the reading did not move and the tokens in it (if any) are
    /// rated. nil: the interval cannot say anything clean (coarse, unattributed, unrated, estimated reset).
    static func cleanState(_ interval: QuotaInterval) -> CleanState? {
        guard !interval.coarse, !interval.resetEstimated, interval.unattributedPercent == 0 else { return nil }
        if interval.deltaPercent > 0 { return interval.weighting == .rateCard && interval.credits > 0 ? .growth : nil }
        guard interval.deltaPercent == 0, interval.kind == .increase else { return nil }
        return interval.pieces.isEmpty || interval.weighting == .rateCard ? .flat : nil
    }

    static func isClean(_ interval: QuotaInterval) -> Bool { cleanState(interval) == .growth }
}

// MARK: Budget of the current window

/// The latest reading of one window.
public struct BudgetWindowState: Equatable {
    public let windowID: String
    public let account: String?
    public let durationMins: Int
    public let usedPercent: Double
    public let resetsAt: Double
    public let observedAt: Double
    /// Since when the readings of this window have come from this same account without a change (nil: unknown, the whole window counts).
    /// Local token buckets carry no account, so those before this time are not counted in the split.
    public let accountSince: Double?
    /// The backend reported this window's limit as reached when it was read (independent of `usedPercent`): nothing is left, whatever the percent says.
    public let limitReached: Bool
    public init(windowID: String, account: String?, durationMins: Int, usedPercent: Double, resetsAt: Double, observedAt: Double, accountSince: Double? = nil,
                limitReached: Bool = false) {
        self.windowID = windowID; self.account = account; self.durationMins = durationMins
        self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.observedAt = observedAt; self.accountSince = accountSince
        self.limitReached = limitReached
    }
    public var windowStart: Double { resetsAt - Double(durationMins) * 60 }
}

/// What one model used of the current window.
public struct ModelBudgetShare: Codable, Equatable {
    /// Canonical model id (`gpt-6-2-sol`), or `unknown` for buckets the log named no model for.
    public let model: String
    /// The model id as the logs name it (`gpt-6.2-sol`; the most recent spelling), for display. `model` stays the canonical grouping key.
    public var displayName: String? = nil
    public let calls: Int
    public let tokens: Double
    /// Credits on the rate card; nil when the model has no rate (not counted in the split).
    public let credits: Double?
    /// Percentage points of the window; nil without calibration or rate.
    public let percent: Double?
    public let assumedRate: Bool
    public let fast: Bool
}

/// How many more calls of one model the rest of the window buys, from its typical credits per call over the last 14 days.
public struct ModelBudgetOutlook: Codable, Equatable {
    public let model: String
    /// The model id as the logs name it (see `ModelBudgetShare.displayName`).
    public var displayName: String? = nil
    /// Call-weighted median over the usage buckets of the lookback of credits divided by calls in the bucket (an approximation of the
    /// per-call median: the history keeps buckets, not single calls).
    public let medianCreditsPerCall: Double
    /// Calls in the buckets the median is from.
    public let sampleCalls: Int
    public let turnsLeft: Int
    /// Remaining credits times this model's tokens per credit over the lookback.
    public let tokensLeft: Double
    public let assumedRate: Bool
    /// Some of the calls behind the median ran on the fast service tier (counted at 2x), so the projection mixes tiers.
    public var fast = false
}

public struct ModelBudget: Codable, Equatable {
    /// Largest number of turns shown; a larger estimate is not a meaningful figure.
    static let maxTurns = 1_000_000_000.0

    public let windowID: String
    public let window: BudgetWindowKind
    public let account: String?
    public let usedPercent: Double
    public let remainingPercent: Double
    public let resetsAt: Double
    public let observedAt: Double
    /// Always true: nothing here is a reading from the provider except `usedPercent`.
    public let estimate: Bool
    /// The calibration behind the conversion (or why there is none): its `state`, sample count, spread and time.
    public let calibration: BudgetCalibration?
    /// Models that used the window up to the reading, largest first.
    public let byModel: [ModelBudgetShare]
    /// Percentage points the logs on this computer explain (sum of the model shares).
    public let explainedPercent: Double?
    /// Used percent this computer does not explain (web, other devices, other tools): "not from this computer".
    public let unexplainedPercent: Double?
    /// The model shares were scaled down because they added up to more than the used percent (the average rate was too high for now).
    public let scaledToUsed: Bool
    public let remainingCredits: Double?
    public let outlook: [ModelBudgetOutlook]
    /// Tokens this window that no rate covers (unknown model): not in the split.
    public let unratedTokens: Double
    /// Seconds between the reading and `now`: how stale the used percent is. The split covers usage up to the reading only.
    public var readingAgeSeconds: Double = 0
    /// Part of this window was under another account (or the account is unknown for it): usage before `accountSince` is not counted.
    public var partialAccountWindow = false
    /// The limit was reported as reached: no credits or turns are left whatever the used percent says (`remainingPercent` is 0).
    public var limitReached = false

    /// Budget of one window. `tokens` are the history's token buckets (any agent; only Codex ones count) and must already be the ones of this
    /// window's account (`CodexAccountTimeline.buckets`); `calibration` is used only when it is ready and for this window's account, id and length. nil for an invalid reading (not finite, outside 0...100) or a window
    /// whose reset time has passed.
    public static func compute(window: BudgetWindowState, calibration: BudgetCalibration?, tokens: [HistoryRecord], now: Double) -> ModelBudget? {
        guard let kind = BudgetWindowKind.from(durationMins: window.durationMins), now.isFinite,
              window.usedPercent.isFinite, (0...100).contains(window.usedPercent),
              window.resetsAt.isFinite, window.resetsAt > now, window.observedAt.isFinite else { return nil }
        let half = UsageHistoryRecorder.tokenBucket / 2
        let codex = tokens.filter { $0.isTokens && $0.agent == "codex" }
        let start = window.windowStart
        let usable = calibration.flatMap { c in
            c.window == kind && c.windowID == window.windowID && c.account == window.account ? c : nil
        }
        var percentPer1000 = usable?.usableRate
        // Usage up to the reading only, and only since this account began (token buckets carry no account).
        let splitFrom = max(start, window.accountSince ?? -.infinity), splitTo = min(window.observedAt, now)
        let partial = (window.accountSince ?? -.infinity) > start

        struct Sum { var calls = 0, tokens = 0.0, credits = 0.0, rated = true, assumed = false, fast = false }
        var sums: [String: Sum] = [:]
        var rates = BudgetRateCache()
        for bucket in codex where bucket.t + half > splitFrom && bucket.t + half <= splitTo {
            // The public id only (`ModelIdentity.publicID`): a private deployment name never leaves this function; it counts as "other".
            let id = rates.publicID(bucket.model)
            sums[id, default: Sum()].calls = saturatingAdd(sums[id, default: Sum()].calls, bucket.calls ?? 0)
            sums[id, default: Sum()].tokens += bucket.tokens.total
            if let credit = rates.credits(for: bucket.tokens, model: bucket.model, serviceTier: bucket.tier), credit.credits.isFinite {
                sums[id, default: Sum()].credits += credit.credits
                if credit.assumedRate { sums[id, default: Sum()].assumed = true }
                if credit.fast { sums[id, default: Sum()].fast = true }
            } else { sums[id, default: Sum()].rated = false }
        }
        var shares = sums.map { id, sum in
            ModelBudgetShare(model: id, displayName: ModelIdentity.publicDisplay(id), calls: sum.calls, tokens: sum.tokens, credits: sum.rated && sum.credits.isFinite ? sum.credits : nil,
                             percent: nil, assumedRate: sum.assumed, fast: sum.fast)
        }
        let unrated = sums.values.filter { !$0.rated }.reduce(0) { $0 + $1.tokens }
        var explained: Double?, unexplained: Double?, scaled = false
        // A rate or token total so large that a share is not a finite number is no basis for a split: the calibration is then not used
        // at all (no percent per model, no remaining credits), rather than letting infinity times zero spread NaN into the result.
        if let rate = percentPer1000 {
            let raw = shares.map { ($0.credits ?? 0) * rate / 1000 }
            let total = raw.reduce(0, +)
            if raw.allSatisfy({ $0.isFinite }) && total.isFinite {
                let factor = total > window.usedPercent && total > 0 ? window.usedPercent / total : 1
                scaled = factor < 1
                shares = zip(shares, raw).map { share, value in
                    ModelBudgetShare(model: share.model, displayName: share.displayName, calls: share.calls, tokens: share.tokens, credits: share.credits,
                                     percent: share.credits == nil ? nil : value * factor, assumedRate: share.assumedRate, fast: share.fast)
                }
                explained = total * factor
                unexplained = max(0, window.usedPercent - (explained ?? 0))
            } else { percentPer1000 = nil }
        }
        shares.sort { ($0.percent ?? $0.credits ?? 0, $1.model) > ($1.percent ?? $1.credits ?? 0, $0.model) }

        // A reached limit leaves nothing, whatever the used percent says (the backend's flag is independent of it).
        let remainingPercent = window.limitReached ? 0 : max(0, 100 - window.usedPercent)
        let remainingCredits = percentPer1000.map { remainingPercent / $0 * 1000 }.flatMap { $0.isFinite ? $0 : nil }
        var outlook: [ModelBudgetOutlook] = []
        if let remainingCredits, !window.limitReached {
            let since = max(now - BudgetCalibration.lookbackDays * 86400, window.accountSince ?? -.infinity)
            struct Entry { var perCall: [(value: Double, weight: Double)] = [], calls = 0, tokens = 0.0, credits = 0.0, assumed = false, fast = false }
            var perModel: [String: Entry] = [:]
            for bucket in codex where bucket.t >= since && bucket.t + half <= now && (bucket.calls ?? 0) > 0 {
                guard let credit = rates.credits(for: bucket.tokens, model: bucket.model, serviceTier: bucket.tier),
                      credit.credits > 0 else { continue }
                let id = rates.publicID(bucket.model)
                if id == "other" || id == "unknown" { continue }   // no turn count for models that cannot be named
                let calls = bucket.calls ?? 1
                if credit.fast { perModel[id, default: Entry()].fast = true }
                perModel[id, default: Entry()].perCall.append((credit.credits / Double(calls), Double(calls)))
                perModel[id, default: Entry()].calls = saturatingAdd(perModel[id, default: Entry()].calls, calls)
                perModel[id, default: Entry()].tokens += bucket.tokens.total
                perModel[id, default: Entry()].credits += credit.credits
                if credit.assumedRate { perModel[id, default: Entry()].assumed = true }
            }
            outlook = perModel.compactMap { id, entry -> ModelBudgetOutlook? in
                guard let typical = weightedMedian(entry.perCall), typical > 0, typical.isFinite, entry.credits > 0 else { return nil }
                let turns = (remainingCredits / typical).rounded(.down)
                let tokensLeft = (remainingCredits * entry.tokens / entry.credits).rounded(.down)
                guard turns.isFinite, turns >= 0, turns <= maxTurns, tokensLeft.isFinite else { return nil }
                return ModelBudgetOutlook(model: id, displayName: ModelIdentity.publicDisplay(id), medianCreditsPerCall: typical, sampleCalls: entry.calls, turnsLeft: Int(turns),
                                          tokensLeft: tokensLeft, assumedRate: entry.assumed, fast: entry.fast)
            }.sorted { ($0.sampleCalls, $1.model) > ($1.sampleCalls, $0.model) }
        }
        var budget = ModelBudget(windowID: window.windowID, window: kind, account: window.account, usedPercent: window.usedPercent,
                                 remainingPercent: remainingPercent, resetsAt: window.resetsAt, observedAt: window.observedAt, estimate: true,
                                 calibration: usable, byModel: shares, explainedPercent: explained, unexplainedPercent: unexplained,
                                 scaledToUsed: scaled, remainingCredits: remainingCredits, outlook: outlook, unratedTokens: unrated)
        budget.readingAgeSeconds = max(0, now - window.observedAt)
        budget.partialAccountWindow = partial
        budget.limitReached = window.limitReached
        return budget
    }

    /// The two windows the budget view covers.
    static let windowIDs: Set<String> = ["codex:primary", "codex:secondary"]

    /// One Codex window's latest reading with the calibration for its account and the budget computed from them.
    public struct WindowAnalysis {
        public let windowID: String
        public let window: BudgetWindowKind
        public let account: String?
        /// Time of the newest reading of this window.
        public let observedAt: Double
        /// The calibration for this window's account (ready or not); nil when no span exists at all.
        public let calibration: BudgetCalibration?
        /// nil when the reading is invalid or the window's reset time has passed.
        public let budget: ModelBudget?
    }

    /// Which account an analysis is for.
    public enum AccountChoice: Equatable {
        /// The standalone `budget` command and `doctor`: the account of the newest recorded Codex reading (`CodexAccountTimeline.latestAccount`).
        case latest
        /// A live consumer: the account the transport confirmed, as the history stores it (salted hash).
        case account(String)
    }

    /// The windows of one account and what the analysis could say about the others.
    public struct Analysis {
        public var windows: [WindowAnalysis]
        /// The newest Codex token bucket that belongs to `account` (nil: none).
        public var newestTokenAt: Double?
        /// The account the windows belong to; nil when none could be established (no reading, or the newest one is ambiguous).
        public var account: String?
        /// The history holds Codex readings that are not this account's: their windows, calibrations and tokens were left out.
        public var otherAccountsSeen = false
        public init(windows: [WindowAnalysis] = [], newestTokenAt: Double? = nil, account: String? = nil, otherAccountsSeen: Bool = false) {
            self.windows = windows; self.newestTokenAt = newestTokenAt; self.account = account; self.otherAccountsSeen = otherAccountsSeen
        }
    }

    /// `codex:primary` and `codex:secondary` of ONE account where the history has a reading: one `CodexAccountTimeline` is built from every
    /// Codex quota sample first, the account is chosen (`choice`), and only that account's token buckets reach the attribution, the
    /// calibration, the split, the outlook and `newestTokenAt`. A window whose newest reading belongs to another account is left out.
    /// Readings in the future are left out.
    public static func analyze(history: [HistoryRecord], now: Double, options: AttributionOptions = AttributionOptions(),
                               account choice: AccountChoice = .latest) -> Analysis {
        // Only what the calibration lookback and the current windows need (plus the sample gap before the range).
        let horizon = now - BudgetCalibration.lookbackDays * 86400 - options.maxGap
        let quota = history.filter { $0.isQuota && !$0.isEstimate && $0.agent == "codex" && $0.t >= horizon && $0.t <= now }
        let tokens = history.filter { $0.isTokens && $0.agent == "codex" && $0.t >= horizon && $0.t <= now }
        let timeline = CodexAccountTimeline(quota: quota)
        var selected: String?
        switch choice {
        case .latest: selected = timeline.latestAccount?.account
        case .account(let value): selected = CodexAccountTimeline.clean(value)
        }
        guard let selected else { return Analysis(otherAccountsSeen: !quota.isEmpty) }
        var attributing = options; attributing.includeFlatIntervals = true
        let attribution = UsageAttribution.attribute(quota: quota, tokens: tokens, options: attributing, accountGate: timeline)
        let calibrations = BudgetCalibration.calibrate(intervals: attribution.intervals, now: now).filter { $0.account == selected }
        let owned = timeline.buckets(tokens, account: selected)
        var samples: [String: [HistoryRecord]] = [:]
        for record in quota where windowIDs.contains(record.win ?? "") && record.used != nil { samples[record.win!, default: []].append(record) }
        var others = quota.contains { CodexAccountTimeline.clean($0.acct) != selected }
        let windows = samples.keys.sorted().compactMap { id -> WindowAnalysis? in
            let list = samples[id]!.sorted { $0.t < $1.t }
            guard let record = list.last, let used = record.used, let reset = record.reset, let dur = record.dur,
                  let kind = BudgetWindowKind.from(durationMins: dur) else { return nil }
            guard CodexAccountTimeline.clean(record.acct) == selected else { others = true; return nil }
            var since = record.t
            for sample in list.reversed() { if sample.acct == record.acct { since = sample.t } else { break } }
            let accountSince: Double? = since > (list.first?.t ?? since) ? since : nil
            let state = BudgetWindowState(windowID: id, account: selected, durationMins: dur, usedPercent: used, resetsAt: reset,
                                          observedAt: record.t, accountSince: accountSince, limitReached: record.limitReached)
            let calibration = calibrations.first { $0.windowID == id && $0.window == kind }
            return WindowAnalysis(windowID: id, window: kind, account: selected, observedAt: record.t, calibration: calibration,
                                  budget: compute(window: state, calibration: calibration, tokens: owned, now: now))
        }
        return Analysis(windows: windows, newestTokenAt: owned.map(\.t).max(), account: selected, otherAccountsSeen: others)
    }

    /// The budget of `codex:primary` and `codex:secondary` where they have a current reading in `history`. Readings in the future and
    /// windows whose reset time has passed are left out.
    public static func all(history: [HistoryRecord], now: Double, options: AttributionOptions = AttributionOptions(),
                           account choice: AccountChoice = .latest) -> [ModelBudget] {
        analyze(history: history, now: now, options: options, account: choice).windows.compactMap(\.budget)
    }
}
