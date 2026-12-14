import Foundation

// `quotapilot budget`, the `budget` block of `status --json` and the calibration line of `quotapilot doctor` (docs/PLAN-model-budget.md,
// milestone B2). The text and the JSON are built here, not in the executable, so every platform prints the same and the output is tested.
// Everything is an estimate from this computer's own logs and OpenAI's public rate card; none of it reaches routing. Schema: docs/usage-history.md.

public enum BudgetSchema {
    public static let report = "quotapilot.budget/1"
}

/// What a budget report may say about the account behind it.
public enum BudgetScope {
    /// `quotapilot budget`: the recorded history as it is, whichever account recorded it (labelled historical).
    case history
    /// `status --json`: the budget must belong to the live Codex account. The value is the account id as the transport reports it
    /// (hashed again with the history salt, like the history does); nil when the poll did not name an account.
    case live(String?)
}

/// What one poll of the live account says about a Codex window; a cached budget is reused only while it still agrees (`BudgetReport.liveAgrees`).
public struct LiveWindowReading: Equatable {
    public let id: String
    public let usedPercent: Double?
    public let resetsAt: Double?
    public let limitReached: Bool
    public init(id: String, usedPercent: Double?, resetsAt: Double?, limitReached: Bool) {
        self.id = id; self.usedPercent = usedPercent; self.resetsAt = resetsAt; self.limitReached = limitReached
    }
    /// The two budget windows among `items`.
    public static func from(_ items: [WindowItem]) -> [LiveWindowReading] {
        items.filter { ModelBudget.windowIDs.contains($0.id) }.map {
            LiveWindowReading(id: $0.id, usedPercent: $0.window.validUsedPercent, resetsAt: $0.window.resetsAt, limitReached: $0.limitReached)
        }
    }
}

/// A number, string or flag that may be null in the report: the key must still be there (a missing key is a decode failure).
public struct BudgetNull<T: Codable>: Codable {
    public var value: T?
    public init(_ value: T?) { self.value = value }
    public init(from decoder: Decoder) throws { let c = try decoder.singleValueContainer(); value = c.decodeNil() ? nil : try c.decode(T.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); if let value { try c.encode(value) } else { try c.encodeNil() } }
}

/// The `quotapilot.budget/1` report as a type: every key the serializer writes must be present with its type (a key that may be null is a
/// `BudgetNull`). The status cache is read back with a strict `JSONDecoder` decode into this type, so a damaged or hand-made entry that lacks
/// a field or has the wrong type is a miss, and a hit is served from the decoded value (what the type does not know is dropped). The macOS
/// panel reads the same type. Keep it in step with `jsonObject` and `windowJSON`: `testCachedBlockTypeMatchesTheEmittedReport` fails when
/// they drift apart.
public struct BudgetBlock: Codable {
    public struct RateCard: Codable {
        public var source: String, title: String, readAt: String, use: String
    }
    public struct Calibration: Codable {
        public var state: String
        public var samples: Int
        public var samplesNeeded: Int
        public var totalDeltaPercent: BudgetNull<Double>
        public var minTotalDeltaPercent: Double
        public var percentPer1000Credits: BudgetNull<Double>
        public var spread: BudgetNull<Double>
        public var rough: Bool
        public var assumedSamples: Int
        public var fastSamples: Int
        public var calibratedAt: BudgetNull<Double>
        public var ageSeconds: BudgetNull<Double>
        public var lookbackDays: Double
    }
    public struct Share: Codable {
        public var model: String
        public var displayName: BudgetNull<String>
        public var calls: Int
        public var tokens: BudgetNull<Double>
        public var credits: BudgetNull<Double>
        public var percent: BudgetNull<Double>
        public var assumedRate: Bool
        public var fast: Bool
    }
    public struct Outlook: Codable {
        public var model: String
        public var displayName: BudgetNull<String>
        public var turnsLeft: Int
        public var tokensLeft: BudgetNull<Double>
        public var medianCreditsPerCall: BudgetNull<Double>
        public var sampleCalls: Int
        public var assumedRate: Bool
        public var fast: Bool
    }
    public struct Window: Codable {
        public var id: String
        public var window: String
        public var estimate: Bool
        public var usedPercent: Double
        public var remainingPercent: Double
        public var resetsAt: Double
        public var observedAt: Double
        public var readingAgeSeconds: BudgetNull<Double>
        public var partialAccountWindow: Bool
        /// The backend reported the limit as reached: no credits or turns are left whatever `usedPercent` says (`remainingPercent` is 0).
        public var limitReached: Bool
        public var calibration: Calibration
        public var converted: Bool
        public var weighting: String
        public var scaledToUsed: Bool
        public var explainedPercent: BudgetNull<Double>
        public var notFromThisComputerPercent: BudgetNull<Double>
        public var remainingCredits: BudgetNull<Double>
        public var unratedTokens: BudgetNull<Double>
        public var byModel: [Share]
        public var outlook: [Outlook]
        public var notes: [String]
    }
    public struct Recording: Codable { public var enabled: Bool }
    public var schema: String
    public var generatedAt: Double
    public var estimate: Bool
    public var scope: String
    public var account: String
    public var unavailable: BudgetNull<String>
    public var rateCard: RateCard
    public var newestTokenAt: BudgetNull<Double>
    public var windows: [Window]
    public var recording: Recording
}

