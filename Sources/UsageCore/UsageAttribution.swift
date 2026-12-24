import Foundation

// Attribution of quota consumption to sessions and tasks, and burn forecasts (docs/usage-history.md).
// All functions are pure over the recorded history, so they are the same on every platform and easy to test.

// MARK: Tags

/// A label for work that happens in a period, optionally limited to one agent and one project directory.
public struct HistoryTag: Codable, Equatable {
    public var id: String
    public var label: String
    public var start: Double
    public var end: Double?
    public var agent: String?
    /// Hashed directory (`HistoryKeys.directory`), or nil when the tag covers every directory.
    public var dir: String?

    public init(id: String = UUID().uuidString, label: String, start: Double, end: Double? = nil, agent: String? = nil, dir: String? = nil) {
        self.id = id; self.label = label; self.start = start; self.end = end; self.agent = agent; self.dir = dir
    }
    var specificity: Int { (agent == nil ? 0 : 1) + (dir == nil ? 0 : 1) }
}

public enum HistoryTags {
    public static let untagged = "untagged"
    public static let maxLabelLength = 64

    public static func cleanLabel(_ raw: String) -> String? {
        let text = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(maxLabelLength))
    }

    public static func load(_ files: UsageHistoryFiles) -> [HistoryTag] {
        struct File: Codable { var v: Int; var tags: [HistoryTag] }
        guard let data = try? Data(contentsOf: files.tags), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.tags
    }

    private static func save(_ tags: [HistoryTag], _ files: UsageHistoryFiles) {
        struct File: Codable { var v: Int; var tags: [HistoryTag] }
        try? FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(File(v: 1, tags: tags)) else { return }
        FileManager.default.createFile(atPath: files.tags.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    /// Starts a tag. Another open tag with the same scope ends now, so one scope has at most one open label.
    @discardableResult
    public static func start(_ label: String, agent: String? = nil, dir: String? = nil, now: Double, files: UsageHistoryFiles) -> HistoryTag? {
        guard let label = cleanLabel(label) else { return nil }
        let result: HistoryTag? = HistoryLock.with(files.lock) {
            var tags = load(files)
            for index in tags.indices where tags[index].end == nil && tags[index].agent == agent && tags[index].dir == dir { tags[index].end = now }
            let tag = HistoryTag(label: label, start: now, agent: agent, dir: dir)
            tags.append(tag)
            // Bounded: at most 2000 intervals, and nothing that ended more than 180 days ago.
            tags = tags.filter { ($0.end ?? now) >= now - 180 * 86400 }.suffix(2000).map { $0 }
            save(tags, files)
            return tag
        }
        return result
    }

    /// Ends open tags: those named `label`, or every open tag when `label` is nil. Returns how many ended, or nil when the
    /// history was locked by another process for too long.
    @discardableResult
    public static func stop(_ label: String? = nil, now: Double, files: UsageHistoryFiles) -> Int? {
        let wanted = label.flatMap(cleanLabel)
        return HistoryLock.with(files.lock) {
            var tags = load(files), count = 0
            for index in tags.indices where tags[index].end == nil && (wanted == nil || tags[index].label == wanted) {
                tags[index].end = now; count += 1
            }
            if count > 0 { save(tags, files) }
            return count
        }
    }

    /// Ends the one open tag with this id (a tag that was already ended, or replaced by a newer one for the same scope, is left as it is).
    @discardableResult
    public static func stop(id: String, now: Double, files: UsageHistoryFiles) -> Int? {
        HistoryLock.with(files.lock) {
            var tags = load(files), count = 0
            for index in tags.indices where tags[index].end == nil && tags[index].id == id { tags[index].end = now; count += 1 }
            if count > 0 { save(tags, files) }
            return count
        }
    }

    /// The label for work by `agent` in `dir` at `time`: the most specific tag covering it (agent and directory beat agent only
    /// or directory only, which beat a tag for everything), the latest start among equals. `untagged` when none covers it.
    public static func label(agent: String, dir: String?, at time: Double, in tags: [HistoryTag]) -> String {
        var best: HistoryTag?
        for tag in tags where tag.start <= time && time < (tag.end ?? .infinity) {
            if let a = tag.agent, a != agent { continue }
            if let d = tag.dir, d != dir { continue }
            if let current = best {
                if (tag.specificity, tag.start) > (current.specificity, current.start) { best = tag }
            } else { best = tag }
        }
        return best?.label ?? untagged
    }
}

// MARK: Attribution

/// How tokens of different kinds count when a quota delta is split between sessions. Cached input is billed far below
/// fresh input and output far above it, and a long agent session is mostly cache reads, so plain token counts would give
/// the credit to the session that merely re-reads the most context. The default follows the usual list-price ratios.
public struct TokenWeights: Equatable {
    public var input: Double, cacheRead: Double, cacheWrite: Double, output: Double
    public init(input: Double, cacheRead: Double, cacheWrite: Double, output: Double) {
        self.input = input; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.output = output
    }
    public static let priced = TokenWeights(input: 1, cacheRead: 0.1, cacheWrite: 1.25, output: 5)
    public static let raw = TokenWeights(input: 1, cacheRead: 1, cacheWrite: 1, output: 1)
    public func weight(_ t: TokenBreakdown) -> Double {
        t.input * input + t.cacheRead * cacheRead + t.cacheWrite * cacheWrite + t.output * output
    }
}

public struct AttributionOptions: Equatable {
    public var weights = TokenWeights.priced
    /// Between two samples further apart than this, the split is marked coarse.
    public var coarseGap: Double = 1800
    /// Between samples further apart than this the delta is not attributed at all (the tokens of that time say too little).
    public var maxGap: Double = 6 * 3600
    /// Weigh the buckets of a Codex window by their credits on OpenAI's rate card (`BudgetRates`) instead of `weights`. Used for an
    /// interval only when every bucket in it has a rate (a family fallback counts); otherwise the whole interval uses `weights`, so
    /// the two units never mix inside one interval.
    public var rateCardWeighting = true
    /// For agents other than Codex: weigh the buckets by what they would cost at API list prices (`ModelPrices`) when every bucket in
    /// the interval is priced, else by `weights`. Never presented as an official rate.
    public var apiPriceWeighting = true
    /// Also emit intervals in which the reading did not move (delta 0) when local tokens or nothing at all happened in them. The
    /// budget calibration needs them: tokens used while a rounded reading stayed put belong in its denominator. Off by default, so
    /// summaries and exports see only intervals in which quota was consumed.
    public var includeFlatIntervals = false
    /// The options for an explicit raw-token split (`--weights tokens`): the rate card and the API prices are switched off too, so the
    /// split is by token counts and nothing else.
    public static var rawTokens: AttributionOptions {
        var options = AttributionOptions(); options.weights = .raw; options.rateCardWeighting = false; options.apiPriceWeighting = false
        return options
    }
    public init() {}
}

/// The unit in which the buckets of one interval were weighed against each other.
public enum AttributionWeighting: String, Codable, Equatable {
    /// Credits on OpenAI's rate card (`BudgetRates`); `QuotaInterval.credits` is set.
    case rateCard
    /// API list-price ratio (`ModelPrices`), not an official allowance rate.
    case apiPrice
    /// `AttributionOptions.weights` (token kinds), because a bucket had no rate or price or the options turned the others off.
    case tokens
}

public struct AttributionPiece: Equatable {
    public let session: String?
    public let directory: String?
    public let task: String
    public let percent: Double
    /// The legacy weight: `AttributionOptions.weights` applied to the piece's tokens. The same unit in every interval, so pieces
    /// and summaries can add it up. (The interval's split itself may have used `unitWeight`.)
    public let weight: Double
    public let tokens: TokenBreakdown
    /// What the piece weighed in the unit of its interval (`QuotaInterval.weighting`): credits, API dollars or `weight`. Never add
    /// it across intervals with different weightings.
    public var unitWeight: Double = 0
}

/// The quota consumed by one window between two samples, split between the sessions that were active in that time.
public struct QuotaInterval: Equatable {
    public enum Kind: String { case increase, reset }
    public let agent: String
    public let windowID: String
    public let windowName: String?
    public let durationMins: Int?
    public let start: Double
    public let end: Double
    public let kind: Kind
    /// Percentage points of the window consumed in `start...end`.
    public let deltaPercent: Double
    /// The samples were further apart than `coarseGap`.
    public let coarse: Bool
    /// A model-specific window (for example `codex_spark`): only sessions whose model matches take part.
    public let modelScoped: Bool
    /// After a reset: the reset time was not known, so the interval starts at the previous sample.
    public let resetEstimated: Bool
    /// Part of the delta no local session accounts for (no tokens in the interval: other devices, web use, other tools).
    public let unattributedPercent: Double
    public let pieces: [AttributionPiece]
    /// How the buckets of this interval were weighed.
    public var weighting: AttributionWeighting = .tokens
    /// Credits of all buckets in the interval (only with `.rateCard`, else 0).
    public var credits: Double = 0
    /// With `.rateCard`: some bucket used a family fallback rate (`BudgetRateMatch.assumed`).
    public var assumedRate: Bool = false
    /// With `.rateCard`: some bucket ran in a fast service tier (counted at double).
    public var fastTier: Bool = false
    /// The account that was read at the end of the interval (the hashed id the recorder stores), nil when unknown.
    public var account: String? = nil
}

public struct AttributionResult: Equatable {
    public var intervals: [QuotaInterval] = []
    /// Consumption between samples too far apart to split (not part of any interval).
    public var skippedGapPercent: Double = 0
    /// Decreases that were neither a reset nor an account or window change: ignored.
    public var discardedCorrections = 0
}

public enum UsageAttribution {
    /// Splits every observed quota increase across the sessions that used tokens in the same interval, by token weight.
    ///
    /// For each pair of consecutive samples of one window (same account):
    /// - the window grew: `delta = used₂ − used₁` over `(t₁, t₂]`;
    /// - the window reset (new reset time and the old one passed, or use dropped with a new reset time): `delta = used₂` over
    ///   `(reset₁, t₂]` (from `t₁` when the old reset time is unknown), because the new window started at zero;
    /// - anything else that decreased is a correction and is ignored.
    /// Token buckets count in the interval holding their midpoint, so every bucket is used exactly once. Only sessions of the same
    /// agent as the window take part. Tasks come from the tags covering each bucket.
    ///
    /// With `accountGate` (the per-model budget), a Codex bucket takes part in an interval only when the gate says it belongs to the
    /// interval's account (`CodexAccountTimeline.owns`); other agents' buckets are not filtered.
    public static func attribute(quota: [HistoryRecord], tokens: [HistoryRecord], tags: [HistoryTag] = [],
                                 options: AttributionOptions = AttributionOptions(), accountGate: CodexAccountTimeline? = nil) -> AttributionResult {
        var result = AttributionResult()
        let bucketsByAgent = Dictionary(grouping: tokens.filter { $0.isTokens }.sorted { $0.t < $1.t }, by: { $0.agent })
        var rateCache = BudgetRateCache()
        var scopedBuckets: [String: [HistoryRecord]] = [:]
        /// Index of the first bucket that starts after `time` (the list is sorted by start).
        func firstIndex(_ list: [HistoryRecord], after time: Double) -> Int {
            var low = 0, high = list.count
            while low < high { let mid = (low + high) / 2; if list[mid].t > time { high = mid } else { low = mid + 1 } }
            return low
        }
        let byWindow = Dictionary(grouping: quota.filter { $0.isQuota && $0.win != nil && $0.used != nil }, by: { $0.win! })
        for windowID in byWindow.keys.sorted() {
            let samples = byWindow[windowID]!.sorted { $0.t < $1.t }
            for index in samples.indices.dropFirst() {
                let a = samples[index - 1], b = samples[index]
                guard let usedA = a.used, let usedB = b.used, b.t > a.t, a.acct == b.acct, a.dur == b.dur else { continue }
                var start = a.t, kind = QuotaInterval.Kind.increase, estimated = false, delta = usedB - usedA
                let resetChanged = !sameReset(a.reset, b.reset)
                if resetChanged, let oldReset = a.reset, oldReset <= b.t {
                    kind = .reset; delta = usedB; start = max(a.t, oldReset)
                } else if usedB < usedA {
                    if resetChanged { kind = .reset; delta = usedB; estimated = true }
                    else { result.discardedCorrections += 1; continue }
                }
                guard delta > 0 || options.includeFlatIntervals else { continue }
                if b.t - start > options.maxGap { result.skippedGapPercent += max(delta, 0); continue }

                var weights: [String: (session: String?, directory: String?, task: String, weight: Double, unit: Double, tokens: TokenBreakdown)] = [:]
                var total = 0.0
                let agent = AgentRouter.agentID(windowID: windowID)
                // A model bucket such as `codex_spark` counts only that model's tokens; the main limit counts every Codex session.
                let provider = String(windowID.split(separator: ":").first ?? "")
                let scope: String? = provider == agent || provider.isEmpty ? nil
                    : (provider.hasPrefix(agent + "_") ? String(provider.dropFirst(agent.count + 1)) : provider).lowercased()
                let cacheKey = agent + "|" + (scope ?? "")
                if scopedBuckets[cacheKey] == nil {
                    scopedBuckets[cacheKey] = (bucketsByAgent[agent] ?? []).filter { bucket in
                        guard let scope else { return true }
                        return bucket.model?.lowercased().contains(scope) ?? false
                    }
                }
                let list = scopedBuckets[cacheKey] ?? []
                let half = UsageHistoryRecorder.tokenBucket / 2
                var cursor = firstIndex(list, after: start - half)
                // The buckets of this interval (those that carry any weight under the token weights), then one unit for all of them.
                var inside: [(bucket: HistoryRecord, mid: Double)] = []
                while cursor < list.count, list[cursor].t + half <= b.t {
                    let bucket = list[cursor]; cursor += 1
                    guard bucket.t + half > start else { continue }
                    guard options.weights.weight(bucket.tokens) > 0 else { continue }
                    if let accountGate, agent == "codex", !accountGate.owns(bucket, account: a.acct) { continue }
                    inside.append((bucket, bucket.t + half))
                }
                var weighting = AttributionWeighting.tokens, credits = 0.0, assumed = false, fast = false
                var unit: [Double]?
                if agent == "codex", options.rateCardWeighting, !inside.isEmpty {
                    let priced = inside.map { rateCache.credits(for: $0.bucket.tokens, model: $0.bucket.model, serviceTier: $0.bucket.tier) }
                    if !priced.contains(where: { $0 == nil }) {
                        unit = priced.map { $0!.credits }; weighting = .rateCard
                        credits = unit!.reduce(0, +); assumed = priced.contains { $0!.assumedRate }; fast = priced.contains { $0!.fast }
                    }
                } else if agent != "codex", options.apiPriceWeighting, !inside.isEmpty {
                    let priced = inside.map { item -> Double? in
                        guard !ModelIdentity.isLocal(item.bucket.model), let price = ModelPrices.price(for: item.bucket.model, at: item.bucket.t) else { return nil }
                        return UsageReport.cost(item.bucket.tokens, price)
                    }
                    if !priced.contains(where: { $0 == nil }) { unit = priced.map { $0! }; weighting = .apiPrice }
                }
                for (index, item) in inside.enumerated() {
                    let usage = item.bucket.tokens, bucket = item.bucket
                    let legacy = options.weights.weight(usage)
                    let weight = unit?[index] ?? legacy
                    guard weight > 0 else { continue }
                    let task = HistoryTags.label(agent: bucket.agent, dir: bucket.cwd, at: item.mid, in: tags)
                    let key = (bucket.sess ?? "-") + "|" + (bucket.cwd ?? "") + "|" + task
                    var entry = weights[key] ?? (bucket.sess == "-" ? nil : bucket.sess, bucket.cwd, task, 0, 0, TokenBreakdown())
                    entry.weight += legacy; entry.unit += weight; entry.tokens.add(usage)
                    weights[key] = entry
                    total += weight
                }
                let pieces: [AttributionPiece] = total > 0
                    ? weights.keys.sorted().map { key in
                        let e = weights[key]!
                        return AttributionPiece(session: e.session, directory: e.directory, task: e.task,
                                                percent: delta * e.unit / total, weight: e.weight, tokens: e.tokens, unitWeight: e.unit)
                    } : []
                result.intervals.append(QuotaInterval(agent: agent, windowID: windowID, windowName: b.name ?? a.name,
                                                      durationMins: b.dur, start: start, end: b.t, kind: kind, deltaPercent: delta,
                                                      coarse: b.t - start > options.coarseGap, modelScoped: scope != nil, resetEstimated: estimated,
                                                      unattributedPercent: total > 0 ? 0 : delta, pieces: pieces,
                                                      weighting: total > 0 ? weighting : .tokens, credits: total > 0 && weighting == .rateCard ? credits : 0,
                                                      assumedRate: total > 0 && weighting == .rateCard && assumed,
                                                      fastTier: total > 0 && weighting == .rateCard && fast, account: b.acct))
            }
        }
        result.intervals.sort { ($0.end, $0.windowID) < ($1.end, $1.windowID) }
        return result
    }
}

// MARK: Grouping

public enum HistoryGrouping: String, CaseIterable { case window, session, task, hour }

/// One line of a grouped summary. `group` is the session hash, the task label, the UTC hour start (epoch seconds as text) or
/// the window id; `percent` is percentage points of the window consumed.
public struct HistoryRow: Equatable {
    public let agent: String
    public let windowID: String
    public let windowName: String?
    public let durationMins: Int?
    public let group: String
    public var percent: Double
    /// Legacy token weight (`AttributionOptions.weights`), the same unit in every row.
    public var weight: Double
    public var tokens: TokenBreakdown
    public var intervals: Int
    /// Credits of the pieces whose interval was weighed on the rate card, and API dollars of those weighed by API price. Separate
    /// units: they are never added to each other or to `weight`.
    public var credits: Double = 0
    public var apiCostUSD: Double = 0
    /// The weightings of the intervals in the row, sorted (`rateCard`, `apiPrice`, `tokens`).
    public var weightings: [String] = []
    /// `rateCard`, `apiPrice`, `tokens`, or `mixed` when the row combines intervals weighed differently.
    public var weighting: String { weightings.count == 1 ? weightings[0] : (weightings.isEmpty ? "tokens" : "mixed") }
}

public enum UsageSummary {
    public static let unattributedGroup = "unattributed"

    /// Groups pieces by window and `grouping`. The share not accounted for by any session is its own row (`unattributed`).
    public static func rows(_ intervals: [QuotaInterval], by grouping: HistoryGrouping) -> [HistoryRow] {
        var table: [String: HistoryRow] = [:]
        func add(_ interval: QuotaInterval, group: String, percent: Double, weight: Double, unit: Double = 0, tokens: TokenBreakdown, fraction: Double = 1) {
            guard percent > 0 || weight > 0 else { return }
            let key = interval.windowID + "\u{1}" + group
            var row = table[key] ?? HistoryRow(agent: interval.agent, windowID: interval.windowID, windowName: interval.windowName,
                                               durationMins: interval.durationMins, group: group, percent: 0, weight: 0,
                                               tokens: TokenBreakdown(), intervals: 0)
            row.percent += percent * fraction; row.weight += weight * fraction
            switch interval.weighting {
            case .rateCard: row.credits += unit * fraction
            case .apiPrice: row.apiCostUSD += unit * fraction
            case .tokens: break
            }
            if !row.weightings.contains(interval.weighting.rawValue) { row.weightings = (row.weightings + [interval.weighting.rawValue]).sorted() }
            var scaled = tokens
            if fraction != 1 { scaled = TokenBreakdown(input: tokens.input * fraction, cacheRead: tokens.cacheRead * fraction, cacheWrite: tokens.cacheWrite * fraction,
                                                       output: tokens.output * fraction, reasoning: tokens.reasoning * fraction) }
            row.tokens.add(scaled); row.intervals += 1
            table[key] = row
        }
        for interval in intervals {
            // Hour grouping spreads an interval over the UTC hours it overlaps, in proportion to time.
            let hours: [(String, Double)]
            if grouping == .hour {
                let span = max(interval.end - interval.start, 1)
                var list: [(String, Double)] = [], cursor = (interval.start / 3600).rounded(.down) * 3600
                while cursor < interval.end {
                    let overlap = min(interval.end, cursor + 3600) - max(interval.start, cursor)
                    if overlap > 0 { list.append((String(Int64(cursor)), overlap / span)) }
                    cursor += 3600
                }
                hours = list
            } else { hours = [("", 1)] }
            for (hour, fraction) in hours {
                func name(_ piece: AttributionPiece) -> String {
                    switch grouping {
                    case .window: return interval.windowID
                    case .session: return piece.session ?? "-"
                    case .task: return piece.task
                    case .hour: return hour
                    }
                }
                for piece in interval.pieces {
                    add(interval, group: name(piece), percent: piece.percent, weight: piece.weight, unit: piece.unitWeight, tokens: piece.tokens, fraction: fraction)
                }
                if interval.unattributedPercent > 0 {
                    add(interval, group: grouping == .hour ? hour : (grouping == .window ? interval.windowID : unattributedGroup),
                        percent: interval.unattributedPercent, weight: 0, tokens: TokenBreakdown(), fraction: fraction)
                }
            }
        }
        return table.values.sorted { ($0.windowID, -$0.percent, $0.group) < ($1.windowID, -$1.percent, $1.group) }
    }

    /// Total percentage points consumed per window over the intervals, split into attributed and not.
    public static func consumed(_ intervals: [QuotaInterval]) -> [String: (total: Double, unattributed: Double)] {
        var result: [String: (Double, Double)] = [:]
        for interval in intervals {
            let old = result[interval.windowID] ?? (0, 0)
            result[interval.windowID] = (old.0 + interval.deltaPercent, old.1 + interval.unattributedPercent)
        }
        return result
    }
}

// MARK: Forecast

/// Where a window is heading, from its recorded samples. It extrapolates a pace; it does not predict future work.
public struct WindowForecast: Equatable {
    public enum Basis: String { case recent, cycle, none }
    public let agent: String
    public let windowID: String
    public let windowName: String?
    public let durationMins: Int?
    public let observedAt: Double
    public let usedPercent: Double
    public let resetsAt: Double?
    /// `fresh` (observed recently), `stale` (the last sample is old) or `reset` (its reset time already passed).
    public let status: String
    /// Percentage points per hour at the recent pace (last hour) or, without enough recent samples, the average since the cycle began.
    public let ratePerHour: Double?
    public let rateBasis: Basis
    public let cycleAveragePerHour: Double?
    public let projectedUsedAtReset: Double?
    public let leftAtReset: Double?
    public let exhaustsAt: Double?
    public let outlook: QuotaForecast.Outlook?
    /// Share of the window's length already elapsed, the percentage an even burn would have used by now, and how far the real use
    /// is ahead (positive) or behind (negative) of that.
    public let elapsedShare: Double?
    public let evenBurnPercent: Double?
    public let aheadOfEvenBurn: Double?
}

public enum UsageForecasts {
    /// Two samples further apart than this say nothing about the hour between them: the same limit as the attribution's `coarseGap`
    /// (the recorder writes at least every `UsageHistoryRecorder.heartbeat` seconds while a QuotaPilot process runs).
    public static let maxSampleGap: Double = AttributionOptions().coarseGap

    /// True when the trailing `lookback` of the cycle is covered by samples no further apart than `maxSampleGap`: the sample at or just
    /// before the start of the lookback counts, so a reading from twelve hours ago is not stretched into a rate for the last hour.
    static func sampledThroughout(_ times: [Double], lookback: Double) -> Bool {
        guard let last = times.last else { return false }
        let start = max(times[0], last - lookback)
        guard let inside = times.firstIndex(where: { $0 >= start }) else { return false }
        // The samples must also reach back over at least half of the lookback: two readings from the last five minutes are not "the last hour".
        guard last - start >= lookback / 2 else { return false }
        let from = times[inside] > start && inside > 0 ? inside - 1 : inside
        for index in stride(from: from + 1, to: times.count, by: 1) where times[index] - times[index - 1] > maxSampleGap { return false }
        return true
    }

    /// A sample older than this makes the forecast `stale`.
    public static let staleAfter: Double = 2 * 3600

    public static func forecasts(quota: [HistoryRecord], now: Double, lookback: Double = 3600) -> [WindowForecast] {
        let byWindow = Dictionary(grouping: quota.filter { $0.isQuota && $0.win != nil && $0.used != nil }, by: { $0.win! })
        return byWindow.keys.sorted().compactMap { id in
            let samples = byWindow[id]!.sorted { $0.t < $1.t }
            guard let last = samples.last, let used = last.used, last.t <= now + 60 else { return nil }
            // The current cycle: trailing samples with the same reset time that never went down.
            var cycle = [last]
            for sample in samples.dropLast().reversed() {
                guard let first = cycle.first, let u = sample.used, u <= (first.used ?? 0), sameReset(sample.reset, last.reset),
                      sample.dur == last.dur, sample.acct == last.acct else { break }
                cycle.insert(sample, at: 0)
            }
            let reset = last.reset
            let status = (reset.map { $0 <= now } ?? false) ? "reset" : (now - last.t > staleAfter ? "stale" : "fresh")
            var rate: Double?, basis = WindowForecast.Basis.none, average: Double?
            var elapsedShare: Double?, even: Double?, ahead: Double?
            if let reset, let dur = last.dur, dur > 0 {
                let length = Double(dur) * 60
                let started = reset - length
                let elapsed = min(max(last.t - started, 0), length)
                elapsedShare = elapsed / length
                even = elapsedShare.map { $0 * 100 }
                ahead = even.map { used - $0 }
                if elapsed >= 300 { average = used / (elapsed / 3600) }
            }
            if status == "fresh" {
                // Rate over the trailing lookback, measured to the last sample (observedRate needs a few minutes of span).
                if sampledThroughout(cycle.map(\.t), lookback: lookback), let recent = observedRate(cycle.map { ($0.t, $0.used ?? 0) }, lookback: lookback) {
                    rate = recent.perHour; basis = .recent
                }
                else if let average { rate = average; basis = .cycle }
            }
            let forecast = status == "fresh" ? forecastQuota(used: used, perHour: rate, resetsAt: reset, now: last.t) : nil
            return WindowForecast(agent: AgentRouter.agentID(windowID: id), windowID: id, windowName: last.name, durationMins: last.dur,
                                  observedAt: last.t, usedPercent: used, resetsAt: reset, status: status, ratePerHour: rate, rateBasis: basis,
                                  cycleAveragePerHour: average, projectedUsedAtReset: forecast?.projectedUsedAtReset,
                                  leftAtReset: forecast.map { max(0, 100 - $0.projectedUsedAtReset) }, exhaustsAt: forecast?.exhaustsAt,
                                  outlook: forecast?.outlook, elapsedShare: elapsedShare, evenBurnPercent: even, aheadOfEvenBurn: ahead)
        }
    }
}
