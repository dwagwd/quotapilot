import Foundation

// What 100% of a plan-wide quota window would cost at API list prices, measured on this computer (docs/SPEC-0.13.0.md, section 3).
//
// The rule: when it is not certain that a segment lies within one account and one reset cycle, it is dropped. So every moment at which
// the cycle or the account may have changed goes into one sorted list first, and a segment is valid only if it touches none of them.

/// The API list-price value of one plan-wide quota window, from how far its percentage moved and what the local logs hold for that time.
public struct WindowValue: Equatable {
    public let windowID: String
    public let provider: String
    /// Weighted median value in USD of 100% of the window. nil without enough data, or when the range is too wide for one figure to mean
    /// anything (`highUSD` more than twice `lowUSD`).
    public let medianUSD: Double?
    /// The 25th and 75th percentiles; nil when there is not enough data.
    public let lowUSD: Double?
    public let highUSD: Double?
    public let segments: Int
    public let observedPercent: Double
    /// Segments where the percentage moved but this computer logged no tokens (left out).
    public let skippedSegments: Int
    /// Segments left out because none of their tokens have a list price.
    public let unpricedSegments: Int
    /// Share of the counted segments' tokens that have no list price (they are not in the value).
    public let unpricedShare: Double
    /// True when the readings are the Claude desktop app's estimates rather than exact ones.
    public let estimated: Bool
    /// How many times each reason ended a stretch of readings before it was a whole segment. Diagnostic only.
    let dropped: [QuotaValue.Boundary.Reason: Int]
    /// The valid segments, before their tokens were looked at.
    let cut: [QuotaValue.Segment]

    public var enoughData: Bool { lowUSD != nil }
    public var mostlyUnpriced: Bool { unpricedShare > QuotaValue.unpricedWarningShare }
}

public enum QuotaValue {
    public static let lookbackDays: Double = 14
    /// How much history to load: older readings are never measured, but a weekly reset they announced still counts as a boundary.
    public static let historyDays: Double = lookbackDays + 8
    static let segmentPercent: Double = 5
    static let minimumSegments = 3
    static let minimumPercent: Double = 15
    static let unpricedWarningShare = 0.1
    /// The 75th percentile may be this many times the 25th before the median is withheld.
    static let widestRange: Double = 2
    /// Without a known reset time, readings further apart than this may hide a reset.
    static let fiveHourGap: Double = 3600
    static let weeklyGap: Double = 86400
    /// Percentages are compared to a millionth of a point, so that 12.3 - 7.3 is five points.
    private static let rounding = 1e-6
    private static let week: Double = 7 * 86400
    private static let weekMinutes = 10080

    // MARK: Segments (nothing here knows about tokens or prices)

    struct Reading: Equatable {
        let time: Double, percent: Double, reset: Double?
        init(_ time: Double, _ percent: Double, reset: Double? = nil) { self.time = time; self.percent = percent; self.reset = reset }
    }

    /// The reset cycle or the account changed, or may have, later than `after` and no later than `time`.
    struct Boundary: Equatable {
        enum Reason: String { case reset, drop, account, organization, duration, gap, tooLong }
        let after: Double, time: Double, reason: Reason
        init(after: Double, time: Double, reason: Reason) { self.after = after; self.time = time; self.reason = reason }
        /// At exactly this moment.
        init(time: Double, reason: Reason) { self.init(after: time.nextDown, time: time, reason: reason) }
    }

    struct Segment: Equatable { let start: Double, end: Double, points: Double }

    /// The readings of one window that can start or end a segment: sorted, one per moment. A moment at which `excluded` says something
    /// else, or with two different percentages, says nothing certain and is left out (`conflicts` lists the latter).
    static func usable(_ readings: [Reading], excluding excluded: Set<Double> = []) -> (readings: [Reading], conflicts: [Double]) {
        var result: [Reading] = [], conflicts: [Double] = []
        for (time, group) in Dictionary(grouping: readings.filter { $0.time.isFinite && $0.percent.isFinite }, by: \.time) where !excluded.contains(time) {
            if group.allSatisfy({ $0.percent == group[0].percent }) {
                result.append(Reading(time, group[0].percent, reset: group.compactMap(\.reset).max()))
            } else { conflicts.append(time) }
        }
        return (result.sorted { $0.time < $1.time }, conflicts.sorted())
    }

