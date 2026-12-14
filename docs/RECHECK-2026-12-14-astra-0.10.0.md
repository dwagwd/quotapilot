# QuotaPilot 0.10.0 — Astra re-verification

**Verdict: FAIL — hold the release.**

Reviewed `04bcdeb..9937323` against all 24 findings and the orchestrator’s ruling, with regression checks against `v0.9.22`. No repository files were modified.

| Result | Count |
|---|---:|
| FIXED | 10 |
| PARTIAL | 13 |
| NOT FIXED | 1 |
| **Total** | **24** |

The account timeline is a substantial improvement. However, the production recording path still loses `limitReached`, account attribution has unresolved boundary cases, and the release inventory still includes personal workstation diagnostics. I also found a new HIGH data-loss risk in cache locking.

## Release blockers

### 1. Reached quotas still produce conversions — QP-A-5

**HIGH · Confirmed**

`Usage.swift:47` correctly derives `WindowItem.limitReached`. However, `UsageHistory.swift:381–385` constructs `HistoryQuotaObservation` without passing that flag. Its initializer defaults to `false`.

Both production callers use this adapter:

- `Sources/QuotaPilotCLI/main.swift:315–324`
- `Sources/UsageWidget/main.swift:977–984`

Consequently, an 80%-used, exhausted quota can still be recorded as available.

The cache does not rescue this situation. `BudgetReport.swift:415–423` rejects a cached block disagreeing with the live flag, but `:464–469` recomputes from the incorrect history and returns the result without reconciling it against the live reading.

There are two additional defects:

- `UsageWidget/main.swift:982–984,2144–2148` still initiates the account-change calculation **before** enqueueing the new quota observation. Moving both operations to a serial queue preserves the incorrect ordering.
- `ModelBudget.swift:305–308` produces zero credits for a correctly stamped reached window, but `BudgetReport.swift:288–296` can still emit `converted: true`.

The regression tests construct observations with the flag explicitly or seed reached history directly (`AccountIsolationTests.swift:231–287`). They bypass the defective production adapter.

### 2. Account ownership can still be assigned incorrectly — QP-A-1

**HIGH · Confirmed implementation gaps**

The shared timeline is wired into the budget engine. Two remaining cases undermine its guarantee.

**Unconfirmed activity is stamped as confirmed.** The macOS scanner passes the last successful live account into an independent token-recording operation (`UsageWidget/main.swift:1372,1383–1387`). The recorder assigns that account whenever the event follows the beginning of the remembered account run (`UsageHistory.swift:605–607`). It does not require confirmation after the event.

If the user switches from A to B between quota polls, B’s newly scanned activity can receive A’s stamp. `CodexAccountTimeline.swift:59–62` subsequently trusts that stamp without checking later contradictory evidence.

**Ambiguous boundary samples are not consistently rejected.** `CodexAccountTimeline.swift:45–51` picks one preceding sample and returns upon encountering the first confirming sample at or after the bucket end. Conflicting accounts sharing either boundary timestamp can be missed.

The recorder can also suppress a provider-wide account transition when a returning account’s individual window is unchanged within the heartbeat interval (`UsageHistory.swift:570–580`).

### 3. New HIGH regression — cache lock can delete a directory

**HIGH · Confirmed by inspection · New versus v0.9.22**

`BudgetReport.swift:351,434` introduces a new cache lock using `HistoryLock.with`.

`HistoryIO.swift:73–76,84–93` treats an existing directory at the lock pathname as a legacy lock and calls recursive `removeItem`. On non-Windows platforms it allows immediate removal.

The new budget cache has no historical lock-directory migration requirement. A directory containing unrelated files at `budget-status-cache.lock` can therefore be deleted during ordinary cache publication.

Use a lock acquisition path that rejects unexpected directories and never performs legacy cleanup for this new lock.

I found no additional confirmed new CRITICAL regression.

## Account timeline audit

The following traces establish that the shared gate is actually reached by the requested consumers.

