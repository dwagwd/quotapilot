import Foundation

/// Texts of the companion window, its menus and its settings (0.10.0 C2). All ten languages. The mood lines are in CompanionMood.swift.
let companionWindowTranslations: [String: [String: String]] = [
    "tab.companion": [
        "en": "Companion", "zh-Hant": "飛行夥伴", "zh-Hans": "飞行伙伴", "ja": "コンパニオン", "ko": "컴패니언",
        "es": "Compañero", "fr": "Compagnon", "de": "Begleiter", "pt-BR": "Companheiro", "it": "Compagno"],
    "companion.menu": [
        "en": "Quota companion", "zh-Hant": "額度飛行夥伴", "zh-Hans": "额度飞行伙伴", "ja": "使用枠コンパニオン", "ko": "한도 컴패니언",
        "es": "Compañero de cuota", "fr": "Compagnon de quota", "de": "Kontingent-Begleiter", "pt-BR": "Companheiro de cota", "it": "Compagno della quota"],
    "companion.show": [
        "en": "Show Pilot on the desktop", "zh-Hant": "在桌面顯示 Pilot", "zh-Hans": "在桌面显示 Pilot", "ja": "デスクトップに Pilot を表示", "ko": "데스크톱에 Pilot 표시",
        "es": "Mostrar a Pilot en el escritorio", "fr": "Afficher Pilot sur le bureau", "de": "Pilot auf dem Schreibtisch zeigen",
        "pt-BR": "Mostrar o Pilot na Mesa", "it": "Mostra Pilot sulla scrivania"],
    "companion.help": [
        "en": "Pilot is a small paper plane that shows the tightest quota of the agents on your card: cruising, alert, worried, grounded at a limit, celebrating right after a reset, and grey without a fresh reading. Click it to open the card, drag it anywhere, right-click for options. It moves only when its mood changes.",
        "zh-Hant": "Pilot 是一架小紙飛機，顯示小卡上各 agent 最緊的額度：巡航、警覺、擔心、達上限時停飛、剛重置時慶祝，沒有最新讀數時變灰。點一下打開小卡，可拖到任何位置，按右鍵查看選項。只在心情改變時才會動。",
        "zh-Hans": "Pilot 是一架小纸飞机，显示小卡上各 agent 最紧的额度：巡航、警觉、担心、达上限时停飞、刚重置时庆祝，没有最新读数时变灰。点一下打开小卡，可拖到任何位置，右键查看选项。只在心情改变时才会动。",
        "ja": "Pilot は小さな紙飛行機で、カードに表示中のエージェントのうち最も厳しい使用枠を表します。順調、警戒、心配、上限で地上待機、リセット直後はお祝い、最新データがないときはグレーです。クリックでカードを開き、ドラッグで好きな場所へ移動、右クリックでオプションを表示します。表情が変わるときだけ動きます。",
        "ko": "Pilot은 작은 종이비행기로, 카드에 표시된 에이전트 중 가장 빠듯한 한도를 보여 줍니다. 순항, 경계, 걱정, 한도 도달 시 지상 대기, 재설정 직후 축하, 최신 정보가 없으면 회색입니다. 클릭하면 카드가 열리고, 원하는 곳으로 드래그할 수 있으며, 오른쪽 클릭으로 옵션을 엽니다. 기분이 바뀔 때만 움직입니다.",
        "es": "Pilot es un pequeño avión de papel que muestra la cuota más justa de los agentes de tu tarjeta: en crucero, alerta, preocupado, en tierra al llegar a un límite, celebrando justo después de un reinicio y en gris sin una lectura reciente. Haz clic para abrir la tarjeta, arrástralo adonde quieras y haz clic derecho para ver las opciones. Solo se mueve cuando cambia de ánimo.",
        "fr": "Pilot est un petit avion en papier qui indique le quota le plus serré des agents de votre carte : en vol tranquille, attentif, inquiet, cloué au sol à la limite, en fête juste après une réinitialisation, et grisé sans lecture récente. Cliquez pour ouvrir la carte, faites-le glisser où vous voulez, clic droit pour les options. Il ne bouge que lorsque son humeur change.",
        "de": "Pilot ist ein kleiner Papierflieger, der das knappste Kontingent der Agenten auf deiner Karte zeigt: entspannt, wachsam, besorgt, am Boden beim Limit, feiernd direkt nach einem Zurücksetzen und grau ohne aktuelle Ablesung. Klicken öffnet die Karte, Ziehen verschiebt ihn, ein Rechtsklick zeigt die Optionen. Er bewegt sich nur, wenn sich seine Stimmung ändert.",
        "pt-BR": "O Pilot é um pequeno avião de papel que mostra a cota mais apertada dos agentes do seu cartão: em cruzeiro, em alerta, preocupado, em solo ao atingir um limite, comemorando logo após uma redefinição e cinza sem leitura recente. Clique para abrir o cartão, arraste-o para onde quiser e clique com o botão direito para ver as opções. Ele só se mexe quando o humor muda.",
        "it": "Pilot è un piccolo aeroplano di carta che mostra la quota più stretta degli agenti della tua scheda: in crociera, in allerta, preoccupato, a terra al limite, in festa subito dopo un ripristino e grigio senza una lettura recente. Fai clic per aprire la scheda, trascinalo dove vuoi e usa il clic destro per le opzioni. Si muove solo quando cambia umore."],
    "companion.helpMotion": [
        "en": "Pilot stays still with Reduce Motion.",
        "zh-Hant": "開啟「減少動態效果」時 Pilot 保持靜止。",
        "zh-Hans": "开启“减弱动态效果”时 Pilot 保持静止。",
        "ja": "「視差効果を減らす」がオンのときは Pilot は動きません。",
        "ko": "'동작 줄이기'가 켜져 있으면 Pilot은 움직이지 않습니다.",
        "es": "Con «Reducir movimiento», Pilot se queda quieto.",
        "fr": "Avec « Réduire les animations », Pilot reste immobile.",
        "de": "Mit „Bewegung reduzieren“ bleibt Pilot still.",
        "pt-BR": "Com “Reduzir movimento”, o Pilot fica parado.",
        "it": "Con «Riduci movimento», Pilot resta fermo."],
    "companion.size": [
        "en": "Size", "zh-Hant": "大小", "zh-Hans": "大小", "ja": "サイズ", "ko": "크기",
        "es": "Tamaño", "fr": "Taille", "de": "Größe", "pt-BR": "Tamanho", "it": "Dimensione"],
    "companion.size.small": [
        "en": "Small", "zh-Hant": "小", "zh-Hans": "小", "ja": "小", "ko": "작게",
        "es": "Pequeño", "fr": "Petit", "de": "Klein", "pt-BR": "Pequeno", "it": "Piccolo"],
    "companion.size.medium": [
        "en": "Medium", "zh-Hant": "中", "zh-Hans": "中", "ja": "中", "ko": "중간",
        "es": "Mediano", "fr": "Moyen", "de": "Mittel", "pt-BR": "Médio", "it": "Medio"],
    "companion.size.large": [
        "en": "Large", "zh-Hant": "大", "zh-Hans": "大", "ja": "大", "ko": "크게",
        "es": "Grande", "fr": "Grand", "de": "Groß", "pt-BR": "Grande", "it": "Grande"],
    "companion.onTop": [
        "en": "Keep Pilot on top", "zh-Hant": "Pilot 保持置頂", "zh-Hans": "Pilot 保持置顶", "ja": "Pilot を常に手前に表示", "ko": "Pilot 항상 위에 표시",
        "es": "Mantener a Pilot encima", "fr": "Garder Pilot au premier plan", "de": "Pilot im Vordergrund halten", "pt-BR": "Manter o Pilot na frente",
        "it": "Tieni Pilot in primo piano"],
    "companion.resetPosition": [
        "en": "Reset position", "zh-Hant": "重設位置", "zh-Hans": "重置位置", "ja": "位置をリセット", "ko": "위치 초기화",
        "es": "Restablecer posición", "fr": "Réinitialiser la position", "de": "Position zurücksetzen", "pt-BR": "Redefinir posição", "it": "Ripristina posizione"],
    "companion.open": [
        "en": "Open card", "zh-Hant": "打開小卡", "zh-Hans": "打开小卡", "ja": "カードを開く", "ko": "카드 열기",
        "es": "Abrir la tarjeta", "fr": "Ouvrir la carte", "de": "Karte öffnen", "pt-BR": "Abrir o cartão", "it": "Apri la scheda"],
    "companion.hide": [
        "en": "Hide Pilot", "zh-Hant": "隱藏 Pilot", "zh-Hans": "隐藏 Pilot", "ja": "Pilot を隠す", "ko": "Pilot 숨기기",
        "es": "Ocultar a Pilot", "fr": "Masquer Pilot", "de": "Pilot ausblenden", "pt-BR": "Ocultar o Pilot", "it": "Nascondi Pilot"],
    "companion.offer": [
        "en": "Show Pilot, a small paper plane that tracks your quota on the desktop",
        "zh-Hant": "在桌面顯示 Pilot：一架顯示額度的小紙飛機", "zh-Hans": "在桌面显示 Pilot：一架显示额度的小纸飞机",
        "ja": "デスクトップに Pilot を表示（使用枠を知らせる小さな紙飛行機）", "ko": "데스크톱에 Pilot 표시 (한도를 알려 주는 작은 종이비행기)",
        "es": "Mostrar a Pilot, un pequeño avión de papel que muestra tu cuota en el escritorio",
        "fr": "Afficher Pilot, un petit avion en papier qui montre votre quota sur le bureau",
        "de": "Pilot zeigen, einen kleinen Papierflieger, der dein Kontingent auf dem Schreibtisch anzeigt",
        "pt-BR": "Mostrar o Pilot, um pequeno avião de papel que indica sua cota na Mesa",
        "it": "Mostra Pilot, un piccolo aeroplano di carta che indica la tua quota sulla scrivania"],
    "companion.offerNote": [
        "en": "You can change this any time in Settings or from Pilot’s right-click menu.",
        "zh-Hant": "之後可隨時在「設定」或 Pilot 的右鍵選單中更改。", "zh-Hans": "之后可随时在“设置”或 Pilot 的右键菜单中更改。",
        "ja": "あとから「設定」または Pilot の右クリックメニューでいつでも変更できます。", "ko": "나중에 설정이나 Pilot의 오른쪽 클릭 메뉴에서 언제든지 바꿀 수 있습니다.",
        "es": "Puedes cambiarlo cuando quieras en Ajustes o en el menú contextual de Pilot.",
        "fr": "Vous pouvez le modifier à tout moment dans Réglages ou dans le menu contextuel de Pilot.",
        "de": "Du kannst das jederzeit in den Einstellungen oder im Kontextmenü von Pilot ändern.",
        "pt-BR": "Você pode mudar isso quando quiser nas Configurações ou no menu de contexto do Pilot.",
        "it": "Puoi cambiarlo in qualsiasi momento nelle Impostazioni o nel menu contestuale di Pilot."],
]
