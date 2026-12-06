import Foundation

/// How the "All agents" token total of the card is shown. The total is the sum of the tokens that the Codex and Claude Code session logs
/// **on this computer** hold for the observation window. A computer whose agents run elsewhere (a Windows PC whose Codex and Claude
/// sessions run remotely on a Mac) has nothing to sum, and "0" would claim that no tokens were used. Zero is therefore shown as "—",
/// with the reason in the tooltip. A real number is never replaced.
public enum TokenTotalDisplay {
    /// Whether the total is a number worth showing: finite and above zero.
    public static func isKnown(_ total: Double) -> Bool { total.isFinite && total > 0 }

    /// The total as compact text, or "—" when nothing was logged here.
    public static func text(_ total: Double, _ l: L10n) -> String { isKnown(total) ? l.compact(total) : "—" }

    /// The card title: "All agents 766.6M", or "All agents —".
    public static func title(_ total: Double, _ l: L10n) -> String { l.text("allAgents") + " " + text(total, l) }

    /// The tooltip line that explains a "—"; nil when the total is a number.
    public static func reason(_ total: Double, _ l: L10n) -> String? { isKnown(total) ? nil : l.text("noLocalTokens") }
}
