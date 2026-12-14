# QuotaPilot 0.10.0 — Final Astra re-verification

Reviewed `4bc6d36..98dec3c` on `model-budget`, restricted to the final orchestrator ruling. Inspected 533 tracked files. Static review only, with no builds or tests executed.

Paths abbreviate `Sources/UsageCore/` as `Core/`, `Sources/QuotaPilotCLI/` as `CLI/`, and `Sources/UsageWidget/` as `Widget/`.

## Required fixes

| ID | Status | Evidence and remaining action |
|---|---|---|
| R2-4 | **FIXED** | `Core/HistoryIO.swift:94–102,119–127`, `Core/BudgetReport.swift:468`. The entire directory cleanup loop is gated by `legacyDirectory`. Cache locking cannot reach recursive removal. |
| R2-3 | **PARTIAL** | `Core/UsageHistory.swift:484–488,588–594,605–613`. The requested equal-time regression passes by inspection. An older, delayed observation can still overwrite the newest held confirmation. See NEW-04. |
| NEW-03 / QP-A-6 | **FIXED** | `scripts/check-release.py:33–38,46–50`, `scripts/privacy_patterns.py:23–46,58–71`. Independent tracked-content grep found no actual owner, login, machine, disk or workspace identifiers. The checker and its tests have no self-exemption. |
| QP-A-4 | **PARTIAL** | `Core/ModelAccounting.swift:98–116`, `Core/CompanionMood.swift:74–109`, `CLI/main.swift:533,551–552,592–597`. Model and window-name allowlists work. However, status JSON still emits raw `planType`, and `PlanCatalog.swift:10–15` falls back to formatting arbitrary provider text. Private plan identifiers can escape. Restrict both plan fields to recognized catalog entries, otherwise return null. |
| NEW-02 | **PARTIAL** | `Core/CompanionMood.swift:74–87`, `Core/UsageHistory.swift:553–556`. Salted IDs distinguish ordinary unknown windows. Without an existing history salt, the random fallback changes between CLI processes, breaking tray alert continuity. See NEW-05. |
| NEW-01 / R2-1 | **FIXED** | `Core/BudgetReport.swift:419–434,502–506`. Both sides use effective exhaustion, missing live budget windows reject cache hits, and stripped results cannot be stored. |
| R2-2 | **PARTIAL** | `Core/BudgetPanel.swift:187–206`, `Widget/main.swift:989–992,2161–2173`. Displayed-block comparisons correctly invalidate. However, refresh can immediately restore a vanished window from cache or history. See NEW-06. |
| QP-A-21 | **FIXED** | `Sources/UsageTransport/Client.swift:137–140,161–163`. Both platform paths return explicit overrides before directory discovery. |
| R2-6 | **FIXED** | `Tests/UsageCoreTests/EndToEndBudgetTests.swift:130–139`. The new cycle is recorded, its window is required with `XCTUnwrap`, and exhaustion and usage are asserted explicitly. |

## New defects

### NEW-04 — HIGH · Confirmed — Delayed observation erases account evidence

`Core/UsageHistory.swift:484–488,588–594,605–610`, `Core/CodexAccountTimeline.swift:30–36`.

A concrete sequence within the 600-second heartbeat:

1. A primary is persisted at `t=100`.
2. Unchanged A primary at `t=300` becomes the held confirmation.
3. A delayed unchanged A primary at `t=200` arrives in another recording call. The provider-wide clock correctly ignores it, but the held confirmation is overwritten with `t=200`.
4. B secondary arrives at `t=300`. The recorder flushes A at `t=200`, leaving B alone at the disputed timestamp.

The timeline incorrectly selects B as unambiguous.

**Smallest fix:** update the held confirmation only for a reading matching the current provider-wide account and newest confirmation timestamp. Add the delayed-observation regression.

### NEW-05 — MEDIUM · Confirmed — Opaque IDs change between tray polls

`Core/CompanionMood.swift:78–87`, `Core/UsageHistory.swift:134–137,553–556`, `desktop/QuotaPilotTray/Core/QuotaAlerts.cs:86–93,177–179`.

On a fresh installation with history disabled and no Codex account supplying a salt, successive CLI processes generate different IDs for the same unknown window. Pace history fragments and threshold alerts can repeat.

**Smallest fix:** provision a persistent installation salt independently of history recording. Test stability across separate process-equivalent initializations.

### NEW-06 — MEDIUM · Confirmed — Invalidated window immediately reappears

`Core/BudgetPanel.swift:197–205`, `Core/BudgetReport.swift:425–434,440–447`, `Widget/main.swift:989–992,2168–2172`.

When a displayed secondary window disappears, the widget invalidates and recomputes. Cache agreement examines only current readings, so the previous two-window block remains eligible. Cold reconciliation also retains unmatched historical windows. The widget republishes the vanished projection and can repeat this cycle every poll.

**Smallest fix:** filter the widget’s refreshed block against the authoritative current window set before publication, including missing reset timestamps. Add a regression covering invalidation through refresh.

## Verdict — FAIL

**Hold 0.10.0.** Account-boundary ambiguity remains reproducible under delayed recording calls. Under the final ruling, the remaining HIGH goes to the maintainer for the shipping decision.

---

## Orchestrator ruling (2026-12-15)

R2-4, NEW-03/QP-A-6, NEW-01/R2-1, QP-A-21 and R2-6 are FIXED. Remaining: NEW-04 (HIGH, narrow: an out-of-order observation inside the heartbeat at an account switch), NEW-05, NEW-06, and the QP-A-4 plan-type fields (MEDIUM). Release stays held. The shipping decision goes to the maintainer; the recommended path is one small fix round limited to these four items, each with its own regression test, then a recheck of those four only. That round is started now because it is local and reversible.