    /// Every reset that `readings` (one window, one source) and the reported reset times reveal. These hold for every window of the same limit.
    static func resets(_ readings: [Reading], reported: [Double], weekly: Bool) -> [Boundary] {
        var result: [Boundary] = []
        // 3.1 A reported reset stays a boundary whatever later readings say. Times within a minute of each other are one reset, which may
        // have happened at any of them.
        var first: Double?
        for time in reported.filter(\.isFinite).sorted() {
            if let start = first, sameReset(start, time) {
                result[result.count - 1] = Boundary(after: start.nextDown, time: time, reason: .reset)
            } else {
                first = time
                result.append(Boundary(time: time, reason: .reset))
            }
        }
        for (a, b) in zip(readings, readings.dropFirst()) {
            if b.percent < a.percent { result.append(Boundary(after: a.time, time: b.time, reason: .drop)) }   // 3.2
            if let x = a.reset, let y = b.reset, !sameReset(x, y) { result.append(Boundary(after: a.time, time: b.time, reason: .reset)) }   // the cycle changed early
        }
        // A weekly window resets on a fixed rhythm, and a low percentage can hide a reset: each one also stands a week earlier and later.
        if weekly {
            result += result.flatMap { known in
                [-week, week].map { Boundary(after: known.after + $0, time: known.time + $0, reason: .reset) }
            }
        }
        return result
    }

    /// 3.3 Long silences between two readings that do not both name the same reset.
    static func gaps(_ readings: [Reading], weekly: Bool) -> [Boundary] {
        zip(readings, readings.dropFirst()).compactMap { a, b in
            (a.reset == nil || b.reset == nil) && b.time - a.time > (weekly ? weeklyGap : fiveHourGap) ? Boundary(after: a.time, time: b.time, reason: .gap) : nil
        }
    }

    /// The stretches in which something else than the selected account was seen, with the way there and back. `moments` holds every
    /// observation and whether it was another account (or none where one is expected).
    static func switches(_ moments: [(time: Double, other: Bool)], reason: Boundary.Reason) -> [Boundary] {
        var other: [Double: Bool] = [:]
        for moment in moments { other[moment.time] = (other[moment.time] ?? false) || moment.other }
        let times = other.keys.sorted()
        var result: [Boundary] = []
        for (index, time) in times.enumerated() where other[time] == true {
            result.append(Boundary(after: index > 0 ? times[index - 1] : time.nextDown, time: time, reason: reason))
            result.append(Boundary(after: time, time: index + 1 < times.count ? times[index + 1] : .infinity, reason: reason))
        }
        return result
    }

    /// Overlapping boundaries as one, sorted: a segment touches the result exactly when it touches one of them.
    static func merged(_ boundaries: [Boundary]) -> [Boundary] {
        var result: [Boundary] = []
        for next in boundaries.sorted(by: { ($0.after, $0.time) < ($1.after, $1.time) }) {
            if let last = result.last, next.after < last.time {
                if next.time > last.time { result[result.count - 1] = Boundary(after: last.after, time: next.time, reason: last.reason) }
            } else { result.append(next) }
        }
        return result
    }

