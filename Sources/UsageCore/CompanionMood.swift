import Foundation

/// The mood of the quota companion ("Pilot", 0.10.0): one word for how much quota is left, decided by the tightest window among the
/// windows the card shows. Pure: no clock, no files; the app and the CLI pass the readings in. The C# tray holds the same rule later (C4).
///
/// Rule (the 0.9.22 rule, reused through `QuotaWindowSelection.tightest`): windows are never added together; an exact, fresh reading
/// decides, an estimate (Claude desktop app) never does; the window with the highest used share wins (a reached limit counts as 100).
///  - grounded: the deciding window has its limit reached, or is 100% used (0% left)
///  - worried: under 20% left
///  - alert: 20% to 50% left (both ends included)
///  - cruising: more than 50% left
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
    public init(windowID: String, at: Double) { self.windowID = windowID; self.at = at }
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
}

public enum Companion {
    /// The tracker keys a window as `id|account`; resets are matched on the plain window id.
    static func plainID(_ id: String) -> String { String(id.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).first ?? "") }

    /// - Parameters:
    ///   - items: every window known; `ticked`, `current` and `mode` choose the windows shown exactly as the card does (`QuotaWindowSelection.groups`).
    ///   - resets: resets seen recently (older ones are ignored).
    public static func state(items: [WindowItem], ticked: [String] = [], current: String? = nil, mode: WindowsPerAgent = .all,
                             resets: [CompanionReset] = [], now: Double) -> CompanionState {
        let isStale: (WindowItem) -> Bool = { $0.isBridgeStale(now: now) || !$0.bridgeRoutingVerified }
        let shown = QuotaWindowSelection.groups(items: items, ticked: ticked, current: current, mode: mode, isStale: isStale).flatMap { $0 }
        let usable = shown.filter { !$0.isEstimate && !isStale($0) && QuotaWindowSelection.effectiveUsed($0) != nil }
        let decider = QuotaWindowSelection.tightest(usable, isStale: isStale)

        func state(_ mood: CompanionMood, _ item: WindowItem?) -> CompanionState {
            guard let item else { return CompanionState(mood: mood) }
            let used = QuotaWindowSelection.effectiveUsed(item)
            return CompanionState(mood: mood, windowID: item.id, resetsAt: item.window.resetsAt, agentName: item.name,
                                  windowDurationMins: item.window.windowDurationMins, leftPercent: used.map { max(0, 100 - $0) })
        }

        let grounded = decider.map { ($0.limitReached || ($0.window.validUsedPercent ?? 0) >= 100) } ?? false
        if grounded { return state(.grounded, decider) }

        // A reset seen within the window, on a window the card shows; the newest wins.
        if now.isFinite,
           let hit = resets.filter({ $0.at.isFinite && $0.at <= now + 5 && now - $0.at <= CompanionMood.celebrationWindow })
            .sorted(by: { $0.at > $1.at })
            .compactMap({ reset in shown.first { $0.id == plainID(reset.windowID) } }).first {
            return state(.celebrating, hit)
        }

        guard let decider, let used = QuotaWindowSelection.effectiveUsed(decider) else { return CompanionState(mood: .unknown) }
        let left = 100 - used
        let mood: CompanionMood = left > CompanionMood.cruisingAboveLeft ? .cruising : left >= CompanionMood.worriedBelowLeft ? .alert : .worried
        return state(mood, decider)
    }

    /// The `companion` object of `status --json` (additive: `mood`, `window`, `resetsAt`).
    public static func jsonObject(_ state: CompanionState) -> [String: Any] {
        ["mood": state.mood.rawValue, "window": state.windowID ?? NSNull(), "resetsAt": state.resetsAt ?? NSNull()]
    }
}

extension L10n {
    /// "Pilot is cruising: Codex 5h, 72% left." in the interface language.
    public func companionLine(_ state: CompanionState, windowLabel: String) -> String {
        let left = state.leftPercent.map { String(Int($0.rounded(.down))) } ?? ""
        return text("companion." + state.mood.rawValue)
            .replacingOccurrences(of: "{agent}", with: state.agentName ?? "")
            .replacingOccurrences(of: "{window}", with: windowLabel)
            .replacingOccurrences(of: "{left}", with: left)
    }
}

