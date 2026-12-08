import Foundation

/// Texts of the "Windows per agent" setting. All ten languages; mapped to the tray tables.
let windowsPerAgentTranslations: [String: [String: String]] = [
    "windowsPerAgent": [
        "en": "Windows per agent", "zh-Hant": "每個 agent 的窗口", "zh-Hans": "每个 agent 的窗口", "ja": "エージェントごとのウィンドウ", "ko": "에이전트별 창",
        "es": "Ventanas por agente", "fr": "Fenêtres par agent", "de": "Fenster pro Agent", "pt-BR": "Janelas por agente", "it": "Finestre per agente"],
    "windowsPerAgentAll": [
        "en": "Each window", "zh-Hant": "每個窗口", "zh-Hans": "每个窗口", "ja": "すべてのウィンドウ", "ko": "모든 창",
        "es": "Cada ventana", "fr": "Chaque fenêtre", "de": "Jedes Fenster", "pt-BR": "Cada janela", "it": "Ogni finestra"],
    "windowsPerAgentTightest": [
        "en": "Tightest only", "zh-Hant": "僅最緊的", "zh-Hans": "仅最紧的", "ja": "最も厳しい1つ", "ko": "가장 빠듯한 창만",
        "es": "Solo la más ajustada", "fr": "La plus serrée seulement", "de": "Nur das knappste", "pt-BR": "Só a mais apertada", "it": "Solo la più stretta"],
    "windowsPerAgentHelp": [
        "en": "Each window shows the 5-hour and the weekly limit of an agent. Tightest only shows the one limit that runs out first. Windows are never added together. Applies to the card, the collapsed card and quotapilot status.",
        "zh-Hant": "「每個窗口」會同時顯示 agent 的 5 小時與每週額度。「僅最緊的」只顯示最先用完的那一個額度。窗口不會相加。適用於小卡、收合小卡與 quotapilot status。",
        "zh-Hans": "“每个窗口”会同时显示 agent 的 5 小时和每周额度。“仅最紧的”只显示最先用完的那一个额度。窗口不会相加。适用于小卡、收起的小卡和 quotapilot status。",
        "ja": "「すべてのウィンドウ」はエージェントの5時間枠と週間枠を並べて表示します。「最も厳しい1つ」は最初に尽きる枠だけを表示します。枠を合算することはありません。カード、折りたたみ表示、quotapilot status に適用されます。",
        "ko": "“모든 창”은 에이전트의 5시간 한도와 주간 한도를 함께 보여 줍니다. “가장 빠듯한 창만”은 가장 먼저 소진되는 한도 하나만 보여 줍니다. 창끼리 합산하지 않습니다. 카드, 접은 카드, quotapilot status에 적용됩니다.",
        "es": "«Cada ventana» muestra el límite de 5 horas y el semanal de un agente. «Solo la más ajustada» muestra únicamente el límite que se agota primero. Las ventanas nunca se suman. Se aplica a la tarjeta, la tarjeta plegada y quotapilot status.",
        "fr": "« Chaque fenêtre » affiche la limite de 5 heures et la limite hebdomadaire d’un agent. « La plus serrée seulement » n’affiche que la limite qui sera atteinte en premier. Les fenêtres ne sont jamais additionnées. S’applique à la carte, à la carte réduite et à quotapilot status.",
        "de": "„Jedes Fenster“ zeigt das 5-Stunden- und das Wochenlimit eines Agenten. „Nur das knappste“ zeigt nur das Limit, das zuerst aufgebraucht ist. Fenster werden nie addiert. Gilt für die Karte, die eingeklappte Karte und quotapilot status.",
        "pt-BR": "“Cada janela” mostra o limite de 5 horas e o semanal de um agente. “Só a mais apertada” mostra apenas o limite que acaba primeiro. As janelas nunca são somadas. Vale para o cartão, o cartão recolhido e o quotapilot status.",
        "it": "«Ogni finestra» mostra il limite di 5 ore e quello settimanale di un agente. «Solo la più stretta» mostra solo il limite che finisce per primo. Le finestre non vengono mai sommate. Vale per la scheda, la scheda compressa e quotapilot status."],
]
