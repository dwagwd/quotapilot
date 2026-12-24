import Charts
import SwiftUI
import UsageCore

/// What a full plan-wide quota window was worth at API list price, from this computer's history.
struct WindowValueSection: View {
    @ObservedObject var model: StatsModel
    let l: L10n

    var body: some View {
        GroupBox(l.text("valueTitle")) {
            VStack(alignment: .leading, spacing: 8) {
                if let values = model.windowValues {
                    if values.isEmpty { Text(l.text("collecting")).font(.caption).foregroundStyle(.secondary) }
                    ForEach(values, id: \.windowID) { row($0) }
                } else {
                    ProgressView().controlSize(.small)
                }
                if model.historyOff { Text(l.text("valueHistoryOff")).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                Text(String(format: l.text("valuePeriod"), String(Int(QuotaValue.lookbackDays)))).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(l.text("valueScope")).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(l.text("valueCaveat")).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Text(l.priceTableDates).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Desktop-app estimates are never recorded as quota readings, so they have no stored title.
    private func title(_ windowID: String) -> String {
        switch windowID {
        case ClaudeDesktopUsage.fiveHourID: return "Claude · " + l.duration(300)
        case ClaudeDesktopUsage.sevenDayID: return "Claude · " + l.duration(10080)
        default: return l.relocalizedWindowTitle(model.store.shownTitle(windowID: windowID))
        }
    }

    private func row(_ value: WindowValue) -> some View {
        let segments = String(value.segments), points = l.number(value.observedPercent, decimals: 0)
        return VStack(alignment: .leading, spacing: 2) {
            Text(title(value.windowID)).font(.caption.weight(.semibold))
            if let low = value.lowUSD, let high = value.highUSD {
                Text(value.medianUSD.map { String(format: l.text("valueFull"), l.usd($0), l.usd(low), l.usd(high)) }
                     ?? String(format: l.text("valueRange"), l.usd(low), l.usd(high))).font(.title3.weight(.semibold))
                Text(String(format: l.text("valueBasis"), segments, points)).font(.caption2).foregroundStyle(.secondary)
            } else {
                Text(String(format: l.text("valueNotEnough"), segments, points)).font(.caption).foregroundStyle(.secondary)
            }
            if value.estimated { Text(l.text("valueEstimated")).font(.caption2).foregroundStyle(.orange) }
            if value.skippedSegments > 0 {
                Text(String(format: l.text("valueSkippedSegments"), String(value.skippedSegments))).font(.caption2).foregroundStyle(.secondary)
            }
            if value.unpricedSegments > 0 {
                Text(String(format: l.text("valueUnpricedSegments"), String(value.unpricedSegments))).font(.caption2).foregroundStyle(.orange)
            }
            if value.mostlyUnpriced {
                Text(String(format: l.text("valueUnpriced"), l.percent(value.unpricedShare))).font(.caption2).foregroundStyle(.orange)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Stacked daily bars per model; pointing at a day lists that day's models with tokens and cost.
struct DailyModelSection: View {
    let rows: [DailyModelUsage]
    let l: L10n
    let providerName: (String) -> String
    @State private var selectedDay: Double?

    private static let shownModels = 6

    private func name(_ row: DailyModelUsage) -> String {
        switch row.model {
        case nil: return providerName(row.provider) + " · " + l.text("statsUnknownModel")
        case .some(ModelKey.other): return l.text("statsOtherModels")
        case let model?: return model
        }
    }

    /// The biggest models over the whole range keep their own colour; the rest share one.
    private var topNames: [String] {
        var totals: [String: Double] = [:]
        for row in rows { totals[name(row), default: 0] += row.usage.total }
        return totals.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(Self.shownModels).map(\.key)
    }

    var body: some View {
        let top = topNames, other = l.text("statsOtherModels")
        GroupBox(l.text("dailyTitle")) {
            VStack(alignment: .leading, spacing: 6) {
                if rows.isEmpty {
                    Text(l.text("collecting")).font(.caption).foregroundStyle(.secondary)
                } else {
                    chart(top: top, other: other)
                    detail
                }
            }.padding(4).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func chart(top: [String], other: String) -> some View {
        let ranked = top.filter { $0 != other }
        let hasOther = rows.contains { !ranked.contains(name($0)) }
        let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]
        return Chart {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                BarMark(x: .value("Day", Date(timeIntervalSince1970: row.day), unit: .day), y: .value("Tokens", row.usage.total))
                    .foregroundStyle(by: .value("Model", top.contains(name(row)) ? name(row) : other))
                    .opacity(selectedDay == nil || selectedDay == row.day ? 1 : 0.4)
            }
        }
        .chartForegroundStyleScale(domain: ranked + (hasOther ? [other] : []), range: Array(colors.prefix(ranked.count)) + (hasOther ? [.gray] : []))
        .chartYAxis { AxisMarks { value in
            AxisGridLine(); AxisValueLabel { Text(l.compact(value.as(Double.self) ?? 0)) }
        } }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let point) = phase else { selectedDay = nil; return }
                        let plot = geometry[proxy.plotAreaFrame]
                        guard plot.contains(point), let date: Date = proxy.value(atX: point.x - plot.origin.x) else { selectedDay = nil; return }
                        let day = Calendar.current.startOfDay(for: date).timeIntervalSince1970
                        selectedDay = rows.contains(where: { $0.day == day }) ? day : nil
                    }
            }
        }
        .frame(height: 200)
    }

    /// The day pointed at, or the latest one.
    @ViewBuilder
    private var detail: some View {
        let day = selectedDay.flatMap { picked in rows.contains { $0.day == picked } ? picked : nil } ?? rows.last?.day
        if let day {
            let models = rows.filter { $0.day == day }
            let tokens = models.reduce(0) { $0 + $1.usage.total }
            let date = Date(timeIntervalSince1970: day).formatted(.dateTime.month().day().weekday().locale(l.locale))
            Text(date + "  ·  " + l.compact(tokens) + "  ·  " + l.dailyCost(models)).font(.caption.weight(.semibold))
            ForEach(Array(models.prefix(8).enumerated()), id: \.offset) { _, row in
                Text(name(row) + "  ·  " + l.compact(row.usage.total) + "  ·  " + (row.costUSD == nil ? l.text(ModelIdentity.isLocal(row.model) ? "statsLocal" : "statsNotPriced") : l.dailyCost([row])))
                    .font(.caption)
            }
            if models.count > 8 {
                let rest = Array(models.dropFirst(8))
                Text(l.text("statsOtherModels") + "  ·  " + l.compact(rest.reduce(0) { $0 + $1.usage.total })
                     + "  ·  " + l.dailyCost(rest)).font(.caption)
            }
            Text(l.text("dailyHover")).font(.caption2).foregroundStyle(.secondary)
            Text(l.priceTableDates).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
