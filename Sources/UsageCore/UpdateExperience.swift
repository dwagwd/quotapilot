import Foundation

/// A short plain-text summary of a GitHub release body, shown before "Update now". The Windows/Linux tray has the same rules in C#
/// (`ReleaseNotes.Summary`) and both are tested with the same cases: markup is removed, at most eight lines and 600 characters are kept.
public enum ReleaseNotes {
    public static let maxCharacters = 600
    public static let maxLines = 8
    static let maxInput = 8000

    public static func summary(_ body: String?) -> String? {
        guard var text = body?.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"), !text.isEmpty else { return nil }
        if text.count > maxInput { text = String(text.prefix(maxInput)) }
        func replace(_ pattern: String, _ template: String, in value: String, options: NSRegularExpression.Options = []) -> String {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return value }
            return regex.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: template)
        }
        // Format controls (bidi overrides, zero-width marks) could reorder the text next to a "verified" label; the joiner stays for emoji.
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.properties.generalCategory != .format || $0.value == 0x200D }))
        text = replace(#"<!--[\s\S]*?-->"#, "", in: text)
        text = replace(#"<!--[\s\S]*$"#, "", in: text)   // a comment the input cut off
        text = replace(#"!\[[^\]]*\]\([^)]*\)"#, "", in: text)
        text = replace(#"\[([^\]]+)\]\([^)]*\)"#, "$1", in: text)
        text = replace(#"<[^>]+>"#, "", in: text)
        var lines: [String] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            line = replace(#"^\s{0,3}#{1,6}\s*"#, "", in: line)
            line = replace(#"^\s*[-*+]\s+"#, "• ", in: line)
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "`", with: "")
            line = line.trimmingCharacters(in: .whitespaces)
            if !line.isEmpty { lines.append(line) }
        }
        guard !lines.isEmpty else { return nil }
        var truncated = false
        if lines.count > maxLines { lines = Array(lines.prefix(maxLines)); truncated = true }
        var result = lines.joined(separator: "\n")
        if result.count > maxCharacters {
            let cut = String(result.prefix(maxCharacters))
            result = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut)
            truncated = true
        }
        return truncated ? result + "…" : result
    }
}

/// What the daily check does about a newer release when "Install updates automatically" is on. Pure, and the same table as
/// `AutoUpdatePolicy` in the tray (C#).
public enum AutoUpdate {
    public enum Decision: Equatable {
        /// Download, verify and install (Windows installer copies only).
        case install
        /// Only tell the person (Homebrew, the macOS app, Linux, a zip copy, a pre-release Homebrew cannot carry, or an install that failed before).
        case notifyOnly
        /// Nothing now (setting off, nothing newer) or not yet (not idle: asked again at the next check).
        case skip
    }

    /// `updateChecks` is "Check for updates automatically": with it off nothing is downloaded either. A pre-release is only ever announced.
    public static func decide(enabled: Bool, updateChecks: Bool = true, newerAvailable: Bool, kind: InstallKind, idle: Bool, failedBefore: Bool, prerelease: Bool = false) -> Decision {
        guard enabled, updateChecks, newerAvailable else { return .skip }
        guard kind == .windowsInstaller else { return .notifyOnly }
        if prerelease || failedBefore { return .notifyOnly }   // a failed or half-verified attempt is never repeated unasked: Retry is the person's
        return idle ? .install : .skip
    }
}

/// "Updated to X.Y.Z" after a restart: the version of the last run is remembered and compared with this one.
public enum UpdatedNotice {
    public static func check(previous: String?, current: String) -> String? {
        guard let previous, !previous.isEmpty, UpdateVersion.canCompare(current), UpdateVersion.canCompare(previous),
              UpdateVersion.isNewer(current, than: previous) else { return nil }
        return current
    }
}

/// "Report a problem": the diagnostics are copied to the clipboard and the repository's bug form is opened in the browser. Nothing is sent
/// by QuotaPilot, and the address carries no personal data.
public enum ReportProblem {
    public static let issueURL = URL(string: "https://github.com/dwagwd/quotapilot/issues/new?template=bug_report.yml")!
}