    /// Cuts the readings into rises of at least five points. Valid: no boundary touches the time after its start up to and including its
    /// end. `readings` are sorted by time.
    static func segments(_ readings: [Reading], _ boundaries: [Boundary], minutes: Int?) -> (valid: [Segment], dropped: [Boundary.Reason: Int]) {
        let boundaries = merged(boundaries)
        var valid: [Segment] = [], dropped: [Boundary.Reason: Int] = [:]
        guard var start = readings.first else { return ([], [:]) }
        for reading in readings.dropFirst() {
            let next = firstIndex(boundaries.count) { boundaries[$0].time > start.time }
            let reason: Boundary.Reason? = next < boundaries.count && boundaries[next].after < reading.time ? boundaries[next].reason
                : minutes.map { reading.time - start.time > Double($0) * 60 } == true ? .tooLong : nil
            if let reason {
                dropped[reason, default: 0] += 1
                start = reading
            } else if reading.percent - start.percent >= segmentPercent - rounding {
                valid.append(Segment(start: start.time, end: reading.time, points: reading.percent - start.percent))
                start = reading
            }
        }
        return (valid, dropped)
    }

    /// First index in `0..<count` for which `test` holds, when it holds for every later one as well.
    private static func firstIndex(_ count: Int, where test: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high { let mid = (low + high) / 2; if test(mid) { high = mid } else { low = mid + 1 } }
        return low
    }

    // MARK: Value

    struct Amount: Equatable {
        var median: Double?, low: Double?, high: Double?
        var segments = 0, points = 0.0, skipped = 0, unpriced = 0, unpricedShare = 0.0
    }

    /// Turns valid segments into an amount. `tokens` is sorted by time and holds only what belongs to the account of the segments.
    static func value(_ segments: [Segment], tokens: [HistoryRecord], price: (String?, Double) -> ModelPrice?) -> Amount {
        let half = UsageHistoryRecorder.tokenBucket / 2   // a bucket counts where its middle falls
        var measured: [(value: Double, points: Double)] = [], amount = Amount(), known = 0.0, unknown = 0.0
        for segment in segments {
            var cost = 0.0, priced = 0.0, unpriced = 0.0
            var index = firstIndex(tokens.count) { tokens[$0].t + half > segment.start }
            while index < tokens.count, tokens[index].t + half <= segment.end {
                let record = tokens[index]
                index += 1
                if ModelIdentity.isLocal(record.model) { continue }
                let usage = record.tokens
                if let price = price(record.model, record.t) { cost += UsageReport.cost(usage, price); priced += usage.total } else { unpriced += usage.total }
            }
            if cost > 0 {
                measured.append((cost / segment.points * 100, segment.points))
                known += priced; unknown += unpriced
            } else if unpriced > 0 { amount.unpriced += 1 } else { amount.skipped += 1 }
        }
        amount.segments = measured.count
        amount.points = measured.reduce(0) { $0 + $1.points }
        amount.unpricedShare = known + unknown > 0 ? unknown / (known + unknown) : 0
        guard measured.count >= minimumSegments, amount.points >= minimumPercent - rounding else { return amount }
        measured.sort { $0.value < $1.value }
        func quantile(_ q: Double) -> Double {
            var passed = 0.0
            for item in measured { passed += item.points; if passed >= amount.points * q { return item.value } }
            return measured[measured.count - 1].value
        }
        let low = quantile(0.25), high = quantile(0.75)
        amount.low = low; amount.high = high
        amount.median = high > low * widestRange ? nil : quantile(0.5)
        return amount
    }

    // MARK: From the history

    /// Desktop readings name no organization, so only those the app's own file still lists for the organization it shows now are used (3.6).
    private static func listed(_ record: HistoryRecord, in file: ClaudeDesktopUsage.File) -> Bool {
        guard let used = record.used else { return false }
        let tolerance = 0.001 + 1e-6
        let first = firstIndex(file.anchors.count) { file.anchors[$0].time >= record.t - tolerance }
        for anchor in file.anchors[first...] {
            if anchor.time > record.t + tolerance { return false }
            let percent = record.win == ClaudeDesktopUsage.sevenDayID ? anchor.sevenDay : anchor.fiveHour
            if let percent, abs(percent - used) <= tolerance { return true }
        }
        return false
    }

    /// Windows of one agent that describe the same limit share their resets: the status line and the desktop app see the same one.
    private static func limit(_ windowID: String, _ provider: String) -> String {
        provider == "claude" ? windowID.split(separator: ":").dropLast().joined(separator: ":") : windowID
    }

