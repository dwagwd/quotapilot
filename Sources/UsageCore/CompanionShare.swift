import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// The share image of the quota companion (0.10.0 C3): what is written on it. Pure and portable: the macOS renderer
/// (`CompanionShareRenderer`) and the Windows tray (C4) draw exactly these strings, so this is also the privacy boundary.
///
/// The text model is built from a `CompanionState` and the interface language only, and uses nothing but:
///  - the agent's fixed display name ("Codex", "Claude", ...), taken from the window id's agent, never from the window's own name (which
///    can carry a model name or an account) or the plan;
///  - the window length as a short tag ("5h", "wk") and the share left as a whole percent;
///  - the app's wordmark and its public repository address.
/// No account e-mail or id, plan id, path, token count, model name or project name can reach the image.
public struct CompanionShareContent: Equatable {
    public enum Kind: String, Equatable { case reset, status }

    public var mood: CompanionMood
    public var kind: Kind
    /// The one headline: "Codex weekly quota reset", or "Codex 5h: 72% left".
    public var headline: String
    /// The window length tag ("5h", "wk"); empty when the length is unknown. Part of the headline; not drawn on its own.
    public var windowTag: String
    /// The small label above the headline: "Reset" for a reset; empty for the on-demand status (the headline already has the window).
    public var pill: String
    public var wordmark: String
    public var address: String
    /// What VoiceOver reads for the picture.
    public var accessibilityLabel: String

    /// Every string the renderer draws (the privacy test checks these).
    public var strings: [String] { [headline, pill, wordmark, address].filter { !$0.isEmpty } }

    public static let wordmark = "Coderation"
    /// The public repository, without the scheme: the address the app's own menu already opens (`ProjectLinks.repository`).
    public static var address: String {
        let url = ProjectLinks.repository
        return (url.host ?? "") + url.path
    }

    static func agentName(windowID: String?) -> String { Companion.agentName(windowID: windowID) }

    /// The content for `state`; nil when there is nothing to share (no fresh reading: `unknown`). A celebrating state is a reset; every
    /// other mood is the on-demand status.
    public static func make(_ state: CompanionState, language l: L10n) -> CompanionShareContent? {
        guard state.mood != .unknown else { return nil }
        // Model-only Codex buckets (Spark and the like) and Grok's session usage are not the agent's main limit: a card that says "Codex"
        // would overstate them, and their own names are never used. Nothing is offered for them.
        if let id = state.windowID, !AgentRouter.decidesHeadroom(windowID: id) { return nil }
        let agent = agentName(windowID: state.windowID)
        let tag = l.companionWindowTag(state.windowDurationMins)
        var headline: String
        let kind: Kind
        if state.mood == .celebrating {
            kind = .reset
            switch QuotaResetWindowKind(durationMins: state.windowDurationMins) {
            case .weekly: headline = l.text("share.reset.weekly")
            case .hours(let h): headline = l.text("share.reset.hours").replacingOccurrences(of: "{hours}", with: String(h))
            case .generic: headline = l.text("share.reset.generic")
            }
        } else {
            kind = .status
            headline = l.text(state.mood == .grounded ? "share.limit" : "share.left")
                .replacingOccurrences(of: "{left}", with: state.leftPercent.map { String(Int($0)) } ?? "")
        }
        headline = headline
            .replacingOccurrences(of: "{agent}", with: agent)
            .replacingOccurrences(of: "{window}", with: tag)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return CompanionShareContent(mood: state.mood, kind: kind, headline: headline, windowTag: tag, pill: kind == .reset ? l.text("share.pill.reset") : "", wordmark: wordmark, address: address,
                                     accessibilityLabel: l.text("share.alt").replacingOccurrences(of: "{headline}", with: headline))
    }
}

