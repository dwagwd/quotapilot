import AppKit
import Charts
import SwiftUI
import UsageCore

/// Snapshot of the statistics handed to the SwiftUI view; refreshed by the app delegate.
final class StatsModel: ObservableObject {
    @Published var store = UsageStatsStore()
    @Published var language: WidgetLanguage = .system
    @Published var backfilling = false
    enum ComparisonState { case idle, loading, loaded, failed }
    @Published var comparisonState: ComparisonState = .idle
    @Published var comparison: [CommunityComparison.Line] = []
    @Published var communityPeople = 0
    @Published var communityMinPeople = 3
    @Published var sharing = false
    /// Local model events (Ollama, LM Studio, llama.cpp, oMLX, Strata); empty while the feature is off.
    @Published var localEvents: [LocalLLMEvent] = []
    @Published var localReference: String?
    @Published var localEnabled = false
    @Published var localEnergy = EnergySettings()
    /// Per-model budget of the live Codex account (an estimate, `BudgetReport.liveBlock`); nil until it has been computed.
    @Published var budget: BudgetBlock?
    /// What each full quota window was worth on this computer; nil until it has been computed from the history.
    @Published var windowValues: [WindowValue]?
    @Published var historyOff = false
}

enum StatsRange: String, CaseIterable, Identifiable {
    case day = "24h", week = "7d", month = "30d"
    var id: String { rawValue }
    var seconds: Double { self == .day ? 86400 : self == .week ? 7 * 86400 : 30 * 86400 }
    var bucket: Double { self == .month ? 86400 : self == .week ? 6 * 3600 : 3600 }
}

struct StatsView: View {
    @ObservedObject var model: StatsModel
    @State private var range: StatsRange = .week
    private var l: L10n { L10n(model.language) }

    private func providerName(_ id: String) -> String {
        AgentCatalog.displayName(id)
    }

