# B2 fix round 2 — FAIL

Reviewed `536a981..581b460` (HEAD), limited to the five required corrections and orchestrator ruling. Read-only.

**3 FIXED · 2 PARTIAL · 0 NOT FIXED**

## Required corrections

| # | Requirement | Verdict | Evidence |
|---|---|---|---|
| 1 | Resolve identity once, eliminate `live:none`, suppress rejected-account activity | **FIXED** | `BudgetReport.swift:245–257,265–276`. Single salt resolution, early unavailable return, shared resolved identity for filtering and caching, rejected timestamps cleared. `BudgetCommandTests.swift:524–553` covers transient salt failure and rejection. |
| 2 | Cache permissions, structural validation, expiry and recording freshness | **PARTIAL** | `BudgetReport.swift:226–232` verifies 0600 before writing and publication. `:199,207–214` rejects expired windows and refreshes recording. Structural validation remains incomplete at `:192–205`. |
| 3 | Checked call-count accumulation | **FIXED** | `ModelBudget.swift:33–37,270,316`. Both accumulators use saturating addition. `BudgetCommandTests.swift:631–638` exercises `Int.max` accumulation and negative overflow. |
| 4 | Independent newer-token warning and qualified doctor documentation | **FIXED** | `BudgetReport.swift:24–25,88–95` separates the newer-token warning from calibration age, with a one-hour threshold. `docs/providers.md:114` qualifies diagnostic capability. `BudgetCommandTests.swift:640–646` covers recent calibration. |
| 5 | Real status integration coverage for all specified scenarios | **PARTIAL** | `BudgetCommandTests.swift:650–680` exercises executable status with unknown identity and recording disabled. Account switching, transient salt failure, corruption and cache writers remain component-level tests. Actual recording failure is untested. |

## Remaining acceptance gaps

### 2 — Structural cache validation

`Sources/UsageCore/BudgetReport.swift:192–205,207–214`

The validator accepts structurally incomplete reports that the serializer at `:164–174` would never produce.

Examples that still pass validation include:

- Missing `generatedAt`.
- Missing or incorrectly typed `newestTokenAt`.
- Empty `rateCard` or `calibration` dictionaries.
- `byModel: [{}]` or `outlook: [{}]`.

A cache hit returns these malformed fields unchanged. The corruption tests at `BudgetCommandTests.swift:555–583` cover several useful failures but omit these cases.

The permission, expiry and recording-refresh corrections independently pass.

### 5 — Executable integration coverage

| Required scenario | Coverage | Evidence |
|---|---|---|
| Populated account switch | Component only | `BudgetCommandTests.swift:622–629` |
| Recording failure | Missing | `:254,666–680` disables recording |
| Unknown identity | Executable | `:650–664` |
| Transient salt failure | Component only | `:524–546` |
| Cache corruption | Component only | `:555–583` |
| Concurrent cache writers | Component only | `:602–620` |

The two concurrent executable runs at `:666–680` both expect `noLiveAccount`. Consequently, both return through `BudgetReport.swift:249–251` before reaching cache access. They cannot exercise concurrent cache publication.

`docs/HANDOFF-model-budget.md:9` explicitly acknowledges the populated-account integration limitation.

## New HIGH / CRITICAL regressions

**None identified.** The previous NEW-01 HIGH account-isolation defect is fixed.

## Verification

- Independently inspected the six-file fix diff and relevant implementation and test paths.
- Orchestrator-reported `check.sh` result accepted — exit 0, 759 Swift tests, 1 skipped, 0 failures.
- No tests rerun or files modified.

## Verdict — FAIL

The previous HIGH blocker is resolved. However, structural cache validation and the explicitly required executable integration coverage remain incomplete.

Under the orchestrator’s final-round ruling, **B2 returns to planning. B3 acceptance remains blocked.**
---

## Orchestrator ruling (2026-12-14): B2 approved with a re-planned task

Two fix rounds are used, so no third attempt at the same approach. No CRITICAL/HIGH open.

- Item 2 (structural cache validation, MEDIUM): RE-PLANNED as task B2-R. Replace the hand-written field validator: the cache stores the report as the same Codable value the serializer produces and reads it back with a strict `JSONDecoder` decode into that type plus the expiry/identity checks; any decode failure is a miss. This removes the class of gaps instead of adding more field checks. Done first in B3, re-verified in the B4 Astra review.
- Item 5 (executable integration, LOW): ACCEPTED with risk. A populated-account executable run needs a real Codex login, which tests must not use; account switch, transient salt failure, corruption and concurrent writers stay covered at the `statusBlock` level. B2-R adds one executable test with a populated fake account if the existing fake codex app-server in the transport tests can supply an account id; otherwise the risk stands.
