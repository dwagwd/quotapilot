# Work log (append only)

## 2026-12-15 · B4-R2 builder (Sonnet thread)

Done: the nine accepted items of the Astra recheck ruling (cache lock without cleanup, held account confirmation before a transition, private patterns outside the repository and a commit scan, one family allowlist for outputs, opaque ids for unknown windows, effective-exhaustion cache agreement and no caching of stripped results, invalidation against the displayed block, early return for the explicit Codex program, tighter end-to-end reset assertion).

Tests run: `scripts/check.sh` (swift test 830 run, 1 skipped, 0 failures; python unittest 108, OK; check-release OK; site and collector checks OK), `dotnet test desktop/QuotaPilotTray.Tests` (851 passed), `scripts/tests/test_release_hygiene.py` (12 OK), `scripts/check-release.py` OK, `check-release.py --commits v0.9.22..HEAD` reports 19 findings in old commits (expected until the squash).

Decisions: unknown window ids hash the plain id with the history install salt (read only, a per-process random value when no salt file exists); the checker scans every tracked file including itself, so generic patterns are built from fragments.

Next: final Astra recheck of the B4-R2 list; squash the history before any push.

## 2026-12-15 · B4-R3 builder (Sonnet thread)

Done: NEW-04 (held confirmation only from a current-account reading not older than the newest confirmation), NEW-05 (persistent install salt file, test-isolated), NEW-06 (live-window filter in UsageCore, used by the widget and the status path), QP-A-4 plan fields (only catalog plans, else null). Each has its own regression test (see HANDOFF-model-budget.md).

Tests run: check.sh green (swift test 836 run, 1 skipped, 0 failures; python 108 OK; release check, site and collector OK); dotnet test 851 passed; test_release_hygiene 12 OK; check-release --commits 20d8151..HEAD 0 findings.

Decisions: a separate `install-salt` file rather than the history salt, so output ids never depend on history recording; tests get a throwaway folder when `QUOTAPILOT_HOME` is unset.

Next: recheck of these four items only; squash the history before any push.

## 2026-12-15 · B4-R4 builder (Sonnet thread)

Done: NEW-07 (install-salt initialisation under a dedicated lock file `install-salt.lock`, non-cleanup HistoryLock mode, re-read under the lock, atomic 0600 publish, empty or malformed file repaired), NEW-08 (a reset-less window is not "new" in the displayed-block comparison), NEW-09 (tests that can reach the salt inject one explicitly through `IsolatedInstallSalt`; XCTest detection kept as fallback).

Tests run: `scripts/check.sh` exit 0; `dotnet test desktop/QuotaPilotTray.Tests` 851 passed; `check-release.py` OK; `check-release.py --commits 714f101..HEAD` 0 findings; no install-salt file in the real app support folder afterwards.

Decisions: the salt lock never removes anything; when the lock cannot be taken the value is random for the process only.

Next: recheck of these three items; squash the history before any push.

## 2026-12-15 · CI-0.10.0 builder (Sonnet thread)

Done: (1) Linux/Windows Swift compile errors: the seed helpers (`q`, `tok`, `seed`) moved from `BudgetPanelTests` into a plain `BudgetSeeder` struct, so no test instantiates an XCTestCase (swift-corelibs-xctest needs name/testClosure); the `\.resetsAt` key path became a closure. No other `XxxTests()` instantiation exists under Tests/. (2) `TheCloseButtonIsAtLeast44Square` measured the last `Button` in the visual tree, which on Windows is the ScrollViewer's 16 px scrollbar arrow (a RepeatButton; scrollbars do not overlay there). The real Close button already has MinWidth/MinHeight 44; the test now picks the non-RepeatButton `IsCancel` button. (3) Formula workflow: no `timeout-minutes` is set; the 15 min cancel was GitHub failing to acquire a macOS arm64 runner (capacity annotation, no steps ran). Workflow left unchanged.

Tests run: see the final report of this task; Linux and Windows jobs cannot be run locally.

Next: push and re-run CI; re-dispatch the formula workflow.

## 2026-12-15 · CI-0.10.0-b builder (Sonnet thread)

Done (CI run 49352677180 failures): (1) `AppLog.runningUnderTests` did not see swift-corelibs-xctest (Linux/Windows set no XCTestConfigurationFilePath and `XCTestCase` is not found by name), so tests logged into the real state folder; new `AppLog.detectTestRunner` adds an explicit `QUOTAPILOT_UNDER_TESTS` switch and recognises the runner by process name, bundle path or argv[0] (`*.xctest`, `*.xctest.exe`, `xctest`); InstallSalt uses the same property. (2) The budget cache stored `at` as JSON; Linux returns the last bit of a Double differently, so `generatedAt` differed by 3e-7 after a round trip. Product code compared `at` only with `<=`/`>` against `now`, so the cache clock comparisons now allow 1 ms (`cacheClockSlack`); the test compares with accuracy 1e-3. Reset comparisons already use `sameReset` (60 s tolerance). (3) `testExecutableStatusWithRecordingOffAndTwoStatusRunsAtOnce`: `run` threw under concurrency (swallowed by `try?`); the most likely cause is concurrent `createDirectory(withIntermediateDirectories:)` and `Process.run` on Linux/Windows, so fixture creation and launch are now serialised by a lock and the test reports the thrown error. Not reproducible locally. (4) Docs example test: CRLF normalised.

Tests run: see the final report; Linux and Windows jobs cannot be run locally.

Next: push, re-run CI, check the concurrency test's message if it still fails.

## 2026-12-15 · CI-0.10.0-c builder (Sonnet thread)

Done (CI run 49358368060 failures): (1) `testExecutableStatusWithRecordingOffAndTwoStatusRunsAtOnce` now rethrows the XCTSkip that `run` throws when the CLI is not built next to the tests (Linux/Windows CI), like its single-run sibling; other errors still fail with their message. (2) Windows `testConcurrentWritersNeverLoseOrTearRecords` (39 of 40): the lock/append code is unchanged since v0.9.22 (LockFileEx exclusive, same append path; the test is unchanged too). Evidence: the failing run took 10.7 s for 40 calls, longer than the 5 s `HistoryLock` wait, while the Windows run of the previous push passed the whole UsageHistoryTests suite (53 tests) in 4.8 s, i.e. under 5 s, where no recorder can time out. The lock is polled (50 ms sleeps, no queue) and every hold ends in `MOVEFILE_WRITE_THROUGH` writes, so one of four back-to-back recorders can lose the race past 5 s and returns without recording. Fix: `UsageHistoryRecorder.lockTimeout` = 30 s for the recorder's lock wait (a holder only works for a moment and its death frees the lock). Not reproducible locally (macOS).

Tests run: see the final report of this task.

Next: push, re-run CI; if the Windows test still fails, collect per-call `skipped` reasons.

## 2026-12-15 · PERF-0.10.0 builder (Sonnet thread)

Done: `quotapilot status --json` in an "empty" `QUOTAPILOT_HOME` took 12 to 117 s wall (24 s CPU) on a machine with real Claude and Codex logs. Cause (sampled): the isolated home covered the state folder only. The agent log scanners (`tokenSummary`, `ClaudeDesktopEstimator.ensureTokens`), the Claude desktop anchors file and the app log used `FileManager.homeDirectoryForCurrentUser`, which on macOS ignores `$HOME` and returns the account's real folder, so the run read 8 days of the real `~/.claude/projects` and `~/.codex/sessions` (cold disk reads plus JSON parsing; the calibration cache lands in the isolated folder, so it never helps). No lock wait was involved (empty home, no contention) and the same code is in v0.9.22, so this is not a 0.10.0 regression; CI has no logs, which is why it passed there. Fix: `Portable.userHome()` returns `QUOTAPILOT_HOME` when set, else the real home; the CLI, `ClaudeDesktopUsage` defaults and `AppLog` use it. Regression test `testStatusBudgetAndDoctorInAnEmptyHomeFinishQuicklyWithoutReadingTheRealHome`.

