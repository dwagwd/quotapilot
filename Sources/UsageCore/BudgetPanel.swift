import Foundation

/// What the "Budget by model" section shows for one Codex window, in the person's language (docs/PLAN-model-budget.md, B3). Built from the
/// `quotapilot.budget/1` block (`BudgetBlock`), so the macOS card, the Stats window and the tray (which parses the same JSON) agree.
/// Everything here is an estimate, and every window carries the label for it. Nothing numeric is drawn for a window that is not converted
/// or for a block that is unavailable. Nothing here reaches routing, the collapsed card or notifications.
public struct BudgetPanel: Equatable {
    public struct Row: Equatable {
        public let name: String
        /// 0...100 for a bar; nil when the row has no bar.
        public let percent: Double?
        /// The text beside the name ("41%", "about 45 more turns · about 1.2M tokens").
        public let detail: String
    }
    /// The one line that says everything below is an estimate (pinned above the scrolling content).
    public var estimateLine: String? { windows.first?.estimateLabel }

    /// The earliest reset among the windows shown that is still ahead of `now`: when the panel must be rebuilt.
    public static func nextReset(_ block: BudgetBlock?, after now: Double) -> Double? {
        block?.windows.filter { windowIDs.contains($0.id) && $0.resetsAt > now }.map(\.resetsAt).min()
    }

    public struct Window: Equatable {
        public let id: String
        public let title: String
        public let estimateLabel: String
        /// Set (and the rows below empty) when the window is not converted.
        public let notEnough: String?
        public let usedRows: [Row]
        public let unexplained: Row?
        public let left: String?
        public let outlook: [Row]
        public let calibration: String
        public let notes: [String]

        /// The window as plain lines (card tooltip): title and estimate label, then what the section shows.
        public func lines(usedByModel: String) -> [String] {
            var list = [title + " · " + estimateLabel]
            if let notEnough { return list + [notEnough] }
            if !usedRows.isEmpty || unexplained != nil {
                list.append(usedByModel)
                for row in usedRows + (unexplained.map { [$0] } ?? []) { list.append("  " + row.name + "  " + row.detail) }
            }
            if let left { list.append(left) }
            for row in outlook { list.append("  " + row.name + "  " + row.detail) }
            list.append(calibration)
            return list + notes
        }
    }

    public let title: String
    public let usedByModel: String
    public let windows: [Window]
    public let rates: String

    /// The plain-text form of one window (the card's tooltip), or nil when the panel has no such window.
    public func text(windowID: String) -> String? {
        windows.first { $0.id == windowID }.map { ($0.lines(usedByModel: usedByModel) + [rates]).joined(separator: "\n") }
    }

    static let windowIDs = ["codex:primary", "codex:secondary"]

    /// Nil when there is nothing to show: no block, an unavailable one (`unavailable` not null), or no Codex window with a current reading.
    public static func make(_ block: BudgetBlock?, l: L10n, now: Double? = nil) -> BudgetPanel? {
        // The same invariants every consumer enforces: a block that breaks one is not drawn, however it was built.
        guard let block, block.schema == BudgetSchema.report, block.unavailable.value == nil, block.semanticProblem() == nil else { return nil }
        let windows = block.windows.filter { windowIDs.contains($0.id) && $0.resetsAt > (now ?? -Double.infinity) }.sorted { windowIDs.firstIndex(of: $0.id) ?? 0 < windowIDs.firstIndex(of: $1.id) ?? 0 }
            .map { window(block, $0, l: l) }
        guard !windows.isEmpty else { return nil }
        return BudgetPanel(title: l.text("budgetTitle"), usedByModel: l.text("budgetUsedByModel"), windows: windows,
                           rates: fill(l.text("budgetRates"), block.rateCard.readAt))
    }

    static func fill(_ text: String, _ values: String...) -> String {
        values.enumerated().reduce(text) { $0.replacingOccurrences(of: "{\($1.offset)}", with: $1.element) }
    }

    /// "2d 3h", "4h 10min", "12min": the units the countdown uses.
    static func age(_ seconds: Double, l: L10n) -> String {
        let s = Int(max(0, seconds.isFinite ? min(seconds, 1e9) : 0))
        if s >= 86400 { return "\(s / 86400)\(l.text("dayShort")) \(s % 86400 / 3600)\(l.text("hourShort"))" }
        if s >= 3600 { return "\(s / 3600)\(l.text("hourShort")) \(s % 3600 / 60)\(l.text("minuteShort"))" }
        return "\(max(1, s / 60))\(l.text("minuteShort"))"
    }

    static func percent(_ value: Double, l: L10n) -> String { l.number(value, decimals: value >= 10 || value == 0 ? 0 : 1) + "%" }

    static func credits(_ value: Double, l: L10n) -> String {
        value >= 1000 ? l.compact(value) : l.number(value, decimals: value >= 10 ? 0 : value >= 1 ? 1 : 2)
    }