/// When the small share offer is shown next to Pilot (C3). Pure, so the rule is tested: once per reset seen, only while Pilot is shown, only
/// when the setting is on, not while asleep, only while the mood is celebrating and there is something to share.
public enum CompanionShareOffer {
    public static func shouldShow(pending: Bool, enabled: Bool, pilotShown: Bool, sleeping: Bool, state: CompanionState, language: L10n) -> Bool {
        pending && enabled && pilotShown && !sleeping && state.mood == .celebrating && CompanionShareContent.make(state, language: language) != nil
    }
    /// The offer goes away when the celebration is over.
    public static func shouldHide(state: CompanionState) -> Bool { state.mood != .celebrating }
}

let companionShareTranslations: [String: [String: String]] = [
    "share.reset.weekly": ["en": "{agent} weekly quota reset", "zh-Hant": "{agent} 每週額度已重置", "zh-Hans": "{agent} 每周额度已重置", "ja": "{agent} の週間使用枠がリセット", "ko": "{agent} 주간 한도 재설정", "es": "Cuota semanal de {agent} reiniciada", "fr": "Quota hebdomadaire {agent} réinitialisé", "de": "{agent}: Wochenkontingent zurückgesetzt", "pt-BR": "Cota semanal do {agent} redefinida", "it": "Quota settimanale di {agent} ripristinata"],
    "share.reset.hours": ["en": "{agent} {hours}-hour quota reset", "zh-Hant": "{agent} {hours} 小時額度已重置", "zh-Hans": "{agent} {hours} 小时额度已重置", "ja": "{agent} の {hours} 時間使用枠がリセット", "ko": "{agent} {hours}시간 한도 재설정", "es": "Cuota de {hours} h de {agent} reiniciada", "fr": "Quota {agent} de {hours} h réinitialisé", "de": "{agent}: {hours}-Stunden-Kontingent zurückgesetzt", "pt-BR": "Cota de {hours} h do {agent} redefinida", "it": "Quota di {hours} h di {agent} ripristinata"],
    "share.reset.generic": ["en": "{agent} quota reset", "zh-Hant": "{agent} 額度已重置", "zh-Hans": "{agent} 额度已重置", "ja": "{agent} の使用枠がリセット", "ko": "{agent} 한도 재설정", "es": "Cuota de {agent} reiniciada", "fr": "Quota {agent} réinitialisé", "de": "{agent}: Kontingent zurückgesetzt", "pt-BR": "Cota do {agent} redefinida", "it": "Quota di {agent} ripristinata"],
    "share.left": ["en": "{agent} {window}: {left}% left", "zh-Hant": "{agent} {window}：剩 {left}%", "zh-Hans": "{agent} {window}：剩 {left}%", "ja": "{agent} {window}: 残り {left}%", "ko": "{agent} {window}: {left}% 남음", "es": "{agent} {window}: queda el {left}%", "fr": "{agent} {window} : {left} % restant", "de": "{agent} {window}: noch {left} %", "pt-BR": "{agent} {window}: restam {left}%", "it": "{agent} {window}: resta il {left}%"],
    "share.limit": ["en": "{agent} {window}: limit reached", "zh-Hant": "{agent} {window}：已達上限", "zh-Hans": "{agent} {window}：已达上限", "ja": "{agent} {window}: 上限に達しました", "ko": "{agent} {window}: 한도 도달", "es": "{agent} {window}: límite alcanzado", "fr": "{agent} {window} : limite atteinte", "de": "{agent} {window}: Limit erreicht", "pt-BR": "{agent} {window}: limite atingido", "it": "{agent} {window}: limite raggiunto"],
    "share.pill.reset": ["en": "Reset", "zh-Hant": "已重置", "zh-Hans": "已重置", "ja": "リセット", "ko": "재설정", "es": "Reinicio", "fr": "Réinitialisation", "de": "Zurückgesetzt", "pt-BR": "Redefinição", "it": "Ripristino"],
    "share.nothingModel": ["en": "The tightest quota is a model-only limit, and there is no other fresh quota of that agent to share.", "zh-Hant": "最緊的額度是僅限特定模型的上限，而且該 agent 沒有其他最新額度可分享。", "zh-Hans": "最紧的额度是仅限特定模型的上限，而且该 agent 没有其他最新额度可分享。", "ja": "最も厳しい枠は特定モデル専用の上限で、共有できるそのエージェントの最新の枠が他にありません。", "ko": "가장 빠듯한 한도는 특정 모델 전용 한도이고, 공유할 수 있는 해당 에이전트의 다른 최신 한도가 없습니다.", "es": "La cuota más justa es un límite solo de modelo y no hay otra cuota reciente de ese agente para compartir.", "fr": "Le quota le plus serré est une limite propre à un modèle, et ce même agent n’a aucun autre quota récent à partager.", "de": "Das knappste Kontingent ist ein reines Modell-Limit, und es gibt kein anderes aktuelles Kontingent dieses Agenten zum Teilen.", "pt-BR": "A cota mais apertada é um limite só de modelo e não há outra cota recente desse agente para compartilhar.", "it": "La quota più stretta è un limite solo per modello e non c’è un’altra quota recente di quell’agente da condividere."],
    "share.alt": ["en": "Share image: {headline}", "zh-Hant": "分享圖片：{headline}", "zh-Hans": "分享图片：{headline}", "ja": "共有画像: {headline}", "ko": "공유 이미지: {headline}", "es": "Imagen para compartir: {headline}", "fr": "Image à partager : {headline}", "de": "Bild zum Teilen: {headline}", "pt-BR": "Imagem para compartilhar: {headline}", "it": "Immagine da condividere: {headline}"],
    "share.menu": ["en": "Share image…", "zh-Hant": "分享圖片…", "zh-Hans": "分享图片…", "ja": "共有画像…", "ko": "공유 이미지…", "es": "Imagen para compartir…", "fr": "Image à partager…", "de": "Bild zum Teilen …", "pt-BR": "Imagem para compartilhar…", "it": "Immagine da condividere…"],
    "share.title": ["en": "Share image", "zh-Hant": "分享圖片", "zh-Hans": "分享图片", "ja": "共有画像", "ko": "공유 이미지", "es": "Imagen para compartir", "fr": "Image à partager", "de": "Bild zum Teilen", "pt-BR": "Imagem para compartilhar", "it": "Immagine da condividere"],
    "share.copy": ["en": "Copy", "zh-Hant": "拷貝", "zh-Hans": "拷贝", "ja": "コピー", "ko": "복사", "es": "Copiar", "fr": "Copier", "de": "Kopieren", "pt-BR": "Copiar", "it": "Copia"],
    "share.save": ["en": "Save…", "zh-Hant": "儲存…", "zh-Hans": "存储…", "ja": "保存…", "ko": "저장…", "es": "Guardar…", "fr": "Enregistrer…", "de": "Sichern …", "pt-BR": "Salvar…", "it": "Salva…"],
    "share.close": ["en": "Close", "zh-Hant": "關閉", "zh-Hans": "关闭", "ja": "閉じる", "ko": "닫기", "es": "Cerrar", "fr": "Fermer", "de": "Schließen", "pt-BR": "Fechar", "it": "Chiudi"],
    "share.copied": ["en": "Copied to the clipboard.", "zh-Hant": "已拷貝到剪貼簿。", "zh-Hans": "已拷贝到剪贴板。", "ja": "クリップボードにコピーしました。", "ko": "클립보드에 복사했습니다.", "es": "Copiada en el portapapeles.", "fr": "Copiée dans le presse-papiers.", "de": "In die Zwischenablage kopiert.", "pt-BR": "Copiada para a área de transferência.", "it": "Copiata negli appunti."],
    "share.saved": ["en": "Saved.", "zh-Hant": "已儲存。", "zh-Hans": "已存储。", "ja": "保存しました。", "ko": "저장했습니다.", "es": "Guardada.", "fr": "Enregistrée.", "de": "Gesichert.", "pt-BR": "Salva.", "it": "Salvata."],
    "share.failed": ["en": "The image could not be saved.", "zh-Hant": "無法儲存圖片。", "zh-Hans": "无法存储图片。", "ja": "画像を保存できませんでした。", "ko": "이미지를 저장할 수 없습니다.", "es": "No se pudo guardar la imagen.", "fr": "Impossible d’enregistrer l’image.", "de": "Das Bild konnte nicht gesichert werden.", "pt-BR": "Não foi possível salvar a imagem.", "it": "Impossibile salvare l’immagine."],
    "share.format": ["en": "Format", "zh-Hant": "格式", "zh-Hans": "格式", "ja": "形式", "ko": "형식", "es": "Formato", "fr": "Format", "de": "Format", "pt-BR": "Formato", "it": "Formato"],
    "share.wide": ["en": "Wide", "zh-Hant": "橫式", "zh-Hans": "横式", "ja": "横長", "ko": "가로형", "es": "Panorámico", "fr": "Large", "de": "Breit", "pt-BR": "Largo", "it": "Largo"],
    "share.square": ["en": "Square", "zh-Hant": "正方形", "zh-Hans": "正方形", "ja": "正方形", "ko": "정사각형", "es": "Cuadrado", "fr": "Carré", "de": "Quadratisch", "pt-BR": "Quadrado", "it": "Quadrato"],
    "share.note": ["en": "The image shows only the agent, the window and the share left. Nothing is uploaded.", "zh-Hant": "圖片只顯示 agent、額度視窗和剩餘比例，不會上傳任何資料。", "zh-Hans": "图片只显示 agent、额度窗口和剩余比例，不会上传任何数据。", "ja": "画像に表示されるのはエージェント、枠、残りの割合だけです。何もアップロードされません。", "ko": "이미지에는 에이전트, 한도 창, 남은 비율만 표시됩니다. 아무것도 업로드되지 않습니다.", "es": "La imagen solo muestra el agente, la ventana y lo que queda. No se sube nada.", "fr": "L’image n’indique que l’agent, la fenêtre et la part restante. Rien n’est envoyé.", "de": "Das Bild zeigt nur den Agenten, das Fenster und den Rest. Es wird nichts hochgeladen.", "pt-BR": "A imagem mostra apenas o agente, a janela e o que resta. Nada é enviado.", "it": "L’immagine mostra solo l’agente, la finestra e la quota rimasta. Non viene caricato nulla."],
    "share.offer": ["en": "Share this reset…", "zh-Hant": "分享這次重置…", "zh-Hans": "分享这次重置…", "ja": "このリセットを共有…", "ko": "이 재설정 공유…", "es": "Compartir este reinicio…", "fr": "Partager cette réinitialisation…", "de": "Dieses Zurücksetzen teilen …", "pt-BR": "Compartilhar esta redefinição…", "it": "Condividi questo ripristino…"],
    "share.offerDismiss": ["en": "Dismiss", "zh-Hant": "略過", "zh-Hans": "忽略", "ja": "閉じる", "ko": "닫기", "es": "Descartar", "fr": "Ignorer", "de": "Verwerfen", "pt-BR": "Dispensar", "it": "Ignora"],
    "share.offerSetting": ["en": "Offer a share image on reset", "zh-Hant": "重置時提供分享圖片", "zh-Hans": "重置时提供分享图片", "ja": "リセット時に共有画像を提案", "ko": "재설정 시 공유 이미지 제안", "es": "Ofrecer una imagen para compartir al reiniciar", "fr": "Proposer une image à partager lors d’une réinitialisation", "de": "Beim Zurücksetzen ein Bild zum Teilen anbieten", "pt-BR": "Oferecer uma imagem para compartilhar ao redefinir", "it": "Proponi un’immagine da condividere al ripristino"],
]