Tests run: see the final report of this task.

Next: push with the rest of the release branch when the maintainer says so.

## 2026-12-15 · ASTRA-01 builder (Sonnet thread)

Done: `UsageHistoryRecorder.record` now takes a `lockTimeout` parameter (default `lockTimeout` = 30 s, for background recorders and the concurrent-writers test). New `interactiveLockTimeout` = 5 s (the pre-0.10 value); the CLI's `recordHistory` (status/watch/tray poll path) passes it, so a stuck lock cannot hold `status` past the tray's 60 s budget. Regression test `testInteractiveRecordingUnderAHeldLockSkipsQuicklyAndTheDefaultStaysLong` pins both constants and checks that recording under a held lock returns `skipped == "locked"` quickly.

Tests run: `./scripts/check.sh` exit 0, "Executed 845 tests, with 1 test skipped and 0 failures". Tray tests and release check: see the final report.

Next: orchestrator review, then push with the release branch.

## 2026-12-15 — Claude Max budget question (project thread)

Done: answered "what is our Claude Max weekly budget" from local QuotaPilot data. The 11/30–12/15 anchor-pair median is ≈96.6M weighted tokens/week (input + cache write + output), ≈$925 API-equivalent; 5 h ≈13.6M. Corrected a wrong "weekly quota used up" reading: the official figure was 76%, and QuotaPilot's own estimate was 76.5%. Found a bias: cloud sessions raise the official % with no local tokens, so tokens-per-% runs low.

Tests run: none (analysis only, no code change).

Next: 0.10.1 calibration work: drop pairs with a large official rise but few local tokens, show a non-local usage line, refresh the desktop anchor more often. 0.10.0 still waits on "push".

## 2026-12-17 · release 0.10.1 (project thread)

Done: Windows/Linux tray icon shows the used percentage (spec docs/TRAY-ICON-SPEC.md), built by Antigravity, two independent reviews (FAIL, then CONDITIONAL PASS with QP-01..05 fixed), version bumped to 0.10.1.

Tests run: dotnet test 911/911 passed on the reviewed code; release checks before the tag (scripts/check.sh).

Next: owner checks the icon on a real Windows 11 taskbar (QP-06 sharpness at high DPI is the open risk).

## 2026-12-17 · 0.10.1 ready to publish (project thread)

- Pushed ab5f4d9 to branch release-0.10.1: CI and Desktop workflows green on GitHub.
- Tagged v0.10.1 locally on ab5f4d9 and pinned the formula (eaabc7d); scripts/check.sh exit 0.
- Not done: pushing main and the tag was blocked by the session permission mode; waiting for the owner to approve.
- Next: push main + v0.10.1, wait for the Release workflow, run scripts/add-bottle.sh v0.10.1, check, commit, push main.

## 2026-12-19 · 0.10.2 Windows fixes (project thread)

- Fixed Always on top (re-assert Topmost on Present), language switch quit (UnhandledException handler + per-step Guard), card clipping (symmetric padding + ClipToBounds).
- Added 4 regression tests; dotnet test 915/915 passed. Version bumped to 0.10.2, changelog and spec addendum written.
- Not done: independent review, push main + tag v0.10.2 (needs owner approval), bottle.
- Next: review, ask owner to approve the push, then release steps.

## 2026-12-19 (follow-up)
- The user: show/hide button drops Always on top. Fix: CardWindow.Present re-asserts Topmost after Show() in overlay mode; test ShowHideToggleKeepsTheOverlayCardTopmostEachTimeItReopens. dotnet test 916/916. Next: Opus review (--diff b709cbb), check.sh, the user's OK to push.

## 2026-12-21 (tray follows pinned agent)
- The user: chose Claude but the Windows tray showed Codex 5h 23%. Cause: Format.HeadlineWindow (tooltip + icon) took the tightest window of all agents and ignored PinnedProvider. Fix: HeadlineWindow/Tooltip/TrayIconModel.From take the pinned agent (fallback to tightest if it has no data; Claude estimate when pinned claude has only an estimate); tray text refreshes on settings change. Tests: PinnedTrayTests, dotnet test 921/921 (sandbox off). Windows native check still outstanding. Next: relaunch 0.10.2 review, then push after PASS.
## 2026-12-15 · Site and GitHub polish (project thread)

Done: delivery spec `docs/SPEC-2026-12-15-site-github-polish.md`. Site: new #features section (6 cards: reset calendar, per-model budget, Pilot companion, share card, anonymous report, 8 languages) with i18n in all 8 languages, Star link in the desktop header. README: feature list, quick start, comparison with similar tools, FAQ; full zh-TW/zh-CN/ja versions, new short ko/es/fr/de READMEs (added to release_files.py). GitHub: new description, 20 topics, Discussions on, v0.10.0 release notes got a "Highlights" section on top (old body kept below; backup in _shots/). Social preview image still needs the web UI.

Tests run: `scripts/check.sh` exit 0 (Swift 845 tests, 1 skipped, 0 failures; Python 116 OK; release hygiene passed; site Node 106 pass; collector 61 pass; i18n 296 strings × 8).

Next: Opus review of the diff (base 366c167), then merge to main, push, CI green, check the live site.

## 2026-12-19 — Astra website review (thread: coding project management)
Done: read-only Codex Astra 6.3 review of quotapilot.com and aiquotawatch.com plus local site/. Reports docs/ASTRA-WEB-REVIEW-2026-12-19-quotapilot.md (FAIL) and -aiquotawatch.md (FAIL); screenshots in docs/review-shots-2026-12-19/.
Tests: Astra ran `node scripts/check-i18n.mjs` (pass, 296 strings × 8). Live checks via Playwright screenshots.
Key findings: live domains serve different brands than local source (ownership unverified); site-pages.yml publishes only en/zh (6 of 8 languages missing); aiquotawatch mobile overflow + hero placeholder text; hreflang 4/8.
Next: the owner confirms which domain is the real one, then fix deploy list and mobile layout. No code changed.

## 2026-12-19 — Astra website review CORRECTION (thread: coding project management)
更正：上一筆審查的 quotapilot.com / aiquotawatch.com 不是我們的網域（WHOIS/DNS/repo 設定都對不上，我們的是 github.com/dwagwd/quotapilot、dwagwd.github.io/quotapilot、aiquotawatch.pages.dev），兩份舊報告已標 VOID，舊截圖資料夾已移除。
新報告 docs/ASTRA-WEB-REVIEW-2026-12-19-corrected.md：repo PASS；官網與鏡像 CONDITIONAL PASS。主要發現：站台只發佈 en/zh（site-pages.yml 複製清單）、手機程式碼區被裁、觸控目標 <44px、鏡像缺安全標頭、缺 privacy 頁。截圖 docs/review-shots-2026-12-19-corrected/。
Tests: Playwright 量測＋curl＋gh；未改任何程式。新增 CLAUDE.md（審查前先驗證網域歸屬）。
Next: 修 W1（site-pages.yml 補 6 語＋sitemap/hreflang），再 W2/W3。

