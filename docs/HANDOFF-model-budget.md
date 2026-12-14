# B4-R4 (last three items of the r4 recheck)

State: the three conditions of `docs/RECHECK-2026-12-15-astra-0.10.0-r4.md` are implemented on branch `model-budget`, local commits only, not pushed, no version bump. A recheck of these three only is next.

| Item | Change | Regression test |
|---|---|---|
| NEW-07 salt race | `InstallSalt.value` serialises initialisation with `install-salt.lock` (non-cleanup lock mode), re-reads under the lock, publishes with temp 0600 + rename, repairs an empty or malformed file | `InstallSaltTests` (concurrent, waiting initialiser, repair, lock path directory untouched) |
| NEW-08 reset-less window | the new-window comparison in `BudgetLiveState.changesAvailability` requires a non-nil reset | `testTwoIdenticalPollsWithAnExcludedResetLessWindowDoNotInvalidate` |
| NEW-09 test isolation | `IsolatedInstallSalt` injects a salt in the setUp of the companion and privacy test classes; XCTest detection stays as fallback | `InjectedInstallSaltTests` |

Limits: multi-process agreement is tested with threads (same lock file path semantics); the Windows lock path was not run.

---

# B4-R3 (last four items of the r3 recheck ruling)

State: the four items of the orchestrator ruling in `docs/RECHECK-2026-12-15-astra-0.10.0-r3.md` are implemented on branch `model-budget`, local commits only, not pushed, no version bump. A recheck of these four only is next; 0.10.0 stays on hold until it passes and the history is squashed.

| Item | Change | Regression test |
|---|---|---|
| NEW-04 held confirmation | the held confirmation is replaced only by a reading of the current provider-wide account that is not older than the newest confirmation (`UsageHistory.swift`) | `testADelayedUnchangedObservationNeverOverwritesTheNewerHeldConfirmation` |
| NEW-05 install salt | `InstallSalt` (file `install-salt`, 0600, state folder, independent of history); `Companion.publicWindowID` uses it; under a test runner without `QUOTAPILOT_HOME` it uses a throwaway folder | `InstallSaltTests`, `InstallSaltIsolationTests` |
| NEW-06 vanished window | `BudgetReport.restrictedToLive` (pure, typed; the widget publishes only its result) and `dropVanished` on the `statusBlock` result (CLI, cache hit and cold) drop windows not live now or without a reset time | `testAnInvalidatedWindowThatVanishedDoesNotComeBackThroughTheCacheOrTheHistory` |
| QP-A-4 plan fields | `PlanCatalog.recognizedID`; `status --json` `planType` and `planName` are null unless the plan is in the catalog; `displayName` no longer formats arbitrary text | `PlanFieldPrivacyTests`, `testStatusJSONEmitsNoUnrecognisedPlanText`, `PlanCatalogTests` |

Limits: the widget's local title no longer shows an unrecognised plan name; an empty live set drops every budget window only through `restrictedToLive` (the CLI path keeps all windows when no poll is available); the widget wiring itself has no headless test beyond the pure function.

---

# B4-R2 (final re-plan after the Astra recheck FAIL)

State: the nine accepted items of the orchestrator ruling in `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md` are implemented on branch `model-budget`, local commits only, not pushed, no version bump. The earlier claim below that every finding was fixed was wrong (the recheck found HIGH issues open); what is true now is this table. A final Astra recheck of this list only is next; 0.10.0 stays on hold until it passes. The branch history still contains commits that add real owner, machine and disk details, so it MUST be squashed before any push (`scripts/check-release.py --commits v0.9.22..HEAD` lists them; it reports findings until the squash).