| Consumer or calculation | Evidence | Assessment |
|---|---|---|
| Calibration | `ModelBudget.swift:392–401`, `UsageAttribution.swift:278–281` | Gated per bucket |
| Current-window split | `ModelBudget.swift:402,414–418,262–281` | Uses owned buckets |
| Outlook | `ModelBudget.swift:309–330,418` | Uses owned buckets |
| `newestTokenAt` | `ModelBudget.swift:402,420` | Uses owned buckets |
| Standalone CLI budget | `BudgetReport.swift:649–654` | Latest account selected before window filtering |
| Status and cache | `BudgetReport.swift:453–469` | Salted live-account key and scoped analysis |
| Doctor calibration | `BudgetReport.swift:613–618`, `Doctor.swift:147` | Latest-account analysis |
| macOS | `BudgetPanel.swift:145–148`, `UsageWidget/main.swift:2153–2163` | Shared live block, incorrect recording order |
| Tray | `Core/Budget.cs:62–103`, `TrayController.cs:354–360` | Consumes scoped status block |

**Conclusion:** The common calculation path is implemented. Its ownership inputs and live availability guarantees remain incomplete. The issue affects every downstream consumer that relies on those inputs.

## Finding-by-finding disposition

Paths below use `Core/` for `Sources/UsageCore/`, `Widget/` for `Sources/UsageWidget/`, `Transport/` for `Sources/UsageTransport/`, `CLI/` for `Sources/QuotaPilotCLI/`, and `Tray/` for `desktop/QuotaPilotTray/`.

### HIGH

| Finding | Result | Evidence and assessment |
|---|---|---|
| QP-A-1 | **PARTIAL** | `Core/CodexAccountTimeline.swift:42–67`, `Core/ModelBudget.swift:392–420`, `Core/UsageHistory.swift:570–580,605–607`. All four calculations use the gate. Stale stamps, ambiguous boundaries and suppressed account transitions remain. |
| QP-A-2 | **PARTIAL** | `Core/CodexAccountTimeline.swift:30–36`, `Core/BudgetReport.swift:487–488,613–618,649–654`. Global selection and historical labeling are implemented. Per-window deduplication can still suppress the newest provider-wide account transition, leaving standalone budget and doctor on the wrong recorded account. |
| QP-A-3 | **FIXED** | `Transport/Client.swift:355–357,410–420,442–447`, `Core/UsageHistory.swift:69–70`. Blank identities are removed before hashing, valid fallback identities are used, and identity-less responses are held or rejected. |
| QP-A-4 | **PARTIAL** | `Core/ModelAccounting.swift:89–108`, `Core/ModelBudget.swift:270–281,315–316`, `Core/BudgetRates.swift:101–103`. Budget normalization is present. Arbitrary alphabetic suffixes remain accepted, raw model strings are persisted at `Core/UsageHistory.swift:608–610`, and `Core/CompanionMood.swift:66–71` permits arbitrary well-shaped provider IDs. `CLI/main.swift:533,551–552` still emits raw fields. |
| QP-A-5 | **NOT FIXED** | `Core/UsageHistory.swift:381–385`, `Core/BudgetReport.swift:415–423,464–469`, `Widget/main.swift:982–984,2144–2148`. The production adapter loses the flag, recomputation can restore positive estimates, and macOS scheduling is still reversed. |
| QP-A-6 | **PARTIAL** | `scripts/release_files.py:18–35,37–45`, `scripts/check-release.py:24–41`, `docs/REVIEW-2026-12-14-budget-B1.md:246`. Tracked-file filtering and prompt exclusion work in this checkout. Personal workstation diagnostics remain exported. Git enumeration failure also enables unrestricted allowlisted filesystem discovery. |
| QP-A-7 | **FIXED** | `scripts/build.sh:57–61`. Ordinary ad-hoc signing restored. The identifier-only requirement is gone. |
| QP-A-8 | **PARTIAL** | `Core/Portable.swift:27–35,45–48,67`, `Tests/UsageCoreTests/ModelBudgetFixTests.swift:433–444`, `BudgetCommandTests.swift:717,773–798`. Portable replacement and POSIX guards are implemented. The executable fixture is excluded on Windows, and private Windows access depends on inherited directory permissions. |

### MEDIUM

