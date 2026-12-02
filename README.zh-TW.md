# QuotaPilot

[![最新版本](https://img.shields.io/github/v/tag/dwagwd/quotapilot?label=version)](https://github.com/dwagwd/quotapilot/releases/latest) [![授權：MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) ![免費開源](https://img.shields.io/badge/free-open%20source-brightgreen) ![macOS · Windows · Linux](https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-lightgrey)

**免費、開源的 Codex 與 Claude Code 額度監控，支援 macOS、Windows、Linux，並建議你接下來該用哪一個。** 原生 macOS 桌面小卡與選單列圖示、Windows 工作列 App，以及可在 macOS、Linux、Windows 使用的 `quotapilot` 指令。

- 其中一個 agent 快用完時，提醒會告訴你該切換到哪一個、還剩多少；重置後可以接續中斷的 Codex 工作（選用）。
- 把你的輸出速度與方案額度和社群中位數比較。分享是選用且匿名的，送出前會先預覽內容。
- [AI Quota Watch](https://aiquotawatch.pages.dev/zh/) 網站列出各方案額度與重置紀錄，每個數字都附來源。

<img src="assets/screenshot-card.png" width="380" alt="QuotaPilot 卡片：Claude 與 Codex 額度、token 速度與重置倒數">

```sh
brew tap dwagwd/quotapilot https://github.com/dwagwd/quotapilot
brew install dwagwd/quotapilot/quotapilot
quotapilot open --link
```

Apple Silicon 且 macOS 15 以上的 Mac，Homebrew 會直接安裝預先編譯的套件，幾秒完成。其他 Mac 會從原始碼編譯（約兩分鐘，需要 Xcode Command Line Tools）。`quotapilot open --link` 會啟動選單列 App，並在 `~/Applications` 建立連結，讓 QuotaPilot 出現在該資料夾（Finder、Dock）。之後用 `brew upgrade quotapilot` 更新，也可以在 App 的「設定 → 一般 → 更新」或用指令 `quotapilot update check` 檢查（`quotapilot config update-channel latest` 會一併提供預先發行版）。Windows 安裝程式版的托盤可用「立即更新」自行更新。

<!-- sponsor:start --><!-- sponsor:end -->

**[AI Quota Watch](https://aiquotawatch.pages.dev/zh/)** 是本專案的網站：ChatGPT、Claude、Gemini、Grok 的方案額度、重置紀錄與社群實測速度，每個數字都附來源（[網站原始碼](site/)）。

[English](README.md) · [完整功能](docs/features.zh-TW.md) · [隱私](PRIVACY.md) · [其他 agent 連接指南](docs/providers.md) · [MIT 授權](LICENSE)

非官方社群專案，與 OpenAI、Anthropic、Google、Cursor 無隸屬或背書關係。

## 為什麼用 QuotaPilot

- **原生、輕量。** 使用 AppKit 與 Swift，沒有瀏覽器執行環境。本機一分鐘的量測約使用 27 MiB 記憶體、單核 0.05% CPU（[量測方式](docs/validation.md#resource-measurement)）。
- **先問再做。** 第一次啟動會先詢問，才修改其他 agent 的設定檔；QuotaPilot 絕不讀取你的 Claude 登入。只看 Codex 額度兩者都不需要。
- **沒有你的同意，資料不會離開你的 Mac。** 沒有遙測。匿名分享預設關閉，送出前會顯示完整內容，之後可以刪除。[隱私說明](PRIVACY.md)
- **不會花掉你的額度。** 只讀取用量，不會自行啟動模型對話（除非你開啟自動續跑），也不會兌換重置額度。

### 為什麼不自己生成一個小工具？

現在用 AI 助手講幾句話就能做出額度小工具。QuotaPilot 是有人維護的開源選擇：

- **macOS 原生。** 使用 AppKit 與 Swift 原生開發，不是網頁殼；另有可在 macOS、Linux、Windows 使用的 `quotapilot` 指令。
- **不用另外註冊帳號。** 不需要 QuotaPilot 帳號或 API 金鑰，看 Codex 額度也不需要 Claude 帳號。它使用你自己的 Codex CLI 取得 Codex 額度，用 Claude Code 自己的狀態列取得 Claude 額度，絕不讀取或傳送任何訂閱登入 token。
- **開源，MIT 授權。** 每一行碰到登入資訊的程式都能檢查，每次發行都附 SHA-256 校驗碼。
- **持續可用。** 每次程式變更都在 macOS、Linux x64、Linux ARM64、Windows x64 上跑 CI 測試。
- **為切換 agent 而設計。** Codex 與 Claude Code 並排顯示，並告訴你哪一個還有額度。可選 Antigravity 額度、Gemini CLI／Grok CLI／Cursor Teams 的 token 或花費統計，以及 macOS 與 Linux 上的本機模型（[支援的服務](docs/providers.md)）。

## 各 provider 的資料從哪裡來

QuotaPilot 絕不讀取或傳送你的 Claude 登入或任何訂閱登入 token。Claude 額度以 Claude Code 自己的狀態列（`rate_limits`）與本機紀錄為準；另外補充讀取 Claude 桌面版自己的 `plan-usage-history.json`（只讀時間戳與兩個方案百分比），再依本機 Claude Code 紀錄估算，顯示為「≈ 估算」，不用於路由與提醒；Codex 來自官方 Codex app-server（用你自己的 Codex）與本機紀錄；Antigravity 來自它的狀態列；Gemini／Grok 只讀本機紀錄；Cursor 與 DeepSeek 只用你自己提供的金鑰呼叫官方 API；本機模型只連你自己的伺服器。完整表格見 [README.md](README.md#where-each-providers-data-comes-from)。

## 功能

**看額度**
- Codex 與 Claude Code 每個 5 小時與每週窗口的方案額度、剩餘百分比與重置倒數。
- 可選：Antigravity、Cursor Teams 額度與 DeepSeek 餘額；Gemini CLI 與 Grok CLI 的 token 用量。
- 可拖曳的小卡，可收合成小膠囊，有詳細、精簡、進度條三種樣式，最多同時顯示五個額度。

**用完之前先知道**
- 每小時消耗幾個百分點，以及照目前速度到重置時會用到多少。
- 可選的提醒：用到 90%，或照目前速度會在重置前用完時通知。
- 可選的自動續跑：窗口重置後接續被中斷的 Codex 工作。

**把工作交給還有額度的 agent**
- 額度路由：網路研究、審查、規劃、實作各自指定 Codex 或 Claude，額度不足時自動改派。
- 審查與 orchestrator skill：一個 agent 規劃與驗收，另一個實作。
- `quotapilot route review` 會印出該用哪個 agent，方便寫進自己的腳本。

**回頭看**
- 24 小時、7 天、30 天的用量統計，依 agent 與模型列出 token。
- 本機任務紀錄與帳號事件紀錄，可以匯出。

十種介面語言。完整列表見 [docs/features.zh-TW.md](docs/features.zh-TW.md)。

## 建置與安裝

需要 macOS 13+、Swift 5.9+／Xcode Command Line Tools、測試用 Python 3，以及已登入 ChatGPT 帳號的 Codex App 或 CLI。Codex 核心小卡不依賴 Python，其他 agent 橋接需要 Python 3。

**Windows／Linux：系統匣小卡與 `quotapilot` 命令列工具。**選單列 App 只支援 macOS；在 Windows 執行 `QuotaPilot-Setup-x64.exe` 安裝（或解壓縮後雙擊 `QuotaPilot.exe`）即可使用系統匣圖示與額度小卡（見 [docs/desktop-tray.md](docs/desktop-tray.md)），命令列工具在 `cli\quotapilot.exe`。在 macOS、Linux、Windows 都可以用 `quotapilot status`（各 agent 額度、24 小時 Token、依工作分派）、`quotapilot watch`（終端機即時更新）、`quotapilot route review`（輸出 codex 或 claude）、`quotapilot stats --hours 168`、`quotapilot config rule web codex`，加上 `--json` 可供腳本與 skill 使用。macOS 上 Homebrew 會把 `quotapilot` 放進 `PATH`（工具位於 `QuotaPilot.app/Contents/Helpers/quotapilot`）；其他平台以 Swift 6.2 以上執行 `swift build -c release --product quotapilot` 建置。

Windows／Linux 的命令列工具可從[最新版本](https://github.com/dwagwd/quotapilot/releases/latest)下載。請參閱 [程式碼簽章政策](docs/code-signing-policy.md)。

**快速安裝：**使用上方的 Homebrew 指令。Apple Silicon 且 macOS 15 以上會直接安裝預先編譯的套件；其他 Mac 會從原始碼編譯。

**從原始碼建置：**先執行 `git clone https://github.com/dwagwd/quotapilot.git quotapilot`，再 `cd quotapilot`。

```sh
./scripts/check.sh
./scripts/build-install.sh
./scripts/launch.sh
```

安裝於 `~/Applications/QuotaPilot.app`。重複啟動只顯示原本的小卡；不設定登入自動啟動。齒輪可調整偏好設定；點標題切换主額度，拖曳空白處移動。滑鼠停在速度上可查看實際觀測長度與定義。

從選單列開啟「資料來源診斷」、開始／結束 Codex 任務紀錄、查看任務／用量事件或分別匯出兩種帳本。額度與帳號 Token 快照會和任務消耗分開保存；詳見[帳本原型說明](docs/task-ledger.md)。

## 數據定義

Codex 額度來自 `account/rateLimits/read`，tokens 來自 `account/usage/read` 的帳號累積回報。兩者獨立計算，不能用固定倍率互換。共享額度無法拆成各模型消耗；Spark 等獨立窗口則分開顯示。Token 回報可能延遲，速度 0 代表未回報增加。

預設觀測最近一小時。暖機需 5 分鐘或所選較短期間；不足完整期間顯示估算。重置、用量下降、帳號或方案切換、時鐘倒退、超過五分鐘中斷均重設基準。Codex 取樣時保留最近最多 31 天；停止時既有檔案會留到下次取樣或手動移除。多日估算需要連續觀測。Bridge 的速度歷史目前保存在記憶體，重開小卡會重新累積。

倒數歸零只表示等待來源確認；缺少資料顯示「—」。Claude／Antigravity 需要 CLI 回報，靜置或退出超過五分鐘會標記過期。其他 agent 的 context window 不被當成累積 token 消耗量。

## 開源準備

採 MIT。包含貢獻、安全回報、隱私、變更記錄、CI、手動打包 workflow 與來源匯出檢查。v0.5.0 更名為 QuotaPilot，並新增可在 macOS、Linux、Windows 使用的 `quotapilot` 命令列工具。不發布簽章的 App；唯一預先編譯的 macOS 套件是在 GitHub 的機器上建置的 Homebrew bottle。Codex 已實測；其他 agent 橋接仍屬實驗性功能，通過資料格式測試但尚未完成真實帳號驗證。

```sh
./scripts/package.sh
```

產出與建置快取預設在 `~/Library/Caches/QuotaPilot/`。發布步驟見 [releasing.md](docs/releasing.md)，測試範圍見 [validation.md](docs/validation.md)。

本機採樣在 `~/Library/Application Support/QuotaPilot/`，偏好設定屬於 `io.github.dwagwd.quotapilot`。請勿將這些個人資料推送至 GitHub。移除時先退出 App；如有安裝其他 agent 橋接，依連接指南還原 statusLine 設定，再移除 App、資料及插件。

## 解除安裝

每個系統都有完整的解除安裝：移除程式、設定與紀錄、開機／登入自動啟動項目，以及 QuotaPilot 對其他工具所做的修改（Claude Code 與 Antigravity 的狀態列還原成你原本的指令，QuotaPilot 產生的 skill 與 Codex `config.toml` 裡的 `claude-tools` 項目會移除；修改任何檔案前都會先備份，且只動 QuotaPilot 自己的項目）。

- **macOS：**選單列圖示 > **解除安裝 QuotaPilot…**，列出將移除的項目、確認後移除，把 App 移到垃圾桶並結束。用 Homebrew 安裝的話，會先移除設定與連線，最後一步是 `brew uninstall dwagwd/quotapilot/quotapilot`。
- **Windows：**設定 > 應用程式 > 已安裝的應用程式 > QuotaPilot > 解除安裝（安裝程式版），或系統匣選單的 **解除安裝 QuotaPilot…**；zip 版請用系統匣選單或 `quotapilot uninstall`，再刪除資料夾。
- **Linux（及任何系統）：**`quotapilot uninstall`（先列出再詢問；`--yes` 略過詢問、`--dry-run` 只列出、`--keep-data` 保留設定與紀錄、`--json` 供腳本使用）。結束代碼：0 完成或無事可做、1 某步驟失敗、2 未確認、4 你選了否。


命令列工具會遵守 macOS App 已儲存的資料讀取選擇。Claude 額度來自 Claude Code 的狀態列，不讀取任何登入（`quotapilot config claude-plan` 已停用，不再有作用）；用 `quotapilot config agent-logs off` 可停用本機記錄掃描。

## 回報問題與建議

遇到問題請[開 issue](https://github.com/dwagwd/quotapilot/issues/new/choose)（App 的選單 → 關於 QuotaPilot → 回報問題… 也會開到同一頁）。建議、疑問與回饋請用[建議與回饋表單](https://github.com/dwagwd/quotapilot/issues/new?template=feature_request.yml)。中文也可以。
