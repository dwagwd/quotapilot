**建議暫緩發行。** 已公開的 Release 在重跑時仍可能出現安裝器與校驗清單不一致。Windows 安裝器新增的檔案檢查也可能在正式安裝開始前，讓原本可用的托盤無法啟動。

| 原發現 | 判定 | 一行證據 |
|---|---|---|
| UPD-01 | PARTIAL | `quotapilot.iss` 已在停止托盤前檢查目錄，失敗時也會寫入原因並嘗試重啟，但 `FileReplaceable` 若無法把執行檔改回原名，`StartTray` 仍會從已不存在的原路徑啟動。 |
| UPD-02 | PARTIAL | 首次發行已改用草稿，但 `.github/workflows/release.yml:457–461` 在重跑公開標籤時仍會以 `--clobber` 覆寫下載檔；若此後中止，公開的 `SHA256SUMS.txt` 會繼續指向舊安裝器。 |
| UPD-03 | FIXED | `site/assets/config.js` 以同一標籤下載到全新暫存目錄，下載或雜湊檢查失敗即停止，並在安裝器本身退出且回傳零後才執行 `status`。 |
| UPD-04 | PARTIAL | `scripts/build-install.sh` 已為 `QuotaPilot.app` 加入暫存及備份還原，但仍在 `ditto` 前刪除舊名稱的 App，且第二個程序可在第一個程序建立鎖目錄、尚未寫入 PID 時刪除其鎖。 |
| UPD-05 | FIXED | `Uninstall.swift` 的 `windowsWords` 保留 Windows 路徑的反斜線，`ourBridgeScript` 會正規化路徑後比對橋接目錄，兩個 Windows CI 情境也已改用寫入端的 `list2cmdline` 格式。 |
| UPD-06 | FIXED | `UpdateInstall.cs` 將 15 分鐘總期限傳至本文讀取，每次讀取另限閒置 30 秒，校驗清單以 8 KiB 分塊讀取並在累積超過 64,000 位元組前拒收。 |
| UPD-07 | PARTIAL | `UpdateService.cs` 已能取消暫停中的下載，但最後一次 `Abandoned()` 與 `launcher.RunAsync` 之間仍可切換頻道，且 `WhenIdleAsync()` 若在 `SetIdle()` 完成後才建立等待物件，新頻道的檢查便可能一直等下去。 |
| UPD-08 | FIXED | `windows-clean-test.yml:374–381` 已精確比較去除建置中繼資料的托盤版本，並執行安裝目錄內的 CLI，核對退出碼及完整的 `quotapilot <版本>` 輸出。 |
| UPD-09 | FIXED | `check-release.py` 與 `release.yml` 已接受 `X.Y.Z-rc.N`，Windows 固定版本取數字部分，GitHub Release 設為預發行，RC 跳過 bottle 並保留穩定版 formula。 |
| UPD-10 | PARTIAL | Swift 的 `homebrewInstall` 與 C# 的 `IsHomebrewQuotaPilot` 已排除一般前綴及其他 formula，但仍只做 `contains` 字串比對，獨立副本路徑只要含 `/Cellar/quotapilot/` 就會誤判。 |

**新增 HIGH｜Windows 安裝前檢查可能破壞現有安裝。** `packaging/windows/quotapilot.iss` 的 `FileReplaceable` 直接把使用中的安裝檔改名為 `.qp-probe`。若安裝器在兩次改名之間中止，或第二次改名失敗，原檔名便會消失。這發生在 `PrepareToInstall`，早於安裝器複製檔案的階段；下次執行也沒有還原殘留探測檔的步驟。若受影響的是 `QuotaPilot.exe`，更新失敗後連舊版都無法啟動。現有鎖檔測試只覆蓋第一次改名失敗。

本次為唯讀複驗。實際執行 `site/tests/config.test.mjs`，7 項通過；其中 Windows 指令測試檢查命令內容與順序。其餘判定依程式路徑，未執行 Windows 安裝、Swift／.NET 建置或 GitHub Release 工作流程。

VERDICT: FAIL