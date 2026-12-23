import Foundation

/// `quotapilot history` and `quotapilot tag`. The command bodies live here (not in the executable) so they are the same on every
/// platform and the output and its JSON schema are covered by tests. Schema: docs/usage-history.md.
public struct HistoryCommandOutput: Equatable {
    public var stdout = ""
    public var stderr = ""
    public var code: Int32 = 0
    /// `tag LABEL`: the id of the tag that was started, so a caller that ends it later (`tag run`) ends that one and no other.
    public var tagID: String?
}

public enum HistorySchema {
    public static let report = "quotapilot.history/1"
    public static let export = "quotapilot.history.export/1"
}

public enum HistoryWindows {
    /// `300` -> `5h`, `10080` -> `wk`, `1440` -> `1d`; nil when unknown.
    public static func label(_ minutes: Int?) -> String? {
        guard let m = minutes, m > 0 else { return nil }
        if m == 10080 { return "wk" }
        if m % 1440 == 0 { return "\(m / 1440)d" }
        if m % 60 == 0 { return "\(m / 60)h" }
        return "\(m)m"
    }
    /// `5h`, `wk`/`week`/`7d`, `30m`, `1d`, or a number of minutes.
    public static func minutes(_ text: String) -> Int? {
        let t = text.lowercased().trimmingCharacters(in: .whitespaces)
        if ["wk", "w", "week", "weekly"].contains(t) { return 10080 }
        guard let unit = t.last, let n = Int(t.dropLast()), n > 0 else { return Int(t).flatMap { $0 > 0 ? $0 : nil } }
        switch unit { case "m": return n; case "h": return n * 60; case "d": return n * 1440; case "w": return n * 10080; default: return nil }
    }
}

public enum HistoryCommand {
    static let usage = """
    usage: quotapilot history [--agent AGENT] [--window 5h|wk|...] [--since 24h|7d|2026-12-01] [--by window|session|task|hour]
                              [--weights priced|tokens] [--json | --csv]
           quotapilot history export --format csv|json [--out FILE] [same filters]
           quotapilot history on | off | status
    """

    struct Options {
        var agent: String?
        var window: Int?
        var since: Double
        var by = HistoryGrouping.window
        var weights = TokenWeights.priced
        var json = false, csv = false
        var format: String?
        var out: String?
    }