    static func window(_ block: BudgetBlock, _ w: BudgetBlock.Window, l: L10n) -> Window {
        let title = l.text(w.window == "weekly" ? "budgetWindowWeekly" : "budgetWindow5h")
        let estimate = l.text("budgetEstimate")
        func plain(notEnough: String) -> Window {
            Window(id: w.id, title: title, estimateLabel: estimate, notEnough: notEnough, usedRows: [], unexplained: nil, left: nil, outlook: [], calibration: "", notes: [])
        }
        let c = w.calibration
        // A window that has reached its limit has nothing left to convert: say so, with no credits, turns or "not enough data".
        if w.limitReached {
            return Window(id: w.id, title: title, estimateLabel: estimate, notEnough: nil, usedRows: [], unexplained: nil, left: l.text("budgetLimitReached"),
                          outlook: [], calibration: "", notes: [])
        }
        guard w.converted, let credits = w.remainingCredits.value else {
            return plain(notEnough: fill(l.text("budgetNotEnough"), String(c.samples), String(c.samplesNeeded)))
        }
        func name(_ model: String, _ shown: BudgetNull<String>) -> String {
            shown.value ?? (model == "other" ? l.text("budgetOtherModel") : model == "unknown" ? l.text("budgetUnknownModel") : model)
        }
        let used = w.byModel.compactMap { share -> Row? in
            guard let p = share.percent.value, p > 0 else { return nil }
            return Row(name: name(share.model, share.displayName), percent: min(100, max(0, p)), detail: percent(p, l: l))
        }.sorted { ($0.percent ?? 0) > ($1.percent ?? 0) }
        let unexplained = w.notFromThisComputerPercent.value.map {
            Row(name: l.text("budgetUnexplained"), percent: min(100, max(0, $0)), detail: percent($0, l: l))
        }
        let outlook = w.outlook.map { item -> Row in
            var parts = [fill(l.text(item.turnsLeft == 1 ? "budgetTurnsOne" : "budgetTurns"), l.compact(Double(max(0, item.turnsLeft))))]
            if let tokens = item.tokensLeft.value { parts.append(fill(l.text(l.compact(tokens) == "1" ? "budgetTokensOne" : "budgetTokens"), l.compact(tokens))) }
            return Row(name: name(item.model, item.displayName), percent: nil, detail: parts.joined(separator: " · "))
        }
        let calibration = c.ageSeconds.value.map { fill(l.text("budgetCalibration"), String(c.samples), age($0, l: l)) }
            ?? fill(l.text("budgetCalibrationNoAge"), String(c.samples))
        var notes: [String] = []
        for code in w.notes {
            switch code {
            case "roughCalibration": notes.append(l.text("budgetNoteRough"))
            case "assumedRate": notes.append(l.text("budgetNoteAssumed"))
            case "fastTier": notes.append(l.text("budgetNoteFast"))
            case "scaledToUsed": notes.append(l.text("budgetNoteScaled"))
            case "unratedModels": notes.append(l.text("budgetNoteUnrated"))
            case "staleCalibration": if let a = c.ageSeconds.value { notes.append(fill(l.text("budgetNoteStaleCalibration"), age(a, l: l))) }
            case "calibrationBehindTokens": notes.append(l.text("budgetNoteBehind"))
            case "partialAccountWindow": notes.append(l.text("budgetNotePartial"))
            case "staleReading": if let a = w.readingAgeSeconds.value { notes.append(fill(l.text("budgetNoteStaleReading"), age(a, l: l))) }
            case "tokenHistoryBehind":
                if let newest = block.newestTokenAt.value { notes.append(fill(l.text("budgetNoteTokensBehind"), age(w.observedAt - newest, l: l))) }
                else { notes.append(l.text("budgetNoteNoTokens")) }
            default: break
            }
        }
        return Window(id: w.id, title: title, estimateLabel: estimate, notEnough: nil, usedRows: used, unexplained: unexplained,
                      left: w.limitReached ? l.text("budgetLimitReached") : fill(l.text("budgetLeft"), percent(w.remainingPercent, l: l), Self.credits(credits, l: l)),
                      outlook: outlook, calibration: calibration, notes: notes)
    }
}

extension BudgetReport {
    /// The budget of the live Codex account as a type, for the macOS panel: the same object `status --json` carries (cached for 120 s, never
    /// another account's). Nil when the account is unknown or the report cannot be read; the history is read here, so call it off the main thread.
    public static func liveBlock(files: UsageHistoryFiles, account: String?, now: Double = Date().timeIntervalSince1970,
                                 live: [LiveWindowReading] = []) -> BudgetBlock? {
        let object = statusBlock(files: files, now: now, scope: .live(account), live: live)
        return checkedBlock(object, now: now)
    }
}

