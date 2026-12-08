import Foundation

/// Notices that a quota window reset, from readings QuotaPilot already takes of the user's own account. Nothing is requested: it only
/// compares the previous reading of a window with the current one. The same rule, constants and cases exist in the Windows tray
/// (`QuotaReset.cs`, `QuotaResetTests.cs`); keep them identical.
///
/// A reset is reported when the window's reset time moved on (or vanished) AND either
///  - the used percentage fell sharply (at least 20 points and to at most half of before), or
///  - the previous reset time had arrived and the used percentage fell by at least 5 points from 10% or more.
/// A drop with an unchanged (or earlier) reset time is a different account or a stale cache, not a reset. A first reading never reports,
/// unusable and stale readings are skipped without touching the state, and one window reports at most once per reset.
public struct QuotaResetTracker {
    /// A passive reading older than this is not current (the same five minutes as the alerts and the router).
    public static let maxObservationAge: Double = 300
    /// Two reset times closer than this are the same reset.
    public static let resetTolerance: Double = 60
    public static let sharpDropPoints: Double = 20
    public static let sharpDropRatio: Double = 0.5
    public static let rolledMinPrevious: Double = 10
    public static let rolledMinDrop: Double = 5
    /// A window never reports twice within this time, however its readings flap between two sources.
    public static let minGap: Double = 1800

    private struct Reading { var used: Double; var resetsAt: Double? }
    private struct Sent { var at: Double; var resetsAt: Double? }
    private var last: [String: Reading] = [:]
    private var sent: [String: Sent] = [:]
    fileprivate var accountOf: [String: String] = [:]
    public init() {}

    fileprivate mutating func forget(_ key: String) { last[key] = nil; sent[key] = nil }

    /// The rule alone: did a window with the previous reading turn into the current one by a reset?
    public static func isReset(previousUsed: Double, previousResetsAt: Double?, used: Double, resetsAt: Double?, now: Double) -> Bool {
        let moved: Bool
        switch (previousResetsAt, resetsAt) {
        case let (p?, c?): moved = c > p + resetTolerance
        case (_?, nil): moved = true
        case (nil, _?): moved = true
        case (nil, nil): moved = false
        }
        guard moved else { return false }
        let sharp = previousUsed - used >= sharpDropPoints && used <= previousUsed * sharpDropRatio
        let rolled = previousUsed >= rolledMinPrevious && previousUsed - used >= rolledMinDrop
            && (previousResetsAt.map { $0 <= now + resetTolerance } ?? false)
        return sharp || rolled
    }

    /// Feed one reading of a window; true exactly when this reading shows a reset that has not been reported yet.
    public mutating func didReset(windowID: String, used: Double?, resetsAt: Double?, observedAt: Double?, now: Double) -> Bool {
        guard let used, used.isFinite, (0...100).contains(used), now.isFinite else { return false }
        if let resetsAt, !resetsAt.isFinite || resetsAt <= now { return false }   // a reset time already past: the backend has not caught up
        if let observedAt, now - observedAt > Self.maxObservationAge || observedAt > now + 5 { return false }
        let previous = last[windowID]
        last[windowID] = Reading(used: used, resetsAt: resetsAt)
        guard let previous, Self.isReset(previousUsed: previous.used, previousResetsAt: previous.resetsAt, used: used, resetsAt: resetsAt, now: now) else { return false }
        if let earlier = sent[windowID] {
            if now - earlier.at < Self.minGap { return false }
            if let was = earlier.resetsAt, let next = resetsAt, next <= was + Self.resetTolerance { return false }
        }
        sent[windowID] = Sent(at: now, resetsAt: resetsAt)
        return true
    }

    /// The notification could not be shown: forget that it was reported, so the next reading of this window that again looks like a reset
    /// (the next real reset, or a flapping cached reading) is not held back by `minGap` or the same-reset rule. This reset itself is not
    /// sent again: the comparison has already moved on to the new window.
    public mutating func unmark(windowID: String) { sent[windowID] = nil }
}