extension BudgetBlock {
    /// The semantic invariants of `quotapilot.budget/1` for a LIVE consumer (the status cache, the macOS panel and the tray parse the same way;
    /// `desktop/QuotaPilotTray/Core/Budget.cs` mirrors this list and both are tested with `Tests/Fixtures/budget-semantic.json`). nil when the
    /// block is acceptable, else a short code. Structure (keys and types) is checked by decoding; time against `now` is the caller's.
    ///
    /// 1. schema `quotapilot.budget/1`, `estimate`, `scope == currentAccount`, `account == match`, `unavailable` null, finite `generatedAt`.
    /// 2. every window: `codex:primary` is `5h`, `codex:secondary` is `weekly`; `estimate`; used and remaining percent in 0...100 and finite;
    ///    `observedAt` and `resetsAt` finite, positive, and `resetsAt > observedAt`; remaining is 0 when the limit is reached, else 100 - used.
    /// 3. a window with `converted`: calibration `ready` with at least `samplesNeeded` samples and `minTotalDeltaPercent` of use, a finite
    ///    positive `percentPer1000Credits`, finite non-negative `remainingCredits` (0 when the limit is reached, and then no outlook),
    ///    finite non-negative explained and unexplained percent that add up to the used percent, per-model percents in 0...100.
    /// 4. a window without `converted` carries no conversion: no remaining credits, explained or unexplained percent, outlook or model percent.
    /// A model id that may appear in the block (QP-A-4): `unknown`, `other` or a public model id, with no display name or exactly its own.
    static func publicModel(_ id: String, _ display: String?) -> Bool {
        ModelIdentity.isPublicOrPlaceholder(id) && display == ModelIdentity.publicDisplay(id)
    }

    public func semanticProblem() -> String? {
        guard schema == BudgetSchema.report else { return "schema" }
        guard estimate else { return "estimate" }
        guard scope == "currentAccount" else { return "scope" }
        guard account == "match" else { return "account" }
        guard unavailable.value == nil else { return "unavailable" }
        guard generatedAt.isFinite else { return "generatedAt" }
        let kinds = ["codex:primary": "5h", "codex:secondary": "weekly"]
        for w in windows {
            guard w.estimate, kinds[w.id] == w.window else { return "window" }
            guard w.usedPercent.isFinite, w.remainingPercent.isFinite, (0...100).contains(w.usedPercent), (0...100).contains(w.remainingPercent) else { return "percent" }
            guard w.observedAt.isFinite, w.resetsAt.isFinite, w.observedAt > 0, w.resetsAt > w.observedAt else { return "timestamps" }
            if w.limitReached { guard w.remainingPercent == 0 else { return "remaining" } }
            else { guard abs(w.remainingPercent - (100 - w.usedPercent)) <= 0.02 else { return "remaining" } }
            let c = w.calibration
            if w.converted {
                guard c.state == "ready", c.samples >= c.samplesNeeded, c.samples >= BudgetCalibration.minIntervals,
                      let total = c.totalDeltaPercent.value, total.isFinite, total >= c.minTotalDeltaPercent, total >= BudgetCalibration.minTotalDelta,
                      let rate = c.percentPer1000Credits.value, rate.isFinite, rate > 0 else { return "calibration" }
                guard let credits = w.remainingCredits.value, credits.isFinite, credits >= 0 else { return "remainingCredits" }
                // The credits left follow from the percent left and the learned rate (tolerance covers the rounding of both).
                let expectedCredits = w.remainingPercent / rate * 1000
                guard abs(credits - expectedCredits) <= max(0.5, 0.03 * expectedCredits) else { return "remainingCredits" }
                if w.limitReached { guard credits == 0, w.outlook.isEmpty else { return "limitReached" } }
                guard let explained = w.explainedPercent.value, let unexplained = w.notFromThisComputerPercent.value, explained.isFinite, unexplained.isFinite,
                      explained >= 0, unexplained >= 0, abs(explained + unexplained - w.usedPercent) <= 0.1 else { return "split" }
                for share in w.byModel { guard Self.publicModel(share.model, share.displayName.value) else { return "model" }; if let p = share.percent.value { guard p.isFinite, (0...100).contains(p) else { return "share" } } }
                for item in w.outlook {
                    guard item.turnsLeft >= 0, Self.publicModel(item.model, item.displayName.value) else { return "outlook" }
                    if let tokens = item.tokensLeft.value { guard tokens.isFinite, tokens >= 0 else { return "outlook" } }
                }
            } else {
                for share in w.byModel { guard Self.publicModel(share.model, share.displayName.value) else { return "model" } }
                guard w.remainingCredits.value == nil, w.explainedPercent.value == nil, w.notFromThisComputerPercent.value == nil, w.outlook.isEmpty,
                      w.byModel.allSatisfy({ $0.percent.value == nil }) else { return "conversion" }
            }
        }
        return nil
    }
}

public enum BudgetReport {
    /// Readings older than this are called out: the split covers use up to the reading only.
    static let staleReading: Double = 3600
    /// A calibration whose newest clean sample is older than this is called out.
    static let staleCalibration: Double = 48 * 3600
    /// Recorded use newer than the calibration's newest clean sample by more than this is called out, whatever the calibration's age.
    static let newerTokens: Double = 3600
    /// Recorded Codex tokens that end more than this long before the reading leave a hole in the split (same limit as `quotapilot doctor`).
    static let tokenLag: Double = 6 * 3600

    /// How much history `analyze` looks at (the calibration lookback plus the sample gap before it).
    public static func loadHistory(_ files: UsageHistoryFiles, now: Double) -> [HistoryRecord] {
        UsageHistoryStore.load(files, since: now - BudgetCalibration.lookbackDays * 86400 - AttributionOptions().maxGap)
    }