    /// The ids the app itself writes for the plan-wide windows. The id is shown and printed, so any other text in that place is refused.
    private static func planWide(_ windowID: String, _ provider: String) -> Bool {
        ContributionReport.sharedProvider(windowID: windowID) == provider
            && ["primary", "secondary", "desktop"].contains(windowID.split(separator: ":", omittingEmptySubsequences: false).last ?? "")
    }

    /// One result per plan-wide window of the account seen last, sorted by window id. Claude and Codex only.
    public static func windows(history: [HistoryRecord], now: Double, desktop: ClaudeDesktopUsage.File = .init()) -> [WindowValue] {
        windows(history: history, now: now, desktop: desktop) { ModelPrices.price(for: $0, at: $1) }
    }

    static func windows(history: [HistoryRecord], now: Double, desktop: ClaudeDesktopUsage.File, price: (String?, Double) -> ModelPrice?) -> [WindowValue] {
        let since = now - lookbackDays * 86400
        let history = history.filter { $0.t.isFinite && $0.t <= now }
        let timeline = CodexAccountTimeline(quota: history.filter(\.isQuota))
        return ["claude", "codex"].flatMap { agent -> [WindowValue] in
            let quota = history.filter { $0.isQuota && $0.agent == agent }.sorted { $0.t < $1.t }
            let exact = quota.filter { !$0.isEstimate }
            let account: String?
            if agent == "codex" {
                guard let latest = timeline.latestAccount?.account else { return [] }
                account = latest
            } else { account = CodexAccountTimeline.clean(exact.last?.acct) }

            // 3.4 to 3.7: what ends a segment in every window of this agent.
            func foreign(_ record: HistoryRecord) -> Bool { CodexAccountTimeline.clean(record.acct) != account }
            var shared = switches(exact.map { ($0.t, foreign($0)) }, reason: .account)
            var uncertain = Set(exact.filter(foreign).map(\.t))
            var trusted: [HistoryRecord] = []
            if agent == "claude", let oldest = desktop.oldest {
                var moments = desktop.anchors.map { ($0.time, false) } + desktop.otherOrganizations.map { ($0, true) }
                for record in quota where record.isEstimate && record.t >= oldest - 0.001 {
                    if listed(record, in: desktop) { trusted.append(record) } else { moments.append((record.t, true)) }
                }
                shared += switches(moments, reason: .organization)
                uncertain.formUnion(moments.filter(\.1).map(\.0))
            }
            var reported: [String: [Double]] = [:]
            for record in quota { if let win = record.win, let reset = record.reset { reported[limit(win, agent), default: []].append(reset) } }

            var tokens = history.filter { $0.isTokens && $0.agent == agent && $0.t >= since - UsageHistoryRecorder.tokenBucket }.sorted { $0.t < $1.t }
            if agent == "codex" { tokens = timeline.buckets(tokens, account: account) }
            else { tokens = tokens.filter { bucket in CodexAccountTimeline.clean(bucket.acct).map { $0 == account } ?? true } }

            let own = (exact.filter { CodexAccountTimeline.clean($0.acct) == account } + trusted).filter {
                $0.used != nil && $0.win.map { planWide($0, agent) } == true
            }
            // Resets first, from the whole history and for each limit: another source or an older reading may be the only one that shows one.
            let sources = Dictionary(grouping: own) { $0.win ?? "" }.map { win, records in
                // 3.7i A plan can change how long the window with this id is. The latest length counts; readings with another one, or none, do not.
                let latest = records.filter { $0.dur != nil }.map(\.t).max()
                let minutes = records.filter { $0.t == latest }.compactMap(\.dur).min()
                let lengths = records.map { (time: $0.t, other: $0.dur != minutes) }
                let readings = records.map { Reading($0.t, $0.used ?? 0, reset: $0.reset) }
                // `all` only finds resets: those count for the limit whatever length the window had then.
                return (win: win, records: records, minutes: minutes, changes: switches(lengths, reason: .duration), all: usable(readings, excluding: uncertain),
                        usable: usable(readings, excluding: uncertain.union(lengths.filter(\.other).map(\.time))))
            }.sorted { $0.win < $1.win }
            var known: [String: [Boundary]] = [:]
            for source in sources {
                let key = limit(source.win, agent), weekly = (source.minutes ?? 0) >= weekMinutes
                known[key, default: []] += resets(source.all.readings, reported: reported[key] ?? [], weekly: weekly)
                    + source.all.conflicts.map { Boundary(time: $0, reason: .drop) }
            }
            return sources.compactMap { win, all, minutes, changes, _, usable -> WindowValue? in
                let records = all.filter { $0.t >= since }
                if records.isEmpty { return nil }
                let silent = gaps(usable.readings, weekly: (minutes ?? 0) >= weekMinutes)
                let cut = segments(usable.readings.filter { $0.time >= since }, shared + (known[limit(win, agent)] ?? []) + changes + silent, minutes: minutes)
                let amount = value(cut.valid, tokens: tokens, price: price)
                return WindowValue(windowID: win, provider: agent, medianUSD: amount.median, lowUSD: amount.low, highUSD: amount.high,
                                   segments: amount.segments, observedPercent: amount.points, skippedSegments: amount.skipped,
                                   unpricedSegments: amount.unpriced, unpricedShare: amount.unpricedShare,
                                   estimated: records.contains(where: \.isEstimate), dropped: cut.dropped, cut: cut.valid)
            }
        }
    }