| Finding | Result | Evidence and assessment |
|---|---|---|
| QP-A-9 | **PARTIAL** | `Core/CompanionShare.swift:142–167`, `Core/Portable.swift:45–68`, `Widget/CompanionShareWindow.swift:139`, `Tray/Core/PrivateFile.cs:14–21`, `Tray/UI/ShareWindow.cs:94–101`. Local POSIX writes improved substantially. Stream-only tray destinations still truncate in place, Windows permissions are inherited, and the CLI overwrite check remains separate from publication. |
| QP-A-10 | **PARTIAL** | `Core/BudgetReport.swift:377–397,434–438`. POSIX bounded descriptor reads and serialized publication are implemented. Windows still checks a pathname before reopening it. The new lock also introduces the directory-deletion regression described above. |
| QP-A-11 | **FIXED** | `Core/AgentScanHealth.swift:30–48,64–68`, `Transport/Doctor.swift:302–308`, `Widget/main.swift:1354–1356`. Schema/component validation, defensive dictionary construction, ordinary-file cleanup checks and background persistence address the original defects. |
| QP-A-12 | **PARTIAL** | `Core/CompanionArt.swift:451–466`, `Tray/Core/CompanionMood.cs:290–311`. Resets now carry account identity. However, `Core/CompanionMood.swift:101–106` and `Tray/Core/CompanionMood.cs:170–178` still match celebrations against the broader window set without checking freshness and exactness of the matched window. Tray failure branches also omit reset reconciliation (`TrayController.cs:369–383`). |
| QP-A-13 | **FIXED** | `Tray/UI/PilotWindow.cs:83–93`, `desktop/QuotaPilotTray.Tests/CompanionRenderTests.cs:140`. Drag status and position are captured before releasing pointer capture. |
| QP-A-14 | **FIXED** | `Tray/UI/CompanionController.cs:29–48,133–137`, `Tray/Core/CompanionMood.cs:198–201`, `Core/CompanionArt.swift:436–439`. Fractional clock and inclusive deadline selection address the missed-expiry defect. |
| QP-A-15 | **FIXED** | `Tray/TrayController.cs:235–238,277–310,369–383,493–496`. Failed reads invalidate the budget, expiry rebuilds card content, language changes refresh the host, and disposal stops the timer and closes the window. Controller-level runtime coverage remains limited. |
| QP-A-16 | **PARTIAL** | `Core/BudgetReport.swift:143–171,356–359`, `Tray/Core/Budget.cs:62–113`, `Core/BudgetPanel.swift:64–67,98–113`. Shared calibration, account and percentage checks are present. Negative `tokensLeft` remains accepted, converted credits are not checked against the remaining percentage and rate, and direct panel construction does not independently enforce semantic validation. |
| QP-A-17 | **PARTIAL** | `Core/BudgetReport.swift:463–469,480–484`, `Core/ModelBudget.swift:392–410`. Matching partial results are cacheable and consistent across desktop consumers. Cold history still decodes records before applying the time filter (`Core/UsageHistory.swift:187–203`). No new near-ceiling benchmark establishes the requested cold-path improvement. |
| QP-A-18 | **PARTIAL** | `Core/AgentTokenLedger.swift:510–536,555–573,627–646`. Oversized-tail retention and repeated idle rereads are addressed. The initial backward probe reads bytes without adding them to `lastScanBytes`, so the requested complete accounting is missing. |
| QP-A-19 | **PARTIAL** | `Core/AgentScanHealth.swift:86–87,109–131`, `Transport/Doctor.swift:33–52,142–147`. Bounded maximum, recovery and platform guidance are implemented. Doctor checks log scanning but ignores the separate recording-disable marker and environment setting defined at `Core/UsageHistory.swift:134–137`. |
| QP-A-20 | **FIXED** | `Core/AgentModels.swift:35–50,60–67`, `Core/AgentTokenLedger.swift:717–725`. Settings events now update model and tier together. |
| QP-A-21 | **PARTIAL** | `Tests/UsageCoreTests/BudgetCommandTests.swift:482–503,761–762,799,817`, `Core/AgentLocator.swift:245–255`. Fixture directories are created, but individual tests override the controlled home and Codex directory with potentially missing paths. Discovery still examines every candidate. The assertion checks reported text, not actual filesystem access. |

### LOW

| Finding | Result | Evidence and assessment |
|---|---|---|
| QP-A-22 | **FIXED** | `Tray/UI/PilotSystem.cs:15–27,45–48,60–65`. Failed style reads are distinguished from valid zero values, and foreground restoration is conditional on Pilot ownership. Native Windows execution remains unverified. |
| QP-A-23 | **FIXED** | `Core/HistoryCommand.swift:347–355`. Both raw-token and weighted attribution explanations are present. This satisfies the orchestrator’s reduced scope. |
| QP-A-24 | **FIXED** | `scripts/rate_age.py:5,14–25`, `scripts/check-release.py:30–35`, `README.md:121`. Age warning, Pilot documentation and whitespace cleanup are implemented. The version bump is correctly deferred under the ruling. |