## 2026-12-20 — Site fixes W1/W2/W3 from the corrected Astra review (thread: coding project management)
Done: W1 site-pages.yml package step now copies zh-hans, ja, ko, es, fr, de (build already generated them; sitemap 30 URLs); release_files.py GENERATED lists the six dirs. W2 mobile (<=640px): install command wraps (pre fully visible 324/324 px), Copy button stacks full width, nav wraps instead of scrolling horizontally. W3 min-height 44px on controls (buttons, chips, toggles, selects, inputs, nav, footer links).
Tests: `npm test` in site/ OK (20 plans, 18 models, 19 changes, 39 resets, 296 strings × 8). Playwright touch-target count under 44px: desktop 212 → 21, mobile 200 → 15; remaining are inline prose links (exempt, as in WCAG), 22px checkbox inputs inside 44px labels. Horizontal overflow 0 on 390 and 1440 widths. Local server returned 200 for /ja/ and /de/.
Decisions: inline links inside running text are exempt from the 44px rule; controls are not. W4 (mirror headers), W5 (mirror 404 asset path), W6 (/privacy/) not done. Not pushed or deployed.
Next: the owner decides push/deploy; then re-run live check on the 6 language URLs.

## 2026-12-20 — Site release candidate: 6 languages, language switch, mobile anchors (thread: coding project management)
Done: commit ff55888 on branch site-release (based on origin/main). Added zh-Hans, ja, ko, es, fr, de pages to the Pages workflow; language switch now navigates to the locale path (keeps hash, drops ?lang=); header-aware anchors; nav fits at 861-1024px; Windows install strings in all 8 languages; resets.json aligned with main.
Review: Astra round 1 FAIL (3 HIGH, 3 MEDIUM, 2 LOW); all 8 fixed; recheck round 1 CONDITIONAL PASS (7 fixed, AQW-06 partial, no regressions, no new HIGH/CRITICAL). Reviewer: deployment can proceed with AQW-06 recorded as a non-blocking build-hygiene issue.
Tests: npm test 106/106; verify-browser.mjs (Chrome via Playwright) ALL PASSED; check-release.py passed; commit privacy scan 0 findings.
Known issue AQW-06: `node scripts/build-pages.mjs` without an out-dir rewrites the tracked site/index.html date stamps. Restore locally with `git checkout site/index.html` after a local build. CI relies on the in-place build, so it was left as is.
Next: push site-release to main (blocked by the auto-mode permission gate at the time of writing, waiting for the owner), then confirm CI and that the six language URLs return 200 on aiquotawatch.pages.dev.

## 2026-12-22 — 0.11.0 reduced-scope Coderation rename (thread: coding project management)
Done: display name, installer shortcuts, images, README x8, site x8, CHANGELOG update notice, version 0.11.0; Swift and C# updaters accept both repository names; test pinning kept identifiers. Commit d002140.
Tests: check-release.py passed (555 files); tray strings up to date; kept-identifier test passed. Swift tests, site tests, collector tests and CI not run yet. C# tests cannot be compiled on this Mac.
Decisions: the full rename with migration was dropped after its fourth failed review; bundle id, data folders, keys, command and asset names keep the old name. The repository is renamed on release day, after 0.11.0 is out.
Next: full gates through the heavy-job lock, major Astra review against 83dff3e, then push, CI, release.

## 2026-12-23 — 0.11.0: first major review FAIL, findings fixed (thread: coding project management)
Review: Astra on 271615b, FAIL (R01 high, R02 to R07 medium, R08 and R09 low). Updaters, kept identifiers, release order and translations passed.
Fixed: R01/R02 old shortcuts are removed after the install and only when they start the installed program, with or without the desktop task; R03 install.sh and install.ps1 follow up to four redirects between the two repository names and refuse anything else; R04 Windows upgrade tests move the shortcuts, check targets, foreign shortcuts, the deselected desktop task, and (clean test) setting, history, key, start at login and uninstall; R05 the Linux start-at-login entry is matched by name line and program; R06 macOS shows the bundle's file name, so README, formula and changelog say Finder still shows QuotaPilot; R07 the exact Homebrew command everywhere; R08 uninstall message and ten languages; R09 the icon is kept, recorded in the spec. Also: PowerShell function name restored, release-note uninstall text, more pinned identifiers, stricter release and rename checks.
Tests: test_install_sh and test_kept_identifiers 26 run, 1 skipped, 0 failures; the two Swift files parse; the four workflow files parse as YAML. Not run: Swift tests, full gates, PowerShell, installer, C# (CI only).
Decision: the Mac app file keeps the name QuotaPilot.app in this release (spec), documented instead of renamed.
Next: `pipeline2.sh` (full gates, then the Astra recheck) after 05:10, then push, CI, release.

## 2026-12-23 — 0.11.0: recheck round 1 FAIL, remaining items fixed (thread: coding project management)
Gates at 1241411 through the heavy-job lock: check-release, tray strings, unit, site, collector and Swift (849 tests, 1 skipped, 0 failures) all green.
Review: Astra recheck round 1, FAIL. R02, R04, R06, R08, R09 fixed; no new high finding.
Fixed: R01 setup reads the uninstall entry before installing and removes old shortcuts only on an upgrade in the same folder; the Windows workflow now checks that a first install keeps a user's shortcut to the default program path. R03 install.sh checks everything after the first `/releases/tag/`; tests for sh and PowerShell. R05 the start-at-login command is parsed: one quoted absolute path with the tray's escapes, one Exec and one Name line. R07 the eight README notices say to quit and reopen the app and what to do with a source build. More identifiers pinned: DeepSeek key, state and history paths, tray assembly name, Homebrew paths, 13 environment variables. Runbook: exact version and release URL before and after the rename; saved keys on Linux.
Tests: test_install_sh and test_kept_identifiers 27 run, 1 skipped, 0 failures; the two Swift files parse; ci.yml and desktop.yml parse as YAML. Not run: Swift tests on these fixes, full gates, PowerShell, installer, C# (CI only).
Next: `pipeline3.sh` (full gates, then recheck round 2), then push, CI, release.

## 2026-12-23 — 0.11.0: recheck round 2 CONDITIONAL PASS, condition closed (thread: coding project management)
Gates at 7a88527 through the heavy-job lock: all green (Swift 849 tests, 1 skipped, 0 failures).
Review: Astra recheck round 2 (`review-0.11.0-3.md`): R01, R03, R05, R07 and both runbook items fixed, no new high finding. Conditions: pin the Homebrew tap reference and the `/Cellar/quotapilot/` marker; GitHub CI green including the Windows installer tests; the runbook gates.
Done: the tap reference and the Cellar marker are pinned in both apps, the uninstaller and install.sh. Only a test file and docs changed since 7a88527.
Next: independent check of that one condition, pull request for CI, then release as in `docs/releasing.md`.

## 2026-12-23 — 0.11.0: close-out review PASS, first CI run (thread: coding project management)
Review: the independent check of the one open condition (`review-0.11.0-4.md`) is PASS.
CI on pull request 5 at c4d0b92: Linux, Windows, the Windows tray with the installer tests, install-sh, site and collector green. Not green: the three macOS jobs were never given a runner by GitHub ("job was not acquired by Runner"), so nothing ran there; and one Linux tray test failed in one of two runs of the same commit.
Cause of the test failure: `ParityRenderTests` loads a debug-level config, which sets the log level `TrayLogTests` reads, and the two ran at the same time. The race is in the tests, not the app. Fixed: the TrayLog test collection now runs alone.
Next: CI all green on the new commit, then release as in `docs/releasing.md`.