| Item | Change | Regression test |
|---|---|---|
| R2-4 cache lock | `HistoryLock.with(..., legacyDirectory: false)` has no cleanup code at all: whatever is at the path is left alone and the lock is simply not taken; no caching then | `testADirectoryAppearingAtTheCacheLockPathAtAnyMomentIsNeverRemoved` (directory created by a seam after every earlier check) |
| R2-3 account attribution | the recorder keeps the newest unchanged provider-wide Codex confirmation (`heldConfirmation` in the state) and appends it before a provider-wide account transition is recorded; two accounts at one timestamp are ambiguous in `CodexAccountTimeline` | `testAnUnchangedConfirmationOfAIsKeptWhenADifferentWindowOfBAppearsAtTheSameTime` |
| NEW-03 / QP-A-6 | no real owner, login, disk, workspace or machine literal in tracked files; `scripts/privacy_patterns.py` holds generic patterns only; real literals come from an untracked file (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`); `check-release.py` scans every tracked file with no exemption and has `--commits <range>` (added lines of `git log -p`) | `test_release_hygiene.py` (12): private file, no exemption, commit scan, generic scan of the scripts |
| QP-A-4 (scoped) | one suffix allowlist for Claude, Gemini and Grok ids (`ModelIdentity.publicFamilyWords` + `publicSuffixes`); CLI text `Models:` and reroute lines use the output functions; window names are made of known words only, else the agent's fixed name | `testOutputNamesAreAllowlistedEverywhere` |
| NEW-02 | unknown windows get `<agent>:x<8 hex of salted hash>` (install salt, read only), stable and distinct | `testOutputNamesAreAllowlistedEverywhere` (two ids), `TwoUnknownWindowsOfOneAgentKeepSeparateAlertCycles` (tray) |
| NEW-01 / R2-1 | cache agreement compares effective exhaustion (flag or 100 percent used) on both sides, rejects an entry lacking a live budget window; a result reconciliation stripped is not cached | `testCacheAgreementUsesEffectiveExhaustionAndNeedsEveryLiveWindow`, `testAResultStrippedByReconciliationIsNotCached` |
| R2-2 | `BudgetLiveState.changesAvailability(..., displayed:)` also compares with the displayed block: new, vanished and reset-without-timestamp windows invalidate | `testInvalidationComparesWithTheDisplayedBlock` (pure part only) |
| QP-A-21 | the explicit Codex program returns before candidate discovery (macOS and Windows lists) | `TransportTests` (no folder listed); the instrumented-filesystem assertion stays deferred |
| R2-6 | the end-to-end test now records the new cycle and requires its window (absent fails) | `EndToEndBudgetTests` |

Not done, by ruling: pre-0.10 local menu labels, the widget's local status file and the user-requested history export still show the user's own provider names (follow-up after release); the QP-A-21 instrumented filesystem.

Limits: the macOS wiring of invalidation has no headless test beyond its pure comparison; a unknown window's id changes if the install salt is removed; the Windows lock path was not run on Windows.

---

# B4-FIX2 (Astra recheck FAIL, fix round 2 of 2)

State: all required items and the listed remainders of the round-2 ruling are fixed on branch `model-budget`, local commits only, not pushed, no version bump. A last Astra recheck follows.

| Item | Fix | Regression test |
|---|---|---|
| Reached limit (QP-A-5) | `HistoryQuotaObservation.from` now passes `WindowItem.limitReached`; `BudgetReport.reconcile` brings every recomputed block in line with the poll's own readings (reached or run out: nothing left, `converted: false`; reached in the record but not live, or another cycle: window left out); `converted` is false whenever the limit is reached; the panel and the tray say "limit reached" for such a window | `EndToEndBudgetTests` (3, from a fake Codex app server through the transport, the adapter, the recorder and `statusBlock`: failed recording, warm cache, exhausted limit, new cycle, account switch and return), `AccountIsolationTests` |
| macOS order | the quota is queued for recording before any budget computation is scheduled (one serial queue); `BudgetLiveState.changesAvailability` and `invalidate()` drop the shown block at once when a window runs out, leaves that state or is reset, and compute again | `testAvailabilityChangesThatInvalidateTheMacBlock` |
| Account stamps (QP-A-1/2) | a token event is stamped only when a reading of the same account was recorded at or after it; newer events stay unstamped and the timeline decides; equal-timestamp readings must all agree at both ends; a stamp contradicted by a reading inside its bucket is not trusted; a provider-wide account change is always recorded as a sample | `SecondRoundAccountTests` (6) |
| Cache lock | `HistoryLock.with(..., legacyDirectory: false)` for the budget cache lock: a directory at its path is never removed | `testTheBudgetCacheLockNeverDeletesADirectoryAtItsPath` |
| QP-A-6 | owner, machine, disk and incident details removed from every tracked file (docs, test samples, rulings, this file); the release checker has patterns for them; a failed `git ls-files` in a checkout stops the export | `test_release_hygiene.py` (9), `check-release.py` |
| QP-A-4 | suffixes after a family limited to `mini|nano|pro|max|spark|preview|turbo|latest`; every output (status JSON models, reroutes, windows, companion) goes through `ModelIdentity.outputName/outputEffort/outputReason` and `Companion.publicWindowID/publicWindowName`; raw ids stay only in the local private history file | `testOutputNamesAreAllowlistedEverywhere`, fixture cases |
| QP-A-12 | a celebration needs a fresh, exact reading of that very window; the tray's failed-read branches forget the Codex resets | `testACelebrationNeedsAFreshExactReadingOfThatVeryWindow` (Swift, C#) |
| QP-A-16 | negative `tokensLeft` rejected; converted credits must agree with the percent left and the rate (3% or 0.5 credit); `BudgetPanel.make` runs the same validator | 5 new `budget-semantic.json` cases (Swift and C#) |
| QP-A-18 | the backward probe's bytes are counted in `lastScanBytes` | scanner test |
| QP-A-19 | the doctor honours the recording marker and `QUOTAPILOT_HISTORY` | `testDoctorReadsTheRecordingMarkerAndEnvironment` |
| QP-A-21 | executable tests are given fixture paths only (the helper asserts it) and a stub Codex that exits at once | `BudgetCommandTests` |

Accepted as risk (ruling, not fixed now): Windows private files rely on the per-user state folder's inherited ACL (QP-A-8, -9, -10 Windows parts); the tray's stream-only save destinations truncate in place (LOW); no new cold-path benchmark for QP-A-17 (the cache covers the hot path; 824 ms was the worst case measured earlier).

Limits: the Win32 calls and the Windows lock paths were not run on Windows; the macOS app wiring (recording before scheduling, invalidation) has no headless test beyond its pure parts; a window name that is not plain is replaced by the agent's fixed name in `status --json`.

# B4-FIX (Astra 0.10.0 review, fix round 1 of 2)

State: all accepted findings of the 0.10.0 review ruling are fixed on branch `model-budget`, local commits only, not pushed, no version bump. Round 2 is a `--recheck` of the listed findings only.

| Finding | Fix | Regression test |
|---|---|---|
| QP-A-1/2/3/5 (account isolation) | `CodexAccountTimeline` gates every budget consumer; stamped token buckets carry `acct`; a blank id owns nothing; `limitReached` is recorded and honoured on every surface, cache included; macOS budget runs on the serial scan queue | `AccountIsolationTests` (15), shared fixture `budget-semantic.json` (Swift and C#) |
| QP-A-4 (public model names) | `ModelIdentity.publicID` allowlist, else `other`/`unknown`; tiers `fast` or none; fixed companion agent names; `status --json` window ids through `Companion.publicWindowID`; the budget block is rejected when it carries a non-public name | `ModelPrivacyTests` (5), 8 fixture cases |
| QP-A-6/7/24 (hygiene) | release scripts use tracked files only, check private paths, hosts and volumes; ad-hoc signing reverted to plain ad-hoc; rate-table age warning | `scripts/tests/test_release_hygiene.py` (7) |
| QP-A-8/21 (portability, fixtures) | Windows guards on permission and uid assertions; tests run the CLI against a fixture home with every agent folder redirected | `testExecutableDiscoversAgentsOnlyInTheFixtureHome` |
| QP-A-9 (private writes) | share files and the scan-health file are owner-only (`writePrivate`, `PrivateFile.WriteAtomic` on the tray) | `testShareFileIsPrivateUnderEveryUmask`, `PrivateFileTests` |
| QP-A-10 (cache race) | single-handle bounded read (`O_NOFOLLOW|O_NONBLOCK`, `fstat` on the fd); lock barrier | `BudgetCacheSafetyTests` (4) |
| QP-A-11 (scan health) | strict validation of the status file before it is trusted | `ScanHealthValidationTests` (5) |
| QP-A-12 (Pilot reset log) | a Codex reset is kept only while the fresh readings show the same account | `CompanionAccountTests`, `companion-account.json` (12) |
| QP-A-13 (drag release) | the release handler snapshots the drag state before `Capture(null)` | `ReleasingADragDropsPilotOnceAndNeverOpensTheCard_AndARealClickOpensItOnce` |
| QP-A-14 (mood expiry) | a boundary equal to now counts; fractional clock; the timer is rescheduled from the same reading | `CompanionControllerTests` (2), `NextChange` equality assertions |
| QP-A-15 (tray budget lifecycle) | a failed read drops the budget and closes its window; expiry rebuilds the card tooltips; language change redraws the open window; disposal stops the timer and closes the window | build + existing `BudgetWindowHost` tests; limit: no headless test of the controller wiring |
| QP-A-18 (scanner bounds) | an unterminated line longer than `maxLineBytes` is skipped in both directions, never re-read while idle, and the next record is recovered | `testAnOverlongUnterminatedLineIsBoundedAndTheNextRecordRecovered` |
| QP-A-19 (doctor) | newest log is a bounded maximum over the newest day folders; recording setting respected; permission advice only when a scan is denied and per platform; `empty` to `ok` is a recovery | `testDoctorRespectsTheRecordingSettingAndGivesFitAdvice`, `testNewestCodexLogCountsAResumedOlderSessionAndEmptyToOkRecovers` |
| QP-A-20 (model and tier) | a `thread_settings_applied` line sets the model with the tier | `testSettingsEventChangesModelAndTierTogetherForwardAndBackward` |
| QP-A-22 (Win32) | `GetWindowLongW` zero with an error leaves the styles alone; focus goes back only while Pilot or its owned menu still has it | `PilotSystemTests` (decision functions; the P/Invoke itself is Windows-only) |
| QP-A-23 (partial) | `history` text says how the percentages are weighted | `testHistoryTextExplainsTheWeighting` |

Limits: the CLI messages of the budget command stay English (only the weighting line was added); the `models` JSON still carries raw spellings from older 0.9.x logs; tray `TrayController` wiring (QP-A-15) has no headless test; the Win32 calls were not run on Windows.

# B3-FIX2 (review round 2)

State: the four partials of the recheck are fixed, local commit, not pushed. B3 is approved without a further recheck if `check.sh` and the tray tests are green; the B4 Astra major review covers these lines.

- B3-02/B3-04 expiry: macOS `scheduleBudgetExpiry` (one timer at `BudgetPanel.nextReset`, runs after every block change) rebuilds the tooltips and republishes the Stats model, card visible or not; tray `ScheduleBudgetExpiry` (DispatcherTimer at `BudgetWindowHost.NextReset`) re-syncs the menu item and closes the open window when nothing is left, even when reads keep failing. Tests: `testNextResetIsTheEarliestOneStillAhead`, `TheExpiryTimerTargetIsTheEarliestResetStillAhead` (the timer wiring itself is not driven in a test).
- B3-05: one non-scrolling Estimate line above the scrolling content (Stats window: above the ScrollView; tray: DockPanel top, outside the ScrollViewer), besides the existing badges. Test `TheEstimateLineIsPinnedOutsideTheScrollingContent` (scrolled to the end, still visible and in bounds).
- B3-08: singular templates now carry `{0}` (no literal 1); only exactly 1 is singular, so French 0 reads "0 tours". Tests: 0/1/2 in all ten languages on both platforms.
- The section screenshots are unchanged (the pinned line sits in the Stats window, outside the section view).

# B3-FIX (review round 1) on top of B3 and B2-R

State: fixes for all accepted findings of the B3 review are done on branch `model-budget`, local commits only, not pushed. A re-verification (`--recheck`, round 1 of 2) is next, then B4.

| Finding | Fix | Regression test |
|---|---|---|
| B3-01 (macOS identity) | `BudgetLiveState` (UsageCore, pure): the account is the one a successful live read named (never the disk-restored `history.account`); a change or a failed read drops the block and `statsModel.budget` at once, bumps a generation, and bypasses the 60 s gate; a late result of an older generation or account is discarded. | `BudgetLiveStateTests`: no account at startup, A to B inside a minute, A to B during a computation, logout, A to B to A |
| B3-02 (tray window) | `BudgetWindowHost` owns the single window: reopening reuses it, every good refresh redraws it, a reading without budget (other account, unavailable, past reset) closes it, the reference is dropped on close. | `TheHostRedrawsThenClosesTheOpenWindowAndForgetsItOnClose` |
| B2R-01 (strict cache) | `recording` required; current readings are plain non-null numbers; only `codex:primary`=`5h` and `codex:secondary`=`weekly`; percentages 0...100. `checkedBlock` is shared by the cache and the panel. | the extended strict-decode test (11 new cases) |
| B3-03 (tooltips) | every tooltip goes through `setTip`; compact and bars cards now carry the estimate too; collapsed card unchanged. | by construction (one path); see limits |
| B3-04 (tooltip refresh) | `applyBudgetTips` rebuilds tooltip text from the current block without `render()`; an expired window is left out (`BudgetPanel.make(now:)`). | `testPanelLeavesOutAnExpiredWindow...`; tray `AWindowPastItsResetIsNotShown` |
| B3-05 (Estimate label) | repeated beside the used-by-model group and the left line of each converted window (SwiftUI and tray). | tray test counts 4; screenshots |
| B3-06 (tray layout) | outlook rows stack name above detail (no two-column grid). | `EveryLanguageFitsTheMinimumWidthWithLongModelNames` (10 languages, width 400, long ids) |
| B3-07 (tray parser) | schema must be exactly `quotapilot.budget/1`; a window needs a valid kind that agrees with its id, else it is skipped. | schema and kind theories |
| B3-08 (localization) | singular forms (`budgetTurnsOne`, `budgetTokensOne`), Spanish rate-card wording, quota-period wording for the account-switch note (zh, ja, ko), tray numbers in the selected language. | `NumbersFollowTheLanguageAndSingularFormsAreUsed`, key checks in `BudgetLiveStateTests` |
| B3-09 (Close button) | `MinWidth`/`MinHeight` 44, `IsCancel` and Escape still close. | `TheCloseButtonIsAtLeast44Square` |

Limits: the tooltip routing in `main.swift` (AppKit) has no automated test beyond the pure helpers. A real-desktop check of the tray layout stays in the release test. German-style decimal commas in tray percentages need the runtime to have that culture (invariant otherwise).

# B3 (UI) and B2-R (strict cache decode)

State: done on branch `model-budget`, local commits only, not pushed. B4 (Astra `--major` review of 0.10.0) is next.

## B2-R
- `BudgetBlock` (public, `BudgetReport.swift`) is the `quotapilot.budget/1` report as a type: every key the serializer writes is a required property (`BudgetNull<T>` for keys that may be null, so a missing key fails but `null` does not). The status cache is read back with a strict `JSONDecoder` decode into it plus the existing checks (live-account scope, `account == match`, `unavailable` null, `estimate`, every window's `resetsAt > now`); a hit is served from the decoded value (unknown keys dropped), any decode failure is a miss. The hand-written field validator is gone; `validStatusBlock` now calls `checkedStatusBlock`. The serializer is still the dictionary builder (`jsonObject`/`windowJSON`): `testCachedBlockTypeMatchesTheEmittedReport` compares the key tree of what it emits (converted, fast, assumed rate, not ready, no window, no tokens) with what the type reads back, so drift fails a test.
- Tests: `testStrictDecodeTurnsEveryIncompleteCachedBlockIntoAMiss` (the reviewer's examples: missing `generatedAt`, missing and wrong-typed `newestTokenAt`, empty `rateCard`, empty `calibration`, `byModel [{}]`, `outlook [{}]`, plus `estimate` false, string `usedPercent`, fractional `calls`, non-string note; each is a miss and recomputed; an extra key is dropped on a hit).
- Executable test with a populated fake account: **done** (`testExecutableStatusWithAPopulatedFakeAccountHitsTheCache`). The fake Codex app server (python, same protocol as `TransportTests`) is named by `QUOTAPILOT_CODEX_PATH`, HOME/CODEX_HOME are inside the test folder, history is seeded for `sha256("fixture-account")`; two real `status --json` runs: the first shows `account: match` with the window and writes `budget-status-cache.json` (key `live:<salted hash>`), the second returns the same `generatedAt` (cache hit). Real state under the app's state folder is not touched (QUOTAPILOT_HOME).

## B3
- UsageCore: `BudgetPanel` (pure, tested) turns a `BudgetBlock` into the section (rows, left line, outlook rows, calibration, notes, rates line, estimate label; `text(windowID:)` for tooltips). `BudgetReport.liveBlock(files:account:)` = `statusBlock(scope: .live)` decoded into `BudgetBlock` (same data, same cache, same account isolation as `status --json`). `BudgetLocalization.swift`: 25 keys x 10 languages, `{0}`/`{1}` placeholders (shared with the tray tables, filled by `BudgetPanel`, never printf).
- macOS: `BudgetSection.swift` (SwiftUI, in the Stats window after the quota section) and the card tooltip of Codex windows (`detail` and the extra-rows tooltip, via `budgetTooltip`). `AppDelegate.refreshBudget` computes off the main thread (utility queue), at most once a minute, gated in `render()`; the block is `nil` until the live account is known. Nothing changed in the collapsed card, routing, notifications or `render` side effects (the tooltip only reads the last block).
- Tray: `Core/Budget.cs` (tolerant `BudgetParser`, `BudgetSection`), `StatusSnapshot.Budget`, `CardModel.Budget`, tooltips of the Codex rows in `CardView`, `UI/BudgetWindow.cs` and the tray menu item "Budget by model..." (enabled while the last reading has a budget). Strings come from the same Swift table through `tray-strings.map.json` and `scripts/export-tray-strings.py` (`Strings.generated.cs` regenerated).
- Data rules: `displayName` (model id from the logs) else canonical id; "Unexplained by local logs" for `notFromThisComputerPercent`; nothing numeric when `converted` is false (one "Not enough data yet (N of 8 samples)" line) or `unavailable` is not null (section not drawn); the Estimate label is on every window and in every tooltip.
- HIG: system fonts and text styles (`.headline/.caption`), 8 pt grid (spacing 4/8/16, 8 pt bars), semantic colors (`controlAccentColor`, `quaternaryLabelColor`, `tertiaryLabelColor`, `.secondary`; light and dark checked in the screenshots), SF Symbols (`chart.bar.xaxis`, `plusminus`, `info.circle`; no emoji), VoiceOver: bars and outlook rows are one element with name and value, the Estimate pill has its label, no animation (Reduce Motion needs no case). macOS has no Dynamic Type; text styles scale with the system. Tray: same spirit (theme brushes, 8 px grid, automation names on bars; the tray draws "i" and "+/-" as text characters because it has no symbol set).
- Screenshots (synthetic data, not real usage): the media folder `_media/budget/` outside the repository (the media folder next to the repository): `budget-en-light.png`, `budget-en-dark.png`, `budget-zh-Hant-light.png`, `budget-zh-Hant-dark.png`, `budget-en-light-not-enough-data.png`. Rendered by a temporary snapshot hook (removed before commit) from a separate build under the user cache folder (deleted afterwards); the installed app was not touched. The tray window was not rendered to PNG (only a headless construction test).

## What B4 should focus on
- Account isolation on the macOS path: `liveBlock` passes `history.account` (the transport's hashed id) like the CLI does; check that `received(_:account:)` always sets it before a block is shown and that a switch of account empties the panel within a minute (the 60 s gate plus the 120 s cache: a block of the old account can be shown for up to a minute after a switch, then the cache key differs). This is the one place a stale-account figure could be displayed.
- `refreshBudget` runs from `render()`: confirm no main-thread history read, the busy flag cannot stick (`liveBlock` always returns), and 100k-bucket histories (0.14 s) do not stall the utility queue.
- Wording of the 10 languages (natural, not literal): written without a native review; pay attention to ja/ko/de "turn" wording and zh credits ("點數"/"积分").
- The tray window was not looked at on a real Windows/Linux desktop (headless construction and text tests only).
- B2 limits that remain: populated account switch and recording failure are covered at `statusBlock` level only.

## Verification (B3)
See the report of the builder in the thread; the check log is `_media/budget/check-b3.log` outside the repository.

---

# B2 fix round 2 (recheck docs/RECHECK-2026-12-14-budget-B2.md, ruling at its end)

| Item | What changed | Test |
|---|---|---|
| 1 NEW-01 identity once, no `live:none`, no activity time for rejected accounts | `statusBlock` resolves the live account once (one salt read; the hashed value is used for the cache key and the filter). Unknown identity (no account, empty id, salt failure) returns the empty `noLiveAccount` report and neither reads nor writes the cache. `newestTokenAt` is null unless the account matched all windows. | `testIdentityIsResolvedOnceAndAnUnknownOneNeverTouchesTheCache` (salt fails once, then works: one ask, empty report, no file; unknown identity leaves a good entry byte-identical), `testRejectedAccountsShowNoActivityTime`, `testAccountSwitchNeverServesTheOtherAccountsEntryAndBackAgain` |
| 2 cache: 0600 before publication, structure, expiry, recording | Temp file created with mode 0600 (verified before writing), written, renamed; failures leave no cache. `validStatusBlock` checks the envelope and every window field the readers use, plus `resetsAt > now`; a block that fails is recomputed. `recording` is read again on a hit. A newer entry is not replaced by an older computation. | `testDamagedAndStructurallyBadCacheEntriesAreIgnored` (8 broken blocks, 4 junk files), `testAnExpiredWindowIsNotServedFromTheCacheAndRecordingIsRefreshed`, `testTwoWritersLeaveOneCompleteOwnerOnlyEntry` (12 concurrent calls, mode 0600, no `.tmp` left, older write kept out) |
| 3 call-count overflow | `saturatingAdd` for both call sums in `ModelBudget`. | `testCallCountsAddUpWithoutTrapping` (four `Int.max` buckets) |
| 4 newer-token warning, doctor docs | New note `calibrationBehindTokens` when recorded use is more than an hour newer than the newest clean sample, whatever the calibration age (`staleCalibration` is only about age now). providers.md no longer says doctor names the cause. | `testNewerUseThanTheCalibrationIsReportedWhateverItsAge`, `testStaleCalibrationNamesNewerTokensAndEmptyOutlookSaysWhy` |
| 5 status integration | The real `quotapilot status --json` runs with HOME and CODEX_HOME inside the test folder (a run without that reads the real Codex login: the first attempt of the test did, read only, and showed a match). Covers unknown identity with history of another account, recording off, two status runs at once. A populated live-account switch cannot be produced without a Codex login, so account switch is covered at `statusBlock` level. | `testExecutableStatusWithoutALiveAccountShowsNoBudget`, `testExecutableStatusWithRecordingOffAndTwoStatusRunsAtOnce` |

# B2 fix round 1 (review docs/REVIEW-2026-12-14-budget-B2.md)

| Finding | What changed | Test |
|---|---|---|
| B2-01 HIGH | `status --json` budget is limited to the live Codex account: `BudgetReport.statusBlock(scope: .live(account))` hashes the live account with the history salt (same as the recorder) and keeps only windows of that account. New top-level fields `scope` (`history`/`currentAccount`), `account` (`match`/`mismatch`/`unknown`/`notChecked`), `unavailable` (`accountChanged`/`noLiveAccount`/`notEncodable`/null) and `recording.enabled`. An unknown live account (failed poll) gives no windows. Standalone `budget` stays `history`. | `testStatusBlockNeverShowsAnotherAccountsBudget` (A under B, recording on and off, no live account, empty id), `testPartlyMatchingAccountsKeepOnlyTheLiveOnes`. "Recording failed" is the same state as recording off (history stops at the last write); not simulated separately. |
| B2-02 | Label is "unexplained by local logs" (JSON key unchanged, documented). providers.md now says mixed local and remote use in one interval cannot be told apart and inflates the rate; CHANGELOG, features (en, zh-TW) reworded. | `testResidualIsLabelledAsUnexplainedByLocalLogs` (also pins the inflated-rate behaviour: 40 instead of 20). |
| B2-03 | `creditsText` (0.40, 0.04, 0.0004), JSON credits, rates and medians keep 6 significant digits (`significant`). | `testSmallCreditAmountsNeverReadAsZero` (0.4, 0.8 and 0.0004 credits, text and JSON). |
| B2-04 | `ModelBudgetOutlook.fast` carries fast-tier provenance; `fastTier` note, `[includes fast tier]` in the text, JSON `outlook[].fast`. | `testFastCallsOutsideTheCalibrationFlagTheOutlook`. |
| B2-05 | Both history CSV formats keep the 0.9.x columns in place; new columns are appended (`credits,api_cost_usd,weighting`; `unit_weight,weighting`). Docs, CHANGELOG, attribution paragraph fixed. Existing header tests updated. | `testCSVKeepsTheOldColumnsInPlaceAndAppendsTheNewOnes` (header prefix equal to companion-0.10, positional reader finds input in column 9, header reader finds weighting), `UsageHistoryTests` CSV header tests. |
| B2-06 | `round` and `significant` cannot overflow; every emitted number goes through a finite check (NaN/inf become null); an unencodable report degrades to `{schema, unavailable: notEncodable, windows: []}`, never `{}`. | `testExtremeValuesStillGiveAValidVersionedReport` (1.7e308 tokens twice, huge call counts, budget command, status block, whole status-like document). |
| B2-07 | Measured (below); the block is cached in `budget-status-cache.json` (0600, 120 s, per account key). | `testStatusBlockIsReusedForTheCachePeriodPerAccountAndThenRecomputed`. |
| B2-08 | `displayName` (most recent logged spelling) on `byModel` and `outlook`; text and notes use it; `model` stays canonical. | `testModelsShowTheIdFromTheLogsAndKeepTheCanonicalKey`. |
| B2-09 | `tokensLeft` rounds down (code), boundary is "more than 6 h" (docs), unrated, outlook eligibility, `newestTokenAt` and number rules documented; the documented JSON example is parsed by a test and compared with the emitted keys. | `testDocumentedExampleHasTheKeysOfTheEmittedReport`, `testTokenLagBoundaryIsExactlySixHours`. |
| B2-10 | Stale calibration says when newer tokens exist; doctor lines show sample age for not-ready calibrations and `no current reading` when the window expired (`currentWindow` in JSON); empty outlook says "No rated model with calls". | `testStaleCalibrationNamesNewerTokensAndEmptyOutlookSaysWhy`, `testDoctorSeparatesCalibrationFromTheCurrentWindow`. |
| B2-11 | providers.md: unsupported tiers, Fast exceptions and Ultrafast not modelled, calls without a model, both windows must have room, Cursor scope on the earlier statement. The text output says the same in its footer and on the Left line. | text assertions in the tests above; docs checked by reading, not by a test. |
| B2-12 | `quotapilot --json budget` equals `budget --json`; with recording off (marker or `QUOTAPILOT_HISTORY=0`) the empty-history message says so. | `testExecutableBudgetCommandInIsolatedHome` (runs the built executable in an isolated home). |
| B2-13 | Executable test above; tests for rough, scaled, unrated, stale, disabled recording and extremes added. | `testRoughScaledAndUnratedWindowsReportTheirNotes` and the ones above. I did not run the new tests against the old code (the review asked to show them failing first). |

B2-07 numbers (release builds, this Mac, external disk, warm file cache, median of 5; `status --json` includes the 4 s Codex fetch, so its noise is about 300 ms and cannot resolve the block):

| history | direct `budget --json` (load + analyze) | `status --json` baseline (companion-0.10) | B2 cold | B2 cache hit |
|---|---:|---:|---:|---:|
| empty | 6 ms | 4469 ms | 4208 ms | 4162 ms |
| typical (copy of the local history, 3.2 MB, 19k lines) | 110 ms | 4227 ms | 4329 ms | 4457 ms |
| near ceiling (synthetic, real file x8, 25.3 MB) | 824 ms | 4515 ms | 5045 ms | 4142 ms |

The direct figure is the cost the block adds; it exceeded the 100 ms threshold on typical and ceiling files, hence the cache. Not measured: Windows and Linux, cold disk cache, CPU or memory peaks. Cost is dominated by decoding the whole history file before the date filter (a tail-only reader was not attempted: the file is not guaranteed to be in time order after compaction).

Flaky `test_ctrl_c_cleans_up_and_stops_the_script`: cause found and reproduced. A command started in the background (`cmd &` in a non-interactive shell, which is how the long check runs were started) has SIGINT ignored, an ignored signal stays ignored in the install script, so the test's Ctrl-C never arrived and the script exited 0. It passed in a foreground shell (0 failures in 25 and 40 runs) and failed when the same unittest run was started in the background (old test: 1 failure; new test: OK). The test now restores the default SIGINT action in the child (`preexec_fn`). `install.sh` is untouched.

B3 notes: use `displayName` for model names; do not draw anything when `unavailable` is not null; the label for `notFromThisComputerPercent` is "Unexplained by local logs".

---

# Handoff: per-model budget, milestone B2 (CLI, status block, doctor, docs)

B2 state: done on branch `model-budget`, local commits only, not pushed. B1 approved earlier (sections below are B1 and its fix rounds). B3 (macOS card/Stats section, Windows/Linux tray section, 10 languages) not started.

Verification: full `scripts/check.sh` Swift part 734 tests, 1 skipped, 0 failures (13 new in `BudgetCommandTests`); Python 96 tests OK (1 skipped; the first run had one failure in `test_install_sh` ctrl-c timing, passed on three reruns, unrelated); release check, site (`npm test`) and collector (61 tests) passed; tray `ParserTests` 20 passed. `cli.log` of the real state folder: 3550 lines before and after. Run against a copy of the real history in TMPDIR (deleted after): both windows `ready` (228 and 103 samples), current split empty because Codex token buckets stopped 12/09 (B1-14), so 100% "not from this computer".

## What B2 added
- `Sources/UsageCore/BudgetReport.swift` (pure, tested): `BudgetCommand.run(args, files:, now:)`, `BudgetReport.text/jsonObject/statusBlock/calibrationStatuses`, `BudgetSchema.report = "quotapilot.budget/1"`. `ModelBudget.analyze(history:now:)` (windows with their calibration, budget and the newest token time); `ModelBudget.all` now calls it.
- CLI `quotapilot budget [--window 5h|weekly] [--json]` (listed in `help`; main.swift only forwards). Reads the recorded history (14 days + gap), no network, no write. Exit 0 also with no readings, 2 for bad arguments. CLI text is English only (the existing CLI texts are English, except the few `l.text` error codes), so no new language keys.
- `status --json` -> `budget`: the same object as `budget --json` (own `schema`, additive). The Windows/Linux tray parses `status --json` with `JsonDocument` and `TryGetProperty`, so the extra key is ignored (checked in `StatusModel.cs`; a tray test `IgnoresTheBudgetBlockOfStatusJson` pins it). Cost per `status --json`: one history load and `analyze` (about 0.14 s at 100k buckets in the B1 timings).
- `quotapilot doctor`: one line per window (`Budget calibration (Codex 5h): ready · N samples · newest sample X old` or `not enough data · N of 8 clean samples, X of 5.0 points`); `doctor --json` -> `budgetCalibration` keyed by window id. Only `DoctorReport.complete` fills it (the app's Copy diagnostics gets it too).
- Docs: providers.md "Budget by model (Codex)", usage-history.md (weighting and the new fields, `quotapilot.budget/1`), features.md, features.zh-TW.md, the four READMEs (one command row each), CHANGELOG (Unreleased, first bullet).

## Decisions
- Not enough data: percent, remaining credits and turns are `null`/empty (`converted: false`); `byModel` still lists tokens and credits (facts of the logs and the card), the text prints only the provider's used/remaining and the sample count needed.
- Notes are codes in JSON (`notes[]`) and sentences in the text; the codes are listed in usage-history.md. `staleReading` > 1 h, `staleCalibration` > 48 h, `tokenHistoryBehind` when recorded Codex tokens end 6 h or more before the reading (same limit as doctor).
- `budget` does not refresh the reading; `quotapilot record` / `status` does. The text says how old the reading is.
- Rate card text and date come from `BudgetRates` (single source).

## What B3 needs (UI)
Read `status --json` -> `budget` (tray: add a parser; macOS: call `BudgetReport`/`ModelBudget.analyze` directly). Per window in `windows[]`:
- Fields: `id`, `window` (`5h`|`weekly`), `usedPercent`, `remainingPercent`, `resetsAt`, `observedAt`, `readingAgeSeconds`, `converted`, `calibration.{state, samples, samplesNeeded, totalDeltaPercent, minTotalDeltaPercent, percentPer1000Credits, spread, rough, ageSeconds, calibratedAt}`, `byModel[].{model, percent, credits, calls, tokens, assumedRate, fast}`, `notFromThisComputerPercent`, `explainedPercent`, `remainingCredits`, `outlook[].{model, turnsLeft, tokensLeft, medianCreditsPerCall, assumedRate}`, `partialAccountWindow`, `scaledToUsed`, `notes[]`, `unratedTokens`. Top level: `rateCard.{source, readAt}`, `newestTokenAt`.
- Draw nothing numeric when `converted` is false; show the "not enough data (N of 8)" line instead.
- Strings to translate (10 languages): section title "Budget by model"; "Estimate"; "Used by model"; "Not from this computer"; "Left"; "about N more turns"; "about N tokens"; "Not enough data yet (N of 8 samples)"; "Rough (samples disagree)"; "Assumed rate (model not on the rate card)"; "Fast tier counted 2x"; "Part of this window was under another account"; "Reading is X old"; "Token history stops X before the reading"; "Calibration X old, N samples"; "Rates: OpenAI rate card, read 2026-12-14, used as ratios"; the window names "5-hour" and "Weekly". Model names are shown as the canonical ids.
- Keep the label "estimate" visible wherever a converted number appears; never feed it into routing, the collapsed card or notifications.

---

# Earlier: milestone B1 (core)

State: B1 plus fix round 1 (B1-FIX) on branch `model-budget`, local commits only, not pushed. `scripts/check.sh` green after the fixes: 714 Swift tests (1 skipped, 0 failures), Python, release check, site and collector tests. B2 (CLI, `status --json`, doctor, docs) and B3 (UI) not started.

## What exists (UsageCore)
- `BudgetRates.swift`: rate table (13 models, credits per 1M input / cached / output, Standard), `sourceURL`, `readDate` (2026-12-14), `rate(for:)` with canonical-id lookup and family fallback (`astra|sol|terra|luna|codex`, newest known, `assumed`), `credits(for:model:serviceTier:)`, `isFast` (fast/priority = 2x), `normalizedTier`. Cache writes count 0 (the page says Codex does not charge them).
- `UsageAttribution`: `AttributionOptions.rateCardWeighting` (default on, Codex only) and `apiPriceWeighting` (default on, other agents, via `ModelPrices`). Decided per interval: any unrated/unpriced bucket sends the whole interval back to `weights`. `QuotaInterval` gains `weighting` (`.rateCard/.apiPrice/.tokens`), `credits`, `assumedRate`, `fastTier`, `account`.
- Recorder: `HistoryRecord.tier` (optional; omitted for standard/default/unknown). `AgentTokenEvent.serviceTier` (raw, lowercase) is tracked per file next to the model (`turn_context` and `thread_settings_applied` lines, forward and backward reads). Bucket key and compaction merge key include the tier.
- `ModelBudget.swift`: `BudgetCalibration.calibrate(intervals:now:)` (14 days, >= 8 clean intervals, >= 5 pp total, percent per 1,000 credits = sum delta / sum credits, spread = MAD of per-interval ratios, `rough` when MAD > 0.5 x median, per account + window id, flags assumed/fast intervals), `ModelBudget.compute(window:calibration:tokens:now:)` and `ModelBudget.all(history:now:)`. All results are Codable.

## Decisions to review
- Clean interval = rateCard weighting, credits > 0, not coarse, nothing unattributed, reset not estimated. Reset intervals with a known reset time count.
- Model shares in the current window are scaled down (`scaledToUsed`) when they exceed the used percent (average rate too high for now).
- "Turns left" uses the median over usage buckets (one minute per session) of credits / calls, not per call; tokens left = remaining credits x the model's tokens per credit over 14 days.
- Window length decides 5h (300 min) vs weekly (10,080); other windows are ignored. Only `codex:primary` / `codex:secondary` are shown by `all`.
- Standard tier is not stored (absent = standard). Unknown tiers other than fast/priority count 1x.
- Token buckets carry no account id, so the current-window split uses all local Codex tokens regardless of account.
- Behaviour change: `quotapilot history` attribution of Codex windows is now credit-weighted wherever models are known (intervals without models keep the old weights).
- Plan's "table older than 60 days" warning test is not done (B4/release check).

## Fix round 2 (docs/RECHECK-2026-12-14-budget-B1.md and its ruling)
Seven new tests in `ModelBudgetFixTests.swift` (full `check.sh`: 721 Swift tests, 1 skipped, 0 failures).

- NEW-01 (backward context search): every read is cut to what is left of the 8 MiB allowance and counted right after the read (a read that finds no newline used to skip the counter). A partial line is kept only up to `maxLineBytes` (8 MiB); a longer line is skipped to the previous newline (its own events are lost, the lines on both sides are kept) and a file whose skipping alone passes `maxSkipBytes` (64 MiB) is given up. Tests: a 24 MiB newline-free record in front of unresolved calls (bytes read stay within allowance + one chunk; before the fix the whole record was read), a 20 MiB record inside the window (calls on both sides kept), a 70 MiB single-line file (given up). I did not run the new tests against the old code; the 24 MiB case is the one the review described.
- Scan-health privacy: `SourceReport` has no paths any more, only `provider`, `state`, `files`, `unreadableFiles`, `detail` (domain and code) and two flags, `linked` (the folder is a link elsewhere) and `external` (the target is under /Volumes). Same for the app log fields, the status files and doctor text/JSON. Test scans a folder behind a link with distinctive names and asserts none of them appears in the log, status files, doctor text or doctor JSON.
- B1-06 residual: when the rate times the credits of any model, or their total, is not finite (`greatestFiniteMagnitude`, 1e307 tokens), the calibration is not used for the split (no percent per model, no remaining credits) instead of letting infinity times zero produce NaN; infinite credits of one model count as unrated. Results stay JSON-encodable (tested).
- B1-10: `BudgetRateCache` (canonical id and rate once per model string) is used in `ModelBudget.compute` (both loops) and in the attribution of Codex intervals. Release-build timing (`swift test -c release -Xswiftc -enable-testing`, a throwaway benchmark, 4 models, 50 sessions, 2,000 quota samples, this Mac):

| buckets | `compute` | `all` (attribute + calibrate + compute) | lookups without cache | with cache |
|---:|---:|---:|---:|---:|
| 10,000 | 0.004 s | 0.018 s | 0.064 s | 0.002 s |
| 50,000 | 0.016 s | 0.069 s | 0.314 s | 0.007 s |
| 100,000 | 0.032 s | 0.137 s | 0.626 s | 0.014 s |

  Time grows linearly with the bucket count (x5 and x10 buckets give x4 and x8 for `compute`, x3.8 and x7.6 for `all`). Allocations were not measured. The benchmark file was removed after the run.
- B1-14 item 1: a first scan by a program that finds an empty folder logs `agent.scan.empty` when the history already booked tokens for that source (so logs existed that this program cannot see); with nothing booked yet it stays silent (new install). Item 2: `agent-scan-app.json` and `agent-scan-cli.json` are separate; doctor prints each, JSON `logScan` is keyed by program. The older shared `agent-scan.json` is deleted at the first write of either program.
- B1-14 item 3 (recovery) is deferred by ruling: it needs the owner's one-time Privacy & Security grant after the 0.10.0 install. Check afterwards with `quotapilot doctor`: the `codexTokenRecording` line should show the newest recorded token catching up with the newest Codex log file, and the app's `Log scan` block should say `ok`.

## What B2 needs
- `quotapilot budget [--window 5h|weekly] [--json]` printing from `ModelBudget.all(history:now:)` (load with `UsageHistoryStore.load`); text must say estimate, sample count (`calibration.intervals`), spread, calibration age (`calibratedAt`), `weighting` source and rate-card date/URL; "not enough data yet" when `state == .notEnoughData` (no conversion fields are set then).
- `status --json` `budget` block (version it) and a doctor line. Docs: providers.md, usage-history.md (new `tier` field, interval weighting), features, README, CHANGELOG.
- Nothing here touches routing or the network.

## Fix round 1 (review docs/REVIEW-2026-12-14-budget-B1.md)
Tests for every finding are in `Tests/UsageCoreTests/ModelBudgetFixTests.swift` (22 tests); `ModelBudgetTests.swift` and `UsageHistoryTests.swift` were adjusted to the new fields.

- B1-01: `history --weights tokens` uses `AttributionOptions.rawTokens` (rate card and API price off): raw split, JSON reports it (`coverage.weightings`).
- B1-02: `AttributionPiece.weight` is always the legacy token weight; `unitWeight` is the interval's own unit. Rows, JSON, CSV carry `weight` (legacy), `credits`, `apiCostUSD` (six decimals) and `weighting` (`rateCard|apiPrice|tokens|mixed`); intervals export `weighting`, `credits`, `unitWeight`. Units are never added to each other.
- B1-03: calibration groups by (account, window id, window kind), drops unsupported durations; `compute` uses a calibration only if kind, id and account match.
- B1-04/05/09/11: split bounded by the reading time; buckets before `accountSince` (start of the current account's run of samples) are left out and `partialAccountWindow` is set; expired windows give nil; future samples, intervals and buckets are ignored; `all` only shows `codex:primary` and `codex:secondary`; `readingAgeSeconds` is exposed.
- B1-06: invalid used percent or rate is rejected, turns are range-checked before `Int`.
- B1-07: call-weighted median of per-bucket credits per call (still an approximation of a per-call median).
- B1-08: backward scan keeps searching up to 8 MB further back for the Codex tier and model of in-window events.
- B1-10: in-place accumulation, family rates computed once, `all` only loads the lookback.
- B1-12: 13-row independent rate fixture; real-history numbers below.
- B1-13: `AttributionOptions.includeFlatIntervals`; calibration works on spans (flat intervals up to a growth tick); a span is dropped when any of its intervals is unrated, coarse, unexplained or after a hole in the samples; spans do not cross resets or account changes.
- B1-14: see below. B1-15: `AppLog.shared` logs to a throwaway folder under XCTest (`AppLog.processDirectory`); `cli.log` stayed at 3544 lines over a full check run.

### Real-history calibration (copy in TMPDIR, deleted), old method vs spans with flat intervals
| window | old (growth-only) | new (spans) |
|---|---|---|
| 5h | 246 intervals, delta 1136, credits 2055, 553 pp per 1,000 credits, MAD 127, not rough | 215 spans, delta 738, credits 1472, 501 pp per 1,000 credits, MAD 115, not rough |
| weekly | 107 intervals, delta 180, credits 1905, 94.5 pp, MAD 25 | 76 spans, delta 107, credits 1299, 82.4 pp, MAD 13.7, not rough |
Both read at different moments (the live readings moved between runs); newest clean sample several days old because Codex token buckets stopped (B1-14), so the current-window split is empty ("not from this computer" = 100%).

### B1-14: Codex token buckets stopped being recorded
- Verified read-only: the scanner code works. From a test process, `defaultSources` follows a symlinked `~/.codex/sessions` on an external disk and finds the 1,520 token events of the last week; a second scan finds none (incremental reads fine). Recorder, dedupe and watermark logic show no fault (Claude buckets keep arriving; the Codex watermark simply stopped moving).
- An ad-hoc signed build is a new program to macOS at every reinstall, so a privacy grant (Removable Volumes, Files and Folders or Full Disk Access) for logs on an external volume does not survive it. B4-FIX does not change the signing: `scripts/build.sh` is back to a plain ad-hoc signature, and docs/providers.md says the grant must be given again after each reinstall of an ad-hoc build (Developer ID builds keep it).
- Still a hypothesis: the privacy database cannot be read from here, so that the app process is refused on the external volume is inferred from the timing and the helper's refusal, not observed.
- Fixed in our code: (1) `AgentLogScanner.lastSourceReports` tells `ok`, `empty`, `missing`, `denied`, `unreadable` per source; (2) `AgentScanHealth.record` (app after each scan, CLI after its scan) writes `agent-scan-<app|cli>.json` (round 2: one file per program, no paths) and one `agent.scan.problem` / `agent.scan.empty` / `agent.scan.recovered` line to the app log when the state changes; (3) `quotapilot doctor` prints the last scan state per source and warns when the newest recorded Codex token is more than 6 h older than the newest Codex log file (also in `doctor --json`: `logScan`, `codexTokenRecording`); (4) `scripts/build.sh` ad-hoc builds now use a fixed identifier and an identifier-only designated requirement (checked with `codesign -dr` and `--verify --deep --strict` on a copy; whether TCC then keeps the grant across reinstalls is not tested).
- After the next ad-hoc install, grant access once and again after each reinstall (System Settings, Privacy & Security, Files and Folders / Removable Volumes or Full Disk Access, QuotaPilot). Missed tokens can be re-booked by the recorder's 7-day bootstrap only if the state watermark is reset; not done here (real state files untouched).

## What B2 needs (unchanged, plus)
- `budget` must show `weighting` source, `partialAccountWindow`, `readingAgeSeconds` and say when the calibration is older than the newest recorded token.
- `status --json` budget block: version it; the history JSON additions above are additive.