/// One window's current reading, as the app sees it on a refresh. `account` is a hashed account key where the agent has one (Codex).
public struct QuotaResetReading: Equatable {
    public var id: String
    public var account: String?
    public var used: Double?
    public var resetsAt: Double?
    public var observedAt: Double?
    public init(id: String, account: String? = nil, used: Double?, resetsAt: Double?, observedAt: Double?) {
        self.id = id; self.account = account; self.used = used; self.resetsAt = resetsAt; self.observedAt = observedAt
    }
}

extension QuotaResetTracker {
    /// The key a window is tracked under: the account is part of it, so a different account's numbers are never compared with the previous one's.
    public static func trackingID(windowID: String, account: String?) -> String {
        guard let account, !account.isEmpty else { return windowID }
        return windowID + "|" + account
    }

    /// Feed the readings of every window on each refresh, whatever the "notify" setting and whatever the card shows, so the tracker never holds
    /// an old reading (turning the setting on later, or showing another window, cannot report a reset that happened days ago). `notify` only
    /// decides whether the resets found are returned for a notification. A window whose account changed starts over: no reset is reported
    /// for the switch itself.
    public mutating func observe(_ readings: [QuotaResetReading], now: Double, notify: Bool) -> [QuotaResetReading] {
        var found: [QuotaResetReading] = []
        for reading in readings {
            let key = Self.trackingID(windowID: reading.id, account: reading.account)
            if let account = reading.account, !account.isEmpty {
                if let before = accountOf[reading.id], before != account {
                    let oldKey = Self.trackingID(windowID: reading.id, account: before)
                    forget(oldKey)
                }
                accountOf[reading.id] = account
            }
            if didReset(windowID: key, used: reading.used, resetsAt: reading.resetsAt, observedAt: reading.observedAt, now: now), notify {
                found.append(reading)
            }
        }
        return found
    }

    /// The notification of this reading could not be shown: clear its sent mark (see `unmark(windowID:)`; the reset itself is not retried).
    public mutating func unmark(_ reading: QuotaResetReading) {
        unmark(windowID: Self.trackingID(windowID: reading.id, account: reading.account))
    }
}

/// How a window is named in the notification: "weekly", "N-hour" or just the agent.
public enum QuotaResetWindowKind: Equatable {
    case weekly, hours(Int), generic

    public init(durationMins: Int?) {
        guard let m = durationMins, m > 0 else { self = .generic; return }
        if (6 * 1440...8 * 1440).contains(m) { self = .weekly }
        else if m >= 60, m <= 48 * 60, m % 60 == 0 { self = .hours(m / 60) }
        else { self = .generic }
    }
}

extension L10n {
    /// "Your weekly Codex quota just reset." in the interface language.
    public func quotaResetBody(agent: String, durationMins: Int?) -> String {
        switch QuotaResetWindowKind(durationMins: durationMins) {
        case .weekly: return text("quotaResetWeekly").replacingOccurrences(of: "{agent}", with: agent)
        case let .hours(h): return text("quotaResetHours").replacingOccurrences(of: "{agent}", with: agent).replacingOccurrences(of: "{hours}", with: String(h))
        case .generic: return text("quotaResetGeneric").replacingOccurrences(of: "{agent}", with: agent)
        }
    }
}

