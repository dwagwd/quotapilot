# QuotaPilot 大更新唯讀審查

**建議暫緩發行。** Windows 托盤會先驗證安裝檔的 SHA-256，但安裝器隨後會結束負責接收安裝結果的托盤程序。若此時安裝失敗，錯誤無法回報，舊版也沒有保證會重新啟動。另一個發行阻擋點是 GitHub Release 會在 Windows 安裝檔與完整校驗清單就緒前公開。

已依要求先執行 `git log --since=6.days --stat -- .`，審查至 `ffd9f56`。全程離線唯讀。另執行了只讀取本機資料的 `site/tests/config.test.mjs`，6 項通過。Swift、.NET 與 Windows 安裝器的測試僅檢閱原始碼，未執行建置或安裝。「確認」表示可由目前程式路徑直接判定，「疑似」表示最終現象仍須在目標平台驗證。

### UPD-01 · HIGH · 確認｜Windows 安裝失敗後，負責回報的托盤已被結束

**證據與影響。** `packaging/windows/quotapilot.iss:130` 在 `InitializeSetup` 就用 `Stop-Process -Force` 關閉舊托盤，停止結果只寫入日誌。等候安裝器並處理非零退出碼的程式卻在舊托盤的 `desktop/QuotaPilotTray/Core/UpdateService.cs:134`。若安裝檔案前因權限不足而失敗，這段錯誤處理已無程序可執行，成功安裝後的重啟步驟也到不了。現有失敗測試只讓替身回傳 `5`，測試程序始終存活。見 `desktop/QuotaPilotTray.Tests/UpdateTests.cs:471`。

**修正建議。** 先確認目標目錄與待寫檔案可更新，再正常關閉托盤。由存活至安裝結束的程序記錄結果，失敗時恢復可用版本並重新啟動。**驗證方式。** 以一般使用者從舊托盤按「立即更新」，分別在停止托盤前、停止後及替換途中注入失敗。三種情境都應能再次啟動完整版本、保留設定，並查到失敗原因。

### UPD-02 · HIGH · 確認｜Release 先公開，安裝檔與校驗清單才陸續補上

**證據與影響。** `.github/workflows/release.yml:56` 先以原始碼和只列原始碼的 `SHA256SUMS.txt` 建立公開 Release；Windows 工作到 `.github/workflows/release.yml:440` 才上傳安裝器，第 446 行才換上完整清單。重跑時，第 53 行還會先覆寫已公開的清單。期間檢查更新的使用者會看到新版卻無法一鍵安裝，或下載完成後因缺少校驗項目而被拒。Windows 建置若失敗，這個狀態會持續。

**修正建議。** 在草稿 Release 或 CI 成品區集齊必要檔案，從最終成品產生清單並驗證，再一次公開。重跑應保留上一組可用成品。**驗證方式。** 分別模擬首次發行與重跑，在 Windows 建置失敗、安裝器上傳後、清單產生前中止；公開端在每個時間點都應能取得同一版本的完整組合。

### UPD-03 · HIGH · 確認｜官網 Windows 複製指令會直接執行未驗證的同名檔

**證據與影響。** `site/assets/config.js:20` 把安裝器下載到目前目錄的固定檔名，下一行直接執行。`site/assets/app.js:156` 以分號串接 PowerShell 步驟，沒有檢查下載是否成功、SHA-256 或安裝退出碼。若下載失敗而目錄中已有同名舊檔，後續步驟仍可能啟動舊檔。第 21 行的 `Start-Process -Wait` 也可能連同安裝器啟動的常駐托盤一起等待，讓最後的 `status` 一直沒有執行。

**修正建議。** 固定同一個 release tag，下載到新暫存目錄，核對該版清單後才啟動；只等待安裝器本身，退出碼為零才查詢狀態。**驗證方式。** 用替身分別模擬下載失敗且已有同名檔、雜湊不符、安裝器非零退出，以及安裝成功後托盤持續執行。逐項斷言安裝器與 `status` 的呼叫次數。

### UPD-04 · HIGH · 確認｜macOS 從原始碼升級會先刪除可用舊版