    // MARK: Numbers

    /// Rounds to `places` (a power of ten factor). A value too large to scale keeps its own value instead of overflowing.
    static func round(_ x: Double, _ places: Double = 100) -> Double {
        let scaled = x * places
        return scaled.isFinite ? scaled.rounded() / places : x
    }
    /// Keeps `digits` significant digits, so a positive amount never rounds to zero.
    static func significant(_ x: Double, _ digits: Int = 6) -> Double {
        guard x.isFinite, x != 0 else { return x }
        let scale = pow(10, Double(digits - 1) - floor(log10(abs(x))))
        let scaled = x * scale
        return scale.isFinite && scaled.isFinite ? scaled.rounded() / scale : x
    }
    /// A JSON number, or null for NaN and infinity (which JSON cannot carry).
    private static func number(_ x: Double?, _ places: Double = 100) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        return round(x, places)
    }
    private static func precise(_ x: Double?) -> Any {
        guard let x, x.isFinite else { return NSNull() }
        return significant(x)
    }
    private static func whole(_ x: Double) -> Any { x.isFinite ? x.rounded() : NSNull() }

    // MARK: Notes

    private static func names(_ models: [(model: String, name: String?)]) -> String {
        Set(models.map { $0.name ?? $0.model }).sorted().joined(separator: ", ")
    }

    /// Short codes with their sentence, in the order they are shown. Both the text and the JSON carry them.
    static func notes(_ window: ModelBudget.WindowAnalysis, newestTokenAt: Double?, now: Double) -> [(code: String, text: String)] {
        guard let b = window.budget else { return [] }
        var list: [(String, String)] = []
        if b.limitReached { list.append(("limitReached", "The limit is reached: nothing is left in this window until it resets, whatever the used percent says.")) }
        if let c = b.calibration, c.usableRate != nil {
            if c.rough, let spread = c.spread, let rate = c.percentPer1000Credits {
                list.append(("roughCalibration", String(format: "The samples disagree a lot (typical deviation %.0f on %.0f percent per 1,000 credits): treat the figures as rough.", spread, rate)))
            }
            let assumed = b.byModel.filter(\.assumedRate).map { ($0.model, $0.displayName) } + b.outlook.filter(\.assumedRate).map { ($0.model, $0.displayName) }
            if !assumed.isEmpty || c.assumedIntervals > 0 {
                list.append(("assumedRate", "Assumed rate: " + (assumed.isEmpty ? "some samples" : names(assumed))
                             + " has no row of its own on the rate card, so the newest model of its family is used."))
            }
            if b.byModel.contains(where: \.fast) || b.outlook.contains(where: \.fast) || c.fastIntervals > 0 {
                list.append(("fastTier", "Fast service tier is counted at \(Int(BudgetRates.fastMultiplier))x Standard (the rate card says usually 2x); projections that include fast calls mix the tiers."))
            }
            if b.scaledToUsed {
                list.append(("scaledToUsed", "The model shares were scaled down to fit the used percent (the learned rate is higher than recent use suggests)."))
            }
            if b.unratedTokens > 0 {
                list.append(("unratedModels", "\(compact(b.unratedTokens)) tokens of models without a rate are not in the split."))
            }
            if let at = c.calibratedAt {
                if now - at > staleCalibration {
                    list.append(("staleCalibration", "The newest clean sample behind the calibration is \(ago(now - at)) old."))
                }
                if let newest = newestTokenAt, newest - at > newerTokens {
                    list.append(("calibrationBehindTokens", "Recorded use is \(ago(newest - at)) newer than the newest clean sample: it has not produced one yet (growth the local logs cannot explain, or none), so the calibration does not include it."))
                }
            }
        }
        if b.partialAccountWindow {
            list.append(("partialAccountWindow", "Part of this window was under another account (or an unknown one); use before the switch is not counted here."))
        }
        if b.readingAgeSeconds > staleReading {
            list.append(("staleReading", "The reading is \(ago(b.readingAgeSeconds)) old; use since then is not included (`quotapilot record` refreshes it)."))
        }
        if newestTokenAt == nil || window.observedAt - (newestTokenAt ?? 0) > tokenLag {
            list.append(("tokenHistoryBehind", newestTokenAt.map { "Recorded Codex token use ends \(ago(window.observedAt - $0)) before the reading, so the split may miss recent use (see `quotapilot doctor`)." }
                         ?? "No Codex token use is recorded, so nothing is split by model (see `quotapilot doctor`)."))
        }
        return list
    }

    // MARK: JSON

    static func calibrationJSON(_ c: BudgetCalibration?, now: Double) -> [String: Any] {
        guard let c else {
            return ["state": BudgetCalibration.State.notEnoughData.rawValue, "samples": 0, "samplesNeeded": BudgetCalibration.minIntervals,
                    "totalDeltaPercent": 0, "minTotalDeltaPercent": BudgetCalibration.minTotalDelta, "percentPer1000Credits": NSNull(), "spread": NSNull(),
                    "rough": false, "assumedSamples": 0, "fastSamples": 0, "calibratedAt": NSNull(), "ageSeconds": NSNull(),
                    "lookbackDays": BudgetCalibration.lookbackDays]
        }
        return ["state": c.state.rawValue, "samples": c.intervals, "samplesNeeded": BudgetCalibration.minIntervals,
                "totalDeltaPercent": number(c.totalDeltaPercent), "minTotalDeltaPercent": BudgetCalibration.minTotalDelta,
                "percentPer1000Credits": precise(c.percentPer1000Credits), "spread": precise(c.spread), "rough": c.rough,
                "assumedSamples": c.assumedIntervals, "fastSamples": c.fastIntervals,
                "calibratedAt": number(c.calibratedAt, 1), "ageSeconds": c.calibratedAt.map { number(max(0, now - $0), 1) } ?? NSNull(),
                "lookbackDays": BudgetCalibration.lookbackDays]
    }

    static func windowJSON(_ window: ModelBudget.WindowAnalysis, newestTokenAt: Double?, now: Double) -> [String: Any]? {
        guard let b = window.budget else { return nil }
        let converted = b.calibration?.usableRate != nil && b.remainingCredits != nil && !b.limitReached   // nothing is left to convert once the limit is reached
        var object: [String: Any] = [
            "id": b.windowID, "window": b.window.rawValue, "estimate": true,
            "usedPercent": number(b.usedPercent), "remainingPercent": number(b.remainingPercent),
            "resetsAt": number(b.resetsAt, 1), "observedAt": number(b.observedAt, 1), "readingAgeSeconds": number(b.readingAgeSeconds, 10),
            "partialAccountWindow": b.partialAccountWindow, "limitReached": b.limitReached,
            "calibration": calibrationJSON(b.calibration ?? window.calibration, now: now),
            // Conversion fields below are null or empty unless `converted` is true.
            "converted": converted, "weighting": "rateCard", "scaledToUsed": b.scaledToUsed,
            "explainedPercent": number(b.explainedPercent), "notFromThisComputerPercent": number(b.unexplainedPercent),
            "remainingCredits": precise(b.remainingCredits), "unratedTokens": whole(b.unratedTokens),
            "byModel": b.byModel.map { share -> [String: Any] in
                ["model": share.model, "displayName": share.displayName ?? NSNull(), "calls": share.calls, "tokens": whole(share.tokens), "credits": precise(share.credits),
                 "percent": converted ? number(share.percent) : NSNull(), "assumedRate": share.assumedRate, "fast": share.fast]
            },
            "outlook": b.outlook.map { item -> [String: Any] in
                ["model": item.model, "displayName": item.displayName ?? NSNull(), "turnsLeft": item.turnsLeft, "tokensLeft": whole(item.tokensLeft),
                 "medianCreditsPerCall": precise(item.medianCreditsPerCall), "sampleCalls": item.sampleCalls, "assumedRate": item.assumedRate, "fast": item.fast]
            },
            "notes": notes(window, newestTokenAt: newestTokenAt, now: now).map(\.code)
        ]
        // The calibration of an unusable (not ready) window is still reported, but never a conversion.
        if !converted { object["explainedPercent"] = NSNull(); object["notFromThisComputerPercent"] = NSNull(); object["remainingCredits"] = NSNull(); object["outlook"] = [] as [Any] }
        return object
    }

    /// How the report relates to an account: where it came from, whether the account was checked, and why it is empty if it is.
    struct Check {
        var scope = "history", account = "notChecked"
        var unavailable: String?
    }

    /// The `quotapilot.budget/1` object. `windows` lists `codex:primary` (5h) and `codex:secondary` (weekly) where a current reading exists.
    /// A number that cannot be written as JSON becomes null; if the object still cannot be encoded the result is an empty `unavailable` report,
    /// never a failure (the status JSON must survive a bad budget).
    static func jsonObject(_ analysis: ModelBudget.Analysis, now: Double, only: BudgetWindowKind? = nil,
                           check: Check = Check(), recording: Bool? = nil) -> [String: Any] {
        let shown = analysis.windows.filter { only == nil || $0.window == only }
        var object: [String: Any] = [
            "schema": BudgetSchema.report, "generatedAt": now, "estimate": true, "scope": check.scope, "account": check.account,
            "unavailable": check.unavailable ?? NSNull(),
            "rateCard": ["source": BudgetRates.sourceURL, "title": BudgetRates.sourceTitle, "readAt": BudgetRates.readDate,
                         "use": "credit ratios between models only; the size of the allowance is learned per account"] as [String: Any],
            "newestTokenAt": number(analysis.newestTokenAt, 1),
            "windows": shown.compactMap { windowJSON($0, newestTokenAt: analysis.newestTokenAt, now: now) }]
        if let recording { object["recording"] = ["enabled": recording] as [String: Any] }
        if !JSONSerialization.isValidJSONObject(object) {
            object["windows"] = [] as [Any]; object["newestTokenAt"] = NSNull(); object["unavailable"] = "notEncodable"
            if !JSONSerialization.isValidJSONObject(object) { return ["schema": BudgetSchema.report, "estimate": true, "unavailable": "notEncodable", "windows": [] as [Any]] }
        }
        return object
    }

    /// How long a computed status block is reused. The tray polls `status --json` about once a minute and every poll adds a record to the
    /// history, so a size-and-time key would never hit; reading and attributing the history costs 0.1 s on a typical file and 0.8 s near
    /// the 24 MiB ceiling (release build, docs/HANDOFF-model-budget.md), so the block is computed at most once per this many seconds.
    static let cacheSeconds: Double = 120
    /// 2: windows carry `limitReached` (0.10.0); a version 1 entry is a miss.
    static let cacheVersion = 2
    /// JSON text does not give a Double back bit for bit on every platform (the last digit can differ on Linux), so two instants closer than
    /// this are the same instant when the cache compares them.
    static let cacheClockSlack: Double = 0.001
    /// A cache file larger than this is not read (a real entry is a few KiB).
    static let cacheMaxBytes = 1 << 20

    static func cacheFile(_ files: UsageHistoryFiles) -> URL { files.directory.appendingPathComponent("budget-status-cache.json") }
    static func cacheLock(_ files: UsageHistoryFiles) -> URL { files.directory.appendingPathComponent("budget-status-cache.lock") }

    /// The block as the cache type reads it back (see `BudgetBlock`), plus what only this program may have written: the live-account scope
    /// with a matching account and no `unavailable`, supported windows only (`codex:primary` is the 5-hour one, `codex:secondary` the weekly
    /// one), the shared semantic invariants (`semanticProblem`), and only windows that have not reached their reset time. Nil for anything else.
    static func checkedBlock(_ block: [String: Any], now: Double) -> BudgetBlock? {
        guard JSONSerialization.isValidJSONObject(block), let data = try? JSONSerialization.data(withJSONObject: block),
              let value = try? JSONDecoder().decode(BudgetBlock.self, from: data),
              value.semanticProblem() == nil, value.windows.allSatisfy({ $0.resetsAt > now }) else { return nil }
        return value
    }

    static func checkedStatusBlock(_ block: [String: Any], now: Double) -> [String: Any]? {
        guard let value = checkedBlock(block, now: now), let encoded = try? JSONEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else { return nil }
        return object
    }

    static func validStatusBlock(_ block: [String: Any], now: Double) -> Bool { checkedStatusBlock(block, now: now) != nil }

    /// The cache file's content when it is an ordinary, small file of this user that nobody else can write (a symbolic link, another kind of
    /// entry, a big file, another owner's file or one with group or world access is not read).
    static func readCacheFile(_ url: URL) -> Data? {
        #if !os(Windows)
        // One handle for the checks and the read: opened without following a link (and without blocking on a pipe), then described by the
        // handle itself, so the entry cannot be swapped between the check and the read.
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
              info.st_size >= 0, Int(info.st_size) <= cacheMaxBytes else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= cacheMaxBytes {
            let n = read(fd, &buffer, buffer.count)
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { break }
            data.append(buffer, count: n)
        }
        return data.count <= cacheMaxBytes ? data : nil
        #else
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path), attributes[.type] as? FileAttributeType == .typeRegular,
              ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= cacheMaxBytes else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: cacheMaxBytes + 1), data.count <= cacheMaxBytes else { return nil }
        return data
        #endif
    }

    private static func cached(_ files: UsageHistoryFiles, key: String, now: Double, live: [LiveWindowReading]) -> [String: Any]? {
        guard let data = readCacheFile(cacheFile(files)),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["v"] as? Int == cacheVersion, object["key"] as? String == key, let at = object["at"] as? Double,
              at <= now + cacheClockSlack, now - at < cacheSeconds, let stored = object["block"] as? [String: Any], var block = checkedStatusBlock(stored, now: now),
              liveAgrees(block, live) else { return nil }
        // Whether recording is on is read again: it is not part of what was computed.
        block["recording"] = ["enabled": files.isEnabled()] as [String: Any]
        return block
    }

    /// Whether a window is out of quota: the explicit flag or a used share of 100 or more. Compared the same way on both sides.
    private static func effectivelyReached(flag: Bool, used: Double?) -> Bool { flag || (used ?? 0) >= 100 }

    /// A cached block still describes the poll that asks for it: it has every budget window the poll read, and none of them has since reached
    /// its limit (or left it, the explicit flag and a used share of 100 counting as the same thing on both sides), been reset early or rolled
    /// over to a new cycle. Windows of the block that the poll did not read are not compared.
    static func liveAgrees(_ block: [String: Any], _ live: [LiveWindowReading]) -> Bool {
        guard !live.isEmpty, let windows = block["windows"] as? [[String: Any]] else { return true }
        for reading in live where BudgetPanel.windowIDs.contains(reading.id) {
            // A live window the block lacks (it was stripped, or the history lags the poll): compute again.
            guard let window = windows.first(where: { $0["id"] as? String == reading.id }) else { return false }
            let liveReached = effectivelyReached(flag: reading.limitReached, used: reading.usedPercent)
            if liveReached != effectivelyReached(flag: window["limitReached"] as? Bool ?? false, used: window["usedPercent"] as? Double) { return false }
            if let reset = reading.resetsAt, !sameReset(reset, window["resetsAt"] as? Double) { return false }
        }
        return true
    }

    /// Brings a block computed from the recorded history in line with the poll's own readings (`live`): a window the poll says has reached its
    /// limit (or run out) shows nothing left and no conversion; a window the history says is reached but the poll says is not, or that the poll
    /// says belongs to another cycle, is left out rather than shown from the stale record.
    static func reconcile(_ block: [String: Any], live: [LiveWindowReading]) -> [String: Any] {
        guard !live.isEmpty, var windows = block["windows"] as? [[String: Any]] else { return block }
        windows = windows.compactMap { window -> [String: Any]? in
            guard let id = window["id"] as? String, let reading = live.first(where: { $0.id == id }) else { return window }
            let recordedReached = window["limitReached"] as? Bool ?? false
            let liveReached = reading.limitReached || (reading.usedPercent ?? 0) >= 100
            if let reset = reading.resetsAt, !sameReset(reset, window["resetsAt"] as? Double) { return nil }
            if recordedReached && !liveReached { return nil }
            guard liveReached else { return window }
            var w = window
            w["limitReached"] = true; w["remainingPercent"] = 0.0; w["converted"] = false
            w["explainedPercent"] = NSNull(); w["notFromThisComputerPercent"] = NSNull(); w["remainingCredits"] = NSNull(); w["outlook"] = [] as [Any]
            w["byModel"] = ((w["byModel"] as? [[String: Any]]) ?? []).map { var share = $0; share["percent"] = NSNull(); return share }
            return w
        }
        var result = block
        result["windows"] = windows
        return result
    }

    /// Writes the cache entry. The comparison with an entry that is already there and the publication happen under one cross-process lock, so
    /// an older computation can never replace a newer one that finished while it was waiting; the file is created exclusively with mode 0600
    /// through a retained handle and put in place with `Portable.atomicReplace` (a rename on POSIX, `MoveFileExW` on Windows, which refuses a
    /// plain rename over an existing file). Any failure leaves no cache. `beforePublish` is a test seam inside the lock.
    static func store(_ block: [String: Any], files: UsageHistoryFiles, key: String, now: Double, beforePublish: (() -> Void)? = nil) {
        let object: [String: Any] = ["v": cacheVersion, "key": key, "at": now, "block": block]
        guard JSONSerialization.isValidJSONObject(object), let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? FileManager.default.createDirectory(at: files.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        _ = HistoryLock.with(cacheLock(files), timeout: 5, legacyDirectory: false) {
            if let old = readCacheFile(cacheFile(files)), let existing = (try? JSONSerialization.jsonObject(with: old)) as? [String: Any],
               existing["key"] as? String == key, let at = existing["at"] as? Double, at > now + cacheClockSlack { return }
            beforePublish?()
            _ = Portable.writePrivate(data, to: cacheFile(files))
        }
    }

    /// The `budget` block of `status --json`: the same object as `quotapilot budget --json`, read from the recorded history (no network).
    /// It must belong to the live Codex account. The live identity is resolved once (the history salt is read once): the analysis is made for
    /// that account only (other accounts' windows, calibrations and tokens are left out), and an identity that cannot be established gives an
    /// empty `unavailable` report that neither reads nor writes the cache. A block computed less than `cacheSeconds` ago for the same salted
    /// account is reused (`generatedAt` is when it was computed) unless a window in it has expired or `live` (the poll's own readings) says a
    /// window has reached its limit, reset or run out since; `scope: .history` is never cached.
    public static func statusBlock(files: UsageHistoryFiles, now: Double = Date().timeIntervalSince1970, scope: BudgetScope = .history, useCache: Bool = true,
                                   live: [LiveWindowReading] = []) -> [String: Any] {
        statusBlock(files: files, now: now, scope: scope, useCache: useCache, live: live, salt: { files.salt() })
    }

    static func statusBlock(files: UsageHistoryFiles, now: Double, scope: BudgetScope, useCache: Bool, live: [LiveWindowReading] = [],
                            beforeStore: (() -> Void)? = nil, salt: () -> String?) -> [String: Any] {
        let recording = files.isEnabled()
        var expected: String?
        if case .live(let account) = scope {
            if let account = CodexAccountTimeline.clean(account), let value = salt() { expected = HistoryKeys.account(account, salt: value) }
            guard expected != nil else {
                return report(ModelBudget.Analysis(), now: now, scope: scope, expected: nil, recording: recording)
            }
        }
        let key = expected.map { "live:" + $0 }
        if useCache, let key, let block = cached(files, key: key, now: now, live: live) { return dropVanished(block, live: live) }
        let history = loadHistory(files, now: now)
        let analysis = expected.map { ModelBudget.analyze(history: history, now: now, account: .account($0)) } ?? ModelBudget.analyze(history: history, now: now)
        // The recorded history can lag the poll (a failed recording, a new cycle): the live readings decide availability.
        let computed = report(analysis, now: now, scope: scope, expected: expected, recording: recording)
        let block = reconcile(computed, live: live)
        // A result that reconciliation had to strip (the history lags the poll) is only good for this call: it is never cached.
        let stripped = (block["windows"] as? [[String: Any]])?.count != (computed["windows"] as? [[String: Any]])?.count
        if useCache, let key, !stripped, liveAgrees(block, live), validStatusBlock(block, now: now) { store(block, files: files, key: key, now: now, beforePublish: beforeStore) }
        return dropVanished(block, live: live)
    }

    /// A poll that read budget windows is authoritative about which exist now: a window it did not read, or read without a reset time, is dropped
    /// from the block (the cache or the history can still carry it). Without a poll (`live` empty) nothing is dropped.
    static func dropVanished(_ block: [String: Any], live: [LiveWindowReading]) -> [String: Any] {
        guard !live.isEmpty, var windows = block["windows"] as? [[String: Any]] else { return block }
        windows = windows.filter { isLive(id: $0["id"] as? String ?? "", resetsAt: $0["resetsAt"] as? Double, in: live) }
        var result = block
        result["windows"] = windows
        return result
    }

    /// `expected` is the live account's salted hash (for `.live`), already resolved by the caller. The analysis was made for that account, so
    /// every window in it belongs to it: `match` when it has windows or the history holds nobody else's, `mismatch` (and `accountChanged`)
    /// when the history holds only other accounts' windows. For `.history` the analysis is the latest recorded account's, or nobody's when the
    /// newest reading names no (or two) accounts (`accountUnknown`).
    static func report(_ analysis: ModelBudget.Analysis, now: Double, only: BudgetWindowKind? = nil,
                       scope: BudgetScope, expected: String? = nil, recording: Bool?) -> [String: Any] {
        var check = Check()
        switch scope {
        case .live:
            check.scope = "currentAccount"
            if expected != nil {
                if !analysis.windows.isEmpty || !analysis.otherAccountsSeen { check.account = "match" }
                else { check.account = "mismatch"; check.unavailable = "accountChanged" }
            } else { check.account = "unknown"; check.unavailable = "noLiveAccount" }
        case .history:
            if analysis.account != nil { check.account = "latestRecorded" }
            else if analysis.otherAccountsSeen { check.account = "unknown"; check.unavailable = "accountUnknown" }
        }
        return jsonObject(analysis, now: now, only: only, check: check, recording: recording)
    }

    // MARK: Text

    static func compact(_ n: Double) -> String {
        guard n.isFinite else { return "?" }
        return n >= 1e9 ? String(format: "%.1fB", n / 1e9) : n >= 1e6 ? String(format: "%.1fM", n / 1e6) : n >= 1e3 ? String(format: "%.1fK", n / 1e3) : String(format: "%.0f", n)
    }
    /// Credits with enough digits that a positive amount never reads as zero: `39`, `4.2`, `0.51`, `0.0004`, `1.2K`.
    static func creditsText(_ n: Double) -> String {
        guard n.isFinite else { return "?" }
        if n == 0 { return "0" }
        if n >= 1000 { return compact(n) }
        if n >= 10 { return String(format: "%.0f", n) }
        if n >= 1 { return String(format: "%.1f", n) }
        if n >= 0.01 { return String(format: "%.2f", n) }
        return String(format: "%.3g", n)
    }
    static func ago(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? min(seconds, 1e9) : 0))
        if s >= 86400 { return "\(s / 86400)d \(s % 86400 / 3600)h" }
        if s >= 3600 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(max(1, s / 60))m"
    }
    private static func pct(_ x: Double) -> String { String(format: "%.1f%%", x) }
    private static func windowName(_ kind: BudgetWindowKind) -> String { kind == .fiveHour ? "5h" : "weekly" }

    static func text(_ analysis: ModelBudget.Analysis, now: Double, only: BudgetWindowKind? = nil,
                     recording: Bool = true) -> String {
        var lines = ["Codex budget by model · ESTIMATES from this computer's logs and OpenAI's rate card, not provider readings · from the recorded history, latest recorded account only"]
        let shown = analysis.windows.filter { ($0.budget != nil) && (only == nil || $0.window == only) }
        if shown.isEmpty && analysis.account == nil && analysis.otherAccountsSeen {
            lines.append("")
            lines.append("The newest recorded Codex reading names no single account, so no budget is shown (run `quotapilot record` while signed in to Codex).")
        } else if shown.isEmpty {
            lines.append("")
            lines.append("No current Codex " + (only.map { windowName($0) + " " } ?? "") + "window reading in the usage history yet. "
                         + (recording ? "Sign in to Codex and run `quotapilot record` (or `quotapilot status`)."
                            : "Usage history recording is off (`quotapilot history on`, and unset QUOTAPILOT_HISTORY if it is 0), so nothing new is recorded."))
        }
        for window in shown {
            guard let b = window.budget else { continue }
            lines.append("")
            lines.append("Codex \(windowName(b.window)) window")
            lines.append("  Used \(pct(b.usedPercent)) · remaining \(pct(b.remainingPercent)) · resets in \(ago(b.resetsAt - now)) · reading \(ago(b.readingAgeSeconds)) old")
            let c = b.calibration ?? window.calibration
            if let c, let rate = c.usableRate, let credits = b.remainingCredits {
                lines.append("  Calibration: \(c.intervals) samples · about " + String(format: "%.1f", rate) + " percent per 1,000 credits"
                             + (c.spread.map { String(format: " (spread ±%.1f", $0) + (c.rough ? ", rough)" : ")") } ?? "")
                             + (c.calibratedAt.map { " · newest sample \(ago(now - $0)) old" } ?? ""))
                lines.append("  Used by model (estimate):")
                let label = "unexplained by local logs"
                func name(_ model: String, _ display: String?) -> String { display ?? (model == "other" ? "Other model" : model == "unknown" ? "Unknown model" : model) }
                let width = max(8, (b.byModel.map { name($0.model, $0.displayName).count } + [label.count]).max() ?? 8)
                for share in b.byModel {
                    guard let percent = share.percent else { continue }
                    lines.append("    " + name(share.model, share.displayName).padding(toLength: width, withPad: " ", startingAt: 0) + String(format: " %7.1f pts", percent)
                                 + (share.credits.map { "  " + creditsText($0) + " credits" } ?? "") + "  \(share.calls) calls"
                                 + (share.assumedRate ? "  [assumed rate]" : "") + (share.fast ? "  [fast tier]" : ""))
                }
                if let rest = b.unexplainedPercent {
                    lines.append("    " + label.padding(toLength: width, withPad: " ", startingAt: 0) + String(format: " %7.1f pts", rest)
                                 + "  (other devices or the web, tokens the logs do not show, unrated models, or calibration error)")
                }
                if b.limitReached {
                    lines.append("  Left: the limit is reached, so nothing is left in this window until it resets (0 credits), whatever the used percent says.")
                } else {
                    lines.append("  Left: \(pct(b.remainingPercent)) ≈ \(creditsText(credits)) credits (this window alone; the other window must have room too)")
                }
                if b.outlook.isEmpty && !b.limitReached { lines.append("  No rated model with calls in the last \(Int(BudgetCalibration.lookbackDays)) days, so no turns estimate.") }
                for item in b.outlook {
                    lines.append("    \(name(item.model, item.displayName)): about \(item.turnsLeft) more turns, about \(compact(item.tokensLeft)) tokens"
                                 + (item.assumedRate ? " [assumed rate]" : "") + (item.fast ? " [includes fast tier]" : "")
                                 + "  (median \(creditsText(item.medianCreditsPerCall)) credits per call, \(item.sampleCalls) calls)")
                }
            } else if let c, c.usableRate != nil {
                lines.append("  The conversion could not be computed (a value is out of range). No conversion is shown.")
            } else {
                let have = c?.intervals ?? 0, delta = c?.totalDeltaPercent ?? 0
                lines.append("  Not enough data yet to turn models into percent: \(have) of \(BudgetCalibration.minIntervals) clean samples needed, "
                             + String(format: "%.1f of %.1f points of use seen", delta, BudgetCalibration.minTotalDelta)
                             + " (last \(Int(BudgetCalibration.lookbackDays)) days). No conversion is shown.")
            }
            for note in notes(window, newestTokenAt: analysis.newestTokenAt, now: now) { lines.append("  Note: " + note.text) }
        }
        lines.append("")
        lines.append("Rates: OpenAI rate card read \(BudgetRates.readDate) (\(BudgetRates.sourceURL)), used as credit ratios only; Standard rates, fast and priority calls count 2x, other tiers count as Standard. "
                     + "The allowance is learned from this account's own readings; other devices and the web draw on the same allowance. "
                     + "Estimates only, never used to pick an agent.")
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Doctor

    /// The calibration state of one window, for `quotapilot doctor`.
    public struct CalibrationStatus: Equatable {
        public let windowID: String
        public let window: BudgetWindowKind
        public let ready: Bool
        public let samples: Int
        public let totalDeltaPercent: Double
        public let rough: Bool
        public let calibratedAt: Double?
        /// The window has a current reading (its reset time has not passed), so `quotapilot budget` shows it.
        public var current = true

        public func line(now: Double) -> String {
            let name = "Budget calibration (Codex \(BudgetReport.windowName(window)))"
            let newest = calibratedAt.map { " · newest sample \(BudgetReport.ago(now - $0)) old" } ?? ""
            let tail = current ? "" : " · no current reading (the window's reset time has passed), so `quotapilot budget` shows nothing for it"
            if ready { return name + ": ready · \(samples) samples" + (rough ? " · rough" : "") + newest + tail }
            return name + ": not enough data · \(samples) of \(BudgetCalibration.minIntervals) clean samples, "
                + String(format: "%.1f of %.1f points", totalDeltaPercent, BudgetCalibration.minTotalDelta) + newest + tail
        }
        public func json(now: Double) -> [String: Any] {
            ["state": ready ? "ready" : "notEnoughData", "samples": samples, "samplesNeeded": BudgetCalibration.minIntervals,
             "totalDeltaPercent": BudgetReport.round(totalDeltaPercent), "rough": rough, "calibratedAt": calibratedAt ?? NSNull(),
             "ageSeconds": calibratedAt.map { max(0, now - $0) } ?? NSNull(), "currentWindow": current]
        }
    }

    /// One status per Codex window that has a reading (`codex:primary`, `codex:secondary`); empty without readings.
    public static func calibrationStatuses(files: UsageHistoryFiles, now: Double = Date().timeIntervalSince1970) -> [CalibrationStatus] {
        ModelBudget.analyze(history: loadHistory(files, now: now), now: now, account: .latest).windows.map { window in
            let c = window.calibration
            return CalibrationStatus(windowID: window.windowID, window: window.window, ready: c?.state == .ready, samples: c?.intervals ?? 0,
                                     totalDeltaPercent: c?.totalDeltaPercent ?? 0, rough: c?.rough ?? false, calibratedAt: c?.calibratedAt,
                                     current: window.budget != nil)
        }
    }
}

