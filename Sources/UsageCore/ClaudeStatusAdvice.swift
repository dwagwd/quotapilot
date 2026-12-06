import Foundation

/// What to tell the person about Claude Code's status line, decided from facts on this computer only. The status line is how Claude
/// quota reaches QuotaPilot: Claude Code runs it after a reply, so it works only on the computer where Claude Code itself runs. A PC
/// whose Claude sessions run remotely on another computer has `~/.claude` (even with hundreds of old log files) but no live session, and
/// "connect the status line" is advice that cannot work there. The C# tray (`ClaudeAdvice`) holds the same rules and the same test cases.
public enum ClaudeStatusAdvice {
    /// Session files newer than this many days mean Claude Code runs here.
    public static let recentDays = 14

    /// What `statusLine` holds in Claude Code's settings file.
    public enum Slot: String, Equatable {
        /// No `statusLine` (or an empty object): QuotaPilot may add its bridge.
        case free
        /// A command of the person's own (the bridge wraps it and keeps it working).
        case command
        /// QuotaPilot's bridge is already there.
        case bridge
        /// A `statusLine` that is not a command object (`false`, a string, another type): never replaced.
        case occupied
    }

    public enum State: String, Equatable {
        /// No Claude Code folder on this computer: nothing to say.
        case notInstalled
        /// A reading arrived.
        case connected
        /// Claude Code is here but no recent session ran here: the status line cannot report from this computer.
        case remote
        /// The status line is used by something QuotaPilot never replaces.
        case occupied
        /// The bridge is connected and the next Claude Code reply will write the first reading.
        case waiting
        /// Claude Code runs here and the slot is free: connect it.
        case available
    }

    /// The state, most specific cause first: "not used here" beats "occupied" and "connect it", because neither can work on a computer
    /// that does not run Claude Code.
    public static func state(installed: Bool, recentSessions: Bool, slot: Slot, hasReading: Bool) -> State {
        if !installed { return .notInstalled }
        if hasReading { return .connected }
        if !recentSessions { return .remote }
        if slot == .occupied { return .occupied }
        if slot == .bridge { return .waiting }
        return .available
    }

    /// Why automatic connection leaves an agent alone, as a fixed code for the log; nil when it will connect it.
    public static func skipReason(installed: Bool, slot: Slot) -> String? {
        if !installed { return "notInstalled" }
        if slot == .bridge { return "alreadyConnected" }
        if slot == .occupied { return "statusLineOccupied" }
        return nil
    }

    /// The slot from the settings file's bytes (nil = no file). Only the `statusLine` field is looked at; nothing else is kept.
    public static func slot(settingsJSON data: Data?, provider: String = "claude") -> Slot {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = object["statusLine"] else { return .free }
        guard let fields = status as? [String: Any] else { return .occupied }
        if let command = fields["command"] as? String, isBridge(command: command, provider: provider) { return .bridge }
        if let type = fields["type"] as? String, type != "command" { return .occupied }
        return fields.isEmpty ? .free : .command
    }

    /// How many session files the scan looks at at most (see `hasRecentSessions`).
    public static let defaultFileLimit = 200_000

    /// The line `quotapilot status` prints for each state (English, like the other Claude lines); nil when there is nothing to say. The "desktop estimate"
    /// clause is there only when an estimate is really shown (not on Linux, without the Claude desktop app, or with claude-desktop off).
    public static func statusLine(for state: State, hasEstimate: Bool) -> String? {
        switch state {
        case .notInstalled, .connected: return nil
        case .available: return "Claude: no data yet. Connect the Claude Code status line (QuotaPilot app or tray: Connect agents)."
        case .waiting: return "Claude: the Claude Code status line is connected; quota appears after the next Claude Code reply on this computer."
        case .remote:
            return "Claude: Claude Code does not seem to run on this computer (no recent local session files). Its status line only works where Claude Code itself runs"
                + (hasEstimate ? ", so the desktop estimate is shown here" : "") + ". QuotaPilot on the computer that runs Claude Code shows the real quota."
        case .occupied: return "Claude: the Claude Code status line is used by another tool and is never replaced; see docs/providers.md to add the QuotaPilot bridge by hand."
        }
    }

    /// A command that runs `…/bridges/<provider>-statusline.py` from QuotaPilot's state folder (either slash).
    public static func isBridge(command: String, provider: String) -> Bool {
        let normalized = command.replacingOccurrences(of: "\\", with: "/").lowercased()
        return normalized.contains("/bridges/" + provider + "-statusline.py")
    }

    /// Whether any session file below `root` (Claude Code's `projects` folder) was changed in the last `recentDays`; `now` in seconds.
    /// Looks at file times only, never at contents. The scan stops at the first recent file, whatever order the folders list their files in, so the limit only
    /// matters on a computer with no recent file; it is high so that thousands of old subagent transcripts cannot hide a recent session.
    public static func hasRecentSessions(root: String, now: Double, fileLimit: Int = defaultFileLimit,
                                         modified: (String) -> Double? = { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate].flatMap { $0 as? Date }?.timeIntervalSince1970 },
                                         entries: (String) -> [LocatorFileSystem.Entry] = LocatorFileSystem.real.entries) -> Bool {
        let since = now - Double(recentDays) * 86400
        var seen = 0
        func walk(_ dir: String, _ depth: Int) -> Bool {
            for entry in entries(dir) {
                if seen >= fileLimit { return false }
                let path = dir + "/" + entry.name
                if entry.isDirectory { if depth > 0, walk(path, depth - 1) { return true } }
                else if entry.name.hasSuffix(".jsonl") {
                    seen += 1
                    if let time = modified(path), time >= since { return true }
                }
            }
            return false
        }
        return walk(root, 3)
    }
}
