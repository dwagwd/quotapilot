import Foundation

/// The mood of the quota companion ("Pilot", 0.10.0): one word for how much quota is left, decided by the tightest window among the
/// windows the card shows. Pure: no clock, no files; the app and the CLI pass the readings in. The C# tray holds the same rule later (C4).
///
/// Rule (the 0.9.22 rule, reused through `QuotaWindowSelection.tightest`): windows are never added together; an exact, fresh reading
/// decides, an estimate (Claude desktop app) never does; the window with the highest used share wins (a reached limit counts as 100).
///  - grounded: the deciding window has its limit reached, or is exactly 100% used (the share left is rounded to a whole percent first, and never printed as 0 below 100% used)
///  - worried: under 20% left
///  - alert: 20% to 50% left (both ends included)
///  - cruising: more than 50% left (all on the rounded share)
///  - celebrating: a reset of a shown window was seen within `celebrationWindow` seconds (beats everything but grounded)
///  - unknown: no fresh exact reading of a shown window
public enum CompanionMood: String, CaseIterable, Equatable {
    case cruising, alert, worried, grounded, celebrating, unknown

    /// How long after a seen reset the companion celebrates (five minutes, inclusive).
    public static let celebrationWindow: Double = 300
    /// More than this share left is cruising; this share and below is alert.
    public static let cruisingAboveLeft: Double = 50
    /// Less than this share left is worried; this share and above is alert.
    public static let worriedBelowLeft: Double = 20
}

/// A reset the app has seen (`QuotaResetTracker.observe` returns them), kept by the app for the celebration window.
public struct CompanionReset: Equatable {
    public var windowID: String
    public var at: Double
    /// The hashed account the reset was seen under (Codex only); nil for agents without an account key. A Codex reset only counts while that
    /// account is still the one the readings show (`CompanionResetLog.observe`), so a switch of account never celebrates the old one's reset.
    public var account: String?
    public init(windowID: String, at: Double, account: String? = nil) { self.windowID = windowID; self.at = at; self.account = account }
}

public struct CompanionState: Equatable {
    public var mood: CompanionMood
    /// The window that decided the mood (the tightest one, or the one that just reset); nil for `unknown`.
    public var windowID: String?
    /// That window's next reset time (epoch seconds), when known.
    public var resetsAt: Double?
    /// The agent and window length of the deciding window, for the mood line; nil for `unknown`.
    public var agentName: String?
    public var windowDurationMins: Int?
    /// Share left (0...100) of the deciding window; nil for `unknown`.
    public var leftPercent: Double?
    public init(mood: CompanionMood, windowID: String? = nil, resetsAt: Double? = nil, agentName: String? = nil,
                windowDurationMins: Int? = nil, leftPercent: Double? = nil) {
        self.mood = mood; self.windowID = windowID; self.resetsAt = resetsAt; self.agentName = agentName
        self.windowDurationMins = windowDurationMins; self.leftPercent = leftPercent
    }
}

public enum Companion {
    /// The share left as the line prints it: whole percent, half away from zero. The mood is decided on this same number, so what is printed
    /// never disagrees with the mood (99.5% used is "1% left", worried; 49.6% used is "50% left", alert).
    /// 0 only at exactly 100% used; anything below that prints at least 1, so "0% left" always means grounded.
    static func leftRounded(_ used: Double) -> Double { used >= 100 ? 0 : max(1, (100 - used).rounded(.toNearestOrAwayFromZero)) }

    /// Fixed display names of the agents (never a window's own, provider-supplied name; QP-A-4). Empty for an id of no known agent.
    public static func agentName(windowID: String?) -> String {
        let id = windowID.map { AgentRouter.agentID(windowID: $0) } ?? ""
        return ["codex": "Codex", "claude": "Claude", "antigravity": "Antigravity", "cursor": "Grok Build", "grok": "Grok Build TUI"][id] ?? ""
    }

    /// The window ids that are part of the product: an agent, then a known slot. Anything else (a limit id a provider chose, a model-only bucket)
    /// is output as an opaque `<agent>:x<hash>` id.
    private static let knownAgents: Set<String> = ["codex", "codex_spark", "claude", "antigravity", "cursor", "grok"]
    private static let knownSlots: Set<String> = ["primary", "secondary", "five_hour", "seven_day", "desktop", "weekly", "other"]