extension Companion {
    /// The state the share image is made from: the companion's own state, but when the deciding window is a model-only bucket (Spark and the
    /// like) or Grok's session usage, the card falls back to the agent's main windows (`AgentRouter.decidesHeadroom`). Nil when nothing
    /// shareable remains (no fresh reading, or only such windows). Same parameters as `state`.
    public static func shareState(items: [WindowItem], ticked: [String] = [], current: String? = nil, mode: WindowsPerAgent = .all,
                                  resets: [CompanionReset] = [], now: Double, isStale: ((WindowItem) -> Bool)? = nil) -> CompanionState? {
        let own = state(items: items, ticked: ticked, current: current, mode: mode, resets: resets, now: now, isStale: isStale)
        guard own.mood != .unknown else { return nil }
        if let id = own.windowID, AgentRouter.decidesHeadroom(windowID: id) { return own }
        let main = state(items: items.filter { AgentRouter.decidesHeadroom(windowID: $0.id) }, ticked: ticked, current: current, mode: mode,
                         resets: resets, now: now, isStale: isStale)
        return main.mood == .unknown ? nil : main
    }
}

#if !os(Windows)
/// Writes the share image file safely (the CLI's `--share`). The bytes go to a new temporary file in the same folder, opened with
/// `O_CREAT | O_EXCL | O_NOFOLLOW` and owner-only mode 0600 (set with `fchmod`, so a permissive umask cannot widen it), and are put in place only after
/// the target is checked, right before the move: a file that appeared meanwhile is never replaced without `force`, a symbolic link is never
/// followed (a link that appears after the check is replaced as a name by `rename`, its referent is never written), and no mode is set on the
/// target afterwards. A previously private image that is overwritten stays owner-only, as the new file is.
public enum CompanionShareFile {
    public enum Failure: Error, Equatable { case isSymlink, notRegular, exists, io(String) }