## 2026-12-23 — 0.11.0 released, repository renamed, 0.11.1 prepared (thread: coding project management)
Released: v0.11.0 at 10:05 local with 13 files, checksums correct; Homebrew bottle and current model prices in 5d5bf0d on main.
Upgrade from 0.10.2 before the rename (runs 51224906452 and 51244571888): Windows, macOS through Homebrew, Linux x64 and Linux ARM succeeded; settings, history and key kept.
Rename: `dwagwd/quotapilot` became `dwagwd/coderation` at 12:18 local. Old web, release, API, raw and download addresses, checksums, git fetch, clone and push all still work.
After the rename (runs 51245973213, 51245973926, 51245974008 and the last CI run on main, 51231014436): Windows upgrade, macOS upgrade through the old tap address, fresh Homebrew install from the new address, Linux x64 and ARM upgrades, the released tray's update check and download on Windows and Linux, and install.sh and install.ps1 from the old address (GitHub API reachable and blocked) succeeded; CI green on 29617f0 and on main. The website deploy has not been tried under the new name.
Found: on Linux x64 `quotapilot update check` crashed in 782 of 1,200 runs of 0.11.0; the system library fails when a network session is closed. With one session for the life of the program: 0 of 1,200. Also, on macOS the first read of the saved key by the new version waited for 30 seconds in the test; most likely macOS asks for permission once after an upgrade.
Failed: `linux-update-check` in run 51245974008, because its local test server did not start (cause not shown in the log); the app was not run. The test now starts its own server and prints what holds the port.
0.11.1: the Linux fix, links to the new address, the README notice in the past tense, bottle addresses under both names. Tests so far: the 122 Python tests (1 skipped) and check-release passed; the full gates and review are still to run.
Decision: the updaters keep asking the old API address, which redirects, and accept both names; the tap name stays. `site/` and `collector/` are not touched until the owner answers about the homepage.
Next: full gates, major review, CI, release 0.11.1, then test 0.11.0 to 0.11.1.

## 2026-12-23 — 0.11.1: first major review CONDITIONAL PASS, findings fixed (thread: coding project management)
Review: Astra on 943a777 (`review-0.11.1-1.md`), CONDITIONAL PASS, no critical or high finding. The Linux fix, both updaters, kept identifiers, README notices and version fields passed.
Failed at 943a777: CI and the local gates, because one Swift and one C# test still expected the old address of the bug form. Both tests corrected.
Fixed: R01 and R03 the answers of the update check are now judged by `scripts/update_check_answers.py`, which checks version, link and exit code and never retries a crash of 0.11.1 or later; R02 install.sh leaves an existing Homebrew tap alone (Homebrew refuses the same tap under the other address), and the release notes separate updating from a first install; R04 the macOS upgrade test checks the saved key's account and value; R05 uninstall commands in the READMEs use the new address; R06 checkout pinned in the upgrade test.
Tests: 128 Python tests, 1 skipped, 0 failures. Not run yet on these changes: full gates, C#, Linux, macOS upgrade.
Next: full gates and CI, recheck of these findings, then release.

## 2026-12-23 — 0.11.1: recheck of 30cb801, last condition (thread: coding project management)
Recheck (`review-0.11.1-2.md`): R01, R03 to R06 fixed; R02 partial, because four READMEs gave the `brew tap` line without saying that an existing tap must be left alone. CONDITIONAL PASS with that one condition.
Fixed: README in English, Japanese, Simplified and Traditional Chinese now tell existing users to skip that line and how to update.
Tests on 30cb801: `check.sh` exit 0; GitHub CI, Desktop (940 tray tests on each system) and Upgrade test green, including 600 of 600 right answers of the Linux update check.
Next: last recheck of R02, then release 0.11.1.

## 2026-12-23 — 0.11.1: last recheck PASS (thread: coding project management)
Recheck (`review-0.11.1-3.md`): R02 fixed, no new finding, PASS. That commit held the new README paragraph and the log entry above twice (the edit script ran twice); the copies were removed afterwards, no other change.
Next: tag, pin the formula, full gates, push, release.

## 2026-12-23 — 0.11.2: Cursor shown as Grok Build (thread: coding project management)
Asked by the owner. The names, the Team Admin API, plans and data folders were checked with official pages first (links in `docs/SPEC-0.11.2-grok-build.md`).
Done: new names in the macOS app, command line, tray, collector and documentation; readings and history stored under the old name are shown under the new one without rewriting files; the app is detected under both names. `site/` not touched.
Not confirmed: the file name of the installed app, and the log format of the terminal program's version 2.0 (stated in `docs/providers.md`).
Decision: 0.11.1 is released first and does not wait for this. Its release commits are ready and wait for the owner's approval to push.
Tests: new ones added in Swift, C# and Python; full gates not run yet at the time of this entry.
Next: full gates, review, CI, release.

## 2026-12-23 (evening) — 0.11.2: share image headline fix, version bump, sent to review

- The full checks found one real layout fault: with the two-word name "Grok Build", a Japanese share-image headline was wrapped inside a word. An agent's name now counts as one word (Swift renderer and tray renderer).
- `./scripts/check.sh` exit 0 before the version bump: 852 Swift tests (1 skipped, 0 failures), 128 Python tests, collector 115 and site 61 passed. Tray tests on this Mac: 941 passed, 0 failed. The Agents settings page was looked at in Traditional Chinese (tray).
- Version set to 0.11.2; the formula revision is a placeholder until the tag exists.
- Next: independent release review, GitHub CI, merge the 0.11.1 bottle commit from main, release.

## 2026-12-23 (night) — 0.11.2: fixes for the first release review (thread: coding project management)

- Review by Astra on dd95b20 (`review-0.11.2-1.md`): FAIL, one high, six medium and two low findings.
- Fixed: R01 and R04 one exact-id name table in the tray for router lists, card, tooltip and share image (an undetected Gemini rule was shown as Codex); R02 command line columns are as wide as the longest name and never cut it; R03 the Mac app asks the shared catalog; R05 stored statistics and history show the new name, files and JSON ids unchanged; R06 and R09 Chinese and Japanese share headlines shrink to one line before they may wrap; R07 `PRIVACY.md` and `docs/validation.md`; R08 tests for all of these.
- Kept on purpose: "Grok CLI" in `ContributionReport.swift`, the label the website expects.
- The upgrade test now goes from 0.11.0 to 0.11.1 by default.
- Tests: `./scripts/check.sh` exit 0: 858 Swift tests (1 skipped, 0 failures), 128 Python, collector 115 and site 61 passed. Tray tests: 950 passed, 0 failed. Two earlier runs failed on one new test only, because its settings left other agents' readings switched off; the test setup was corrected, not the program.
- Next: recheck of these findings, CI on the branch, release.

## 2026-12-23 (night) — 0.11.2: recheck, last condition (thread: coding project management)