    /// The window id as it may appear in `status --json`: the known shapes (`codex:primary`, `claude:five_hour:primary`) as they are; anything
    /// else, such as text a provider put into a limit id, becomes `<agent>:x<8 hex>`, a salted hash (the persistent install salt) of the plain id (the account part of a tracker
    /// key is dropped first). It is stable for one install and different for every distinct window, so consumers that key pace and alert state
    /// by it (the CLI, the widget, the tray) never merge two windows, and the text itself is never published. `salt` is a test seam.
    public static func publicWindowID(_ id: String, salt: String? = nil) -> String {
        let plain = plainID(id)
        let parts = plain.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if let first = parts.first, knownAgents.contains(first), parts.count >= 2, parts.count <= 3, parts.dropFirst().allSatisfy({ knownSlots.contains($0) }) { return parts.joined(separator: ":") }
        return AgentRouter.agentID(windowID: id) + ":x" + String(Portable.sha256Hex((salt ?? installSalt) + "|window|" + plain).prefix(8))
    }

    /// The installation salt (`InstallSalt`), read once per process; the file is created on first use and never depends on history recording.
    private static var installSalt: String { InstallSalt.processValue() }

    /// The words a window's name may be made of for output: product and agent names, the model words every family shares, and the words
    /// that describe a window. A name with any other word (a project or deployment name a provider put there) is replaced by the agent's
    /// fixed name.
    private static let nameWords: Set<String> = Set(["codex", "claude", "antigravity", "cursor", "grok", "build", "tui", "gemini", "gpt", "spark", "desktop", "app", "estimate",
        "weekly", "week", "daily", "day", "hour", "hours", "window", "limit", "session", "primary", "secondary", "plus", "pro", "team", "free",
        "five", "seven", "opus", "sonnet", "haiku", "flash", "lite", "ultra", "thinking", "code", "fast", "heavy", "mini", "nano", "max", "preview",
        "turbo", "latest", "astra", "sol", "terra", "luna", "and", "of", "the"])

    /// A window's name for output: a short name made only of known words and version numbers, else the agent's fixed one.
    public static func publicWindowName(_ item: WindowItem) -> String {
        let fallback = agentName(windowID: item.id)
        guard item.name.utf8.count <= 40 else { return fallback }
        let words = item.name.split(separator: " ", omittingEmptySubsequences: true).map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "()[],:")) }
        guard !words.isEmpty, words.count <= 6 else { return fallback }
        let allowed = words.allSatisfy { word in
            nameWords.contains(word) || ModelIdentity.publicSuffixes.contains(word)
                || word.range(of: #"^\d{1,3}(\.\d{1,2})?(h|d|w|m|-hour|-day)?$"#, options: .regularExpression) != nil
        }
        return allowed ? item.name : fallback
    }

    /// The tracker keys a window as `id|account`; resets are matched on the plain window id.
    static func plainID(_ id: String) -> String { String(id.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first ?? "") }

    /// - Parameters:
    ///   - items: every window known; `ticked`, `current` and `mode` choose the windows shown exactly as the card does (`QuotaWindowSelection.groups`).
    ///   - resets: resets seen recently (older ones are ignored).
    ///   - ticked: the windows ticked in Settings (the CLI passes `settings.options.windowIDs`); `current` is the card's selected window (the CLI has none).
    ///   - isStale: the caller's staleness rule; the default is `isBridgeStale` or routing not verified. The app passes its own (a failed Codex poll).
    public static func state(items: [WindowItem], ticked: [String] = [], current: String? = nil, mode: WindowsPerAgent = .all,
                             resets: [CompanionReset] = [], now: Double, isStale customStale: ((WindowItem) -> Bool)? = nil) -> CompanionState {
        let isStale: (WindowItem) -> Bool = customStale ?? { $0.isBridgeStale(now: now) || !$0.bridgeRoutingVerified }
        let shown = QuotaWindowSelection.groups(items: items, ticked: ticked, current: current, mode: mode, isStale: isStale).flatMap { $0 }
        // A reset window is usually the one *Tightest only* hides (it has the lowest used share), so resets are matched against every window
        // of the agents the card shows.
        let ofShownAgents = QuotaWindowSelection.groups(items: items, ticked: ticked, current: current, mode: .all, isStale: isStale).flatMap { $0 }
        let usable = shown.filter { !$0.isEstimate && !isStale($0) && QuotaWindowSelection.effectiveUsed($0) != nil }
        let decider = QuotaWindowSelection.tightest(usable, isStale: isStale)

        func state(_ mood: CompanionMood, _ item: WindowItem?) -> CompanionState {
            guard let item else { return CompanionState(mood: mood) }
            let used = QuotaWindowSelection.effectiveUsed(item)
            return CompanionState(mood: mood, windowID: item.id, resetsAt: item.window.resetsAt, agentName: agentName(windowID: item.id),
                                  windowDurationMins: item.window.windowDurationMins, leftPercent: used.map { leftRounded($0) })
        }

        let grounded = decider.map { $0.limitReached || (QuotaWindowSelection.effectiveUsed($0).map { leftRounded($0) <= 0 } ?? false) } ?? false
        if grounded { return state(.grounded, decider) }

        // A reset seen within the window, on a window the card shows; the newest wins.
        if now.isFinite,
           let hit = resets.filter({ $0.at.isFinite && $0.at <= now + 5 && now - $0.at <= CompanionMood.celebrationWindow })
            .sorted(by: { $0.at > $1.at })
            .compactMap({ reset in ofShownAgents.first { $0.id == plainID(reset.windowID) && !$0.isEstimate && !isStale($0) && QuotaWindowSelection.effectiveUsed($0) != nil } }).first {
            return state(.celebrating, hit)
        }

        guard let decider, let used = QuotaWindowSelection.effectiveUsed(decider) else { return CompanionState(mood: .unknown) }
        let left = leftRounded(used)
        let mood: CompanionMood = left > CompanionMood.cruisingAboveLeft ? .cruising : left >= CompanionMood.worriedBelowLeft ? .alert : .worried
        return state(mood, decider)
    }

    /// The `companion` object of `status --json` (additive: `mood`, `window`, `resetsAt`).
    public static func jsonObject(_ state: CompanionState) -> [String: Any] {
        ["mood": state.mood.rawValue, "window": state.windowID.map { publicWindowID($0) } ?? NSNull(), "resetsAt": state.resetsAt ?? NSNull()]
    }
}