**證據與影響。** `scripts/build-install.sh:25` 在新版複製完成前便刪除舊名稱的 App；第 31 行刪除現有 `QuotaPilot.app`，第 32 行才將暫存 App 移入正式路徑。程序若在兩行之間中止，正式路徑便沒有 App。暫存目錄名稱也是固定的，兩次同時安裝會操作同一目錄。`scripts/tests/test_install.py:24` 的 `ditto` 替身只建立空目錄，無法證明重裝後的 App 可啟動。這條路徑是文件指定的原始碼更新方式，獨立於目前停用的簽章下載器。

**修正建議。** 使用獨立暫存目錄與安裝鎖，驗證新 App 後，在同一檔案系統交換新舊版本，保留可恢復的舊版直到新版本確認可用。**驗證方式。** 模擬複製失敗、最後搬移失敗、交換途中中止及兩次同時重裝；重試後正式路徑應始終能恢復成完整舊版或新版。

### UPD-05 · HIGH · 確認｜Windows 解除安裝會留下指向已刪除腳本的 Claude 狀態列

**證據與影響。** `scripts/setup-provider.py:50` 以 Windows 的 `subprocess.list2cmdline` 寫入命令。解除安裝時，`Sources/UsageCore/Uninstall.swift:488` 與第 494 行卻把雙引號內及未加引號的反斜線當作跳脫字元，導致第 547 行無法辨認實際產生的 `\bridges\...` 路徑。狀態列設定因此未還原，橋接目錄仍會依第 304 行列入刪除。Windows CI 在 `.github/workflows/windows-clean-test.yml:253` 手寫的是**單引號**路徑，剛好避開這個差異。

**修正建議。** 使用與 Windows 寫入端相容的參數解析；只要現有設定仍引用將刪除的橋接腳本，就保留腳本並回報。**驗證方式。** 在有空格與無空格的 Windows 使用者路徑，透過實際安裝入口連接既有狀態列，再測一般解除安裝與 `/KEEPDATA`；兩者都應還原使用者的原始命令。

### UPD-06 · MEDIUM · 確認｜下載逾時與校驗清單大小限制未涵蓋讀取本文的階段

**證據與影響。** `desktop/QuotaPilotTray/Core/UpdateInstall.cs:149` 使用 `ResponseHeadersRead`，`HttpClient.Timeout` 只涵蓋取得標頭。之後第 184 行讀安裝檔、第 207 行讀校驗清單，都依賴呼叫端的取消權杖，而設定頁使用預設權杖。若標頭送達後停止傳輸，更新可一直停在下載中。清單的 64 KB 限制也在整份資料載入記憶體後才檢查。

**修正建議。** 對整次下載設定期限，將同一取消權杖傳到本文讀取；校驗清單也採有上限的串流讀取。**驗證方式。** 用本機 HTTP handler 替身送出標頭後停止提供資料，再測沒有 `Content-Length` 且超過 64 KB 的清單。兩者都應在界限內結束、清理暫存並恢復可重試狀態。

### UPD-07 · MEDIUM · 確認｜下載途中切回 Stable，仍會安裝原先選取的預覽版

**證據與影響。** `desktop/QuotaPilotTray/UI/SettingsWindow.cs:287` 在忙碌時停用檢查與更新按鈕，頻道選單仍可操作。切換頻道會清除快取，但 `desktop/QuotaPilotTray/Core/UpdateService.cs:118` 已保留舊的安裝計畫，到第 134 行啟動前也未重新確認頻道。因此畫面可以顯示 Stable，實際安裝的仍是 Latest 的預覽版。切換所觸發的新檢查則會被第 65 行的 `Busy` 判斷略過。

**修正建議。** 安裝期間鎖定頻道，或讓切換明確取消尚未啟動的安裝；舊請求結束後補查新頻道。**驗證方式。** 暫停預覽版下載，切回 Stable 再放行，斷言預覽版安裝器未啟動，且最後顯示 Stable 的檢查結果。

