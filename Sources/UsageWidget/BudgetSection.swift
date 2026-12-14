import AppKit
import SwiftUI
import UsageCore

/// "Budget by model" for the Codex 5-hour and weekly windows (docs/PLAN-model-budget.md, B3). Always labelled as an estimate; for a window
/// without enough data it shows one line and no numbers. Shown in the Stats window only: it never reaches the collapsed card, routing or
/// notifications. System fonts, the 8 pt grid, semantic colors (light and dark), SF Symbols; no animation, so Reduce Motion needs no case.
struct BudgetSectionView: View {
    let panel: BudgetPanel

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(panel.windows, id: \.id) { BudgetWindowView(window: $0, usedByModel: panel.usedByModel) }
                Text(panel.rates).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(8).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(panel.title, systemImage: "chart.bar.xaxis")
        }
    }
}

struct BudgetWindowView: View {
    let window: BudgetPanel.Window
    let usedByModel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(window.title).font(.headline)
                EstimateBadge(label: window.estimateLabel)
            }
            if let notEnough = window.notEnough {
                Text(notEnough).font(.caption).foregroundStyle(.secondary)
            } else {
                // The estimate label is repeated beside each group of converted figures, so it is in view wherever the section is scrolled to.
                HStack(spacing: 8) { Text(usedByModel).font(.caption).foregroundStyle(.secondary); Spacer(minLength: 8); EstimateBadge(label: window.estimateLabel) }
                ForEach(Array(window.usedRows.enumerated()), id: \.offset) { _, row in BudgetBar(row: row, tint: Color(nsColor: .controlAccentColor)) }
                if let row = window.unexplained { BudgetBar(row: row, tint: Color(nsColor: .tertiaryLabelColor)) }
                if let left = window.left {
                    HStack(spacing: 8) { Text(left).font(.callout.weight(.semibold)); Spacer(minLength: 8); EstimateBadge(label: window.estimateLabel) }.padding(.top, 8)
                }
                ForEach(Array(window.outlook.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.name).font(.caption)
                        Spacer(minLength: 8)
                        Text(row.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel(row.name).accessibilityValue(row.detail)
                }
                Text(window.calibration).font(.caption2).foregroundStyle(.secondary)
                ForEach(Array(window.notes.enumerated()), id: \.offset) { _, note in
                    Label(note, systemImage: "info.circle").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One percent bar: name and value on top, a rounded bar under them. VoiceOver reads the name and the value, not the drawing.
struct BudgetBar: View {
    let row: BudgetPanel.Row
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.name).font(.caption).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(row.detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: .quaternaryLabelColor))
                    Capsule().fill(tint).frame(width: max(0, min(proxy.size.width, proxy.size.width * CGFloat((row.percent ?? 0) / 100))))
                }
            }.frame(height: 8)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(row.name).accessibilityValue(row.detail)
    }
}

/// The "Estimate" tag: a small capsule with a plus-minus symbol.
struct EstimateBadge: View {
    let label: String
    var body: some View {
        Label(label, systemImage: "plusminus").font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(Color(nsColor: .quaternaryLabelColor)))
            .accessibilityLabel(label)
    }
}
