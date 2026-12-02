**建議阻擋發行。** QP-02 在寫入失敗後仍可能永久漏記，QP-06 在預設壓縮設定下仍會改變任務歸屬。以下依 diff 與測試原始碼唯讀複驗，未執行 Swift 測試或 Windows 安裝器。

| 發現 | 判定 | 證據 |
|---|---|---|
| QP-01 | PARTIAL | `UsageHistory.swift:137` 已等待既有寫入完成，記錄器也在鎖內重查；但 `off` 的鎖內只回傳 `true`，若等待期間另一個 `on` 移除標記，`off` 仍會回報已停用。 |
| QP-02 | PARTIAL | `UsageHistory.swift:481` 的 `replay` 用檔尾紀錄的完整內容判定是否已寫入；同一分鐘、同一 session 的兩次不同呼叫若用量相同，第二批追加失敗後，重播會把第一批當成第二批，清除 `pending` 而永久漏記。 |
| QP-03 | FIXED | `readAll` 以 64 KiB 分塊讀取、限制讀取範圍與單行大小，開檔或讀取失敗回傳 `nil`，`compactFile` 隨即退出，原檔不會被空檔取代。 |
| QP-04 | PARTIAL | 新版寫入者以 `LockFileEx` 互斥，但 `HistoryIO.swift:77` 會直接刪除舊版鎖目錄；Windows 升級時若舊程序仍持鎖，新程序仍可同時進入臨界區。 |
| QP-05 | FIXED | `UsageHistory.swift:547` 依該呼叫所屬 agent 的最新事件時間清理去重鍵；agent 靜默 48 小時不會推進自己的門檻，重掃原事件仍會被略過。 |
| QP-06 | PARTIAL | `UsageHistory.swift:259` 只用**稀疏化後**的配額樣本切區間；回歸案例將 `thinSeconds` 從預設 1800 改成 1，若用預設值，`:20` 的樣本被刪除，測試中的 A／B 會從 10／20 個百分點變成 15／15。 |
| QP-07 | FIXED | `tag run` 保存 `started.tagID`，子程序結束時呼叫 `HistoryTags.stop(id:)`，只會結束該 ID 對應的標籤。 |
| QP-08 | FIXED | `salt()` 無法讀回持久 salt 時回傳 `nil`，記錄器回報 `salt-unavailable`，`tag --here` 與 `--dir` 也會在寫入標籤前以退出碼 1 結束。 |
| QP-09 | FIXED | 記錄器先用 `HistoryKeys.call` 對原始鍵做加鹽雜湊再交給 `CountedCalls`，`migrateKeys` 也會將舊版 Grok 鍵轉成相同雜湊，重掃時能辨認原呼叫。 |
| QP-10 | PARTIAL | `UsageAttribution.swift:379` 已排除相隔 12 小時的樣本，但以 `max(首筆時間, 回看起點)` 縮短檢查範圍；只有最近 5 分鐘的兩筆樣本也能通過 `observedRate`，仍標為最近一小時的 `recent`。 |

**此 diff 新引入的 HIGH 問題**

| 嚴重度 | 位置 | 證據與影響 |
|---|---|---|
| HIGH | `packaging/windows/quotapilot.iss:179` | 升級前的 `FileReplaceable` 會把已安裝的 `QuotaPilot.exe` 改名為 `.qp-probe` 再改回。若安裝程序在兩次改名間中止，或第二次改名失敗，正式路徑就缺少執行檔；`StartTray` 也只查正式路徑，無法恢復舊版托盤。 |
| HIGH | `scripts/build-install.sh:35–43` | `mkdir` 成功到寫入 `pid` 之間有空窗。第二個安裝程序會將尚無 `pid` 的活鎖當成殘留鎖刪除，兩者隨後可同時搬移同一個 `QuotaPilot.app`、刪除同一份 `.previous`，使升級與回復都失去互斥保護。 |

VERDICT: FAIL