### UPD-08 · MEDIUM · 確認｜正式升級測試會放過新舊元件混裝

**證據與影響。** `.github/workflows/windows-clean-test.yml:369` 對托盤版本只做前綴比對，預期 `0.9.1` 時也會接受 `0.9.10`。第 371 行雖執行 `quotapilot version`，卻只檢查退出碼，因此保留舊 CLI 仍可通過。另一套 Desktop CI 在 `.github/workflows/desktop.yml:108` 放入的 CLI 是文字檔，同樣無法補上此檢查。

**修正建議。** 精確比較登錄版本、托盤產品版本與 CLI 回報版本，並讓 CLI 實際載入升級後的執行階段。**驗證方式。** 在測試成品中刻意保留上一版 CLI，另提供只有前綴相同的托盤版本；兩組都必須讓升級驗收失敗。

### UPD-09 · MEDIUM · 確認｜用戶端支援 RC 版本，正式發行流程卻無法產出對應安裝器

**證據與影響。** 更新頻道以 `0.9.15-rc.1` 為支援案例，但 `scripts/check-release.py:14` 和 `.github/workflows/release.yml:130` 都只接受三段純數字。即使放寬檢查，第 56 行建立 Release 時也未依 RC 標籤設定 `prerelease`，而 Stable 用戶端正是依這個欄位排除預覽版。現行流程無法完成 RC 從建置、發行到分流的驗證。

**修正建議。** 分開處理產品的完整 SemVer 與 Windows 固定數字版本，依標籤設定 GitHub 預覽版旗標，並讓 Homebrew formula 持續指向穩定版。**驗證方式。** 用本機發行資料測 `0.9.15-rc.1` 與 `0.9.15`，確認 RC 可建置、只有 Latest 選到 RC，正式版發布後兩個頻道都選正式版。

### UPD-10 · MEDIUM · 確認｜Homebrew 安裝辨識範圍過大，可能更新到另一份 App

**證據與影響。** `Sources/UsageCore/UpdateChannel.swift:208` 把 `/opt/homebrew/` 下的任何執行檔，以及 `/usr/local/Cellar/` 下任何 formula 的檔案都視為 Homebrew 管理的 QuotaPilot。`desktop/QuotaPilotTray/Core/UpdateInstall.cs:46` 使用相同規則。若目前執行的是放在這些目錄下的獨立副本，顯示的 `brew upgrade dwagwd/quotapilot/quotapilot` 會更新另一份受管理的安裝，或因未安裝該 formula 而失敗。

**修正建議。** 解析符號連結後，比對 `Cellar/quotapilot/<版本>/` 或該 formula 的 `opt/quotapilot` 目標；可與現有解除安裝辨識邏輯共用。**驗證方式。** 加入 Apple Silicon、Intel、自訂 prefix、`~/Applications` 符號連結、其他 formula 及獨立副本案例，確認只有實際受該 formula 管理的副本會得到 Homebrew 更新指令。

VERDICT: FAIL
## Ruling (builder, 2026-12-02)

Reviewed at `ffd9f56`; fixed on `in-app-update` in the commits below. Windows installer, PowerShell and release-workflow behaviour could not be run on this Mac: each is covered by a static or unit test here and by a step in the Windows jobs of CI (marked "CI").