extension BudgetReport {
    /// Whether a budget window is live now: the poll read it, it reports when it resets, and that is the same cycle the window describes.
    static func isLive(id: String, resetsAt: Double?, in live: [LiveWindowReading]) -> Bool {
        guard let reading = live.first(where: { $0.id == id }), let reset = reading.resetsAt else { return false }
        return sameReset(reset, resetsAt)
    }

    /// The budget block cut down to the windows the authoritative current poll (`live`) still shows: a window that is not live now, or whose
    /// reset time is missing, is dropped (a cache entry or the history can still describe it). Pure; nil when nothing is left. An empty `live`
    /// means no budget window is live. The widget publishes only the result.
    public static func restrictedToLive(_ block: BudgetBlock?, live: [LiveWindowReading]) -> BudgetBlock? {
        guard var block else { return nil }
        block.windows = block.windows.filter { isLive(id: $0.id, resetsAt: $0.resetsAt, in: live) }
        return block.windows.isEmpty ? nil : block
    }
}

/// Which account's budget the macOS app may show, and when to compute it. Main-thread state (the app's delegate owns one). The account is the one
/// a successful live Codex read named (never one restored from disk); a change or an unknown account drops the block at once and obsoletes a
/// computation that is still running (generation), so another account's figures are never published or shown.
public final class BudgetLiveState {
    public static let minimumInterval: Double = 60
    public private(set) var account: String?
    public private(set) var generation = 0
    public private(set) var block: BudgetBlock?
    private var busy = false
    private var startedAt: Double = 0
    public init() {}

    /// Sets the confirmed live account (nil or empty: unknown). Returns true when it changed, in which case the block is gone.
    @discardableResult
    public func setAccount(_ value: String?) -> Bool {
        let next = (value?.isEmpty ?? true) ? nil : value
        guard next != account else { return false }
        account = next; generation += 1; block = nil; busy = false; startedAt = 0
        return true
    }

    /// Drops what is shown and obsoletes a running computation, without changing the account: a window has run out or been reset, so the
    /// last block no longer describes it. The next `begin` is not held back by the minimum interval.
    public func invalidate() { generation += 1; block = nil; busy = false; startedAt = 0 }

    /// Whether the new poll makes what is shown wrong now. Against the previous poll: a window newly reached its limit or ran out, left that
    /// state, or started a new cycle. Against the displayed block (`displayed`, the one the card and tooltips show): a budget window that is
    /// new, one that vanished, one that no longer reports when it resets or reports a different reset, and one whose effective exhaustion (the
    /// flag or a used share of 100) differs from the block's. A window seen for the first time with nothing displayed does not count (the
    /// first block is computed anyway).
    public static func changesAvailability(previous: [LiveWindowReading], current: [LiveWindowReading], displayed: BudgetBlock? = nil) -> Bool {
        func reached(_ r: LiveWindowReading) -> Bool { r.limitReached || (r.usedPercent ?? 0) >= 100 }
        for reading in current {
            guard let old = previous.first(where: { $0.id == reading.id }) else { continue }
            if reached(reading) != reached(old) { return true }
            // A reset time that appeared, disappeared or moved is a reset (or the loss of one) all the same.
            if (reading.resetsAt == nil) != (old.resetsAt == nil) { return true }
            if let a = reading.resetsAt, let b = old.resetsAt, !sameReset(a, b) { return true }
        }
        for id in BudgetPanel.windowIDs where previous.contains(where: { $0.id == id }) && !current.contains(where: { $0.id == id }) { return true }
        guard let displayed else { return false }
        for shown in displayed.windows where BudgetPanel.windowIDs.contains(shown.id) {
            guard let reading = current.first(where: { $0.id == shown.id }) else { return true }   // vanished
            if reached(reading) != (shown.limitReached || shown.usedPercent >= 100) { return true }
            guard let reset = reading.resetsAt else { return true }                                  // no reset time any more
            if !sameReset(reset, shown.resetsAt) { return true }
        }
        for reading in current where reading.resetsAt != nil && BudgetPanel.windowIDs.contains(reading.id) && !displayed.windows.contains(where: { $0.id == reading.id }) { return true }   // new (a reset-less window is never shown, so it is not new)
        return false
    }

    /// The account and generation to compute for, or nil: no confirmed account, a computation running, or the last start was less than a minute ago
    /// (an account change resets that, so it does not wait).
    public func begin(now: Double) -> (account: String, generation: Int)? {
        guard let account, !busy, now - startedAt >= Self.minimumInterval || startedAt == 0 else { return nil }
        busy = true; startedAt = now
        return (account, generation)
    }

    /// Takes a finished computation; false (and nothing changes) when the identity changed since it started.
    @discardableResult
    public func finish(account: String, generation: Int, block: BudgetBlock?) -> Bool {
        guard generation == self.generation, account == self.account else { return false }
        busy = false; self.block = block
        return true
    }
}