let companionTranslations: [String: [String: String]] = [
    "companion.cruising": ["en": "Pilot is cruising: {agent} {window} has {left}% left.", "zh-Hant": "Pilot 巡航中：{agent} {window} 還剩 {left}%。", "zh-Hans": "Pilot 巡航中：{agent} {window} 还剩 {left}%。", "ja": "Pilot は順調に飛行中: {agent} {window} は残り {left}%。", "ko": "Pilot 순항 중: {agent} {window} 남은 한도 {left}%.", "es": "Pilot navega tranquilo: a {agent} {window} le queda el {left}%.", "fr": "Pilot file tranquillement : {agent} {window} a encore {left}%.", "de": "Pilot fliegt entspannt: {agent} {window} hat noch {left}%.", "pt-BR": "Pilot em cruzeiro: {agent} {window} tem {left}% restante.", "it": "Pilot è in crociera: {agent} {window} ha ancora il {left}%."],
    "companion.alert": ["en": "Pilot is alert: {agent} {window} has {left}% left.", "zh-Hant": "Pilot 提高警覺：{agent} {window} 還剩 {left}%。", "zh-Hans": "Pilot 提高警觉：{agent} {window} 还剩 {left}%。", "ja": "Pilot は警戒中: {agent} {window} は残り {left}%。", "ko": "Pilot 경계 중: {agent} {window} 남은 한도 {left}%.", "es": "Pilot está alerta: a {agent} {window} le queda el {left}%.", "fr": "Pilot est attentif : {agent} {window} a encore {left}%.", "de": "Pilot ist wachsam: {agent} {window} hat noch {left}%.", "pt-BR": "Pilot em alerta: {agent} {window} tem {left}% restante.", "it": "Pilot è in allerta: {agent} {window} ha ancora il {left}%."],
    "companion.worried": ["en": "Pilot is worried: {agent} {window} has only {left}% left.", "zh-Hant": "Pilot 擔心了：{agent} {window} 只剩 {left}%。", "zh-Hans": "Pilot 担心了：{agent} {window} 只剩 {left}%。", "ja": "Pilot は心配そう: {agent} {window} は残り {left}% だけ。", "ko": "Pilot 걱정 중: {agent} {window} 남은 한도 {left}%뿐.", "es": "Pilot está preocupado: a {agent} {window} solo le queda el {left}%.", "fr": "Pilot s’inquiète : {agent} {window} n’a plus que {left}%.", "de": "Pilot macht sich Sorgen: {agent} {window} hat nur noch {left}%.", "pt-BR": "Pilot preocupado: {agent} {window} tem só {left}% restante.", "it": "Pilot è preoccupato: {agent} {window} ha solo il {left}%."],
    "companion.grounded": ["en": "Pilot is grounded: {agent} {window} has reached its limit.", "zh-Hant": "Pilot 停飛了：{agent} {window} 已達上限。", "zh-Hans": "Pilot 停飞了：{agent} {window} 已达上限。", "ja": "Pilot は着陸中: {agent} {window} は上限に達しました。", "ko": "Pilot 착륙 중: {agent} {window} 한도에 도달했습니다.", "es": "Pilot está en tierra: {agent} {window} alcanzó su límite.", "fr": "Pilot est cloué au sol : {agent} {window} a atteint sa limite.", "de": "Pilot bleibt am Boden: {agent} {window} hat das Limit erreicht.", "pt-BR": "Pilot em solo: {agent} {window} atingiu o limite.", "it": "Pilot è a terra: {agent} {window} ha raggiunto il limite."],
    "companion.celebrating": ["en": "Pilot is celebrating: {agent} {window} just reset.", "zh-Hant": "Pilot 在慶祝：{agent} {window} 剛剛重置了。", "zh-Hans": "Pilot 在庆祝：{agent} {window} 刚刚重置了。", "ja": "Pilot がお祝い中: {agent} {window} がリセットされました。", "ko": "Pilot 축하 중: {agent} {window} 한도가 방금 재설정되었습니다.", "es": "Pilot celebra: {agent} {window} acaba de reiniciarse.", "fr": "Pilot fait la fête : {agent} {window} vient d’être réinitialisé.", "de": "Pilot feiert: {agent} {window} wurde gerade zurückgesetzt.", "pt-BR": "Pilot comemora: {agent} {window} acabou de ser redefinida.", "it": "Pilot festeggia: {agent} {window} è stata appena ripristinata."],
    "companion.unknown": ["en": "Pilot is resting: no fresh quota reading yet.", "zh-Hant": "Pilot 休息中：目前沒有最新的額度讀數。", "zh-Hans": "Pilot 休息中：目前没有最新的额度读数。", "ja": "Pilot は休憩中: 最新の使用枠データがまだありません。", "ko": "Pilot 휴식 중: 아직 최신 한도 정보가 없습니다.", "es": "Pilot descansa: aún no hay una lectura reciente de la cuota.", "fr": "Pilot se repose : pas encore de lecture récente du quota.", "de": "Pilot ruht: noch keine aktuelle Kontingentablesung.", "pt-BR": "Pilot descansando: ainda não há leitura recente da cota.", "it": "Pilot riposa: nessuna lettura recente della quota."],
]