| ID | Ruling | Change | Test |
|---|---|---|---|
| UPD-01 | Fixed (c1eb20d) | `quotapilot.iss`: `InitializeSetup` no longer stops the tray; it checks the install folder is writable (exit 1 while the tray still runs). `PrepareToInstall` stops the tray, then test-renames every installed file (a file in use aborts before anything is replaced). `DeinitializeSetup` starts the tray again when it was stopped and no install completed, and leaves `update-result.txt`; `UpdateService` reads it once at start and shows the new `upd.err.interrupted` (10 languages) | C#: `AFailureTheInstallerLeftBehindIsShownOnceWhenTheTrayStartsAgain`, `StartingAnInstallerForgetsAnOldFailureNote`, strings test; Python: `scripts/tests/test_installer_script.py`; CI: Desktop "Installer upgrade over a running tray" now injects an unwritable folder (before stop) and a locked program file and a locked ordinary file (after stop) and checks exit code, running tray, note and unchanged files. A failure in the middle of copying relies on Inno Setup's own rollback (not injected) |
| UPD-02 | Fixed (0f75848) | `release.yml`: the release is created as a draft; a new `publish` job (after release, bottle, cli) writes `SHA256SUMS.txt` with `scripts/release_tools.py sums` from the downloaded finished files, which fails when any required file is missing or differs from its `.sha256`, then publishes. A re-run on a published release leaves its files alone until that job; no earlier job touches the list | `scripts/tests/test_release_tools.py` (`SumsTests`, draft-order test). The workflow itself was not run (no real release); `gh` draft handling is relied on as documented |
| UPD-03 | Fixed (41372e0) | `site/assets/config.js`: new empty folder, one release tag for both downloads, `$ErrorActionPreference = 'Stop'`, hash checked against that release's `SHA256SUMS.txt` before running, `WaitForExit()` on the installer only, `status` only after exit code 0 | `site/tests/config.test.mjs` (order and content assertions). PowerShell was not run; the doubles the review suggests need a Windows shell (not available here) |
| UPD-04 | Fixed (41372e0) | `scripts/build-install.sh`: per-run staging folder (`mktemp -d`), install lock, copy verified (executable and plist identical), two-rename swap with restore on failure, recovery of an interrupted swap | `scripts/tests/test_install.py` (copy failure, incomplete copy, failed final move, cut-off between renames, two concurrent installs, dead lock) with a ditto stub that really copies |
| UPD-05 | Fixed (5b8b478) | `Uninstaller.windowsWords` (CommandLineToArgvW rules) is read next to `shellWords`; the script path is normalised before the folder comparison | `testWindowsCommandLineWordsKeepBackslashes`, `testWindowsStyleStatusLineCommandIsRecognisedAndPutBack`; CI: `windows-clean-test.yml` now seeds the command with Python's `list2cmdline` (the real installer entry `setup-provider.py` is not run there) |
| UPD-06 | Fixed (6582a94) | `UpdateDownloader`: idle limit (30 s without data) and total limit (15 min) on the body, checksum list read in 8 KB pieces and refused above 64 KB without holding it | `DownloadBodyLimitTests` (stalls after headers, total limit, endless body without length, cancellation) |
| UPD-07 | Fixed (c1eb20d) | `UpdateService.ChannelChanged` cancels a download/verification; the install re-checks the channel before launching and is abandoned quietly; `SettingsModel.SetUpdateChannelAsync` waits for the old work (`WhenIdleAsync`) and then checks the new channel | `SwitchingBackToStableWhileAPreviewDownloadsNeverStartsThePreviewInstaller` |
| UPD-08 | Fixed (c1eb20d, 5b8b478) | `windows-clean-test.yml`: exact registry, tray and command-line versions (`quotapilot <version>` from the running tool); `desktop.yml`: the stand-in command-line tools are compiled programs that print their version, checked before and after the upgrade | `test_installer_script.py` (static); CI Windows jobs |
| UPD-09 | Fixed (0f75848) | `scripts/release_tools.py` and `check-release.py` accept `X.Y.Z` and `X.Y.Z-rc.N`; the Windows fixed version uses the numeric part (`/DNumericVersion`); the release is `--prerelease` for a candidate; the bottle job is skipped and the formula keeps the newest stable tag (`add-bottle.sh`/`pin-formula.sh` still refuse candidates) | `test_release_tools.py` (`VersionTests`); `check-release.py` formula checks use the stable tag for a candidate |
| UPD-10 | Fixed (6582a94) | Swift `UpdatePlan.detect` and C# `UpdatePlan.Detect` use the same rule as `Uninstaller.homebrewInstall`: only `Cellar/quotapilot/` or the formula's `opt` link | `testInstallKindDetection` (Apple Silicon, Intel, custom prefix, opt link, other formula, standalone copy, Homebrew's own folder), C# `MacKinds` |