    /// `24h`, `90m`, `7d`, `2w`, or an ISO date or time.
    public static func parseSince(_ text: String, now: Double) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if let unit = t.last, let n = Double(t.dropLast()), n > 0, n.isFinite {
            switch unit {
            case "m": return now - n * 60
            case "h": return now - n * 3600
            case "d": return now - n * 86400
            case "w": return now - n * 7 * 86400
            default: break
            }
        }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date.timeIntervalSince1970 }
        // A date without a time is local midnight, not UTC midnight.
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = TimeZone.current
        return formatter.date(from: text)?.timeIntervalSince1970
    }

    private static func parse(_ args: [String], now: Double) -> (Options, error: String?) {
        var o = Options(since: now - 86400)
        var index = 0
        func value(_ name: String, _ inline: String?) -> String? {
            if let inline { return inline }
            index += 1
            return index < args.count ? args[index] : nil
        }
        while index < args.count {
            var name = args[index], inline: String?
            if name.hasPrefix("--"), let equals = name.firstIndex(of: "=") { inline = String(name[name.index(after: equals)...]); name = String(name[..<equals]) }
            switch name {
            case "--json": o.json = true
            case "--csv": o.csv = true
            case "--agent":
                guard let v = value(name, inline), !v.isEmpty else { return (o, "--agent needs a name") }
                o.agent = v.lowercased()
            case "--window":
                guard let v = value(name, inline), let m = HistoryWindows.minutes(v) else { return (o, "--window must be like 5h, wk, 1d or a number of minutes") }
                o.window = m
            case "--since":
                guard let v = value(name, inline), let s = parseSince(v, now: now), s < now else { return (o, "--since must be like 24h, 7d, 2w or a date") }
                o.since = s
            case "--by":
                guard let v = value(name, inline), let g = HistoryGrouping(rawValue: v.lowercased()) else { return (o, "--by must be window, session, task or hour") }
                o.by = g
            case "--weights":
                guard let v = value(name, inline), ["priced", "tokens"].contains(v.lowercased()) else { return (o, "--weights must be priced or tokens") }
                o.weights = v.lowercased() == "tokens" ? .raw : .priced
            case "--format":
                guard let v = value(name, inline), ["csv", "json"].contains(v.lowercased()) else { return (o, "--format must be csv or json") }
                o.format = v.lowercased()
            case "--out":
                guard let v = value(name, inline), !v.isEmpty else { return (o, "--out needs a file name") }
                o.out = v
            default:
                return (o, "unknown option " + args[index])
            }
            index += 1
        }
        return (o, nil)
    }

    public static func run(_ args: [String], files: UsageHistoryFiles = UsageHistoryFiles(), now: Double = Date().timeIntervalSince1970,
                           environment: [String: String] = ProcessInfo.processInfo.environment) -> HistoryCommandOutput {
        var out = HistoryCommandOutput()
        func fail(_ message: String) -> HistoryCommandOutput { out.stderr = message + "\n" + usage + "\n"; out.code = 2; return out }
        var args = args
        if let word = args.first, !word.hasPrefix("-") {
            args.removeFirst()
            switch word {
            case "on", "off":
                guard files.setEnabled(word == "on") else {
                    out.stderr = word == "on"
                        ? "could not turn usage history recording on: the marker file \(files.disabledMarker.path) could not be removed\n"
                        : "usage history recording is NOT confirmed off: the marker \(files.disabledMarker.path) could not be written, or a recorder kept the history locked for 10 seconds; run `quotapilot history off` again\n"
                    out.code = 1
                    return out
                }
                let envOff = ["0", "off", "false", "no"].contains(environment["QUOTAPILOT_HISTORY"]?.lowercased() ?? "")
                out.stdout = "usage history recording is \(word)\n" + (word == "on" && envOff ? "note: QUOTAPILOT_HISTORY is set in the environment and still turns recording off\n" : "")
                return out
            case "status":
                out.stdout = statusText(files, environment: environment) + "\n"
                return out
            case "export":
                let (options, error) = parse(args, now: now)
                if let error { return fail(error) }
                return export(options, files: files, now: now)
            default:
                return fail("unknown history command " + word)
            }
        }
        let (options, error) = parse(args, now: now)
        if let error { return fail(error) }
        if options.json && options.csv { return fail("choose --json or --csv, not both") }
        let data = Dataset(options, files: files, now: now, environment: environment)
        if options.json { out.stdout = json(jsonObject(data.report()), pretty: true) + "\n" }
        else if options.csv { out.stdout = csv(rows: rowsJSON(data.report()), by: options.by) }
        else { out.stdout = text(data) }
        return out
    }

    // MARK: Data

    struct Dataset {
        let options: Options
        let now: Double
        let files: UsageHistoryFiles
        let enabled: Bool
        let quota: [HistoryRecord]
        let tokens: [HistoryRecord]
        let all: [HistoryRecord]
        let tags: [HistoryTag]
        let result: AttributionResult
        let forecasts: [WindowForecast]
        /// Quota samples that are estimates (`src` = `claude-desktop-anchor`), kept apart and labelled in the exports.
        let estimates: [HistoryRecord]

        init(_ options: Options, files: UsageHistoryFiles, now: Double, environment: [String: String]) {
            self.options = options; self.now = now; self.files = files
            enabled = files.isEnabled(environment: environment)
            // One sample before the range is needed to know what happened at its start.
            let attribution = AttributionOptions()
            all = UsageHistoryStore.load(files)
            func keep(_ r: HistoryRecord) -> Bool {
                if let agent = options.agent, r.agent != agent { return false }
                if r.isQuota, let window = options.window, r.dur != window { return false }
                return true
            }
            let floor = options.since - attribution.maxGap
            // Estimates (the Claude desktop app's anchors) never feed the pace, forecast or attribution, which are exact-reading maths.
            quota = all.filter { $0.isQuota && !$0.isEstimate && keep($0) }
            estimates = all.filter { $0.isQuota && $0.isEstimate && keep($0) }
            tokens = all.filter { $0.isTokens && keep($0) && $0.t >= floor }
            tags = HistoryTags.load(files)
            var settings = options.weights == .raw ? AttributionOptions.rawTokens : attribution; settings.weights = options.weights
            var computed = UsageAttribution.attribute(quota: quota.filter { $0.t >= floor }, tokens: tokens, tags: tags, options: settings)
            computed.intervals = computed.intervals.filter { $0.end > options.since }
            result = computed
            forecasts = UsageForecasts.forecasts(quota: quota, now: now)
        }

        func report() -> Report {
            let consumed = UsageSummary.consumed(result.intervals)
            let rows = UsageSummary.rows(result.intervals, by: options.by)
            return Report(dataset: self, rows: rows, consumed: consumed)
        }
    }

    struct Report {
        let dataset: Dataset
        let rows: [HistoryRow]
        let consumed: [String: (total: Double, unattributed: Double)]
    }

    private static func iso(_ t: Double) -> String { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t)) }
    private static func groupName(_ row: HistoryRow, by: HistoryGrouping) -> String {
        by == .hour ? (Double(row.group).map(iso) ?? row.group) : row.group
    }
    private static func round(_ x: Double, _ places: Double = 100) -> Double { (x * places).rounded() / places }
    private static func tokensJSON(_ t: TokenBreakdown) -> [String: Any] {
        ["input": t.input.rounded(), "cacheRead": t.cacheRead.rounded(), "cacheWrite": t.cacheWrite.rounded(), "output": t.output.rounded(),
         "reasoning": t.reasoning.rounded(), "total": t.total.rounded()]
    }

    static func json(_ object: Any, pretty: Bool) -> String {
        let options: JSONSerialization.WritingOptions = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func forecastJSON(_ f: WindowForecast, consumed: (total: Double, unattributed: Double)?) -> [String: Any] {
        let null = NSNull()
        var forecast: [String: Any] = [:]
        forecast["projectedUsedAtReset"] = f.projectedUsedAtReset.map { round($0) } ?? null
        forecast["leftAtReset"] = f.leftAtReset.map { round($0) } ?? null
        forecast["exhaustsAt"] = f.exhaustsAt ?? null
        forecast["outlook"] = f.outlook?.rawValue ?? null
        forecast["elapsedShare"] = f.elapsedShare.map { round($0, 1000) } ?? null
        forecast["evenBurnPercent"] = f.evenBurnPercent.map { round($0) } ?? null
        forecast["aheadOfEvenBurn"] = f.aheadOfEvenBurn.map { round($0) } ?? null
        return ["agent": f.agent, "windowId": f.windowID, "name": f.windowName.map { AgentCatalog.currentWindowName($0, windowID: f.windowID) } ?? null, "durationMins": f.durationMins ?? null,
                "label": HistoryWindows.label(f.durationMins) ?? null, "observedAt": f.observedAt, "usedPercent": round(f.usedPercent),
                "resetsAt": f.resetsAt ?? null, "status": f.status, "ratePerHour": f.ratePerHour.map { round($0) } ?? null,
                "rateBasis": f.rateBasis.rawValue, "cycleAveragePerHour": f.cycleAveragePerHour.map { round($0) } ?? null,
                "forecast": forecast, "consumedPercent": consumed.map { round($0.total) } ?? 0,
                "unattributedPercent": consumed.map { round($0.unattributed) } ?? 0]
    }

    static func rowsJSON(_ report: Report) -> [[String: Any]] {
        let o = report.dataset.options, null = NSNull()
        return report.rows.map { row in
            let total = report.consumed[row.windowID]?.total ?? 0
            return ["agent": row.agent, "windowId": row.windowID, "label": HistoryWindows.label(row.durationMins) ?? null,
                    "group": groupName(row, by: o.by), "percent": round(row.percent), "shareOfWindow": total > 0 ? round(row.percent / total, 1000) : 0,
                    "weight": round(row.weight), "credits": round(row.credits, 1_000_000), "apiCostUSD": round(row.apiCostUSD, 1_000_000),
                    "weighting": row.weighting, "tokens": tokensJSON(row.tokens), "intervals": row.intervals]
        }
    }

    static func jsonObject(_ report: Report) -> [String: Any] {
        let data = report.dataset, null = NSNull()
        let o = data.options
        let first = data.all.first?.t, last = data.all.last?.t
        var recording: [String: Any] = ["enabled": data.enabled, "quotaSamples": data.all.filter(\.isQuota).count,
                                        "tokenBuckets": data.all.filter(\.isTokens).count,
                                        "fileBytes": UsageHistoryStore.fileSize(data.files)]
        recording["firstRecordAt"] = first ?? null; recording["lastRecordAt"] = last ?? null
        let windows = data.forecasts.map { forecastJSON($0, consumed: report.consumed[$0.windowID]) }
        let rows = rowsJSON(report)
        let r = data.result
        return ["schema": HistorySchema.report, "generatedAt": data.now,
                "range": ["since": o.since, "until": data.now, "hours": round((data.now - o.since) / 3600)],
                "filters": ["agent": (o.agent as Any?) ?? null, "window": (o.window.flatMap(HistoryWindows.label) as Any?) ?? null] as [String: Any],
                "by": o.by.rawValue, "weights": o.weights == .raw ? "tokens" : "priced", "recording": recording,
                "weightingUnits": ["weight": "token-weighted tokens (--weights)", "credits": "OpenAI rate-card credits (rateCard intervals)",
                                   "apiCostUSD": "API list-price dollars (apiPrice intervals)"],
                "windows": windows, "rows": rows,
                "coverage": ["intervals": r.intervals.count, "coarseIntervals": r.intervals.filter(\.coarse).count,
                             "resetIntervals": r.intervals.filter { $0.kind == .reset }.count,
                             "weightings": Dictionary(grouping: r.intervals, by: { $0.weighting.rawValue }).mapValues(\.count),
                             "skippedGapPercent": round(r.skippedGapPercent), "discardedCorrections": r.discardedCorrections],
                "openTags": data.tags.filter { $0.end == nil }.map { ["label": $0.label, "since": $0.start, "agent": $0.agent ?? null, "directoryScoped": $0.dir != nil] as [String: Any] }]
    }


    // MARK: Text

    private static func csvField(_ s: String) -> String {
        s.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }

    static func csv(rows: [[String: Any]], by: HistoryGrouping) -> String {
        csvTable(header: ["agent", "window", "window_label", "by", "group", "percent", "share_of_window", "weight", "input", "cache_read", "cache_write", "output", "reasoning", "intervals", "credits", "api_cost_usd", "weighting"],
                 rows: rows.map { row in
                    let t = row["tokens"] as? [String: Any] ?? [:]
                    func n(_ v: Any?) -> String { (v as? Double).map { String($0) } ?? (v as? Int).map(String.init) ?? "" }
                    return [row["agent"] as? String ?? "", row["windowId"] as? String ?? "", row["label"] as? String ?? "", by.rawValue,
                            row["group"] as? String ?? "", n(row["percent"]), n(row["shareOfWindow"]), n(row["weight"]), n(t["input"]), n(t["cacheRead"]),
                            n(t["cacheWrite"]), n(t["output"]), n(t["reasoning"]), n(row["intervals"]), n(row["credits"]), n(row["apiCostUSD"]), row["weighting"] as? String ?? ""]
                 })
    }
    private static func csvTable(header: [String], rows: [[String]]) -> String {
        ([header] + rows).map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    static func text(_ data: Dataset) -> String {
        let report = data.report()
        let o = data.options
        var lines: [String] = []
        let hours = (data.now - o.since) / 3600
        let range = hours >= 48 ? String(format: "%.0f days", hours / 24) : String(format: "%.0f h", hours)
        lines.append("Usage history, last \(range) · recording \(data.enabled ? "on" : "off")" + (data.all.isEmpty ? " · nothing recorded yet" : ""))
        if data.all.isEmpty {
            lines.append("History is recorded whenever `quotapilot status`, `watch` or `record` runs (and by the menu bar app). Run `quotapilot status` to start.")
            return lines.joined(separator: "\n") + "\n"
        }
        if !data.forecasts.isEmpty { lines.append("") ; lines.append("Windows") }
        let labels = data.forecasts.map { AgentCatalog.displayName($0.agent) + " " + (HistoryWindows.label($0.durationMins) ?? "?") }
        let labelWidth = TextColumn.width(labels, minimum: 14)
        for (f, name) in zip(data.forecasts, labels) {
            let label = TextColumn.pad(name, to: labelWidth)
            var parts = ["used " + String(format: "%.0f%%", f.usedPercent)]
            if f.status != "fresh" { parts.append(f.status == "reset" ? "reset time passed" : "last sample \(ago(data.now - f.observedAt)) ago") }
            if let rate = f.ratePerHour { parts.append(String(format: "pace %.1f%%/h", rate) + " (" + f.rateBasis.rawValue + ")") }
            if let left = f.leftAtReset, let reset = f.resetsAt {
                if let exhausts = f.exhaustsAt { parts.append("full in " + ago(max(0, exhausts - data.now)) + ", before reset in " + ago(reset - data.now)) }
                else { parts.append(String(format: "%.0f%% left at reset in ", left) + ago(reset - data.now)) }
            }
            if let ahead = f.aheadOfEvenBurn { parts.append(String(format: "%+.0f pts vs even burn", ahead)) }
            if let c = report.consumed[f.windowID], c.total > 0 {
                parts.append(String(format: "consumed %.1f pts", c.total) + (c.total > 0 ? String(format: " (%.0f%% attributed)", (1 - c.unattributed / c.total) * 100) : ""))
            }
            lines.append("  " + label + parts.joined(separator: " · "))
        }
        if o.by != .window || !report.rows.isEmpty {
            lines.append("")
            lines.append("By \(o.by.rawValue)  (percentage points of each window consumed)")
            if report.rows.isEmpty { lines.append("  no quota consumption recorded in this range") }
            var currentWindow = ""
            for row in report.rows {
                if row.windowID != currentWindow {
                    currentWindow = row.windowID
                    lines.append("  " + row.windowID + (HistoryWindows.label(row.durationMins).map { " (" + $0 + ")" } ?? ""))
                }
                let total = report.consumed[row.windowID]?.total ?? 0
                lines.append("    " + groupName(row, by: o.by).padding(toLength: 26, withPad: " ", startingAt: 0)
                             + String(format: "%7.2f pts", row.percent) + String(format: "  %3.0f%%", total > 0 ? row.percent / total * 100 : 0)
                             + (row.tokens.total > 0 ? "  \(compact(row.tokens.total)) tokens" : ""))
            }
        }
        let r = data.result
        if !report.rows.isEmpty {
            // How the percentages were worked out: they are estimates, and the weighting decides the split between models.
            lines.append("")
            if o.weights == .raw {
                lines.append("Weighting: raw tokens (--weights tokens). Every token counts the same, whatever the model; the split is an estimate from local logs.")
            } else {
                let kinds = Set(r.intervals.map(\.weighting.rawValue))
                let how = kinds.contains("rateCard") ? "OpenAI rate-card credits per token (where a model's rate is known)"
                    : kinds.contains("apiPrice") ? "API prices per token" : "raw tokens (no model rates known for these windows)"
                lines.append("Weighting: \(how); the split between models and sessions is an estimate from local logs. `--weights tokens` counts raw tokens instead.")
            }
        }
        if r.intervals.contains(where: \.coarse) || r.skippedGapPercent > 0 {
            lines.append("")
            lines.append("Coverage: \(r.intervals.filter(\.coarse).count) of \(r.intervals.count) intervals are coarse (samples far apart)"
                         + (r.skippedGapPercent > 0 ? String(format: ", %.1f pts fell in gaps too long to attribute", r.skippedGapPercent) : "") + ".")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func ago(_ seconds: Double) -> String {
        let s = Int(max(0, seconds))
        if s >= 86400 { return "\(s / 86400)d \(s % 86400 / 3600)h" }
        if s >= 3600 { return "\(s / 3600)h \(s % 3600 / 60)m" }
        return "\(max(1, s / 60))m"
    }
    private static func compact(_ n: Double) -> String {
        n >= 1e9 ? String(format: "%.1fB", n / 1e9) : n >= 1e6 ? String(format: "%.1fM", n / 1e6) : n >= 1e3 ? String(format: "%.1fK", n / 1e3) : String(Int(n))
    }

    private static func statusText(_ files: UsageHistoryFiles, environment: [String: String]) -> String {
        let records = UsageHistoryStore.load(files)
        let envOff = ["0", "off", "false", "no"].contains(environment["QUOTAPILOT_HISTORY"]?.lowercased() ?? "")
        var lines = ["recording: " + (files.isEnabled(environment: environment) ? "on" : "off")
                     + (envOff ? " (QUOTAPILOT_HISTORY in the environment turns it off; `history on` does not override it)" : ""),
                     "file: " + files.records.path + " (\(UsageHistoryStore.fileSize(files)) bytes)",
                     "quota samples: \(records.filter(\.isQuota).count) · token buckets: \(records.filter(\.isTokens).count)"]
        if let first = records.first, let last = records.last { lines.append("from \(iso(first.t)) to \(iso(last.t))") }
        return lines.joined(separator: "\n")
    }

    // MARK: Export

    private static func export(_ o: Options, files: UsageHistoryFiles, now: Double) -> HistoryCommandOutput {
        var out = HistoryCommandOutput()
        guard let format = o.format else { out.stderr = "export needs --format csv|json\n" + usage + "\n"; out.code = 2; return out }
        let data = Dataset(o, files: files, now: now, environment: [:])
        var body: String
        if format == "json" {
            let report = data.report()
            var object = jsonObject(report)
            object["schema"] = HistorySchema.export
            object["intervals"] = data.result.intervals.map(intervalJSON)
            object["quotaSamples"] = data.quota.filter { $0.t >= o.since }.map(sampleJSON)
            object["estimateSamples"] = data.estimates.filter { $0.t >= o.since }.map(sampleJSON)
            object["tokenBuckets"] = data.tokens.filter { $0.t >= o.since }.map(bucketJSON)
            body = json(object, pretty: true) + "\n"
        } else {
            var rows: [[String]] = []
            for interval in data.result.intervals {
                let base = [iso(interval.start), iso(interval.end), interval.agent, interval.windowID, HistoryWindows.label(interval.durationMins) ?? "",
                            interval.kind.rawValue, String(round(interval.deltaPercent, 1000)), interval.coarse ? "1" : "0"]
                for piece in interval.pieces {
                    rows.append(base + [piece.session ?? "", piece.directory ?? "", piece.task, String(round(piece.percent, 1000)), String(round(piece.weight)),
                                        String(Int(piece.tokens.input)), String(Int(piece.tokens.cacheRead)), String(Int(piece.tokens.cacheWrite)), String(Int(piece.tokens.output)),
                                        String(round(piece.unitWeight, 1_000_000)), interval.weighting.rawValue])
                }
                if interval.unattributedPercent > 0 {
                    rows.append(base + ["", "", UsageSummary.unattributedGroup, String(round(interval.unattributedPercent, 1000)), "0", "0", "0", "0", "0", "0", interval.weighting.rawValue])
                }
            }
            body = csvTable(header: ["start", "end", "agent", "window", "window_label", "kind", "delta_percent", "coarse", "session", "directory", "task",
                                     "percent", "weight", "input", "cache_read", "cache_write", "output", "unit_weight", "weighting"], rows: rows)
        }
        if let path = o.out, path != "-" {
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.createFile(atPath: url.path, contents: Data(body.utf8), attributes: [.posixPermissions: 0o600]) else {
                out.stderr = "could not write " + path + "\n"; out.code = 1; return out
            }
            out.stdout = "wrote " + path + "\n"
        } else { out.stdout = body }
        return out
    }

    private static func intervalJSON(_ i: QuotaInterval) -> [String: Any] {
        ["agent": i.agent, "windowId": i.windowID, "label": HistoryWindows.label(i.durationMins) ?? NSNull(), "start": i.start, "end": i.end,
         "kind": i.kind.rawValue, "deltaPercent": round(i.deltaPercent, 1000), "coarse": i.coarse, "resetEstimated": i.resetEstimated, "modelScoped": i.modelScoped,
         "unattributedPercent": round(i.unattributedPercent, 1000), "weighting": i.weighting.rawValue, "credits": round(i.credits, 1_000_000),
         "assumedRate": i.assumedRate, "fastTier": i.fastTier,
         "pieces": i.pieces.map { ["session": $0.session ?? NSNull(), "directory": $0.directory ?? NSNull(), "task": $0.task,
                                   "percent": round($0.percent, 1000), "weight": round($0.weight), "unitWeight": round($0.unitWeight, 1_000_000),
                                   "tokens": tokensJSON($0.tokens)] as [String: Any] }]
    }
    private static func sampleJSON(_ r: HistoryRecord) -> [String: Any] {
        var sample: [String: Any] = ["t": r.t, "agent": r.agent, "windowId": r.win ?? NSNull(), "used": r.used ?? NSNull(), "resetsAt": r.reset ?? NSNull(), "durationMins": r.dur ?? NSNull()]
        if r.isEstimate { sample["source"] = r.src ?? ""; sample["estimate"] = true }
        return sample
    }
    private static func bucketJSON(_ r: HistoryRecord) -> [String: Any] {
        ["t": r.t, "agent": r.agent, "session": r.sess ?? NSNull(), "directory": r.cwd ?? NSNull(), "model": r.model ?? NSNull(), "tier": r.tier ?? NSNull(), "tokens": tokensJSON(r.tokens),
         "calls": r.calls ?? 0]
    }
}

/// `quotapilot tag`: label what is running so the history can say which task used the quota.
public enum TagCommand {
    /// The label among `tag` arguments: the first word that is not an option or an option's value (`--agent codex --here Sol` gives Sol).
    public static func labelArgument(_ args: [String]) -> String? {
        var index = 0
        while index < args.count {
            if ["--agent", "--dir"].contains(args[index]) { index += 2; continue }
            if args[index].hasPrefix("--") { index += 1; continue }
            return args[index]
        }
        return nil
    }

    static let usage = """
    usage: quotapilot tag LABEL [--agent AGENT] [--here | --dir PATH]    start a label (QUOTAPILOT_TASK is used when LABEL is omitted)
           quotapilot tag stop [LABEL]                                   end that label, or every open one
           quotapilot tag list [--json]                                  open and recent labels
    """

    public static func run(_ args: [String], files: UsageHistoryFiles = UsageHistoryFiles(), now: Double = Date().timeIntervalSince1970,
                           currentDirectory: String = FileManager.default.currentDirectoryPath,
                           environment: [String: String] = ProcessInfo.processInfo.environment) -> HistoryCommandOutput {
        var out = HistoryCommandOutput()
        func fail(_ message: String) -> HistoryCommandOutput { out.stderr = message + "\n" + usage + "\n"; out.code = 2; return out }
        func saltFailure() -> HistoryCommandOutput {
            out.stderr = "the history's identifier salt \(files.saltFile.path) is damaged or cannot be written, so a directory tag cannot be matched to later records; nothing was tagged. Delete that file to start a new salt (older history then no longer joins), or fix its permissions.\n"
            out.code = 1
            return out
        }
        var words: [String] = [], agent: String?, dir: String?, json = false, index = 0
        while index < args.count {
            switch args[index] {
            case "--json": json = true
            case "--here":
                guard let salt = files.salt() else { return saltFailure() }
                dir = HistoryKeys.directory(currentDirectory, salt: salt)
            case "--dir", "--agent":
                let name = args[index]
                index += 1
                guard index < args.count, !args[index].hasPrefix("--") else { return fail(name + " needs a value") }
                if name == "--agent" { agent = args[index].lowercased() } else {
                    guard let salt = files.salt() else { return saltFailure() }
                    dir = HistoryKeys.directory(args[index], salt: salt)
                }
            default:
                if args[index].hasPrefix("--") { return fail("unknown option " + args[index]) }
                words.append(args[index])
            }
            index += 1
        }
        switch words.first {
        case "list":
            let tags = HistoryTags.load(files)
            if json {
                let rows = tags.suffix(100).map { ["label": $0.label, "start": $0.start, "end": $0.end ?? NSNull(), "agent": $0.agent ?? NSNull(), "directoryScoped": $0.dir != nil] as [String: Any] }
                out.stdout = HistoryCommand.json(["schema": "quotapilot.tags/1", "tags": rows], pretty: true) + "\n"
            } else if tags.isEmpty {
                out.stdout = "no tags\n"
            } else {
                out.stdout = tags.suffix(30).map { t in
                    (t.end == nil ? "open   " : "ended  ") + t.label + (t.agent.map { " · agent " + $0 } ?? "") + (t.dir != nil ? " · directory" : "")
                        + " · since " + ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: t.start))
                }.joined(separator: "\n") + "\n"
            }
        case "stop":
            let label = words.count > 1 ? words[1] : nil
            guard let count = HistoryTags.stop(label, now: now, files: files) else {
                out.stderr = "the usage history is busy (another Coderation process holds it); try again\n"; out.code = 1; return out
            }
            out.stdout = count == 0 ? "no open tag\n" : "ended \(count) tag\(count == 1 ? "" : "s")\n"
        default:
            guard let label = words.first ?? environment["QUOTAPILOT_TASK"], words.count <= 1 else { return fail("tag needs a label (one word or a quoted phrase)") }
            guard HistoryTags.cleanLabel(label) != nil else { return fail("the label is empty") }
            guard let tag = HistoryTags.start(label, agent: agent, dir: dir, now: now, files: files) else {
                out.stderr = "the usage history is busy (another Coderation process holds it); try again\n"; out.code = 1; return out
            }
            out.tagID = tag.id
            out.stdout = "tagging " + (agent ?? "all agents") + (dir != nil ? " in that directory" : "") + " as \"" + tag.label + "\"\n"
        }
        return out
    }
}