    // MARK: Command output

    public static func json(_ values: [WindowValue]) -> [String: Any] {
        ["schema": "quotapilot.value/1", "lookbackDays": lookbackDays, "basis": "api-list-price",
         "pricesChecked": ModelPrices.reviewed, "pricesChanged": ModelPrices.changed,
         "windows": values.map { v -> [String: Any] in
             var row: [String: Any] = ["window": v.windowID, "provider": v.provider, "enoughData": v.enoughData, "segments": v.segments,
                                       "observedPercent": v.observedPercent, "skippedSegments": v.skippedSegments, "unpricedSegments": v.unpricedSegments,
                                       "unpricedShare": v.unpricedShare, "tooLow": v.mostlyUnpriced, "estimated": v.estimated]
             if let low = v.lowUSD, let high = v.highUSD { row["lowUSD"] = low; row["highUSD"] = high }
             if let median = v.medianUSD { row["medianUSD"] = median }
             return row
         }]
    }

    public static func text(_ values: [WindowValue]) -> String {
        if values.isEmpty { return "No plan-wide Claude or Codex readings in the last \(Int(lookbackDays)) days. Keep the app running (or `quotapilot history on`) and try again.\n" }
        var lines = ["What 100% of each window was worth at API list prices (last \(Int(lookbackDays)) days)", ""]
        for v in values {
            var line = v.windowID + ": "
            if let low = v.lowUSD, let high = v.highUSD {
                line += v.medianUSD.map { String(format: "$%.2f, middle half $%.2f to $%.2f", $0, low, high) } ?? String(format: "$%.2f to $%.2f (too varied for one figure)", low, high)
                line += String(format: " (%d segments, %.0f points observed)", v.segments, v.observedPercent)
            } else {
                line += String(format: "not enough data (%d segments, %.0f points; needs %d and %.0f)", v.segments, v.observedPercent, minimumSegments, minimumPercent)
            }
            if v.estimated { line += " [estimated readings]" }
            if v.mostlyUnpriced { line += String(format: " [too low: %.0f%% of tokens have no price]", v.unpricedShare * 100) }
            if v.skippedSegments > 0 { line += " [\(v.skippedSegments) segments without local tokens left out]" }
            if v.unpricedSegments > 0 { line += " [\(v.unpricedSegments) segments of unpriced models left out]" }
            lines.append(line)
        }
        lines += ["", "API list-price equivalent, not money paid or charged. Use on other devices or on the web makes these figures too low, and the mix of models changes them."]
        return lines.joined(separator: "\n") + "\n"
    }
}
