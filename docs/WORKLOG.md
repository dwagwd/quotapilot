# WORKLOG — codex-usage-widget

只增不改的工作日誌，讓不同 session 可以接續。每個 session 結束前在**最下方**加一筆，不要改寫或刪除舊紀錄。
目前狀態請看 `docs/HANDOFF.md`。

格式：

```
## YYYY-MM-DD · <session / thread 名稱> · <角色：orchestrator / builder / reviewer / 其他>
- 做了什麼：
- 測試與結果（只寫實際跑過的）：
- 決策：
- 下一步：
```

## 早期紀錄（由 git log 整理，最新 20 筆）

- 2026-11-28：`c739300` Windows: find npm (vendored codex.exe), winget and Scoop installs of Codex; tray asks once for Claude plan usage like macOS and has a menu toggle; card review fixes and short-format tests；`f52ba9d` Tray card: always dark like the macOS HUD card; nearly opaque so windows behind do not show through；`ca48b8a` Tray card: macOS card look (title with all-agents tokens, agent blocks, 5h/wk bar rows with % and ↻ countdown, translucent rounded card, hide button); real Windows desktop screenshot in CI；`f17901d` Tray app: show errors from the stats menu item and from building the card; pass TAG to the tray screenshot step；`e794595` Tray app: rename to QuotaPilotTray.exe, bound the CLI read, harden autostart and terminal launch
- 2026-11-29：`daaaddb` Site data: daily check 2026-11-29
- 2026-11-30：`3e883fe` Site data: daily check 2026-11-30
- 2026-12-01：`382096e` Site data: daily check 2026-12-01
- 2026-12-02：`5cfe4b7` Site data: daily check 2026-12-02
- 2026-12-04：`b4f0233` Site data: daily check 2026-12-04
- 2026-12-05：`f0ac4b5` Site data: daily check 2026-12-05
- 2026-12-06：`764d5c9` Site data: daily check 2026-12-06
- 2026-12-07：`1fc84f6` Site data: daily check 2026-12-07
- 2026-12-08：`2ad3b60` Site data: daily check 2026-12-08
- 2026-12-09：`ee59e02` Site data: daily check 2026-12-09
- 2026-12-10：`f7414c8` Site data: daily check 2026-12-10
- 2026-12-11：`bbb7e74` Site data: daily check 2026-12-11
- 2026-12-12：`0deec9d` Site data: daily check 2026-12-12
- 2026-12-13：`f44fce6` Site data: daily check 2026-12-13
- 2026-12-14：`188e768` Site data: daily check 2026-12-14

## 2026-12-14 · 專案管理 thread「為每個專案加上工作日誌」(Claude) · 其他

- 做了什麼：建立本 WORKLOG.md，並依 git log 與現有文件自動建立 docs/HANDOFF.md（未人工核對）；在 CLAUDE.md／AGENTS.md（如有）加上「開工先讀 HANDOFF.md、結束前寫 WORKLOG.md」規則。
- 測試與結果：純文件變更，未跑程式測試；已用 git show 確認 commit 只含這幾個文件。
- 決策：用暫存 index commit，只納入上述文件，不動其他未 commit 的改動；只在本機 commit，不 push。
- 下一步：下一個在這裡工作的 session 核對 HANDOFF.md，並照新規則記錄。