Rejected: none. Deferred: none. Not verified here: the Inno Setup `[Code]`, the PowerShell in the workflows and site command, and `release.yml` itself; each runs for the first time on the Windows and release runners.

## Ruling (recheck)

Codex Astra's recheck (`docs/RECHECK-ASTRA-2026-12-02-in-app-update.md`) rated UPD-03, 05, 06, 08, 09 FIXED and UPD-01, 02, 04, 07, 10 PARTIAL, plus one new HIGH. All accepted and fixed in the recheck commit. Windows and workflow behaviour is again covered here by static and unit tests, and in CI by the Windows jobs.

| Item | Ruling | Change | Test |
|---|---|---|---|
| UPD-01 and the new HIGH (`FileReplaceable` renamed installed files) | Fixed | The probe no longer renames anything: one PowerShell call opens every installed file for writing with no sharing and closes it again (`FilesReplaceable` in `quotapilot.iss`), so nothing can be left missing; the leftover `.qp-probe` handling is gone | `scripts/tests/test_installer_script.py` (`test_the_probe_never_renames_or_moves_an_installed_file`, order test); CI: the locked-file cases in Desktop "Installer upgrade over a running tray" |
| UPD-02 | Fixed | A re-run on an already published tag now stops at once with an error and uploads nothing; only a draft is completed. No job can overwrite a published installer or list | `test_a_published_release_is_never_overwritten_by_a_rerun` |
| UPD-04 | Fixed | The lock is a symbolic link whose target is the owner pid (`ln -s "$$"`), so it never exists without an owner; a dead owner's lock is moved aside atomically and checked before it is dropped; the pre-rename `Codex Usage Widget.app` is removed only after the new app is in place | `test_install.py`: `test_the_lock_never_exists_without_its_owner`, `test_the_old_named_app_is_removed_only_after_the_new_one_is_in_place`, lock tests now use symlinks |
| UPD-07 | Fixed | The decision to start the installer, the cancel on a channel change and the end of a run (`SetIdle`/`WhenIdleAsync`) share one lock: a change either cancels before the installer starts or finds it running and leaves it alone; a waiter can no longer miss the end of a run | `WaitingForIdleNeverMissesTheEndOfARun` (200 rounds, concurrent waiters), `AChannelChangeAfterTheInstallerStartedDoesNotCancelItAndTheNewCheckWaitsForIt`, existing `SwitchingBackToStable...` |
| UPD-10 | Fixed | The rule is now structural, in Swift (`Uninstaller.homebrewInstall`, shared by uninstall and update) and C#: `<prefix>/Cellar/quotapilot/<version>/` or `<prefix>/opt/quotapilot/` where the prefix is `/opt/homebrew`, `/usr/local`, `/home/linuxbrew/.linuxbrew` or has `bin/brew`; a path that merely contains those names is not Homebrew's | Swift `testInstallKindDetection`, C# `MacKinds` (Downloads/Cellar/quotapilot, a prefix without `bin/brew`, custom prefix with it) |

Rejected: none. Deferred: none.

Opus recheck follow-ups (conditional pass, four small items), fixed in the following commit:

| Item | Ruling | Change | Test |
|---|---|---|---|
| N1 (Medium) probe returned `$null` for a file in use | Fixed | `quotapilot.iss`: `$f = $_.FullName` is taken before the `try` and the `catch` returns `$f`; the Desktop CI locked-file case now requires the note to be exactly `failed:files-in-use` | `test_the_probe_reports_the_file_not_the_error_object` |
| N2 (Low) leftover lock directory bypassed the lock | Fixed | `build-install.sh` removes a lock path that is a directory and not a symlink before taking it, and `take_lock` succeeds only when `readlink "$LOCK"` equals `$$` | `test_a_leftover_lock_directory_does_not_bypass_the_lock`, `test_the_lock_is_checked_to_be_ours_after_it_is_taken` |
| N4 (release.yml) | Done | `concurrency: group: release-${{ inputs.tag \|\| github.ref_name }}`, `cancel-in-progress: false` | `test_runs_for_one_tag_never_overlap` |
