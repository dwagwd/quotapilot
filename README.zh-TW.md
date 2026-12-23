# Coderation

[English](README.md) · **繁體中文** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation：在碰到上限之前，先知道 Codex 與 Claude Code 的額度。卡片顯示每個 agent 的剩餘額度與重置倒數。"></p>

> **還在用 0.11.0 之前的版本（QuotaPilot）嗎？** 請現在更新：這個 repo 已於 2026-12-23 改名，舊版收不到更新。如果 App 沒有顯示更新，請[下載最新版本](https://github.com/dwagwd/coderation/releases/latest)；macOS 請執行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。然後結束並重新開啟 App。如果是從原始碼建置的，請取得新的原始碼並重新建置。

[![最新版本](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![授權：MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) ![免費開源](https://img.shields.io/badge/free-open%20source-brightgreen) ![macOS · Windows · Linux](https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-lightgrey) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**知道 Codex 與 Claude Code 還剩多少額度、什麼時候重置、接下來該用哪一個。** 免費開源：原生 macOS 選單列小卡、Windows 工作列 App，以及可在 macOS、Linux、Windows 使用的 `quotapilot` 指令。不需要帳號，沒有遙測。

- **所有上限一眼看完。** Codex 與 Claude Code 的 5 小時與每週額度，顯示剩餘百分比與重置倒數；也可加入 Antigravity、Cursor Teams、Gemini CLI、Grok CLI。
- **速度預測與提醒。** 每小時消耗速度、重置時會剩多少、快用完前先提醒，額度重置的當下也會通知。
- **依模型分配預算。** 看共用的 Codex 額度被每個模型用了多少，大約還能再跑幾輪（[0.10.0 新功能](CHANGELOG.md)）。
- **切換到還有額度的 agent。** 路由功能會指出哪個 agent 還有額度，你或你的腳本都能用（`quotapilot route review`）。
- **Pilot 小夥伴。** 一架紙飛機，心情跟著你的額度變化，額度重置時還會給你一張分享卡。
- **預設保護隱私。** 只在本機讀取用量，從不讀取或傳送你的登入憑證。選用的匿名分享會先讓你看到要送出的內容，再讓你和社群比較速度與方案。

<img src="assets/screenshot-card.png" width="380" alt="Coderation 卡片：Claude 與 Codex 額度、token 速度與重置倒數">

## 快速開始

macOS 與 Linux：

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows（PowerShell，不需要系統管理員權限）：

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

接著執行 `quotapilot status`。在 macOS 上，`quotapilot open --link` 會啟動選單列 App；Windows 安裝完成後會自動啟動工作列 App。想用 Homebrew，或想先知道腳本做了什麼？請看[安裝細節](#安裝細節)。

<!-- sponsor:start --><!-- sponsor:end -->

**[AI Quota Watch](https://aiquotawatch.pages.dev/zh/)** 是本專案的網站：ChatGPT、Claude、Gemini、Grok 的方案額度、重置紀錄與社群實測速度，每個數字都附來源（[網站原始碼](site/)）。

[完整功能](docs/features.zh-TW.md) · [隱私](PRIVACY.md) · [參與貢獻](CONTRIBUTING.md) · [MIT 授權](LICENSE)

非官方社群專案，與 OpenAI、Anthropic、Google、Cursor 無隸屬或背書關係。產品名稱屬於各自的擁有者。

## 和其他工具比較

也有其他好用的工具在監看 AI coding 的用量。以下依各專案 2026-12-15 的 README，簡短、中立地說明哪個適合你。如果內容過時，歡迎開 issue 告訴我們。

| 工具 | 是什麼 | 平台 | 適合的情況 |
|---|---|---|---|
| **Coderation** | 讀取 Codex 與 Claude Code 即時方案上限的選單列小卡、工作列 App 與 CLI | macOS、Windows、Linux | 你會在 Codex 和 Claude Code 之間切換，想在同一處看到上限、預測與「下一個用誰」的建議 |
| [CodexBar](https://github.com/steipete/CodexBar) | 支援非常多 AI coding 服務上限的選單列 App | macOS、Linux 桌面 | 你想在一個選單列看到越多服務越好 |
| [ccusage](https://github.com/ccusage/ccusage) | 從 Claude Code、Codex 等 agent CLI 的本機紀錄產生報表的命令列工具 | 有 Node.js 的系統 | 你想在終端機看依日、月或 session 的 token 與花費報表 |
| [Claude Code Usage Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) | 附預測的 Claude Code token 用量即時終端機儀表板 | 有 Python 的系統 | 你只用 Claude Code，喜歡全螢幕終端機畫面 |

## 常見問題

**免費嗎？** 是。MIT 授權，沒有付費方案，也不需要帳號。

**需要我的 Claude 或 ChatGPT 登入嗎？** 不需要。Codex 額度來自你自己的 Codex CLI，Claude 額度來自 Claude Code 的狀態列。Coderation 從不讀取或傳送任何訂閱的登入憑證。

**會消耗我的額度嗎？** 不會。它只讀取用量；只有在你開啟自動續跑時才會啟動模型回合。

**會有資料離開我的電腦嗎？** 除非你開啟匿名分享，否則不會。分享預設關閉，而且會先讓你看到要送出的內容。[隱私](PRIVACY.md)

**支援哪些語言？** App 有十種介面語言，包括英文、中文、日文、韓文、西班牙文、法文與德文。

**怎麼移除？** 每個平台都有完整的解除安裝方式，請看[解除安裝](#解除安裝)。

## 安裝細節

兩個腳本都會透過 `api.github.com` 查詢最新版本號（若被限流，則改用 `github.com/dwagwd/quotapilot/releases/latest` 的重新導向）。在 Windows 和 Linux 上，它們只會從 `github.com/dwagwd/quotapilot/releases/download/` 下載檔案，並用該版本的 `SHA256SUMS.txt` 檢查檔案的 SHA-256；不符就什麼都不安裝。Windows 會替目前使用者執行 `QuotaPilot-Setup-x64.exe`（不需要系統管理員權限）；Linux 會把 `quotapilot` 指令放進 `~/.local/bin`（壓縮檔內含一般檔案以外的項目時會被拒絕）。在 macOS 上，腳本只是執行 Homebrew：安裝由 Homebrew 完成，它檢查的是 formula 中記錄的 bottle 本身的 SHA-256，而不是 `SHA256SUMS.txt`（沒有 Homebrew 時，只會印出那一行 `brew` 指令然後停止）。想先看腳本內容：[install.sh](install.sh)、[install.ps1](install.ps1)。要再次移除 Coderation：`curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh -s -- --uninstall`（macOS、Linux）或 `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1))) -Uninstall`（Windows）。

**macOS 使用 Homebrew**（macOS 的一行指令實際執行的就是這些）：

```sh
brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation
brew install dwagwd/quotapilot/quotapilot
quotapilot open --link
```

**改名前就已安裝？** 請略過 `brew tap` 那一行：Homebrew 不允許用新網址重複加入同一個 tap，原有的 tap 可以繼續使用。更新請執行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。

**改名前就已安裝？** 請略過 `brew tap` 那一行：Homebrew 不允許用新網址重複加入同一個 tap，原有的 tap 可以繼續使用。更新請執行 `brew update && brew upgrade dwagwd/quotapilot/quotapilot`。

Apple Silicon 且 macOS 15 以上的 Mac，Homebrew 會直接安裝預先編譯的套件，幾秒完成。其他 Mac 會從原始碼編譯（約兩分鐘，需要 Xcode Command Line Tools）。`quotapilot open --link` 會啟動選單列 App，並在 `~/Applications` 建立連結，讓 App 出現在該資料夾（Finder 會顯示它的檔名 QuotaPilot）。之後用 `brew upgrade quotapilot` 更新，也可以在 App 的「設定 → 一般 → 更新」或用指令 `quotapilot update check` 檢查（`quotapilot config update-channel latest` 會一併提供預先發行版）。Windows 安裝程式版的托盤可用「立即更新」自行更新。Linux 與 Windows：[取得命令列工具](#cli)。

## 為什麼用 Coderation

- **原生、輕量。** 使用 AppKit 與 Swift，沒有瀏覽器執行環境。本機一分鐘的量測約使用 27 MiB 記憶體、單核 0.05% CPU（[量測方式](docs/validation.md#resource-measurement)）。
- **先問再做。** 第一次啟動會先詢問，才修改其他 agent 的設定檔。Codex 額度兩者都不需要，而且 Coderation 絕不讀取或傳送你的 Claude 登入或 token（也不碰任何其他訂閱登入 token）。
- **沒有你的同意，資料不會離開你的 Mac。** 沒有遙測。匿名分享預設關閉，送出前會顯示完整內容，之後可以刪除。[隱私說明](PRIVACY.md)
- **不會花掉你的額度。** 只讀取用量，不會自行啟動模型對話（除非你開啟自動續跑），也不會兌換重置額度。

### 為什麼不自己生成一個小工具？

現在用 AI 助手講幾句話就能做出額度小工具。Coderation 是有人維護的開源選擇：

- **macOS 原生。** 使用 AppKit 與 Swift 原生開發，不是網頁殼；另有可在 macOS、Linux、Windows 使用的 `quotapilot` 指令。
- **不用另外註冊帳號。** 不需要 Coderation 帳號或 API 金鑰，看 Codex 額度也不需要 Claude 帳號。它使用你自己的 Codex CLI 取得 Codex 額度，用 Claude Code 自己的狀態列取得 Claude 額度。Coderation 絕不讀取或傳送你的 Claude 登入或 token（也不碰任何其他訂閱登入 token）。
- **開源，MIT 授權。** 每一行碰到登入資訊的程式都能檢查，每次發行都附 SHA-256 校驗碼。
- **持續可用。** 每次程式變更都在 macOS、Linux x64、Linux ARM64、Windows x64 上跑 CI 測試。
- **為切換 agent 而設計。** Codex 與 Claude Code 並排顯示，並用路由器告訴你哪一個還有額度。可選 Antigravity 額度、Gemini CLI／Grok CLI／Cursor Teams 的 token 或花費統計，以及 macOS 與 Linux 上的本機模型（[支援的服務](docs/providers.md)）。

## 各 provider 的資料從哪裡來

Coderation 絕不讀取或傳送你的 Claude 登入或 token（也不碰任何其他訂閱登入 token）。下表的每一項，不是留在本機，就是使用 provider 的官方 API 加上你自己選擇提供的金鑰。

| Provider | 來源 | 什麼會離開你的電腦 |
|---|---|---|
| Codex | 官方 Codex app-server（用你自己的 Codex 執行 `codex app-server`），加上本機 session 紀錄 | Coderation 不送出任何東西：只有你自己的 Codex 會連線到 OpenAI |
| Claude | Claude Code 的狀態列（`rate_limits`），加上本機紀錄用於 token 估算 | 無 |
| Claude（桌面版，估算） | Claude 桌面版自己的 `plan-usage-history.json`（只讀時間戳與兩個方案百分比），加上本機 Claude Code 紀錄；顯示為「≈ 估算」，不用於路由或提醒 | 無 |
| Antigravity | 它的狀態列，透過選用的橋接 | 無 |
| Gemini CLI、Grok CLI | 只讀本機紀錄（token 數量） | 無 |
| Cursor | 官方 Team Admin API，使用你的管理員金鑰與成員電子郵件（`scripts/cursor-collector.py`，選用） | 金鑰只會送到 `api.cursor.com` |
| DeepSeek | 官方餘額 API，使用你的金鑰（Keychain，或你同意後取自 Claude Code 設定中的金鑰） | 金鑰只會送到 `api.deepseek.com` |
| OpenAI 與 Anthropic API 用量 | 官方管理用量 API，使用另外的管理員金鑰（預設關閉） | 金鑰只會送到該 provider 自己的主機 |
| 本機模型 | 你自己的本機伺服器（Ollama、LM Studio、llama.cpp、oMLX） | 無 |

## 功能

**看額度**
- Codex 與 Claude Code 每個 5 小時與每週窗口的方案額度、剩餘百分比與重置倒數。
- 可選：Antigravity、Cursor Teams 額度與 DeepSeek 餘額；Gemini CLI 與 Grok CLI 的 token 用量。[支援的服務](docs/providers.md)
- 可拖曳的小卡，可收合成小膠囊，有詳細、精簡、進度條三種樣式，最多同時顯示五個額度。

**用完之前先知道**
- 每小時消耗幾個百分點，以及照目前速度到重置時會用到多少。
- 可選的提醒：用到 90%，或照目前速度會在重置前用完時通知；額度重置時也會通知一次（預設開啟，`quotapilot config reset-notify off` 可關閉）。這不會額外發出任何請求，只是比對 Coderation 本來就會讀取的數值。
- 可選的自動續跑：窗口重置後接續被中斷的 Codex 工作。
- Codex 依模型分配預算：每個模型用了共用 5 小時與每週窗口的多少、還剩多少，大約還能再跑幾輪（`quotapilot budget`、統計視窗、工作列視窗）。這些是估計值，請看[支援的服務](docs/providers.md)。

**用還有額度的那個 agent**
- 額度路由器會為網路搜尋、審查、規劃與實作選出 Codex 或 Claude，其中一個快用完時自動改用另一個。
- 審查與協調 skill，讓一個 agent 負責規劃與檢查、另一個負責實作。
- `quotapilot route review` 會印出該使用的 agent，方便放進你自己的腳本。

**回頭看**
- 24 小時、7 天、30 天的使用統計，列出每個 agent 與模型的 token 總量。
- 本機工作紀錄與可匯出的帳號事件紀錄。

**分享與比較（全部可選）**
- Pilot，一架心情跟著額度變化的紙飛機小夥伴，額度重置時產生 1200 x 630 的分享卡（`quotapilot companion --share card.png`）。
- `quotapilot compare` 把你的速度與方案額度和社群中位數並列，什麼都不送出；`quotapilot share` 會先預覽匿名數字，確認後才送出。

共十種介面語言。完整清單見 [docs/features.zh-TW.md](docs/features.zh-TW.md)。

<a id="cli"></a>

## Windows 與 Linux：`quotapilot` 指令列工具

選單列 App 只支援 macOS。**Windows 請用 `QuotaPilot-Setup-x64.exe` 安裝（或解壓縮發行檔後按兩下 `QuotaPilot.exe`），即可使用托盤圖示與額度小卡**（見 [docs/desktop-tray.md](docs/desktop-tray.md)）；`cli\quotapilot.exe` 是指令列工具。在 **macOS、Linux 與 Windows** 上，`quotapilot` 指令都能顯示相同的資料與路由：

```sh
quotapilot status            # 各 agent 的額度、token（24 小時）、各類工作的路由
quotapilot watch             # 在終端機中每 60 秒更新一次
quotapilot route review      # 印出 codex 或 claude，或規則指定的 agent（兩者都快用完時結束碼為 3）
quotapilot stats --hours 168 # 7 天內各 agent 與用途的 token
quotapilot history --since 24h --by task   # 額度消耗、預測與用量歸屬（記錄在本機，見 docs/usage-history.md）
quotapilot budget            # 依模型換算 Codex 額度：各模型已用、剩餘、約還能跑幾個回合（估計，見 docs/providers.md）
quotapilot config rule web codex           # 也可指定任何偵測到的 agent：antigravity、gemini……
quotapilot config mode prefer:antigravity  # 「優先使用某 agent」（需有額度數字的 agent）；也可用 auto、preferCodex、preferClaude
quotapilot status --json     # 給腳本與 skill 使用
quotapilot share             # 選用：預覽匿名的速度／額度數字，再分享到 AI Quota Watch
quotapilot compare           # 把你的速度與方案額度跟社群中位數並排比較（不送出任何東西）
quotapilot uninstall         # 列出，再移除 Coderation 建立的一切（設定、開機啟動、對其他工具的修改）
```

在 macOS 上，Homebrew formula 會把 `quotapilot` 放進 `PATH`（工具位於 App 內的 `QuotaPilot.app/Contents/Helpers/quotapilot`）。在 Linux 與 Windows 上，請從[最新發行版](https://github.com/dwagwd/coderation/releases/latest)下載你的平台的壓縮檔（Linux x64 或 ARM64、Windows x64），並用附帶的 `.sha256` 檔驗證。在 Windows 上，可執行 `QuotaPilot-Setup-x64.exe`（只為你的使用者安裝，不需要系統管理員權限），或把 `quotapilot-windows-x64.zip` 解壓縮到單一資料夾並保持其結構：最上層是 `QuotaPilot.exe`（托盤 App）與授權檔，`quotapilot.exe` 與隨附的 DLL 在 `cli\` 內。要從原始碼編譯，請用 Swift 6.2 或更新版本執行 `swift build -c release --product quotapilot`（執行檔在 `.build/release/`）。

[程式碼簽署政策](docs/code-signing-policy.md)

要取得 Codex 額度，需要在 `PATH` 上有 Codex CLI。Claude 額度來自 Claude Code 的狀態列（不會讀取任何登入或 token；`quotapilot config claude-plan` 已停用，不會有任何作用）。指令列工具在 macOS 上沿用 App 儲存的收集選擇；`quotapilot config agent-logs off` 會停用本機紀錄掃描。設定存放於 `~/.local/state/quotapilot/cli-config.json`（Linux）或 `%LOCALAPPDATA%\QuotaPilot\cli-config.json`（Windows）；在 macOS 上則使用 App 的設定。

每次推送都會在 Linux x64、Linux ARM64 與 Windows x64 上做驗收檢查（可運作、上傳、隱私、CPU 與記憶體）。狀態與計畫見 [docs/linux-windows.md](docs/linux-windows.md)。

## 建置與安裝

需求：macOS 13 以上、Swift 5.9 以上／Xcode Command Line Tools、用於測試與打包的 Python 3，以及已用 ChatGPT 帳號登入的 Codex 桌面版或 CLI。核心的 Codex App 是原生的，不需要 Python；選用的 provider 橋接需要 Python 3。

**快速安裝：** 使用上方的 Homebrew 指令。在 Apple Silicon 且 macOS 15 以上，會安裝預先編譯的套件；其他 Mac 則從原始碼編譯 Coderation。

**從原始碼：** 複製儲存庫：

```sh
git clone https://github.com/dwagwd/coderation.git quotapilot
cd quotapilot
```

然後建置並啟動：

```sh
./scripts/check.sh
./scripts/build-install.sh
./scripts/launch.sh
```

App 安裝在 `~/Applications/QuotaPilot.app`。再次開啟只會顯示現有的執行個體。在「設定」中開啟「登入時開啟」，即可隨 macOS 啟動。用選單列圖示來隱藏／顯示、重新整理、釘選或結束。

按下**齒輪**可設定語言、觀測窗口、速率單位、額外額度、RGB 顏色、節能與 provider 匯入，然後按「套用」。按卡片標題可選擇額度窗口。拖曳空白處可移動卡片。把滑鼠移到每個速率上，可看到它的來源與實際觀測時長。

用選單列圖示可開啟「來源診斷…」、開始或結束 Codex 工作紀錄、查看工作／事件歷史，或匯出任一份紀錄。帳號層級的額度與 token 觀測，和各工作的消耗是分開的；見[原型說明](docs/task-ledger.md)。

專案內附 Codex 外掛清單與啟動 skill。見 [Codex 外掛設定](docs/plugin.md)。

## 數字代表什麼

| 指標 | 來源 | 計算方式與範圍 |
|---|---|---|
| 方案額度 | `account/rateLimits/read` | 所選額度窗口內觀測到的百分點增加量。顯示的方案名稱由後端回報。 |
| 帳號 token | `account/usage/read` → `summary.lifetimeTokens` | 帳號層級回報的累計 token 計數器的觀測增加量。這不是各模型的量測值。 |
| 重置倒數 | `resetsAt` | 距離後端提供的重置時間還有多久；倒數到零不代表已假定重置發生。 |

**token 不會用固定倍率換算成額度。** 不同模型與方案消耗額度的方式可能不同。共用的額度桶不會提供各模型的歸屬，所以小卡只回報實際的額度桶變化，不會把它標成某一個模型的用量。獨立的 Spark 額度桶與主要的共用 Codex 額度桶是分開的。

速率是估計值：差值除以經過的觀測時間（包含閒置時間），再換算成所選的顯示單位。「每天」是把觀測到的速度放大，並不是對未來消耗的承諾。頁尾顯示你要求的觀測窗口，工具提示顯示每個指標實際觀測的時長。

預設是最近一小時，以每小時顯示。暖機需要 5 分鐘或所要求窗口中較短者。比要求的窗口短的觀測會標示為估計值。延長窗口時不會編造歷史樣本。計數器可能延遲更新；token 速率為零代表沒有回報的增加，並不證明模型完全沒有活動。

額度重置、減少、方案變更、帳號切換、時鐘倒退，或超過 5 分鐘的空檔，都會讓受影響的觀測區段重新開始。token 計數器修正與帳號切換同樣會讓 token 觀測重新開始。收集期間最多保留 31 天的樣本；停止或離線的安裝會保留最後的檔案，直到恢復收集或檔案被移除。因此被中斷的多日 session 不會產生連續多日的速率。

缺少或不支援的 token 資料會顯示 `—`，額度則繼續運作。只有 API 金鑰的帳號可能無法使用這些 ChatGPT 用量端點。Codex 的驗證由 Codex 自己處理；小卡絕不讀取或複製驗證檔，也不會啟動模型對話。

## 開發與打包

```sh
./scripts/check.sh     # Swift 測試 + 原始碼匯出檢查
./scripts/build.sh     # 在本機建置／簽署，不安裝
./scripts/package.sh   # 依架構的 App ZIP + 可攜式原始碼 ZIP
```

建置預設使用 `~/Library/Caches/QuotaPilot/`。可視需要覆寫 `QUOTAPILOT_BUILD_CACHE`、`QUOTAPILOT_TEST_CACHE` 或 `QUOTAPILOT_DIST_DIR`。直接啟動原生執行檔時，可用 `CODEX_USAGE_CODEX_PATH` 指定自訂的 Codex 執行檔。

建置結果由編譯它的機器進行 ad-hoc 簽署（設定 `QUOTAPILOT_SIGN_IDENTITY` 可改用你自己的 Developer ID 簽署）。目前沒有發佈已簽署的 App。唯一預先編譯的 macOS 套件是在 GitHub runner 上建置的 Homebrew bottle；`./scripts/build.sh` 則在本機編譯。手動執行的 GitHub Actions 打包流程只會產生供測試用的 ad-hoc 成品。[發行檢查清單](docs/releasing.md)

## 本機資料與移除

樣本與診斷快照存放於 `~/Library/Application Support/QuotaPilot/`（Linux：`~/.local/state/quotapilot/`，Windows：`%LOCALAPPDATA%\QuotaPilot\`）。在 macOS 上，偏好設定使用 `io.github.dwagwd.quotapilot` defaults domain。請避免把這些檔案或未遮蔽的截圖上傳到公開的 issue。不會安裝常駐程式；只有在你開啟「登入時開啟」時才會有登入項目。

## 解除安裝

每個系統都有完整的解除安裝，會移除程式、其設定與歷史、開機啟動項目，以及 Coderation 對其他工具所做的修改（Claude Code 與 Antigravity 的狀態列會還原成你原本的設定，Coderation 產生的 skill 與 Codex `config.toml` 中的 `claude-tools` 項目會被移除；它編輯的每個檔案都會先備份，而且只會動 Coderation 自己的項目）。

- **macOS：** 選單列圖示 > **解除安裝 Coderation…**。它會列出將移除的項目，再移除，把 App 移到垃圾桶並結束。用 Homebrew 安裝的？同一個選單項目會移除設定與連線，並給你最後一步：`brew uninstall dwagwd/quotapilot/quotapilot`。
- **Windows：** 設定 > 應用程式 > 已安裝的應用程式 > Coderation > 解除安裝（安裝程式版），或托盤選單的**解除安裝 Coderation…**。使用 zip 版時，請用托盤選單或 `quotapilot uninstall`，再刪除資料夾。
- **Linux（以及任何系統）：** `quotapilot uninstall`（會先列出並詢問；`--yes` 略過詢問，`--dry-run` 只列出，`--keep-data` 保留設定與歷史，`--json` 供腳本使用）。然後刪除 `quotapilot` 執行檔與托盤資料夾（如果有的話）。結束碼：0 完成或無事可做，1 某個步驟失敗，2 未確認，3 macOS App 正在執行（請先結束），4 已拒絕。凡是 Coderation 並非自己寫入的東西（只是看起來像橋接的狀態列、其他形式的 Codex `claude-tools` 項目、符號連結的 skill）都不會動，只會回報；符號連結的設定檔會在它真正所在的位置編輯。

## 狀態

目前版本請看最上方的徽章；變更記錄在 [CHANGELOG.md](CHANGELOG.md)。維護者每天都在使用 Codex 與 Claude Code。Antigravity 與 Cursor 橋接是實驗性的，只用測試資料驗證過。CI 在 macOS 15、Linux x64 與 ARM64、Windows x64 上建置並測試；macOS 13 與 14、Intel Mac 與 Windows on ARM 應該也能運作，但 CI 沒有測試。見[驗證範圍](docs/validation.md)。

如果 Coderation 對你有幫助，給顆星能讓更多人找到它。發現問題？[開一個 issue](https://github.com/dwagwd/coderation/issues/new/choose)（App 裡也有同樣的連結：選單 → 關於 Coderation → 回報問題…）。歡迎用[想法或意見回饋 issue](https://github.com/dwagwd/coderation/issues/new?template=feature_request.yml) 提出想法、問題與回饋。
