# QuotaPilot 0.9.15 後端與邏輯發行審查

**建議阻擋發行。** `history off` 可能回報成功卻繼續記錄；寫入失敗可能讓用量永久漏記；壓縮時若讀取失敗，甚至可能用空檔覆蓋整份歷史。這三項都能從正常 CLI 或背景記錄流程進入。

已依指定先執行 `git log --since=6.days --stat -- .`，並追查 CLI、選單列、記錄器、歸屬、預測及分享路徑。實際執行的 3 個唯讀 Claude bridge 測試全部通過，涵蓋官方欄位、配額與 context 用量的區別，以及無效百分比。Swift 與 Windows 測試僅審閱原始碼。下列「確認」指程式路徑可確認，驗證方式是建議補做的回歸測試。

就**不外送**而言，審閱的 `shareReports` 路徑從快照與掃描結果組合分享內容，未發現它讀取 `usage-history.jsonl`、`usage-tags.json` 或安裝用 salt。另有一項本機識別碼保存問題，見 QP-09。全程未修改專案檔案，也未連網、下單、上傳或發佈。

### QP-01 · HIGH · 確認｜`history off` 可能假成功

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:117` 忽略建立停用標記的結果；`Sources/UsageCore/HistoryCommand.swift:125` 隨即印出已停用，回傳碼為 0。記錄器也只在取得寫入鎖前檢查開關（`UsageHistory.swift:313`）。
- **影響**：標記建立失敗時，後續輪詢仍會記錄。即使標記成功建立，已通過檢查、正在等鎖的程序仍可能在 `off` 返回後寫入。
- **修正建議**：用同一把鎖序列化開關切換與寫入，在鎖內重查開關，並把標記操作失敗回傳給 CLI。
- **驗證方式**：分別測試標記無法建立，以及記錄器等鎖期間執行 `off`。前者應回傳非零；後者在停用成功返回後，紀錄筆數應維持不變。

### QP-02 · HIGH · 確認｜去重狀態與歷史資料可能只寫成一半

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:361` 先儲存去重狀態，再追加 JSONL。追加失敗只把回報筆數歸零，第 380 行仍儲存已推進的狀態。反向也有問題：狀態寫入結果未檢查，狀態解碼失敗則在第 318 行直接從空狀態重來。
- **影響**：追加失敗後重試，同一批 token 會被當成已記錄而略過；若只有 JSONL 寫入成功，重新掃描又可能重複入帳。現有測試 `UsageHistoryTests.swift:207` 只驗證成功寫入後的狀態。
- **修正建議**：為每批資料配置可重播的批次 ID，讓 JSONL 與去重狀態中斷後可核對、補寫，並將儲存錯誤傳回 `record`。
- **驗證方式**：分別讓狀態寫入、JSONL 追加失敗，再重播同一批事件；兩種情況恢復後都應恰好入帳一次。

### QP-03 · HIGH · 確認｜壓縮可將讀取失敗的歷史覆蓋成空檔

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:149` 將整檔讀取失敗轉成 `[]`；第 375 行把這個結果直接交給 `rewrite`。只要目錄允許替換檔案，原檔無法讀取時，空檔仍可能成功取代原檔。此外，讀取會先將整份 JSONL 載入記憶體，24 MiB 門檻在這之後才起作用。
- **影響**：一次讀取錯誤即可清空歷史並被標為壓縮成功；異常大的檔案也可能在開始縮減前就耗盡記憶體。
- **修正建議**：區分空檔、單行損毀與整檔讀取錯誤。逐行限量讀取，只有在完整讀到檔尾且成功產生替代檔後才執行替換。
- **驗證方式**：對非空歷史注入讀取錯誤，同時保持目錄可寫，確認原檔逐位元組保留；另以超大單行測試讀取記憶體上限。

### QP-04 · HIGH · 確認｜Windows 會接管仍有程序持有的寫入鎖

- **位置與證據**：`Sources/UsageCore/HistoryIO.swift:84` 依鎖目錄修改時間判定過期，第 91 行將它移走。持鎖期間沒有續期，也沒有檢查持有者是否存活。`Tests/UsageCoreTests/UsageHistoryTests.swift:116` 要求活躍持有者保有舊鎖，但該測試未限定 POSIX，與 Windows 分支行為衝突。
- **影響**：壓縮或慢速磁碟操作超過預設 60 秒後，第二個程序可以進入同一臨界區；一次重寫可能覆蓋另一個程序剛追加的紀錄。
- **修正建議**：Windows 使用由核心隨 handle 關閉而釋放的跨程序鎖，保留「持有者仍存活就不可接管」的語意。
- **驗證方式**：在 Windows 用兩個程序測試。第一個持鎖超過門檻時，第二個應逾時；終止第一個程序後，第二個應可取得鎖。

### QP-05 · HIGH · 確認｜安靜超過一天的 agent 會重複計入舊 token

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:338` 依各 agent 的最新事件時間減 15 分鐘決定是否接受事件，但第 359 行會清除一天以前的去重鍵。若某 agent 最近一筆事件在兩天前，該事件仍符合接受條件，鍵卻已被清除。
- **影響**：對涵蓋該事件的時段重複掃描，每次都可能新增同一批 token，使歷史總量與工作階段的歸屬權重膨脹。
- **修正建議**：讓事件接受下限與去重鍵保留下限一致，並按 agent 維護。只要某事件仍可被接受，就必須保有足以辨認重播的資訊。
- **驗證方式**：連續兩次提交同一個 48 小時前的事件，其間不加入該 agent 的新事件。第二次應新增 0 筆，總 token 應等於第一次。