// MARK: Command

/// `quotapilot budget [--window 5h|weekly] [--json]`.
public enum BudgetCommand {
    static let usage = "usage: quotapilot budget [--window 5h|weekly] [--json]"

    public static func run(_ args: [String], files: UsageHistoryFiles = UsageHistoryFiles(), now: Double = Date().timeIntervalSince1970,
                           environment: [String: String] = ProcessInfo.processInfo.environment) -> HistoryCommandOutput {
        var out = HistoryCommandOutput()
        var only: BudgetWindowKind?, json = false, index = 0
        func fail(_ message: String) -> HistoryCommandOutput { out.stderr = message + "\n" + usage + "\n"; out.code = 2; return out }
        while index < args.count {
            switch args[index] {
            case "--json": json = true
            case "--window":
                guard index + 1 < args.count else { return fail("--window needs 5h or weekly") }
                index += 1
                switch args[index].lowercased() {
                case "5h", "5", "primary": only = .fiveHour
                case "weekly", "week", "wk", "7d": only = .weekly
                default: return fail("unknown window " + args[index] + " (use 5h or weekly)")
                }
            default: return fail("unknown option " + args[index])
            }
            index += 1
        }
        let analysis = ModelBudget.analyze(history: BudgetReport.loadHistory(files, now: now), now: now)
        let recording = files.isEnabled(environment: environment)
        if json {
            out.stdout = HistoryCommand.json(BudgetReport.report(analysis, now: now, only: only, scope: .history, recording: recording), pretty: true) + "\n"
        } else {
            out.stdout = BudgetReport.text(analysis, now: now, only: only, recording: recording)
        }
        return out
    }
}
