import Foundation

/// Texts of the "Budget by model" section (card detail, Stats window, tray). All ten languages; mapped to the tray tables.
/// `{0}` and `{1}` are filled by `BudgetPanel` (the tray tables use the same placeholders), never by printf.
let budgetTranslations: [String: [String: String]] = [
    "budgetTitle": [
        "en": "Budget by model", "zh-Hant": "各模型額度用量", "zh-Hans": "各模型额度用量", "ja": "モデル別の使用枠", "ko": "모델별 한도 사용량",
        "es": "Presupuesto por modelo", "fr": "Budget par modèle", "de": "Budget je Modell", "pt-BR": "Orçamento por modelo", "it": "Budget per modello"],
    "budgetEstimate": [
        "en": "Estimate", "zh-Hant": "估算", "zh-Hans": "估算", "ja": "推定", "ko": "추정",
        "es": "Estimación", "fr": "Estimation", "de": "Schätzung", "pt-BR": "Estimativa", "it": "Stima"],
    "budgetWindow5h": [
        "en": "5-hour", "zh-Hant": "5 小時", "zh-Hans": "5 小时", "ja": "5時間", "ko": "5시간",
        "es": "5 horas", "fr": "5 heures", "de": "5 Stunden", "pt-BR": "5 horas", "it": "5 ore"],
    "budgetWindowWeekly": [
        "en": "Weekly", "zh-Hant": "每週", "zh-Hans": "每周", "ja": "週間", "ko": "주간",
        "es": "Semanal", "fr": "Hebdomadaire", "de": "Wöchentlich", "pt-BR": "Semanal", "it": "Settimanale"],
    "budgetUsedByModel": [
        "en": "Used by model", "zh-Hant": "各模型已用", "zh-Hans": "各模型已用", "ja": "モデル別の使用量", "ko": "모델별 사용량",
        "es": "Uso por modelo", "fr": "Utilisé par modèle", "de": "Verbrauch je Modell", "pt-BR": "Uso por modelo", "it": "Uso per modello"],
    "budgetUnexplained": [
        "en": "Unexplained by local logs", "zh-Hant": "本機記錄無法解釋的部分", "zh-Hans": "本机日志无法解释的部分", "ja": "ローカルログで説明できない分", "ko": "로컬 로그로 설명되지 않는 부분",
        "es": "Sin explicar por los registros locales", "fr": "Non expliqué par les journaux locaux", "de": "Nicht durch lokale Protokolle erklärt",
        "pt-BR": "Não explicado pelos logs locais", "it": "Non spiegato dai log locali"],
    "budgetOtherModel": [
        "en": "Other model", "zh-Hant": "其他模型", "zh-Hans": "其他模型", "ja": "その他のモデル", "ko": "기타 모델",
        "es": "Otro modelo", "fr": "Autre modèle", "de": "Anderes Modell", "pt-BR": "Outro modelo", "it": "Altro modello"],
    "budgetUnknownModel": [
        "en": "Unknown model", "zh-Hant": "未知模型", "zh-Hans": "未知模型", "ja": "不明なモデル", "ko": "알 수 없는 모델",
        "es": "Modelo desconocido", "fr": "Modèle inconnu", "de": "Unbekanntes Modell", "pt-BR": "Modelo desconhecido", "it": "Modello sconosciuto"],
    "budgetLeft": [
        "en": "Left {0} ≈ {1} credits", "zh-Hant": "剩餘 {0} ≈ {1} 點數", "zh-Hans": "剩余 {0} ≈ {1} 积分", "ja": "残り {0} ≈ {1} クレジット", "ko": "남음 {0} ≈ {1} 크레딧",
        "es": "Quedan {0} ≈ {1} créditos", "fr": "Reste {0} ≈ {1} crédits", "de": "Übrig {0} ≈ {1} Credits", "pt-BR": "Restam {0} ≈ {1} créditos", "it": "Restano {0} ≈ {1} crediti"],
    "budgetTurns": [
        "en": "about {0} more turns", "zh-Hant": "約還能再跑 {0} 輪", "zh-Hans": "约还能再跑 {0} 轮", "ja": "あと約 {0} ターン", "ko": "약 {0}턴 더",
        "es": "unos {0} turnos más", "fr": "environ {0} tours de plus", "de": "etwa {0} weitere Runden", "pt-BR": "mais cerca de {0} turnos", "it": "circa altri {0} turni"],
    "budgetTokens": [
        "en": "about {0} tokens", "zh-Hant": "約 {0} tokens", "zh-Hans": "约 {0} tokens", "ja": "約 {0} トークン", "ko": "약 {0} 토큰",
        "es": "unos {0} tokens", "fr": "environ {0} tokens", "de": "etwa {0} Tokens", "pt-BR": "cerca de {0} tokens", "it": "circa {0} token"],
    "budgetTurnsOne": [
        "en": "about {0} more turn", "zh-Hant": "約還能再跑 {0} 輪", "zh-Hans": "约还能再跑 {0} 轮", "ja": "あと約 {0} ターン", "ko": "약 {0}턴 더",
        "es": "{0} turno más", "fr": "environ {0} tour de plus", "de": "etwa {0} weitere Runde", "pt-BR": "mais cerca de {0} turno", "it": "circa {0} altro turno"],
    "budgetTokensOne": [
        "en": "about {0} token", "zh-Hant": "約 {0} token", "zh-Hans": "约 {0} token", "ja": "約 {0} トークン", "ko": "약 {0} 토큰",
        "es": "{0} token aproximadamente", "fr": "environ {0} token", "de": "etwa {0} Token", "pt-BR": "cerca de {0} token", "it": "circa {0} token"],
    "budgetNotEnough": [
        "en": "Not enough data yet ({0} of {1} samples)", "zh-Hant": "資料還不夠（{0} / {1} 筆樣本）", "zh-Hans": "数据还不够（{0} / {1} 个样本）",
        "ja": "まだデータが足りません（サンプル {0} / {1}）", "ko": "아직 데이터가 부족합니다(표본 {0} / {1})", "es": "Aún faltan datos ({0} de {1} muestras)",
        "fr": "Pas encore assez de données ({0} échantillons sur {1})", "de": "Noch nicht genug Daten ({0} von {1} Stichproben)",
        "pt-BR": "Ainda faltam dados ({0} de {1} amostras)", "it": "Dati ancora insufficienti ({0} campioni su {1})"],
    "budgetCalibration": [
        "en": "Calibration: {0} samples, {1} old", "zh-Hant": "校準：{0} 筆樣本，距今 {1}", "zh-Hans": "校准：{0} 个样本，距今 {1}", "ja": "較正：サンプル {0} 件、{1} 前",
        "ko": "보정: 표본 {0}개, {1} 전", "es": "Calibración: {0} muestras, de hace {1}", "fr": "Étalonnage : {0} échantillons, d’il y a {1}",
        "de": "Kalibrierung: {0} Stichproben, {1} alt", "pt-BR": "Calibração: {0} amostras, de {1} atrás", "it": "Calibrazione: {0} campioni, di {1} fa"],
    "budgetCalibrationNoAge": [
        "en": "Calibration: {0} samples", "zh-Hant": "校準：{0} 筆樣本", "zh-Hans": "校准：{0} 个样本", "ja": "較正：サンプル {0} 件", "ko": "보정: 표본 {0}개",
        "es": "Calibración: {0} muestras", "fr": "Étalonnage : {0} échantillons", "de": "Kalibrierung: {0} Stichproben", "pt-BR": "Calibração: {0} amostras", "it": "Calibrazione: {0} campioni"],
    "budgetNoteRough": [
        "en": "Rough: the samples disagree", "zh-Hant": "僅供粗估：各樣本差異大", "zh-Hans": "仅供粗略参考：各样本差异大", "ja": "目安程度：サンプル間のばらつきが大きい",
        "ko": "대략적인 값: 표본 간 편차가 큼", "es": "Aproximado: las muestras no coinciden", "fr": "Approximatif : les échantillons divergent",
        "de": "Grobe Schätzung: Die Stichproben weichen stark ab", "pt-BR": "Aproximado: as amostras divergem", "it": "Approssimativo: i campioni sono discordanti"],
    "budgetNoteAssumed": [
        "en": "Assumed rate (model not on the rate card)", "zh-Hant": "假設費率（模型不在費率表上）", "zh-Hans": "假设费率（模型不在费率表中）", "ja": "仮の料金（レートカードにないモデル）",
        "ko": "가정한 요율(요율표에 없는 모델)", "es": "Tarifa supuesta (modelo no incluido en la tabla de tarifas)", "fr": "Tarif supposé (modèle absent de la grille)",
        "de": "Angenommener Satz (Modell nicht in der Preisliste)", "pt-BR": "Taxa presumida (modelo fora da tabela)", "it": "Tariffa presunta (modello non nel listino)"],
    "budgetNoteFast": [
        "en": "Fast tier counted 2x", "zh-Hant": "快速層級以 2 倍計算", "zh-Hans": "快速档以 2 倍计算", "ja": "高速ティアは 2 倍で計算", "ko": "빠른 등급은 2배로 계산",
        "es": "El nivel rápido cuenta el doble (2x)", "fr": "Le niveau rapide compte double (2x)", "de": "Die Schnellstufe zählt doppelt (2x)",
        "pt-BR": "A camada rápida conta em dobro (2x)", "it": "Il livello veloce conta il doppio (2x)"],
    "budgetNoteScaled": [
        "en": "Model shares were scaled down to the used percent", "zh-Hant": "各模型占比已依已用百分比等比縮小", "zh-Hans": "各模型占比已按已用百分比等比缩小",
        "ja": "モデルごとの割合は使用率に合わせて縮小しています", "ko": "모델별 비율을 사용률에 맞춰 줄였습니다", "es": "Las cuotas por modelo se redujeron para ajustarse al porcentaje usado",
        "fr": "Les parts par modèle ont été réduites pour correspondre au pourcentage utilisé", "de": "Die Anteile je Modell wurden auf den verbrauchten Prozentsatz herunterskaliert",
        "pt-BR": "As parcelas por modelo foram reduzidas para caber no percentual usado", "it": "Le quote per modello sono state ridotte per rientrare nella percentuale usata"],
    "budgetNoteUnrated": [
        "en": "Some models have no rate and are not in the split", "zh-Hant": "部分模型沒有費率，未計入分攤", "zh-Hans": "部分模型没有费率，未计入分摊",
        "ja": "料金のないモデルは内訳に含まれていません", "ko": "요율이 없는 모델은 내역에 포함되지 않습니다", "es": "Algunos modelos no tienen tarifa y no entran en el reparto",
        "fr": "Certains modèles n’ont pas de tarif et ne figurent pas dans la répartition", "de": "Einige Modelle haben keinen Satz und fehlen in der Aufteilung",
        "pt-BR": "Alguns modelos não têm taxa e ficam fora da divisão", "it": "Alcuni modelli non hanno tariffa e non rientrano nella ripartizione"],
    "budgetNoteStaleCalibration": [
        "en": "Calibration is {0} old", "zh-Hant": "校準資料已是 {0} 前的", "zh-Hans": "校准数据已是 {0} 前的", "ja": "較正は {0} 前のものです", "ko": "보정이 {0} 전 데이터입니다",
        "es": "La calibración tiene {0}", "fr": "L’étalonnage date d’il y a {0}", "de": "Die Kalibrierung ist {0} alt", "pt-BR": "A calibração tem {0}", "it": "La calibrazione risale a {0} fa"],
    "budgetNoteBehind": [
        "en": "Recent use is not in the calibration yet", "zh-Hant": "近期用量尚未納入校準", "zh-Hans": "近期用量尚未纳入校准", "ja": "最近の使用分はまだ較正に含まれていません",
        "ko": "최근 사용량은 아직 보정에 반영되지 않았습니다", "es": "El uso reciente aún no está en la calibración", "fr": "L’usage récent n’est pas encore dans l’étalonnage",
        "de": "Die jüngste Nutzung ist noch nicht in der Kalibrierung", "pt-BR": "O uso recente ainda não está na calibração", "it": "L’uso recente non è ancora nella calibrazione"],
    "budgetLimitReached": [
        "en": "Limit reached: nothing left until the reset", "zh-Hant": "已達上限：重置前沒有剩餘", "zh-Hans": "已达上限：重置前没有剩余",
        "ja": "上限に達しました：リセットまで残りはありません", "ko": "한도에 도달: 초기화될 때까지 남은 양이 없습니다", "es": "Límite alcanzado: no queda nada hasta el reinicio",
        "fr": "Limite atteinte : plus rien jusqu’à la réinitialisation", "de": "Limit erreicht: bis zum Zurücksetzen ist nichts übrig",
        "pt-BR": "Limite atingido: nada sobra até a redefinição", "it": "Limite raggiunto: non resta nulla fino al ripristino"],
    "budgetNotePartial": [
        "en": "Part of this window was under another account", "zh-Hant": "這個用量期間有一部分屬於另一個帳號", "zh-Hans": "这个用量期间有一部分属于另一个账号",
        "ja": "この使用期間の一部は別のアカウントでの使用です", "ko": "이 사용 기간의 일부는 다른 계정에서 사용되었습니다", "es": "Parte de esta ventana fue con otra cuenta",
        "fr": "Une partie de cette fenêtre relevait d’un autre compte", "de": "Ein Teil dieses Fensters lief unter einem anderen Konto",
        "pt-BR": "Parte desta janela foi sob outra conta", "it": "Parte di questa finestra era sotto un altro account"],
    "budgetNoteStaleReading": [
        "en": "Reading is {0} old", "zh-Hant": "讀數是 {0} 前的", "zh-Hans": "读数是 {0} 前的", "ja": "読み取りは {0} 前のものです", "ko": "읽은 값이 {0} 전입니다",
        "es": "La lectura tiene {0}", "fr": "La lecture date d’il y a {0}", "de": "Der Messwert ist {0} alt", "pt-BR": "A leitura tem {0}", "it": "La lettura risale a {0} fa"],
    "budgetNoteTokensBehind": [
        "en": "Token history stops {0} before the reading", "zh-Hant": "tokens 記錄比讀數早 {0} 中斷", "zh-Hans": "tokens 记录比读数早 {0} 中断",
        "ja": "トークン履歴は読み取りの {0} 前で途切れています", "ko": "토큰 기록이 읽은 시점보다 {0} 앞서 끊겼습니다", "es": "El historial de tokens se detiene {0} antes de la lectura",
        "fr": "L’historique des tokens s’arrête {0} avant la lecture", "de": "Der Token-Verlauf endet {0} vor dem Messwert",
        "pt-BR": "O histórico de tokens para {0} antes da leitura", "it": "Lo storico dei token si ferma {0} prima della lettura"],
    "budgetNoteNoTokens": [
        "en": "No token use is recorded, so nothing is split by model", "zh-Hant": "沒有 tokens 記錄，所以無法按模型分攤", "zh-Hans": "没有 tokens 记录，所以无法按模型分摊",
        "ja": "トークン使用の記録がないため、モデル別には分けられません", "ko": "토큰 사용 기록이 없어 모델별로 나눌 수 없습니다", "es": "No hay uso de tokens registrado, así que no se reparte por modelo",
        "fr": "Aucun usage de tokens enregistré : rien n’est réparti par modèle", "de": "Es ist keine Token-Nutzung aufgezeichnet, daher gibt es keine Aufteilung nach Modell",
        "pt-BR": "Não há uso de tokens registrado, então nada é dividido por modelo", "it": "Nessun uso di token registrato, quindi nulla è ripartito per modello"],
    "budgetRates": [
        "en": "Rates: OpenAI rate card, read {0}, used as ratios", "zh-Hant": "費率：OpenAI 費率表（{0} 讀取），只用來取比例", "zh-Hans": "费率：OpenAI 费率表（{0} 读取），仅用作比例",
        "ja": "レート：OpenAI のレートカード（{0} 取得）、比率としてのみ使用", "ko": "요율: OpenAI 요율표({0} 확인), 비율로만 사용",
        "es": "Tarifas: tarifa de OpenAI (leída el {0}), solo como proporciones", "fr": "Tarifs : grille OpenAI (relevée le {0}), utilisée en proportions",
        "de": "Preise: OpenAI-Preisliste (Stand {0}), nur als Verhältnisse genutzt", "pt-BR": "Taxas: tabela da OpenAI (lida em {0}), usada só como proporções",
        "it": "Tariffe: listino OpenAI (letto il {0}), usate solo come rapporti"],
]