let quotaResetTranslations: [String: [String: String]] = [
    "quotaResetNotify": ["en": "Notify when a quota resets", "zh-Hant": "額度重置時通知", "zh-Hans": "额度重置时通知", "ja": "使用枠がリセットされたら通知", "ko": "한도가 재설정되면 알림", "es": "Avisar cuando se reinicia una cuota", "fr": "Prévenir lors de la réinitialisation d’un quota", "de": "Benachrichtigen, wenn ein Kontingent zurückgesetzt wird", "pt-BR": "Avisar quando uma cota for redefinida", "it": "Avvisa quando una quota viene ripristinata"],
    "quotaResetNotifyHelp": ["en": "Shows one notification when a quota window resets, seen in the usage QuotaPilot already reads. Nothing is sent anywhere.", "zh-Hant": "當 QuotaPilot 已讀取的用量顯示額度視窗重置時，顯示一則通知。不會傳送任何資料。", "zh-Hans": "当 QuotaPilot 已读取的用量显示额度窗口重置时，显示一条通知。不会发送任何数据。", "ja": "QuotaPilot がすでに読み取っている使用状況で枠のリセットを検出したとき、通知を 1 件表示します。データは送信されません。", "ko": "QuotaPilot이 이미 읽고 있는 사용량에서 한도 창이 재설정된 것을 확인하면 알림을 한 번 표시합니다. 데이터는 전송되지 않습니다.", "es": "Muestra un aviso cuando una ventana de cuota se reinicia, según el uso que QuotaPilot ya lee. No se envía nada.", "fr": "Affiche une notification lorsqu’une fenêtre de quota est réinitialisée, d’après l’utilisation que QuotaPilot lit déjà. Rien n’est envoyé.", "de": "Zeigt eine Mitteilung, wenn ein Kontingentfenster zurückgesetzt wurde, erkannt an der Nutzung, die QuotaPilot ohnehin liest. Es wird nichts gesendet.", "pt-BR": "Mostra um aviso quando uma janela de cota é redefinida, a partir do uso que o QuotaPilot já lê. Nada é enviado.", "it": "Mostra una notifica quando una finestra di quota viene ripristinata, in base all’utilizzo che QuotaPilot già legge. Non viene inviato nulla."],
    "quotaResetWeekly": ["en": "Your weekly {agent} quota just reset.", "zh-Hant": "你的 {agent} 每週額度剛剛重置了。", "zh-Hans": "你的 {agent} 每周额度刚刚重置了。", "ja": "{agent} の週間使用枠がリセットされました。", "ko": "{agent} 주간 한도가 방금 재설정되었습니다.", "es": "Tu cuota semanal de {agent} se acaba de reiniciar.", "fr": "Votre quota hebdomadaire {agent} vient d’être réinitialisé.", "de": "Dein wöchentliches {agent}-Kontingent wurde gerade zurückgesetzt.", "pt-BR": "Sua cota semanal do {agent} acabou de ser redefinida.", "it": "La tua quota settimanale di {agent} è stata appena ripristinata."],
    "quotaResetHours": ["en": "Your {hours}-hour {agent} quota just reset.", "zh-Hant": "你的 {agent} {hours} 小時額度剛剛重置了。", "zh-Hans": "你的 {agent} {hours} 小时额度刚刚重置了。", "ja": "{agent} の {hours} 時間使用枠がリセットされました。", "ko": "{agent} {hours}시간 한도가 방금 재설정되었습니다.", "es": "Tu cuota de {agent} de {hours} horas se acaba de reiniciar.", "fr": "Votre quota {agent} de {hours} heures vient d’être réinitialisé.", "de": "Dein {hours}-Stunden-Kontingent für {agent} wurde gerade zurückgesetzt.", "pt-BR": "Sua cota de {hours} horas do {agent} acabou de ser redefinida.", "it": "La tua quota di {agent} da {hours} ore è stata appena ripristinata."],
    "quotaResetGeneric": ["en": "Your {agent} quota just reset.", "zh-Hant": "你的 {agent} 額度剛剛重置了。", "zh-Hans": "你的 {agent} 额度刚刚重置了。", "ja": "{agent} の使用枠がリセットされました。", "ko": "{agent} 한도가 방금 재설정되었습니다.", "es": "Tu cuota de {agent} se acaba de reiniciar.", "fr": "Votre quota {agent} vient d’être réinitialisé.", "de": "Dein {agent}-Kontingent wurde gerade zurückgesetzt.", "pt-BR": "Sua cota do {agent} acabou de ser redefinida.", "it": "La tua quota di {agent} è stata appena ripristinata."],
]