extension L10n {
    /// The window length as a short tag in the interface language ("5h", "週"); empty when the length is unknown.
    public func companionWindowTag(_ minutes: Int?) -> String {
        guard let m = minutes, m > 0 else { return "" }
        if m == 10080 { return text("weekTag") }
        if m % 1440 == 0 { return "\(m / 1440)" + text("dayShort") }
        if m % 60 == 0 {
            // Chinese writes the full word (5小時), as the reset headline does; the one-character 時 reads as "o'clock" on its own.
            switch code {
            case "zh-Hant": return "\(m / 60)小時"
            case "zh-Hans": return "\(m / 60)小时"
            default: return "\(m / 60)" + text("hourShort")
            }
        }
        return "\(m)" + text("minuteShort")
    }

    /// "Pilot is cruising: Codex 5h has 72% left." in the interface language; a grounded line adds when the window resets.
    public func companionLine(_ state: CompanionState, now: Double? = nil) -> String {
        let left = state.leftPercent.map { String(Int($0)) } ?? ""
        var line = text("companion." + state.mood.rawValue)
            .replacingOccurrences(of: "{agent}", with: state.agentName ?? "")
            .replacingOccurrences(of: "{window}", with: companionWindowTag(state.windowDurationMins))
            .replacingOccurrences(of: "{left}", with: left)
            .replacingOccurrences(of: "  ", with: " ")
        if state.mood == .grounded, let now, let reset = state.resetsAt, reset > now {
            line += " " + text("companion.back").replacingOccurrences(of: "{time}", with: countdown(reset, now: now))
        }
        return line
    }
}

