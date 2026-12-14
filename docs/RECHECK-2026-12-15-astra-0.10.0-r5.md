# QuotaPilot 0.10.0 — Astra condition recheck

**Verdict: CONDITIONAL PASS**

Reviewed `714f101..875ef36` on `model-budget`. Static inspection only. No builds or tests executed.

Paths abbreviate `Sources/UsageCore/` as `Core/` and `Tests/UsageCoreTests/` as `Tests/`.

| ID | Status | Evidence |
|---|---|---|
| NEW-07 | **FIXED** | `Core/InstallSalt.swift:38–50`, `Core/HistoryIO.swift:86–127`, `Core/Portable.swift:45–69`. Dedicated lock, re-read under lock, atomic publication and repair. Directory cleanup disabled. Bounded acquisition with random process fallback. Regression coverage in `Tests/FinalRoundTests.swift:70–130`. |
| NEW-08 | **FIXED** | `Core/BudgetPanel.swift:222`, `Tests/SecondRoundAccountTests.swift:182–195`. Reset-less windows no longer trigger repeated invalidation. A newly available reset still triggers refresh. |
| NEW-09 | **FIXED** | `Core/InstallSalt.swift:20–25`, `Core/CompanionMood.swift:82`, `Tests/ModelPrivacyTests.swift:6–7,67`, `Tests/FinalRoundTests.swift:58–63,174–182`. Explicit injection bypasses XCTest detection and lazy initialization of the real installation salt. |

## New defects

### NEW-10 — LOW · Confirmed · Regression test can hang indefinitely

`Tests/FinalRoundTests.swift:94–100`, `Core/InstallSalt.swift:44–50`.

If lock acquisition fails, `beforePublish` never executes. Consequently, `paused.wait()` blocks indefinitely. The subsequent 20-second timeout cannot protect against this failure.

**Fix:** Bound both semaphore waits, fail explicitly on timeout, and guarantee release of the publisher during cleanup.

### NEW-11 — LOW · Suspected · Shared mutable test injection

`Core/InstallSalt.swift:21–25`, `Tests/FinalRoundTests.swift:60–63`.

The unsynchronized process-wide override permits overlapping in-process tests to clear another test's injected salt, potentially restoring real-file access.

**Fix:** Use scoped injection or synchronize override lifetime with reference counting. Add an overlapping-isolation regression.

## Lock and publication assessment

- **Directory removal:** No lock-directory deletion path with `legacyDirectory: false`.
- **Production deadlock:** None identified in the normal initialization path. Lock acquisition is bounded.
- **Atomic publication:** Correct temporary-file replacement on POSIX and Windows. POSIX permissions are explicitly enforced.
- **Fallback:** Lock failure re-reads before returning a random value. Publication failure also returns the generated value, cached by `processSalt`. Cross-process agreement is consequently unavailable during persistent storage failures, consistent with the documented fallback.

## Privacy

**PASS.** No actual owner, machine, disk or workspace identifiers were introduced in the tracked diff.

## Release recommendation

All three original conditions are fixed. Resolve NEW-10 and establish safe isolation under overlapping tests for NEW-11 before unconditional sign-off. No new MEDIUM, HIGH or CRITICAL defect identified within scope.

---

## Orchestrator ruling (2026-12-15) — APPROVED

NEW-07, NEW-08 and NEW-09 are FIXED; no open CRITICAL, HIGH or MEDIUM within scope. Local verification after 875ef36: `scripts/check.sh` exit 0 (Swift 842 tests, 1 skipped, 0 failures), tray 851 passed.

- NEW-10 (LOW, test-only hang if the lock cannot be taken): DEFERRED; follow-up after release, risk limited to a stuck test run.
- NEW-11 (LOW, suspected, overlapping in-process tests): DEFERRED; XCTest runs these suites serially, risk limited to tests.

0.10.0 is approved for release once the history is squashed, the release-commit scan is clean, and GitHub CI is green.