    var body: some View {
        let now = Date().timeIntervalSince1970
        let since = now - range.seconds
        VStack(spacing: 0) {
        // Pinned above the scrolling sections, so the estimate qualification is in view wherever the budget is scrolled to.
        if let line = BudgetPanel.make(model.budget, l: l, now: now)?.estimateLine {
            HStack { EstimateBadge(label: line); Text(l.text("budgetTitle")).font(.caption).foregroundStyle(.secondary); Spacer() }
                .padding(.horizontal, 14).padding(.vertical, 6)
            Divider()
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                WindowValueSection(model: model, l: l)
                tokenSection(since: since, now: now)
                DailyModelSection(rows: model.store.dailyModelUsage(since: since, now: now), l: l, providerName: providerName)
                speedSection(since: since, now: now)
                localSection(since: since)
                quotaSection(since: since)
                budgetSection
                communitySection
            }.padding(14)
        }
        }
        .frame(minWidth: 560, minHeight: 620)
        .environment(\.locale, l.locale)
    }

    @ViewBuilder
    private func localSection(since: Double) -> some View {
        if model.localEnabled {
            GroupBox(l.text("localModelsTitle")) {
                LocalUsageLines(events: model.localEvents.filter { $0.t >= since }, reference: model.localReference, l: l,
                                monthEvents: model.localEvents.filter { $0.t >= Date().timeIntervalSince1970 - 30 * 86400 }, energy: model.localEnergy)
                    .padding(4).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var budgetSection: some View {
        if let panel = BudgetPanel.make(model.budget, l: l, now: Date().timeIntervalSince1970) { BudgetSectionView(panel: panel) }
    }

    // Split into sections: one large body expression exceeds the type checker's time limit on older compilers.
    private var header: some View {
        HStack {
            Picker("", selection: $range) { ForEach(StatsRange.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).frame(width: 220)
            Spacer()
            if model.backfilling { ProgressView().controlSize(.small); Text(l.text("statsBackfilling")).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func tokenHeadline(_ all: TokenBreakdown) -> String {
        let hours = range.seconds / 3600
        return l.text("tokenTotal") + " " + l.compact(all.total) + "  ·  ≈" + l.compact(all.total / hours) + "/" + l.unit(.hour, short: true)
    }

    private func tokenSection(since: Double, now: Double) -> some View {
        // From the same rows as the cost report, so the headline and the cost count the same tokens.
        let input = model.store.statsInput(since: since, now: now)
        let totals = input.rows.reduce(into: [String: TokenBreakdown]()) { $0[$1.provider, default: TokenBreakdown()].add($1.usage) }
        let all = totals.values.reduce(into: TokenBreakdown()) { $0.add($1) }
        let rows: [(key: String, value: TokenBreakdown)] = totals.sorted { $0.value.total > $1.value.total }
        let series: [TokenSeriesPoint] = model.store.tokenSeries(since: since, now: now, bucket: range.bucket)
        let report = UsageReport(input)
        return GroupBox(l.text("statsTokens")) {
            VStack(alignment: .leading, spacing: 6) {
                Text(tokenHeadline(all)).font(.headline)
                costLine(report)
                Text(breakdown(all)).font(.caption).foregroundStyle(.secondary)
                if report.total.total > 0 { cacheLine(report); shareBar(report) }
                ForEach(rows, id: \.key) { row in
                    Text(providerName(row.key) + "  " + l.compact(row.value.total) + "  —  " + breakdown(row.value)).font(.caption)
                }
                if report.total.total > 0 { breakdownLists(report) }
                seriesChart(series, label: "Tokens")
                    .chartYAxis { AxisMarks { value in
                        AxisGridLine(); AxisValueLabel { Text(l.compact(value.as(Double.self) ?? 0)) }
                    } }
                    .frame(height: 180)
            }.padding(4)
        }
    }

    private func costLine(_ report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(format: l.text("statsApiEquivalent"), l.usd(report.costUSD))).font(.title3.weight(.semibold))
                .help(l.text("statsApiNote"))
            Text(l.text("statsApiNote")).font(.caption2).foregroundStyle(.secondary)
            Text(l.priceTableDates).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if report.hasUnpriced {
                Text(String(format: l.text("statsUnpriced"), l.compact(report.unpricedTokens))).font(.caption2).foregroundStyle(.orange)
            }
            HStack(spacing: 10) {
                Text(String(format: l.text("statsCalls"), l.compact(Double(report.calls)))).font(.caption)
                Text(String(format: l.text("statsActive"), l.activeTime(minutes: report.activeMinutes))).font(.caption)
                    .help(l.text("statsActiveHelp"))
            }
        }
    }

    private func cacheLine(_ report: UsageReport) -> some View {
        var text = l.text("statsCacheHit") + " " + (report.cacheHitRate.map(l.percent) ?? "—")
        if report.cacheSavingsUSD > 0 { text += "  ·  " + String(format: l.text("statsCacheSaved"), l.usd(report.cacheSavingsUSD)) }
        return Text(text).font(.caption.weight(.semibold))
    }

    private func categoryColor(_ kind: UsageReport.Category.Kind) -> Color {
        switch kind {
        case .cacheRead: return .teal
        case .newInput: return .blue
        case .output: return .orange
        case .reasoning: return .purple
        }
    }

    /// One horizontal bar split by token category, with the percentages listed under it.
    private func shareBar(_ report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(l.text("statsTokenShare")).font(.caption2).foregroundStyle(.secondary)
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    ForEach(report.categories, id: \.kind) { category in
                        Rectangle().fill(categoryColor(category.kind))
                            .frame(width: max(0, geometry.size.width * category.share))
                            .help(l.categoryName(category.kind) + " " + l.percent(category.share))
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 3))
            }.frame(height: 14)
            // A grid instead of one row: long translations ("new input (incl. cache writes) 1.4%") wrap inside their own cell.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10, alignment: .topLeading)], alignment: .leading, spacing: 3) {
                ForEach(report.categories, id: \.kind) { category in
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Circle().fill(categoryColor(category.kind)).frame(width: 7, height: 7)
                        Text(l.categoryName(category.kind) + " " + l.percent(category.share)).font(.caption2)
                            .fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func lineText(_ line: UsageReport.Line, name: String) -> String {
        [name, l.percent(line.share), l.costText(line), String(format: l.text("statsCalls"), l.compact(Double(line.calls)))]
            .joined(separator: "  ·  ")
    }

    private func breakdownLists(_ report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l.text("statsByAgent")).font(.caption.weight(.semibold)).padding(.top, 4)
            ForEach(report.providers, id: \.id) { line in
                Text(lineText(line, name: line.provider == "local" ? l.text("statsLocal") : providerName(line.provider)) + (line.hasUnpriced ? " +" : "")).font(.caption)
                    .help(line.hasUnpriced ? String(format: l.text("statsUnpriced"), l.compact(line.unpricedTokens)) : "")
            }
            Text(l.text("statsByModel")).font(.caption.weight(.semibold)).padding(.top, 4)
            ForEach(Array(report.models.prefix(12)), id: \.id) { line in
                Text(lineText(line, name: l.modelName(line) + (line.provider == "local" ? "" : "  (" + providerName(line.provider) + ")")))
                    .font(.caption).help(l.modelName(line))
            }
        }
    }

    private func seriesChart(_ points: [TokenSeriesPoint], label: String) -> some View {
        Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                LineMark(x: .value("Time", Date(timeIntervalSince1970: point.start)), y: .value(label, point.tokens))
                    .foregroundStyle(by: .value("Provider", providerName(point.provider)))
                    .interpolationMethod(.monotone)
            }
        }
    }

    private func speedHeadline(_ speeds: [String: (tokensPerSecond: Double, outputTokens: Double, seconds: Double)]) -> String {
        speeds.sorted { $0.key < $1.key }
            .map { providerName($0.key) + " ≈" + l.number($0.value.tokensPerSecond, decimals: 0) + " tok/s" }
            .joined(separator: "  ·  ")
    }

    private func speedSection(since: Double, now: Double) -> some View {
        let speeds = model.store.outputSpeed(since: since, now: now)
        let series: [TokenSeriesPoint] = model.store.speedSeries(since: since, now: now, bucket: range.bucket)
        return GroupBox(l.text("outputSpeed") + " (tok/s)") {
            VStack(alignment: .leading, spacing: 6) {
                if speeds.isEmpty {
                    Text(l.text("collecting")).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(speedHeadline(speeds)).font(.headline)
                }
                seriesChart(series, label: "tok/s").frame(height: 140)
                Text(l.text("outputSpeedHelp")).font(.caption2).foregroundStyle(.secondary)
            }.padding(4)
        }
    }

    private func quotaLine(_ id: String, since: Double) -> Text {
        let title = l.relocalizedWindowTitle(model.store.shownTitle(windowID: id))
        guard let rate = model.store.quotaConsumptionPerHour(windowID: id, since: since) else {
            return Text(title + "  ·  " + l.text("collecting")).font(.caption).foregroundColor(.secondary)
        }
        let hour = l.unit(.hour, short: true), points = l.text("points")
        let perHour = "≈" + l.number(rate.perHour, decimals: 2) + " " + points + "/" + hour
        let consumed = l.number(rate.consumed, decimals: 0) + " " + points + " / " + l.number(rate.hours, decimals: 0) + " " + hour
        return Text(title + "  ·  " + perHour + "  ·  " + consumed).font(.caption)
    }

    private func quotaChart(since: Double) -> some View {
        let ids = model.store.quotaWindowIDs
        return Chart {
            ForEach(ids, id: \.self) { id in
                ForEach(model.store.quotaSeries(windowID: id, since: since), id: \.t) { sample in
                    LineMark(x: .value("Time", Date(timeIntervalSince1970: sample.t)), y: .value("Used %", sample.used))
                        .foregroundStyle(by: .value("Window", l.relocalizedWindowTitle(model.store.shownTitle(windowID: id))))
                }
            }
        }
        .chartYScale(domain: 0...100)
    }

    private func quotaSection(since: Double) -> some View {
        GroupBox(l.text("statsQuota")) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(model.store.quotaWindowIDs, id: \.self) { id in quotaLine(id, since: since) }
                quotaChart(since: since).frame(height: 180)
                Text(l.text("statsQuotaHelp")).font(.caption2).foregroundStyle(.secondary)
            }.padding(4)
        }
    }

    /// This Mac next to the published community medians (rows with 3 or more people), and why sharing matters.
    private var communitySection: some View {
        GroupBox(l.text("communityCompare")) {
            VStack(alignment: .leading, spacing: 6) {
                switch model.comparisonState {
                case .idle, .loading:
                    Text(l.text("communityLoading")).font(.caption).foregroundStyle(.secondary)
                case .failed:
                    Text(l.text("communityFailed")).font(.caption).foregroundStyle(.secondary)
                case .loaded where model.comparison.isEmpty:
                    Text(String(format: l.text("communityNone"), model.communityMinPeople, model.communityPeople)).font(.caption)
                case .loaded:
                    ForEach(Array(model.comparison.enumerated()), id: \.offset) { _, line in comparisonLine(line) }
                }
                Text(l.text(model.sharing ? "communityThanks" : "communityInvite")).font(.caption2).foregroundStyle(.secondary)
            }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func comparisonLine(_ line: CommunityComparison.Line) -> some View {
        let percent = line.percentDifference
        let speed = line.kind == .speed
        let value = { (v: Double) in speed ? self.l.number(v, decimals: 0) + " tok/s" : self.l.compact(v) }
        let key = percent < 5 ? "communitySame" : speed ? (line.ratio > 1 ? "communityFaster" : "communitySlower") : (line.ratio > 1 ? "communityMore" : "communityFewer")
        let verdict = String(format: l.text(key), percent)
        return VStack(alignment: .leading, spacing: 1) {
            Text(line.subject + "  ·  " + verdict).font(.caption.weight(.semibold))
            Text(String(format: l.text("communityDetail"), value(line.mine), value(line.median), line.people)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func breakdown(_ b: TokenBreakdown) -> String {
        [l.text("tokenInput") + " " + l.compact(b.input), l.text("tokenCacheRead") + " " + l.compact(b.cacheRead),
         l.text("tokenCacheWrite") + " " + l.compact(b.cacheWrite),
         l.text("tokenOutput") + " " + l.compact(b.output) + (b.reasoning > 0 ? " (" + l.text("tokenReasoning") + " " + l.compact(b.reasoning) + ")" : "")]
            .joined(separator: " · ")
    }
}

final class StatsWindowController: NSWindowController {
    init(model: StatsModel, title: String) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 700),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: StatsView(model: model))
        window.center()
        super.init(window: window)
    }
    required init?(coder: NSCoder) { fatalError("Not used") }
    func present() { showWindow(nil); NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil) }
}
