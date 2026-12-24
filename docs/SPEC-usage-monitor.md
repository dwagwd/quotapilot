# 交付規格：用量監控第二版（對標 antigravity-usage-monitor）

2026-12-23。分支 `claude/usage-monitor`（自 0.11.2 候選 `77bda9d`），目標版本在 0.11.2 之後。
對標專案 `yuhuan-dev/antigravity-usage-monitor`（GPL-3.0）：只參考功能想法，不讀、不複製其程式碼，不安裝、不執行。

## 比對表

| 功能 | 對方 | Coderation 現況 | 本次 |
|---|---|---|---|
| 支援工具 | 只有 Antigravity | Claude、Codex、Gemini、Grok、DeepSeek、本機模型等 | 維持 |
| 5 小時／週額度、消耗速度、用完預測 | 有 | 有 | 不動 |
| 快取命中率、估算費用、依模型分類 | 有 | 有 | 不動 |
| 輸出速度 | 有 | 有（下限值） | 不動 |
| 第一個字等待時間 | 有 | 無 | 不做：本機 log 推不出準確值 |
| **額度滿格值多少錢（實測統計）** | 單一換算值 | 只有 Codex 預算校準 | 延後（A，不在 0.12.0） |
| 依專案／session 分類、context 大小、子代理占比 | 有 | 無 | **做（B）** |
| 每日各模型趨勢、滑過看明細 | 有 | 只有各家合計曲線 | **做（C）** |
| 匯出 | xlsx／md／圖 | `--json` | 不動 |
| 網頁版、CDP 注入、多帳號憑證庫自動切換 | 有 | 無 | 不做：風險高 |
| Antigravity 本身的資料 | 有 | 無 | 不做：沒有訂閱、沒有真實資料可驗 |

## A. 週額度實際價值 `quotapilot value`（2026-12-24 移出 0.12.0）

專案擁有者 2026-12-24 決定先拿掉美元估算，之後重做。本節與下面提到 window value 的條款（A1–A9、D1 的 `value`）不適用於 0.12.0；原實作在本機分支 `claude/usage-monitor` 的 `7945b59`。

資料來源：本機 `usage-history.jsonl`，只看最近 14 天（原始解析度）。
只算全帳號視窗（`ContributionReport.sharedProvider`），不算單一模型視窗。

算法：同一視窗、同一帳號、同一重置週期內，額度每累積上升 ≥5 個百分點切一段；
該段本機 log 的 token 依 API 牌價計算成本；滿格價值＝成本÷上升百分點×100。
輸出各視窗的加權中位數、25–75 百分位、段數、觀察到的總百分點。

驗收：
- A1 段數 <3 或總上升 <15 點時顯示「資料不足」，不給金額。
- A2 重置（已知重置時間改變超過 60 秒或已過、百分比任何下降）不跨段。
- A8 帳號切換（含任何視窗看到的其他或未知帳號）不跨段；沒有確認的 Codex 帳號就不顯示該視窗。
- A9 Claude 桌面版估計只用它檔案裡目前組織仍列出的讀數；換組織後舊讀數不用。
- A3 百分比上升但本機沒有任何可計價 token 的段落不列入，另計「略過段數」。
- A4 無法定價的 token（含整段都未定價的段落）超過 10% 時標示金額偏低；省略的段數在視窗與指令都顯示。
- A5 Claude 只有桌面版估計讀數時標示 estimated。
- A6 輸出附一句限制：這是 API 牌價換算，其他裝置或網頁的用量會讓數字偏低，模型組合會影響結果。
- A7 `--json` 有同樣欄位；不含帳號雜湊、路徑、專案名。

## B. 分類 `quotapilot stats --by project|session|day`

即時掃本機 log，不寫入任何檔案、不分享。
- B1 各列加總等於同一批事件的總和，重複記錄的呼叫只算一次（明細讀即時紀錄檔，`stats` 讀小時帳本，兩者總數可能略有差異，需在實測時記下差距）。
- B2 列出 token、API 牌價成本、快取命中率；session 列另有最後一次呼叫的 context 大小與子代理占比（Claude）。
- B3 專案名只取目錄最後一段；Grok 無專案資訊顯示 `(unknown)`。
- B4 預設前 15 列，其餘併為 `other`。

## C. 統計視窗

- C1（週額度價值區塊，隨 A 移出 0.12.0）
- C2 新區塊「每日各模型用量」堆疊長條圖，滑過顯示該日各模型 token 與成本。
- C3 新字串 10 種語言齊全（`LocalizationCompletenessTests` 通過）。
- C4 深色／淺色各一張實機截圖。

## 驗證

- 單元測試：B1、B3、B4（`Tests/UsageCoreTests`）。
- `swift build`、`swift test` 全過（經 heavy lock、21:00 之後）。
- 用本機真實資料跑 `stats --by …`，輸出附在回報。
- 獨立審查 PASS 或條件修完複驗。

## 未實測／限制

- Antigravity、Gemini 沒有真實額度資料，本次不宣稱支援其週額度價值。
- Windows／Linux tray 本次不加介面（CLI 指令跨平台可用）。

## Added after review (2026-12-23)

- Sessions and projects are grouped by full id and path and shortened only for display; a repeated name gets "(2)".
- Codex values use the model budget's account timeline; with no confirmed account nothing is shown.
- Without a reset time, a segment ends at a gap over 1 h (5 h window) or 24 h (weekly), or where a reset seen earlier predicts one. A reset inside a shorter gap can still be missed.
- `--by day` keeps every day and model; the row limit applies to projects and sessions.

## Verification results (2026-12-23)

- Swift tests: 873 run, 1 skipped, 0 failures.
- B1: with real data, `stats --by project --hours 168` rows add up to the same total as `stats --hours 168` run a few minutes earlier (under 1% apart; usage was still arriving).
- C4: dark and light renders of the statistics window in Traditional Chinese, from a temporary harness that was removed before the commit. Hovering and the other nine languages were not looked at on screen; a test checks the window-value line in all ten.
- Known: `stats` reads every log file on each run and takes minutes when the external disk is busy (the existing `stats` does too).

## After the major review (2026-12-24)

- Claude projects are resolved per session from that session's own log, so two paths that share an encoded folder name stay apart. Grok sessions use the logged `sid`.
- Model usage is booked per quarter hour in time zones that are not whole hours from UTC; history recorded earlier there keeps hourly edges, so up to 45 minutes around midnight may sit on the neighbouring day.
- (Removed with A: the note about desktop estimates and the window value.)

## Price table dates (2026-12-24)

- D1 Wherever an API-price equivalent is shown (statistics window, daily detail, local models, the menu line's tooltip, `stats`, `stats --by`), the bundled table's last-checked and last-changed dates are shown: in the app in all ten languages, on the command line in English like the rest of its output; every JSON output with such an amount has `pricesChecked` and `pricesChanged`. The Windows/Linux tray shows no such amounts of its own; it opens the command line.