let companionTranslations: [String: [String: String]] = [
    "companion.cruising": ["en": "Pilot is cruising: {agent} {window} has {left}% left.", "zh-Hant": "Pilot 巡航中：{agent} {window} 還剩 {left}%。", "zh-Hans": "Pilot 巡航中：{agent} {window} 还剩 {left}%。", "ja": "Pilot は順調に飛行中: {agent} {window} は残り {left}%。", "ko": "Pilot 순항 중: {agent} {window} 남은 한도 {left}%.", "es": "Pilot navega tranquilo: a {agent} {window} le queda el {left}%.", "fr": "Pilot file tranquillement : {agent} {window} a encore {left} %.", "de": "Pilot fliegt entspannt: {agent} {window} hat noch {left} %.", "pt-BR": "O Pilot está em cruzeiro: {agent} {window}, restam {left}%.", "it": "Pilot è in crociera: {agent} {window} ha ancora il {left}%."],
    "companion.alert": ["en": "Pilot is alert: {agent} {window} has {left}% left.", "zh-Hant": "Pilot 提高警覺：{agent} {window} 還剩 {left}%。", "zh-Hans": "Pilot 提高警觉：{agent} {window} 还剩 {left}%。", "ja": "Pilot は警戒中: {agent} {window} は残り {left}%。", "ko": "Pilot 경계 중: {agent} {window} 남은 한도 {left}%.", "es": "Pilot está alerta: a {agent} {window} le queda el {left}%.", "fr": "Pilot est attentif : {agent} {window} a encore {left} %.", "de": "Pilot ist wachsam: {agent} {window} hat noch {left} %.", "pt-BR": "O Pilot está em alerta: {agent} {window}, restam {left}%.", "it": "Pilot è in allerta: {agent} {window} ha ancora il {left}%."],
    "companion.worried": ["en": "Pilot is worried: {agent} {window} has only {left}% left.", "zh-Hant": "Pilot 擔心了：{agent} {window} 只剩 {left}%。", "zh-Hans": "Pilot 担心了：{agent} {window} 只剩 {left}%。", "ja": "Pilot は心配そう: {agent} {window} は残り {left}% だけ。", "ko": "Pilot 걱정 중: {agent} {window} 남은 한도 {left}%뿐.", "es": "Pilot está preocupado: a {agent} {window} solo le queda el {left}%.", "fr": "Pilot s’inquiète : {agent} {window} n’a plus que {left} %.", "de": "Pilot macht sich Sorgen: {agent} {window} hat nur noch {left} %.", "pt-BR": "O Pilot está preocupado: {agent} {window}, restam só {left}%.", "it": "Pilot è preoccupato: {agent} {window} ha solo il {left}%."],
    "companion.grounded": ["en": "Pilot is grounded: {agent} {window} has reached its limit.", "zh-Hant": "Pilot 停飛了：{agent} {window} 已達上限。", "zh-Hans": "Pilot 停飞了：{agent} {window} 已达上限。", "ja": "Pilot は地上待機中: {agent} {window} は上限に達しました。", "ko": "Pilot 지상 대기 중: {agent} {window} 한도에 도달했습니다.", "es": "Pilot está en tierra: {agent} {window} alcanzó su límite.", "fr": "Pilot est cloué au sol : {agent} {window} a atteint sa limite.", "de": "Pilot bleibt am Boden: {agent} {window} hat das Limit erreicht.", "pt-BR": "O Pilot está em solo: {agent} {window} atingiu o limite.", "it": "Pilot è a terra: {agent} {window} ha raggiunto il limite."],
    "companion.back": ["en": "Back in {time}.", "zh-Hant": "{time} 後重置。", "zh-Hans": "{time} 后重置。", "ja": "リセットまで {time}。", "ko": "{time} 후 재설정.", "es": "Se reinicia en {time}.", "fr": "Réinitialisation dans {time}.", "de": "Zurückgesetzt in {time}.", "pt-BR": "Redefine em {time}.", "it": "Si ripristina tra {time}."],
    "companion.celebrating": ["en": "Pilot is celebrating: {agent} {window} just reset.", "zh-Hant": "Pilot 在慶祝：{agent} {window} 剛剛重置了。", "zh-Hans": "Pilot 在庆祝：{agent} {window} 刚刚重置了。", "ja": "Pilot がお祝い中: {agent} {window} がリセットされました。", "ko": "Pilot 축하 중: {agent} {window} 한도가 방금 재설정되었습니다.", "es": "Pilot celebra: {agent} {window} acaba de reiniciarse.", "fr": "Pilot fait la fête : le quota {agent} {window} vient d’être réinitialisé.", "de": "Pilot feiert: {agent} {window} wurde gerade zurückgesetzt.", "pt-BR": "O Pilot está comemorando: a cota {agent} {window} acabou de ser redefinida.", "it": "Pilot festeggia: la quota {agent} {window} è stata appena ripristinata."],
    "companion.unknown": ["en": "Pilot has no signal: no fresh quota reading yet.", "zh-Hant": "Pilot 沒有訊號：目前沒有最新的額度讀數。", "zh-Hans": "Pilot 没有信号：目前没有最新的额度读数。", "ja": "Pilot は信号待ち: 最新の使用枠データがまだありません。", "ko": "Pilot 신호 없음: 아직 최신 한도 정보가 없습니다.", "es": "Pilot sin señal: aún no hay una lectura reciente de la cuota.", "fr": "Pilot sans signal : pas encore de lecture récente du quota.", "de": "Pilot ohne Signal: noch keine aktuelle Kontingentablesung.", "pt-BR": "O Pilot está sem sinal: ainda não há leitura recente da cota.", "it": "Pilot senza segnale: nessuna lettura recente della quota."],
]
