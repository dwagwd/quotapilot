import Foundation

/// Texts of the "Show quota as" setting. All ten languages; mapped to the tray tables.
let quotaDisplayTranslations: [String: [String: String]] = [
    "quotaDisplay": [
        "en": "Show quota as", "zh-Hant": "額度顯示方式", "zh-Hans": "额度显示方式", "ja": "クォータの表示", "ko": "한도 표시 방식",
        "es": "Mostrar la cuota como", "fr": "Afficher le quota en", "de": "Kontingent anzeigen als", "pt-BR": "Mostrar a cota como", "it": "Mostra la quota come"],
    "quotaDisplayUsed": [
        "en": "Used", "zh-Hant": "已用", "zh-Hans": "已用", "ja": "使用済み", "ko": "사용량",
        "es": "Usado", "fr": "Utilisé", "de": "Verbraucht", "pt-BR": "Usado", "it": "Usato"],
    "quotaDisplayRemaining": [
        "en": "Remaining", "zh-Hant": "剩餘", "zh-Hans": "剩余", "ja": "残り", "ko": "남은 양",
        "es": "Restante", "fr": "Restant", "de": "Verbleibend", "pt-BR": "Restante", "it": "Rimanente"],
    "quotaDisplayHelp": [
        "en": "Applies to every agent and window: the card, tooltips, menus and quotapilot status. Alerts keep using the used percentage.",
        "zh-Hant": "適用於所有 agent 與窗口：小卡、提示、選單與 quotapilot status。提醒仍以已用百分比計算。",
        "zh-Hans": "适用于所有 agent 和窗口：小卡、提示、菜单和 quotapilot status。提醒仍按已用百分比计算。",
        "ja": "すべてのエージェントとウィンドウに適用されます（カード、ツールチップ、メニュー、quotapilot status）。アラートは引き続き使用率で判定します。",
        "ko": "모든 에이전트와 창에 적용됩니다(카드, 툴팁, 메뉴, quotapilot status). 알림은 계속 사용 비율을 기준으로 합니다.",
        "es": "Se aplica a todos los agentes y ventanas: la tarjeta, las descripciones, los menús y quotapilot status. Las alertas siguen usando el porcentaje usado.",
        "fr": "S’applique à tous les agents et fenêtres : la carte, les infobulles, les menus et quotapilot status. Les alertes continuent d’utiliser le pourcentage utilisé.",
        "de": "Gilt für alle Agenten und Fenster: Karte, Tooltips, Menüs und quotapilot status. Warnungen verwenden weiterhin den verbrauchten Anteil.",
        "pt-BR": "Vale para todos os agentes e janelas: o cartão, as dicas, os menus e o quotapilot status. Os alertas continuam usando a porcentagem usada.",
        "it": "Vale per tutti gli agenti e le finestre: la scheda, i suggerimenti, i menu e quotapilot status. Gli avvisi continuano a usare la percentuale usata."],
]