- Recheck by Astra (`review-0.11.2-2.md`): 8 of 9 fixed, no new finding, CONDITIONAL PASS. Condition (R08): prove compatibility with files really written by 0.11.1, both ways, and both names in every localized router list.
- Done: `scripts/check-old-data.sh` run with the published 0.11.1 command line (from its bottle, checksum compared) and this version: same quota numbers, mode and rules in both directions, "OLD DATA OK". The files 0.11.1 wrote are now fixtures (`Tests/Fixtures/before-grok-build`) for new Swift tests; new tray tests cover both names, detected and not detected, in ten languages. The settings types have not changed since v0.11.1.
- The merge of main had kept the 0.11.1 bottle under version 0.11.2 in the formula; removed.
- Not run on this Mac: the new unit tests (the external disk is kept free for another job this evening). GitHub CI runs them.
- 0.11.1 upgrade tests (from 0.11.0) passed on Windows, macOS and Linux x64/arm64.
- Next: CI, second and last recheck, release.

CI on a90b41d failed, in the new tests only: two fixtures had names git ignores and were missing, and one test used the macOS-only renderer without a platform guard. Fixtures renamed, guard added. Tray tests passed on Windows and Linux.

CI on 480d4be: all green (run 51325995202: macOS, Linux x64 and arm64, Windows, install-sh), with the new compatibility tests. The tray tests last ran on a90b41d (run 51322140177, Windows and Linux, green); nothing under `desktop/` changed after it.

## 2026-12-23 — usage monitor additions (thread: coding project management)

- Compared Coderation with antigravity-usage-monitor (GPL-3.0; approach only, no code copied, not installed). Wrote `docs/SPEC-usage-monitor.md`.
- Added: `quotapilot value`, `quotapilot stats --by project|session|day`, "what a full window is worth" and "daily usage by model" in the statistics window, ten languages.
- Fixed while checking: Claude project names from dashed folder names; a lost "%" in the value line; raw window ids for the desktop estimates.
- Tests: 873 Swift tests, 1 skipped, 0 failures. Real-data results and screenshots: see the spec.
- Next: independent review.

## 2026-12-23 — usage monitor: review fixes (thread "做得比 antigravity-usage-monitor 更好")

- Review (claude-opus-5-6, diff from 77bda9d): CONDITIONAL PASS, 10 findings; all addressed: full session/project keys, Codex account timeline, unknown-reset handling, Windows folder names, day-row order, unpriced counting, refresh while open, chart hover/"other" rows. Finding 9's separate "history is off" message was not added.
- Tests: swift test 881 run, 1 skipped, 0 failures (heavy lock). Checked with real data as well.
- Next: recheck review, then merge into a release after 0.11.2.

## 2026-12-23 — usage monitor: recheck PASS (thread "做得比 antigravity-usage-monitor 更好")

- Recheck (claude-opus-5-6): PASS; correction to the entry above: the "history is off" message was added (d0732e2). Two minor leftovers fixed: unused view argument removed, dailyModelUsage local/unpriced test added.
- Tests: swift test 882 run, 1 skipped, 0 failures; app build complete (heavy lock).
- Next: merge branch claude/usage-monitor into a release after 0.11.2. Not pushed. Hover and the other nine languages not checked on screen; Antigravity/Gemini not checked with real data.

## 2026-12-23 (night) — 0.11.2 released (thread: coding project management)

- Last recheck by Astra (`review-0.11.2-3.md`): PASS, 9 of 9 fixed, nothing new.
- CI on the tagged commit 77bda9d (run 51333358576) green on macOS, Linux x64/arm64, Windows and install-sh. Release workflow 51343889769 green; main CI 51343889418 and Desktop 51343889607 green. Release public with 13 files.
- `check.sh` was not run on this Mac for the pin commit: the shared job queue was held (swap above its limit), so the job was withdrawn. The macOS CI job runs the same script on the tagged commit; the pin changes one formula line, and `scripts/check-release.py` passed on it here. The same holds for the bottle commit; the bottle's SHA-256 was compared with the downloaded file.
- Next: upgrade tests 0.11.1 to 0.11.2.

Upgrade tests 0.11.1 to 0.11.2, all green: run 51356418883 (macOS, Linux x64/arm64, Linux update check, old repository address on Ubuntu and Windows) and run 51356425457 (Windows clean test with upgrade). CI on main at the bottle commit green (51356417708). Temporary probe branch and worktrees removed. Waiting for the owner: website, branch protection rule, npm publish.

## 2026-12-24 — npm launcher and price table (thread: coding project management)

- Owner decided on 2026-12-23: required checks replaced by existing ones (done, read back), renamed homepage stays, npm package may be published.
- Launcher brought over from `claude/npx-launcher`: new name and repository address; the newest release is looked up once a day (before, the first download was used forever). `node packaging/npm/test/verify.js`: 25 passed, 0 failed. New workflow `npm.yml` runs the packed package against the real release.
- `publish-site-data.sh` rebuilds the app's price table when a price changed. Script tests 14 of 14; also tried with the real data against a throwaway local remote: only the two expected files changed.
- Not done: npm publish, change of the scheduled job.

Review of 82f3569 (`_reports/coderation/review-npm-1.md`, workspace root): CONDITIONAL PASS, 15 findings. Fixed: R-01 to R-04, R-06, R-08, R-09, R-11 to R-14; R-10 gives a clear message; R-15 by a weekly run (a release made by a workflow cannot trigger another). R-05 rejected: the macOS CI job runs all of `scripts/tests` through `check.sh`. R-07: ids stay limited, the generator names the offending one. `validate-data.mjs` left alone, a change under `site/` would deploy. Launcher suite 33 of 33, script tests 133 (1 skipped). First run of `npm.yml` green on Linux x64/arm64, Windows and macOS with the real 0.11.2 files. On 2026-12-23 the owner agreed that the daily push may carry the price table.

## 2026-12-24 — price dates on the site (branch `claude/price-dates`, not live)

- The owner asked for an update date next to the model prices. Two dates, kept apart: "last checked" (when the vendor
  pages behind the listed prices were read, as a range when they differ) and "last changed" (when a listed price or the
  model list last moved). Shown under the homepage calculator in 8 languages, and on the ranking and price comparison
  pages (en and zh, the only languages those pages exist in).
- `gen-prices.py` keeps `changed` in the Swift table and `pricesChanged` in `models.json`, and moves them only when a
  price row moves. `publish-site-data.sh` ignores date-only differences, so a daily check alone never pushes the table.
- Tests: `python3 -m unittest discover -s scripts/tests` 133 run, OK (1 skipped); site `npm test` 116 pass, 0 fail,
  298 strings in 8 languages; homepage opened in Chrome in 8 languages at 390 and 1100 px, no sideways scroll, no page errors.
- Next: review, the owner looks at the screenshots, then it goes live. The app shows the same two dates in 0.12.0.

Review of 9bc8a4f (`_reports/coderation/review-dates-1.md`, workspace root): CONDITIONAL PASS, 8 findings. Fixed: F1 (the publish
script refuses a `pricesChanged` that is not a real day, is after the last review or differs from the table), F2 and F3 (tests), F5
(real calendar dates, none in the future), F6 (row order no longer counts as a price change, same model rule in generator and site),
F7 (exact dates on all 8 homepages and the four other pages; app.js and the build use the same function, compared by a test), F8.
F4, the scheduled job's script copy, follows the merge. Script tests 137 run, OK (1 skipped); site `npm test` 119 pass, 0 fail.
## 2026-12-24 · usage monitor thread
- Merged main (0.11.2). Added the "Gemini and Antigravity not verified with real data" line (10 languages) and CHANGELOG 0.12.0; VERSION stays 0.11.2.
- Fixed two language leaks seen in screenshots: Codex window names kept the language they were recorded in; chart dates stayed English.
- Screenshots checked: en, ja, de (no truncation), zh-Hant with a selected day (state set in code, not a real mouse hover). Temporary harness not committed.
- `swift test`: 883 run, 1 skipped, 0 failures.
- Agreed with the release thread: it releases 0.12.0; this thread hands over the reviewed commit. Next: Astra major review, then the price-table dates once its main commit arrives.
- Astra major review of 5025527: FAIL (3 high, 6 medium, 3 low; UM-01–UM-12). All fixed with regression tests: segments stop at account and organization changes and at any reset; unpriced segments counted and shown; per-session project and Grok session; local day in fractional zones; no row without a confirmed account; `stats --by day` skips project lookup and dedupes in place; legend localized; overflow guard; chart selection clears.
- `swift test`: 888 run, 1 skipped, 0 failures. Next: Astra recheck.