    /// `beforePlacing` runs after the temporary file is written and before the target is checked (a test seam for a file that appears late).
    public static func write(_ data: Data, to path: String, force: Bool, beforePlacing: (() -> Void)? = nil) throws {
        let url = URL(fileURLWithPath: path)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".quotapilot-share-\(UUID().uuidString).tmp").path
        let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure.io(String(cString: strerror(errno))) }
        var placed = false
        defer { if !placed { unlink(temporary) } }
        var written = 0
        let ok: Bool = data.withUnsafeBytes { buffer in
            while written < buffer.count {
                let n = rawWrite(fd, buffer.baseAddress! + written, buffer.count - written)
                if n <= 0 { return false }
                written += n
            }
            return true
        }
        var failure = ok ? nil : String(cString: strerror(errno))
        if failure == nil, fchmod(fd, 0o600) != 0 { failure = String(cString: strerror(errno)) }
        if close(fd) != 0, failure == nil { failure = String(cString: strerror(errno)) }
        if let failure { throw Failure.io(failure) }
        beforePlacing?()
        var info = stat()
        if lstat(path, &info) == 0 {
            if (info.st_mode & S_IFMT) == S_IFLNK { throw Failure.isSymlink }
            if (info.st_mode & S_IFMT) != S_IFREG { throw Failure.notRegular }
            if !force { throw Failure.exists }
        }
        if force {
            guard rename(temporary, path) == 0 else { throw Failure.io(String(cString: strerror(errno))) }
            placed = true
        } else {
            // link() never replaces an existing name (EEXIST), so a file created after the check above still survives.
            guard link(temporary, path) == 0 else { throw errno == EEXIST ? Failure.exists : Failure.io(String(cString: strerror(errno))) }
        }
    }

    private static func rawWrite(_ fd: Int32, _ pointer: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Darwin)
        return Darwin.write(fd, pointer, count)
        #else
        return Glibc.write(fd, pointer, count)
        #endif
    }
}
#endif