### QP-06 · HIGH · 確認｜歷史壓縮會改寫任務歸屬

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:188` 把超過 14 天的 token 依小時合併，時間改成整點，分組鍵不含任務或配額區間。`Sources/UsageCore/UsageAttribution.swift:215` 仍以固定的「起點加 30 秒」決定整桶所屬的區間與標籤。
- **影響**：同一 session 在 10:05 做 A、10:45 做 B，壓縮後兩批用量都視為發生在 10:00:30。原本正確的 B 用量會移到 A、其他標籤或未標記，後半小時的配額增加也可能變成無法歸屬。
- **修正建議**：壓縮時保留已解析的任務與配額區間，或在標籤、配額和重設邊界切開聚合桶。
- **驗證方式**：建立同一 session 在一小時內切換任務且配額分兩次上升的資料，對照壓縮前後 `--by task` 的百分點與未歸屬總量。

### QP-07 · MEDIUM · 確認｜`tag run` 會結束其他工作的同名標籤

- **位置與證據**：`Sources/QuotaPilotCLI/main.swift:1045` 在子程序退出時按文字呼叫 `HistoryTags.stop(label)`；`Sources/UsageCore/UsageAttribution.swift:73` 會結束所有同名且仍開啟的標籤，沒有比對 ID、agent 或目錄。
- **影響**：兩個目錄各自執行名為 `review` 的任務，先完成的一方會關掉另一方的標籤，後續用量失去正確歸屬。
- **修正建議**：讓 `tag run` 保留啟動時取得的 `HistoryTag.id`，結束時只關閉該 ID。手動 `tag stop LABEL` 可沿用原本的語意。
- **驗證方式**：在兩個不同 scope 開啟同名標籤，結束其中一個子程序，確認另一個標籤仍開啟且可歸屬新事件。

### QP-08 · MEDIUM · 確認｜salt 損毀後仍持續寫入無法關聯的紀錄

- **位置與證據**：`Sources/UsageCore/UsageHistory.swift:110` 在 salt 檔過短且無法重建時回傳當次隨機值；第 316 行的記錄器照常使用它。`Sources/UsageCore/HistoryCommand.swift:444` 建立目錄標籤時還會另取一次 salt。現有測試 `UsageHistoryTests.swift:174` 僅檢查損毀檔未被覆寫。
- **影響**：跨輪詢的同一帳號或 session 會產生不同識別碼，預測基線中斷；`tag --here` 與隨後的事件也無法匹配。
- **修正建議**：取得持久 salt 失敗時回傳明確錯誤，暫停需要穩定識別碼的寫入與標籤操作。
- **驗證方式**：以短 salt 連續執行兩次記錄與一次目錄標籤操作，確認回報可診斷錯誤，且未留下使用臨時識別碼的資料。

### QP-09 · MEDIUM · 確認｜Grok 原始 session ID 寫入本機去重檔

- **位置與證據**：`Sources/UsageCore/AgentTokenLedger.swift:165` 把 Grok 的原始 `sid` 放進 `dedupeKey`，第 41 行將該字串直接用作字典鍵；`Sources/UsageCore/UsageHistory.swift:363` 再把整份狀態編碼到 `usage-history-state.json`。
- **影響**：即使 JSONL 中的 `sess` 已雜湊，讀取同目錄的狀態檔仍能取得原始 Grok session ID。這是本機資料最小化缺口；上述分享路徑未見讀取這份檔案。
- **修正建議**：在 history 持久化層以安裝 salt 雜湊去重鍵，並遷移既有鍵，避免升級後重複入帳。
- **驗證方式**：用可辨識的合成 `sid` 重播同一事件兩次，確認只入帳一次，且所有 history 相關檔案均不含該字串。

### QP-10 · MEDIUM · 確認｜長時間沒有樣本，燒速仍會標成「最近一小時」

- **位置與證據**：`Sources/UsageCore/UsageAttribution.swift:370` 建立本週期樣本時未檢查相鄰樣本間隔；`Sources/UsageCore/Usage.swift:315` 以線性插值估算回看起點。只要最新樣本夠新，第 390 行的預測流程就可將這個速率標為 `recent`。
- **影響**：同一週配額若僅在 12 小時前與現在各讀一次，從 20% 升至 80%，報表會給出「近期每小時 5 個百分點」，並用它推算耗盡時間。實際上最近一小時使用了多少，這兩個樣本無從判斷。
- **修正建議**：為 `recent` 設定取樣覆蓋條件；超過容許間隔時，改用已標示的週期平均，或回報資料不足。
- **驗證方式**：以相同重設時間建立相隔 12 小時的兩個樣本，確認 `rateBasis` 不會是 `recent`；再用每五分鐘取樣的既有案例確認正常預測不變。

VERDICT: FAIL
## Ruling (builder, 2026-12-02)

All ten findings are accepted and fixed in commit e42496f ("Usage history: fix the Astra review of 0.9.15"), on top of the merge of origin/main (0.9.15) into `in-app-update`. Tests are in `Tests/UsageCoreTests/UsageHistoryReviewTests.swift` unless noted. Docs: `docs/usage-history.md`, `PRIVACY.md`, `CHANGELOG.md` (Unreleased).

| ID | Ruling | Change | Test |
|---|---|---|---|
| QP-01 | Fixed | `UsageHistoryFiles.setEnabled` returns Bool: writes the marker, checks it exists, then takes the history lock so a recorder past its check has finished; the recorder checks the switch again inside the lock; `history off`/`on` exit 1 with a message when not confirmed (`UsageHistory.swift`, `HistoryCommand.swift`) | `testHistoryOffReportsFailureWhenTheMarkerCannotBeWritten`, `testHistoryOffWaitsForARecorderThatIsAlreadyPastItsCheck`, `testRecorderRechecksTheSwitchAfterTakingTheLock` |
| QP-02 | Fixed | Write-ahead batch: the new state is saved atomically with the batch as `pending`, then appended, then saved without it; a failure at either step is finished on the next run (records already in the file's tail are not appended again). Unreadable state is rebuilt from the history, not from nothing (`UsageHistoryState`, `UsageHistoryRecorder.record`) | `testAppendFailureIsReplayedOnceAndNeverLostOrDoubled`, `testStateWriteFailureAppendsNothingAndLaterRetryRecordsOnce`, `testInterruptedAppendIsCompletedWithoutDuplicatingRecordsAlreadyWritten`, `testUnreadableStateIsRebuiltFromTheHistoryNotFromNothing` |
| QP-03 | Fixed | `readAll` reads in 64 KB chunks, skips lines over 1 MiB without holding them, reads only the tail of a file over 4x the ceiling and returns nil on a read error; `compactFile` replaces the file only after a complete read and a complete write | `testCompactionNeverReplacesAnUnreadableHistoryWithAnEmptyFile` (file made unreadable, directory writable, byte-for-byte check), `testAnOversizedLineIsSkippedWithoutBeingHeldAndTheRestIsRead`, `testAHugeFileIsReadFromItsTailOnly` |
| QP-04 | Fixed, Windows part not run here | The Windows lock is now `LockFileEx` on the lock file (released with the handle), same semantics as `flock`; the stale-takeover code is gone, a leftover lock directory is removed once (`HistoryIO.swift`) | `testLongHolderDoesNotLoseItsLockToAnotherProcessOrDeleteIt` and `testLockHeldFarLongerThanAnyStalenessLimitIsNeverTakenOver` run on every platform, so the Windows CI job (`swift test` on windows-latest) is what exercises `LockFileEx`; two separate processes were not tested, a second handle in the same process is refused the same way |
| QP-05 | Fixed | Each remembered call carries its agent; a call is forgotten only when its own agent's floor (newest event minus 15 minutes) passes it, replacing the global one-day cut | `testAQuietAgentsOldEventIsNotCountedTwice` |
| QP-06 | Fixed | `compacted(... tags:)` merges old token buckets only within the same hour, session, directory, model, task label and stretch between two quota samples or reset times of the agent; a merged record sits at the hour start only when that keeps its task and stretch | `testCompactionKeepsTaskAndQuotaIntervalOfMergedTokens` (`--by task` percentages equal before and after), `testCompactionStillMergesBucketsOfTheSameTaskAndInterval` |
| QP-07 | Fixed | `TagCommand.run` reports the started tag's id; `tag run` ends exactly that id (`HistoryTags.stop(id:)`, `main.swift`); `tag stop LABEL` keeps its meaning | `testTagRunEndsOnlyItsOwnTag`, `testTagCommandReportsTheStartedTagID` |
| QP-08 | Fixed | `salt()` returns nil instead of a throwaway value; the recorder skips with `salt-unavailable`, `tag --here/--dir` exit 1 with a message naming the file | `testDamagedSaltStopsRecordingAndTaggingByDirectory`, `testShortOrEmptySaltFileIsNotUsedAndNotOverwritten` |
| QP-09 | Fixed | Dedupe keys are stored as `h1:` + 24 hex of a salted SHA-256; state version 2 migrates 0.9.15 raw keys on first run (owner taken from the key's provider prefix) | `testStateFileHoldsNoRawSessionIdsOrDedupeKeys` (no file in the folder contains the id), `testRawKeysFromAnOlderStateAreMigratedWithoutDoubleCounting` |
| QP-10 | Fixed | `rateBasis == recent` needs samples through the whole lookback with no gap over 30 minutes (including the sample before the window); otherwise the cycle average or none | `testTwoReadingsTwelveHoursApartAreNotARecentRate`, `testFiveMinuteSamplingStillGivesARecentRate`, `testASingleGapInsideTheLastHourIsNotARecentRate`, existing `testForecastUsesOnlyTheCurrentCycle` unchanged |

Rejected: none. Deferred: none. Limits worth knowing: after a damaged state is rebuilt, events newer than the newest recorded bucket but inside the same minute can be dropped rather than doubled (by design: lose a few tokens, never double); the Windows lock was written against the WinSDK API without a Windows machine here; its first compile and run is the Windows CI job.

## Ruling (recheck)

Codex Astra's recheck (`docs/RECHECK-ASTRA-2026-12-02-usage-history.md`) rated QP-03, 05, 07, 08, 09 FIXED and QP-01, 02, 04, 06, 10 PARTIAL, plus two new HIGH items. All accepted and fixed in the recheck commit.

| Item | Ruling | Change | Test |
|---|---|---|---|
| QP-01 | Fixed | `setEnabled(false)` re-reads the marker inside the lock and returns that, so an `on` that ran while it waited makes it report failure | `testHistoryOffIsNotReportedWhenAnOnRemovedTheMarkerWhileItWaited` |
| QP-02 | Fixed | Every record of a write carries a unique batch id (`bid`, dropped at compaction); the replay of an interrupted write matches records by their full line including that id, so two batches with identical numbers in one minute are never confused | `testTwoIdenticalBatchesInOneMinuteAreToldApartWhenTheSecondAppendFails` |
| QP-04 | Fixed | A leftover lock directory (0.9.15's Windows lock) is no longer deleted at once on Windows: the new lock waits until its owner removes it, and takes it over only when it is over ten minutes old (`HistoryLock.legacyLockMayBeRemoved`); other systems keep removing it immediately | `testAnOlderBuildsLockDirectoryIsNotRemovedWhileItCouldBeLive` (the helper everywhere; the real wait on Windows CI) |
| QP-06 | Fixed | The recheck was right: thinning itself moved quota steps. A quota sample is now dropped only when no token bucket of its agent lies in the stretch dropping it would merge and the merged stretch is at most `thinSeconds`; change points with tokens stay. The regression test now uses the default retention | `testCompactionKeepsTaskAndQuotaIntervalOfMergedTokens` (default retention, `:20` sample kept), `testThinningStillDropsQuotaSamplesThatNoTokenDependsOn`; existing `testCompactionThinsOldQuotaButKeepsResetBoundaries` unchanged |
| QP-10 | Fixed | `recent` also requires the samples to reach back over at least half of the lookback | `testTwoSamplesFromTheLastFiveMinutesAreNotARecentHour` |
| New HIGH: `FileReplaceable` rename (in-app update) | Fixed, see the update ruling | | |
| New HIGH: `build-install.sh` lock gap (in-app update) | Fixed, see the update ruling | | |

Opus recheck follow-up: N3 (Low). When the final state save fails the run no longer compacts (it returns `state-write-failed` first), so the batch ids the next run needs to recognise the pending batch stay in the file. Test: `testAFailedFinalStateSaveDoesNotCompactAwayTheBatchIds` (a test hook fails the second state save of a run; the next run does not append the batch again).
