import Foundation

/// "Show quota as: Used / Remaining": one setting, stored in the shared settings (`quotapilot config quota-display used|remaining`), applied
/// the same way to every agent and window by the macOS card, the Windows/Linux tray and `quotapilot status`. Only what is shown changes:
/// the stored readings, the router, the history and the alerts (which fire on the used percentage and say "used") keep their own meaning.
/// The C# tray (`QuotaDisplay`) holds the same rules and the same test cases.
public enum QuotaDisplay: String, Codable, CaseIterable, Equatable {
    case used, remaining

    /// What every version before this setting showed.
    public static let `default`: QuotaDisplay = .used

    /// "used" or "remaining" (any case); nil for anything else, so a misspelt value is never stored.
    public static func parse(_ text: String?) -> QuotaDisplay? {
        guard let text else { return nil }
        return QuotaDisplay(rawValue: text.trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// The percentage to show for a window that is `used` percent used: the used share, or what is left of 100. Clamped to 0...100.
    public func shown(used: Double) -> Double {
        let clamped = min(100, max(0, used))
        return self == .used ? clamped : 100 - clamped
    }

    /// The number for a bar's fill (0...100): the same share as the text, so a bar and its number always agree.
    public func barValue(used: Double) -> Double { shown(used: used) }

    /// "61%" or "39%". `estimate` puts "≈" in front (the Claude desktop estimate is approximate in either mode). `long` adds the word
    /// ("39% left") in remaining mode, for places with no second number next to it; used mode never gets a word (it is what was always shown).
    public func percentText(used: Double, _ l: L10n, estimate: Bool = false, long: Bool = false) -> String {
        let number = (estimate ? "≈" : "") + Self.roundedPercent(shown(used: used), l) + "%"
        return self == .remaining && long ? number + " " + l.text("remaining") : number
    }

    /// A percentage rounded half away from zero (12.5 -> 13), the way the Windows/Linux tray rounds. `%.0f` would round half to even (12.5 -> 12).
    public static func roundedPercent(_ value: Double, _ l: L10n) -> String {
        l.number(value.rounded(.toNearestOrAwayFromZero), decimals: 0)
    }

    /// The other reading, for a tooltip that shows both: "39% left" in used mode, "61% used" in remaining mode.
    public func complementText(used: Double, _ l: L10n) -> String {
        switch self {
        case .used: return Self.roundedPercent(100 - min(100, max(0, used)), l) + "% " + l.text("remaining")
        case .remaining: return Self.roundedPercent(min(100, max(0, used)), l) + "% " + l.text("quotaDisplayUsed").lowercased()
        }
    }

    /// A remaining amount whose unit is not a percentage ("1.2K left"): it is already a remaining figure, so it reads the same in both modes.
    public func amountText(remaining amount: Double, _ l: L10n) -> String { l.compact(amount) + " " + l.text("remaining") }
}

public extension WidgetSettings {
    /// "Show quota as"; used unless the person chose remaining. An unknown stored value reads as the default.
    var quotaDisplayMode: QuotaDisplay {
        get { QuotaDisplay.parse(quotaDisplay) ?? .default }
        set { quotaDisplay = newValue == .default ? nil : newValue.rawValue }
    }
}