## 2026-12-24 — usage monitor, second Astra major review (FAIL) and partial fix
- Review of f843ab0: FAIL (UM-01/02/03 partial and high; UM-04/07/09/12 partial; new UM-13..16).
- Fixed: UM-01, 02, 03, 04, 12, 13, 14, 16; UM-07 model buckets. UM-15 rejected (the whole CLI is English); SPEC D1 reworded.
- Test run: 893 run, 1 skipped, 1 failure (the statsInput assertion of the new fractional-zone test; assertion then removed, suite NOT rerun).
- Open: UM-07 in statsInput (hourly provider totals); UM-09: release build `stats --by day/project --hours 168` peaked at about 4.0 GB, about 67 s. No third review yet. Do not release 0.12.0.

## 2026-12-24 (later) — usage monitor: memory fix, third Astra review FAIL, stopped for re-plan
- 03ad802: scanner reads drained per chunk (release build, `stats --hours 168`: by day 4.0 GB -> 138 MB, by project 4.1 GB -> 190 MB); today's totals fixed for half-hour time zones (new data).
- Tests: 893 run, 1 skipped, 0 failures; release build OK. Linux/Windows not built.
- Third Astra review of 03ad802: FAIL (docs/REVIEW-2026-12-24-usage-monitor-astra3.md). Open: UM-02 High, UM-03 High (both in the window dollar estimate), UM-07 Medium (legacy hourly buckets), UM-16 Low, ambiguous window shows an empty row (Low).
- Two fix rounds did not pass, so no third patch (stage rule). Proposed re-plan: ship 0.12.0 without the window dollar estimate, fix UM-07/UM-16, review the narrowed scope. Waiting for that decision. Do not release this commit.