## Tracked-file privacy verification

I checked the Git inventory and searched tracked contents for personal home paths, external-volume paths, Windows profiles, workstation names, local hostname patterns and review prompts.

| Check | Result |
|---|---|
| Tracked inventory | 526 files |
| Tracked `*.prompt.txt` | None |
| Confirmed real absolute personal paths | None identified |
| Confirmed literal personal network hostnames | None identified |
| Personal workstation diagnostics | **Still present** |
| Release inventory | 521 files |

The search distinguished synthetic test fixtures and documented placeholders from actual workstation information.

`docs/REVIEW-2026-12-14-budget-B1.md:246` still identifies an individual’s workstation, incident timestamps and external storage configuration. I independently confirmed that `public_files()` selects this document and `docs/HANDOFF-model-budget.md`.

The release checker passes that content. Accordingly, I cannot sign off the broader release-privacy finding even though the targeted absolute-path and hostname search found no confirmed real literals.

## Verification results

| Check | Result |
|---|---|
| Reviewed HEAD | `9937323` |
| Fix diff | 63 files, 6,401 insertions, 278 deletions |
| `git diff --check 04bcdeb..HEAD` | **PASS** |
| `git diff --check v0.9.22..HEAD` | **PASS** |
| `scripts/check-release.py` | **PASS**, independently executed for 0.9.22 |
| Generated tray strings | **PASS**, independently executed |
| Swift suite | Builder-reported 813 tests, 1 skipped |
| Tray suite | Builder-reported 843 passed |
| Windows/Linux runtime | Unverified |
| Repository modifications | None |

The read-only environment prevented an independent clean build and full test rerun. I inspected the implementation and regression fixtures directly. The release checker currently certifies the existing 0.9.22 metadata, as expected before the version bump.

## Required second-round fixes

1. Propagate `limitReached` through the production observation adapter and reconcile live availability after both cache hits and recomputation.
2. Record the macOS quota before scheduling its budget computation. Immediately invalidate displayed projections on exhaustion or reset.
3. Resolve stale account stamping, equal-timestamp ambiguity and provider-wide transition deduplication.
4. Remove recursive directory cleanup from the new budget cache lock.
5. Finish public identifier sanitization and remove remaining workstation-specific review material from the public inventory.
6. Add end-to-end regression tests beginning with actual transport windows, including failed recording, warm caches, account switches and exhausted limits.

**Final verdict: FAIL.** The green builder suites provide useful confidence in the individual components, but the principal production integration guarantees still fail inspection. The release should remain on hold for fix round two.
---

## Orchestrator ruling (2026-12-14), fix round 2 of 2 (last)

Required (all six "Required second-round fixes" items) ACCEPTED, plus these PARTIAL remainders:
- QP-A-4: no raw model/provider/window strings in any output (CLI text/JSON incl. companion, status, cache, doctor, UI); suffixes limited to the known family list. Raw ids may stay in the local private history file (state dir, 0600), never echoed.
- QP-A-12: celebrations require a fresh, exact matching window; tray failure branches reconcile resets (Swift/C# shared fixtures).
- QP-A-16: negative tokensLeft rejected; converted credits consistent with remaining percent and rate (tolerance); panel construction goes through the same validator.
- QP-A-18: the backward probe counts its bytes.
- QP-A-19: doctor honours the recording-off marker and environment setting.
- QP-A-21: executable tests use only fixture paths (no override to a missing path); assert no reads outside fixtures where feasible.
- QP-A-6: remove workstation-specific material (owner names, machine names, disk/volume names, incident times) from every tracked doc, including the orchestrator's own review rulings and HANDOFF; release checker gains patterns for those.
ACCEPTED AS RISK (documented in HANDOFF, not fixed now): Windows private files rely on the per-user state directory's inherited ACL (QP-A-8/9/10 Windows parts); tray stream-only save destinations truncate in place (LOW); no new cold-path benchmark for QP-A-17 (cache covers the hot path; 824 ms worst case measured earlier).
After this round, a last Astra recheck. If it still finds an open HIGH, the release is held and re-planned with the maintainer informed.