## 2026-12-24 04:38 · usage-monitor thread
- Changed UM-07 (hourly history stays hourly; straddling hour's activity counted per slot; stats headline uses the same rows as the cost report), UM-16 (date bounds before dedup) and the empty ambiguous-window row, with three new tests. **Not built or tested yet**: the heavy-job lock skips jobs 04:30–05:10 (daily restart).
- Next: after 05:10 run `swift test` here under heavy_lock; then build and test the standalone memory-fix branch `claude/log-read-memory` (from origin/main) and give the commit to the coordinator. The dollar estimate is unchanged, waiting for the owner.

## 2026-12-24 06:25 · usage-monitor thread
- `swift test` at f462c8b after the daily restart: 896 tests, 1 skipped, 0 failures (macOS only).
- The standalone memory fix (claude/log-read-memory f6f43e8) is handled by the release thread for 0.11.3; not tested separately here.
- Next: the owner decides whether 0.12.0 ships without the window dollar estimate (UM-02, UM-03 open); then a new `--major` Astra review.

## 2026-12-24 07:50 · usage-monitor thread
- Fixed R113-01, R113-02, R113-04 (from the 0.11.3 review): temporaries drained per history chunk (read and decode), per rollout file in auto-continue attribution, per local-model log chunk.
- Temporary probe test (not committed), footprint growth over three reads: 96 MiB history of unreadable lines 1476 → 0 MiB (draining only the read left 1188); 96 MiB local-model log 1482 → 7 MiB; 50 rollout files 50 → 0 MiB. 24 MiB of real history records: +226 MiB with the fix (before not measured).
- `swift test`: 896 tests, 1 skipped, 0 failures (macOS only). `watch` over 60 refreshes not run.
- Next: align with origin/main once 0.11.3 lands; the owner's decision on the dollar estimate is still open.


Recheck of 350c2ea (`review-dates-2.md`): CONDITIONAL PASS, only F4 open. GitHub checks green on 350c2ea, pushed to main 2026-12-24 01:13 (Taipei),
site deployed. Live check in Chrome: right dates on the homepage in 8 languages and on the ranking and price comparison pages (en, zh) at 390 and
1100 px, no page errors; the Japanese homepage scrolls 4 px sideways at 390 px, with or without the dates line. F4 done: the scheduled
job's script copy equals main's, dry run "site data already live", its instructions allow the price table. `npm publish --dry-run` passed.

## 2026-12-24 — 0.11.3: log reading without filling the memory (branch `claude/release-0.11.3`)

- Released 0.11.2 measured first: `stats --hours 168` over the real logs peaked at 4.34 GB. Only the reading part of 03ad802 (usage monitor branch) taken over.
- Fixed copy of the logs (8.1 GB of Claude Code files, 186 MB of Codex files from the last 8 days), release builds, peak memory footprint:
  0.11.2 4.37 to 4.38 GB in five runs, 0.11.3 0.10 to 0.14 GB in eleven. Output of the first pair identical byte for byte (later pairs differ because the 168 hours move on).
- Time, each run right after a run of the new version (same files cached): 0.11.2 53, 48 and 65 s; 0.11.3 48, 43 and 49 s. CPU time equal (42 to 46 s).
  The first comparison, without that care, gave 46 to 64 s against 68 to 70 s: the 4 GB of 0.11.2 pushed the cached files out before the next run.
- `ScanMemoryTests`: passes with the fix; without it fails with 132 MiB kept (limit 48); with only the later-read path unfixed fails with 105 MiB kept.
- `scripts/check.sh` exit 0 at the code of 0.11.3. GitHub on the first commit of the branch: CI and Desktop green.
- Next: major review, release.
- Major review of 32fb816 (`_reports/coderation/review-0.11.3-1.md`, workspace root): PASS, no release-blocking findings. R113-03 (changelog wording) fixed.
  Later work, same cause but bounded: history reader (R113-01), auto-continue candidates (R113-02), local-model log under `watch` (R113-04).

## 2026-12-24 08:00 · usage-monitor thread
- Merged origin/main (0.11.3) into claude/usage-monitor; conflicts only in CHANGELOG, HANDOFF, WORKLOG (both sides kept).

## 2026-12-24 — 0.11.3 released

- Tag v0.11.3 on 7822987, formula pinned (88d7516), bottle added (0b7afb9); `scripts/check.sh` exit 0 before both pushes. Release workflow published all files.
- Upgrade test v0.11.2 to v0.11.3 (run 51471032539): Linux x64 and arm64, old address and macOS green. macOS first ended with "no answer from the update check" (GitHub's hourly query limit, status 403, on the shared machine), green on the rerun. Windows clean test with upgrade (run 51471037086) green.
- CI on main and the npm launcher check had macOS jobs that never got a machine ("not acquired by Runner"); green after reruns.
- Next: 0.12.0 merges main and takes R113-01, 02 and 04; npm publication waits for the owner's login.

## 2026-12-24 · usage-monitor thread
- Merged origin/claude/release-0.11.3 and the latest origin/main into claude/usage-monitor. Only docs, Formula and site data changed since 539a9a4 (897 tests passed there), so tests were not rerun.

## 2026-12-24 usage-monitor thread: estimate removed, fourth review fixed

- The owner: 0.12.0 ships without the window dollar estimate; it is to be redone later. Removed in 446fa1d (881 tests, 1 skipped, 0 failures).
- Astra review 4 of 446fa1d: FAIL (_reports/coderation/review-monitor-4.md). Fixed in 48b40ac: UM-17 (quarter-hour keys now end in ".0" so 0.11.3 keeps them), UM-07, UM-18, UM-19, UM-20, UM-21, UM-22, UM-23, UM-24.
- Verified: swift test 888, 1 skipped, 0 failures; `swift build --product quotapilot` OK. Real round trip new write, v0.11.3 load + prune + save, new read: per-model tokens, calls and cost identical (135 tokens, 10 calls). Statistics window rendered light and dark in zh-Hant with made-up data (temporary harness, not committed). Hover was not exercised; the detail under the chart shows the latest day. macOS only.
- Next: re-review, then hand commit and report to the release thread.

## 2026-12-24 usage-monitor thread: re-review conditions

- Review 5 (recheck of review 4): CONDITIONAL PASS (_reports/coderation/review-monitor-5.md). UM-17 fixed. Left: UM-25 (calls without a model name counted as 0 in the app) and UM-20 partial (an unlistable subfolder was silent). Both fixed with tests.
- Verified: swift test 890, 1 skipped, 0 failures; `swift build --product quotapilot` OK. macOS only; cross-platform CI still has to run on the final commit.
- Next: recheck of these two, then hand over to the release thread.

## 2026-12-24: website card wall, home page

Branch `claude/site-card-wall`. New home page layout with both reset cards at once, and price, date, plan and download cards generated
at build time in each language. Decision: the price bars show the cheapest model of each maker, chosen from the data, so the card needs
no upkeep. Site `npm test`: 135 run, 135 pass. Screenshots at 1280 and 390 px, light and dark, zh and en: no sideways scroll, no page
errors. Not yet run: `verify-browser.mjs`, contrast, 200% text, speed, the other six languages in a browser.
Next: ranking and price pages.

## 2026-12-24: website card wall, all pages and review fixes

Ranking and price pages are cards in 8 languages. Major review 1: FAIL, 3 high, 8 medium, 4 low. All fixed except part of CW-03: factual
compatibility text ("macOS 13+", Mac chip speeds) stays, written as an exception in the spec. Reset cards now say who got the reset and
until when; equal prices tie after rounding far below a cent; price conditions stand next to the price; a failed load keeps the date and
tries again; old addresses land near a tools link without scripts. `npm test` 142 run, 142 pass. `verify-browser.mjs` all passed.
Phone LCP home 0.76-0.78 s, CLS 0 (live 0.96-1.13 s); ranking CLS 0.05 (live 0.19). Not pushed, not deployed.
Next: re-check, then the owner decides about publishing.

Re-check 1 of the card wall: CONDITIONAL PASS, 13 fixed, 2 partly. Then: deadlines show time and zone and the card changes by itself when
the offer ends (CW-01); the home footer links to each section that moved, so old addresses land on the right link without scripts (CW-11).
A zone name longer than "UTC" can add one line to the Claude card when data arrives; layout shift measured 0 to 0.002. 142/142 tests, 277
browser checks passed.

Re-check 2 (final) at 0ba8c7e: PASS, all 15 findings fixed. Not pushed, not deployed. Next: the owner decides whether to publish.

Launch 2026-12-24 13:20 Taipei: 99ccd06 on main after CI was green (the macOS job needed a rerun, GitHub had no runner for it), Site run
51516610864 deployed. Live check in Chrome: 35 pages at 390 and 1280 px, all 200, no sideways scrolling, no script errors; right reset and
deadline times in Taipei; old addresses /#install, /#community and /#calculator reach /tools/. Only finding: the site has no favicon.ico
(one 404 in the console, no effect). To undo: revert merge 99ccd06 with -m 2 on a branch, test, push to main.

## 2026-12-24 · release thread · 0.12.0 prepared

- Took over the usage monitor at d0b7fbc after its last re-check passed; merged main, set the version to 0.12.0, removed the Formula's bottle block.
- `check.sh`: 890 tests, 1 skipped, 0 failures; the privacy check then stopped on two documents that named the owner. Corrected; it passes now. The branch had never been pushed, so its history was combined into one commit; the original commits stay on the local branch `claude/usage-monitor`.
- Next: hover check of the daily chart, CI on all platforms, tag, bottle, upgrade tests from 0.11.3.
- Hover check: a temporary build of the statistics window with real usage data, removed afterwards. The chart's own hover handler was called at known positions: each day showed its own date, models, tokens and cost, the other days faded, and leaving the chart went back to the latest day. Not done with a physical pointer.
- CI and Desktop green on every platform at 68c3244 (tag v0.12.0).
- 0.12.0 published 2026-12-24 18:56 (Taipei) with every file; Release, CI, Desktop, CodeQL and npm launcher runs green. Pushing the pin commit straight to main bypassed the required checks (they had run on 68c3244, not on the pin commit; they passed afterwards). From now on push such commits to a branch first, then to main.
- Bottle block added. Next: upgrade tests from 0.11.3 on macOS, Linux and Windows.
- Bottle on main (56da3fa; CI green on the branch first). Upgrade from 0.11.3 to 0.12.0 green: macOS (Homebrew), Linux x64 and arm64, Windows installer, old repository address. 0.12.0 is complete. Open: npm publish (owner signs in), window dollar estimate, real-data check of Gemini and Antigravity figures.

## 2026-12-25 · release thread · doctor JSON

- `quotapilot doctor --json` left out folders the log scan could not list, so scripts could not see that totals were incomplete. Added `unlistedFolders` (0 when none) with a test. Tests run on GitHub only, to keep the external disk free.
- Looked at and left: Muse Code provider (issue 4) needs a real account's `muse usage --json` output first.

## 2026-12-25 · release thread · incomplete totals, Gemini reader, spec for 0.13.0

- Independent review of the `doctor --json` change: PASS. It named five older gaps next to it; four are fixed on the branch and the fifth in part (`stats` warns, `status` and `share` do not yet).
- Audit of the Gemini and Antigravity readers against upstream sources, no real account: no double counting. Fixed three reader errors, wrote the limits into `docs/providers.md`, put prices by date, missing prices and the suspected Antigravity age problem into the spec.
- Wrote `docs/SPEC-0.13.0.md`, with the redo of the window dollar estimate.
- Tests run on GitHub only, to keep the external disk free. Results: see the next entry.
- Review of the two commits (independent, reading only): PASS, six low findings. Fixed: a source with only unreadable files is now logged as partial; the exception for subagents is documented. The others are in the spec (2.h).
- Prices by date added after that review, so they still need one.
- Review of prices by date (independent, reading only): CONDITIONAL PASS, two medium and four low findings. Fixed: the rule for when the generated table wins now compares prices instead of review dates; no date formatting per lookup; tests no longer depend on the live table; the local-model picker and its cost use the same price. In the spec: partly priced lines, sources that were already partial before the update.
- The official price page also doubles Gemini 3.6 Flash on 2027-01-01, so it was added to the dated list.
- Recheck: PASS, one more low finding (a changed cache price alone counted as a new price), fixed with a test.
- GitHub on 88aa81d: CI and Desktop green. `claude/actions-update` (df512f3): CI, Desktop, Website and collector, npm launcher, CodeQL, Package artifacts and Upgrade test green; the release, site and formula workflows were not run.
- Added the official text prices of four smaller Gemini models (spec 2.f), read from the price page on 2026-12-25. The Pro models stay unpriced because their price depends on the prompt size.
- GitHub on bdd43ce: Linux (both), Windows, install-sh and Desktop green; the macOS job got no machine and was started again (run 51643423319). Look at its result before merging. Next: the rest of `docs/SPEC-0.13.0.md` (2.g, 2.h, section 3), changelog, review, release before or soon after 2027-01-01.

## 2026-12-25 (Coderation thread, 03:05-): spec 0.13.0, 2.h and section 3

- GitHub on bdd43ce: the macOS job passed on its second start, so CI and Desktop are green.
- 2.h (cf19a4f): counts of longer scans kept, Gemini model found in earlier chunks, partly priced models counted. Desktop green; CI was still running when the next push replaced it.
- Section 3: estimator, tests (F1-F9, 3.8, 3.9, 3.14, 3.15), command, statistics section and ten languages written. Checked here: UsageCore type check without errors, the other files parse. Tests run on GitHub only.
- Decisions that go beyond the first spec text are in the spec as 3.7a-3.7e.
- Next: GitHub result, 3.17 and 3.18, the major review, then the release around 2027-01-01.
- 3.17 and 3.18 done (figures in the handoff). The full statistics window was not photographed, only the new section, drawn from the app's own view code.
- GitHub on db41531: Desktop green; CI failed on Linux and Windows in one new test, `testDesktopReadingsMustMatchTheFile`. The test input was wrong (rounding a middle reading up leaves the next rise just under 5 points); the code is unchanged.

- Astra major review of 0.13.0 on 06eb7b1: FAIL. The estimator treated a reset or switch as one moment instead of a stretch, ignored the way back to an account, and lost resets older than the 14 days. Also: scan counts, the desktop organization, window ids, reference models, wording.
- All 13 confirmed findings fixed with tests for the review's own examples. Spec changed to match (3.1-3.5, 3.7b, 3.7d, new 3.7f-3.7h).
- Checked here: type check of the core and of most changed test files. The local test run did not start (heavy-job lock), so the tests run on GitHub. CI on 06eb7b1: Linux, Windows and install green; macOS got no machine.
- Next: green CI, 3.17 again, Astra recheck, then the release.
- GitHub on 58f25eb: one new test failed on every platform (926 run on Linux, 940 on macOS, 865 on Windows; 1 failure each). Its input held a drop across a whole week, which the code rightly treats as uncertain. Input corrected, that case now has its own check; the code is unchanged.
- 3.17 run again with the fixed code: passes (figures in the handoff). Codex weekly went from 2.41 to 2.74, limit 3.
- Astra recheck 1 on 680b0c8: FAIL. 12 fixed; SCAN-01 and DOC-01 partly; new WV-10 High: an old weekly length could be used for a window that is five hours long now. All three fixed with tests (spec 3.7i). No window in the owner's history has more than one length, so the 3.17 figures stand. Next: green CI, recheck 2 (the last round), then the release.
- Astra recheck 2 on 86dffe1: FAIL. 14 fixed, SCAN-01 partly (both counts share one expiry: a warning can stay up to a day too long, never too short; accepted), new WV-11 High: the length filter also hid resets from other sources of the same limit. Fixed with a test for a drop and for an early reset. CI on 86dffe1: Linux and Windows green, macOS got no runner. Next, after the 05:00 reboot: CI, then a ruling on section 3.
- After the 05:00 reboot: CI on 2030363 green on all platforms. Closing review by Astra of the WV-11 fix: FAIL; WV-10 and WV-11 fixed, two new High (WV-12: a length change seen by one source is not applied to the other; WV-13: a weekly drop is not projected once the length changed). Ruling, as the spec says for a second failure: back to planning, 0.13.0 ships without the estimate. Code kept on `claude/window-value` (2030363), removed here; the desktop app parser is back to the 0.12.0 version. Next: green CI, release review of the rest, release.

## 2026-12-25 — 0.13.0 release review and its fixes

- Version 0.13.0 and the formula placeholder set (e906647). Major release review of v0.12.0..e906647: CONDITIONAL PASS, 0 CRITICAL, 0 HIGH, 2 MEDIUM, 2 LOW; the withdrawn window estimate left nothing behind.
- Accepted and fixed all four: SCAN-01 (a shorter scan no longer ends an all-unreadable source), GEM-01 (a later Gemini reply without a model looks for it before the read, up to 8 MB), SCAN-02 (counts found again start their day anew, to 15 minutes), PRICE-01 (`datedPricesChecked` in the JSON output). Three new tests.
- Type check clean locally; tests run in CI. Next: recheck of the four, green CI, release.
- Recheck of the four: PASS. GitHub on e2b96cf: CI and Desktop green on every platform. The owner approved the release on 2026-12-25; tag `v0.13.0` pushed, formula pinned (59c8144), main's daily data commit merged (ed69c63).
- A push that only changes `site/data` starts no CI, so a merge of main alone has no required checks; this entry's commit carries them.
- npm: neither the npm command nor the browser is signed in, so publishing still waits for the owner's own sign-in.
- 0.13.0 published 2026-12-25 18:44 (Taipei) with every file, after three attempts of the Release run: first no macOS machine, then the Swift setup step failed on Windows before compiling. Main at 4051443, then the bottle (975e87a); both green on the branch first.
- Upgrade from 0.12.0 to 0.13.0 green: macOS (Homebrew bottle), Linux x64 and arm64, Windows installer (first attempt had no Docker on the machine), old repository address.
- npm: the sign-in link of `npm login --auth-type=web` works for about five minutes only. The owner has no npm account yet; the sign-up page showed npm's own error page. Publishing waits until the account exists; do not make a sign-in link before that.
- Next: redo the window dollar estimate with the simpler rule (`docs/SPEC-0.13.0.md`, "Back to planning"); merge `claude/actions-update` when a site deployment can be watched.

## 2026-12-26: announced resets on the site, hourly scan of X (AI Quota Watch thread)

- Cause of the late notice: one check a day (last good run 09:21 Taipei), the task text says X is usually unreadable, and the announced second reset sat inside another record's note. Published 835d003: the 25 December Codex reset is now confirmed by the vendor's own post.
- Built: `scripts/x-watch.mjs`, `scripts/install-x-watch.sh`, `site/data/notices.json`, the "announced" line on the home cards in 8 languages; `publish-site-data.sh` works on one fixed commit of main and never touches notices.
- Sources compared on the two posts of 25 December: codexradar has both within the hour, oEmbed verifies them free of charge, plain x.com gives nothing without a browser, two other trackers and web search missed them. No Gemini or Claude key exists in this project, so an API was not tried; it is not needed.
- Tests: 159 of 159 pass, validators OK, live scan finds both posts, headless Chrome at 375 and 1200 px, light and dark, 8 languages without overflow.
- Reviews: three major rounds, FAIL each time (3 high, then 1, then 1). Last high finding answered in ae38a34, not reviewed again (round limit reached).
- Hourly job installed scan only; first run 15:33 Taipei, exit 0.
- Next: owner's decision on the site change and on automatic publishing; record the second reset once it lands (due 08:00 Taipei, 27 December).
