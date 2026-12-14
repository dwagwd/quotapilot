# B2 fix round 1 — FAIL

Reviewed `0e60845..4549f34` (HEAD), including all 14 changed files, relevant dependencies and the orchestrator ruling. Read-only. No files modified.

**8 FIXED · 5 PARTIAL · 0 NOT FIXED**

One new HIGH-severity account-isolation failure path remains in the cache implementation. The ordinary account-switch fix is correct, but the cache introduces a separate way to bypass it.

## Findings re-verification

| Finding | Severity | Verdict | Evidence |
|---|---|---|---|
| B2-01 | HIGH | **PARTIAL** | `Sources/QuotaPilotCLI/main.swift:305,318,545–546`, `Sources/UsageCore/UsageHistory.swift:64–66,547`, `BudgetReport.swift:209–235`. Correct salted identity matching and window filtering. However, the cache can associate a matched report with the unknown-account key. Global `newestTokenAt` also survives account rejection. |
| B2-02 | MEDIUM | **FIXED** | `BudgetReport.swift:285–297`, `docs/providers.md:96,110`, `docs/usage-history.md:177`, `BudgetCommandTests.swift:277–291`. Honest residual label, compatible JSON key, mixed-device limitation and inflated-rate regression fixture. |
| B2-03 | MEDIUM | **FIXED** | `BudgetReport.swift:39–55,134–143,245–253,290–304`, `BudgetCommandTests.swift:293–309`. Adaptive credit formatting and six-significant-digit JSON precision preserve small positive amounts. |
| B2-04 | MEDIUM | **FIXED** | `ModelBudget.swift:197–201,301–321`, `BudgetReport.swift:77–79,142–143,303–305`, `BudgetCommandTests.swift:328–336`. Fast provenance now follows outlook samples independently of calibration and current-window shares. |
| B2-05 | MEDIUM | **FIXED** | `HistoryCommand.swift:289–295,397–406`, `docs/usage-history.md:116,120,134`, `CHANGELOG.md:5`, `BudgetCommandTests.swift:422–435`. Both CSV prefixes match `f446f83`. New fields are appended, including on unattributed export rows. |
| B2-06 | MEDIUM | **PARTIAL** | `BudgetReport.swift:33–55,125–175`, `ModelBudget.swift:264,310`, `UsageHistory.swift:189–192`. Floating-point serialization and versioned fallback improved. Unchecked integer call-count accumulation can still terminate the process before serialization. |
| B2-07 | MEDIUM | **PARTIAL** | `docs/HANDOFF-model-budget.md:19–27`, `BudgetReport.swift:178–219`, `BudgetCommandTests.swift:399–418`. Requested history sizes and release comparison measured on macOS. Caching justified. Cache safety and permission guarantees remain incomplete. |
| B2-08 | LOW | **FIXED** | `ModelBudget.swift:257–264,273,307,319–321`, `BudgetReport.swift:72–75,285–305`, `BudgetCommandTests.swift:311–324`. Logged spelling retained alongside canonical grouping identifiers. |
| B2-09 | LOW | **FIXED** | `ModelBudget.swift:317–319`, `BudgetReport.swift:99–101`, `docs/usage-history.md:173–179`, `BudgetCommandTests.swift:338–347,498–515`. Projection rounding, six-hour boundary, nullable fields and eligibility documented consistently for ordinary computed reports. Cache freshness caveat below. |
| B2-10 | LOW | **PARTIAL** | `BudgetReport.swift:86–91,301,335–357`, `docs/providers.md:114`, `docs/HANDOFF-model-budget.md:137`. Doctor now separates readiness and availability and reports sample age. Newer-token warning remains conditional on calibration being older than 48 hours. Provider documentation still promises doctor identifies the cause. |
| B2-11 | LOW | **FIXED** | `docs/providers.md:81,94,110–113`, `BudgetRates.swift:109–118`, `BudgetReport.swift:300,316–318`. Cursor scope, missing metadata, unsupported tiers, Fast exceptions and both-window limitation addressed. Dedicated unsupported-tier fixture remains absent. |
| B2-12 | LOW | **FIXED** | `Sources/QuotaPilotCLI/main.swift:1238–1242`, `BudgetReport.swift:268–272,388–394`, `UsageHistory.swift:129–132`, `BudgetCommandTests.swift:475–495`. Both JSON argument orders and disabled-history guidance corrected. |
| B2-13 | LOW | **PARTIAL** | `BudgetCommandTests.swift:247–273,349–395,439–455,475–515`, `docs/HANDOFF-model-budget.md:5,17`. Substantial additional coverage. Executable integration still exercises only `budget`. Actual populated `status --json` account switching, failed recording and before-fix failures remain unverified. |

## New HIGH / CRITICAL regressions

### NEW-01 · HIGH · Cache can return a matched account budget under an unknown identity

**Evidence:** `Sources/UsageCore/BudgetReport.swift:207–218,222–235`, `Sources/UsageCore/UsageHistory.swift:113–127`.

The cache key and the account filter independently resolve the history salt.

1. Account A requests status. The first `files.salt()` transiently fails, producing the shared key `live:none`.
2. History loads successfully.
3. The second `files.salt()` succeeds. `report()` matches account A and includes its budget.
4. `store()` writes A’s populated report under `live:none`.
5. A subsequent failed poll or another account with unavailable salt reads that cache entry within 120 seconds.

The cache hit returns immediately, bypassing account filtering.

This is a **confirmed control-flow defect with a conditional trigger**. I did not reproduce the transient filesystem failure dynamically.

The existing test at `BudgetCommandTests.swift:399–418` covers stable A/B keys and invalid JSON. It does not exercise inconsistent salt availability.

**Required correction:** Resolve the live identity once and use that same immutable result for both filtering and caching. When identity cannot be established, return an empty unavailable report without reading or writing an account-bearing cache entry.

No new CRITICAL regression identified.

## Cache-specific assessment

| Check | Result | Evidence |
|---|---|---|
| State-directory location | PASS | `BudgetReport.swift:184` |
| Final POSIX mode | PARTIAL | `BudgetReport.swift:197–200`. Atomic publication precedes best-effort `chmod(0600)`. Permission failure is silently ignored. |
| Per-account keying | PARTIAL | `BudgetReport.swift:209–214`. Normal keys are correctly salted. Shared unknown key is unsafe under NEW-01. |
| Cross-account isolation | FAIL | `BudgetReport.swift:211–218,227–235`. Independent identity resolution permits the failure above. |
| Invalid/truncated JSON | PASS | `BudgetReport.swift:186–192`, `BudgetCommandTests.swift:412–416`. Parse failure becomes a miss. |
| Structurally corrupted JSON | PARTIAL | `BudgetReport.swift:189–192`. Only envelope metadata and the inner schema identifier are checked. An otherwise malformed block can be returned unchanged. |
| Concurrent writers | PARTIAL | `BudgetReport.swift:194–200,214–218`. Atomic replacement protects against torn writes. Concurrent misses can duplicate computation or replace a newer entry with an older one. |
| Reset and recording freshness | PARTIAL | `BudgetReport.swift:181,190,214–216`. Cache hits can return an expired window or outdated `recording.enabled` for up to 120 seconds. |
| Standalone budget | PASS | `BudgetReport.swift:388–394`. Standalone execution bypasses the cache. |

### App versus CLI writers

I found **no current macOS app writer to `budget-status-cache.json`**. The production call to `statusBlock` is in `Sources/QuotaPilotCLI/main.swift:545`.

The app records shared history at `Sources/UsageWidget/main.swift:758,976`. Concurrent history recording can make a cached calculation stale, but the stated app-versus-CLI cache writer race is not presently established.

Multiple CLI processes can race. Atomic replacement prevents ordinary interleaving of different accounts’ serialized bytes. The single-entry design also means alternating accounts evict each other and can defeat the intended computation limit.

The permission issue deserves correction before release. Create the temporary file with restrictive permissions before publication and handle permission failures explicitly. The existing history writer provides a relevant precedent at `UsageHistory.swift:346,464`.

## Account hash matching

**Ordinary identity matching is correct.**

- `Sources/UsageTransport/Client.swift:355–357,410–412` derives the transport identity.
- `Sources/QuotaPilotCLI/main.swift:81,125` retains that identity.
- `main.swift:305` truncates the public snapshot representation.
- `main.swift:318,545–546` supplies the full retained identity to recording and budget matching.
- `UsageHistory.swift:64–66,547` and `BudgetReport.swift:227` use the same salted account function.

I found no ordinary full-versus-truncated hash mismatch.

One remaining privacy detail is that `ModelBudget.swift:355,374` computes `newestTokenAt` across all Codex token buckets. `BudgetReport.swift:224–236` filters windows without clearing that timestamp for mismatched or unavailable accounts. Consequently, an empty rejected report can still disclose the previous history’s activity time.

## Remaining material issues

### B2-06 — Integer overflow precedes JSON protection

`ModelBudget.swift:264,310` uses unchecked `Int` addition for model and outlook call counts. The history decoder at `UsageHistory.swift:189–192` does not constrain decoded call counts.

Two individually valid records whose combined call count exceeds `Int.max` can trap during analysis. The JSON fallback never executes.

The new extreme test at `BudgetCommandTests.swift:439–455` uses `Int.max / 4` plus three calls, exercising floating-point overflow while avoiding integer overflow.

This is a residual B2-06 issue, not a newly introduced regression.

### B2-07 — Performance evidence

The handoff reports these release-build medians in `docs/HANDOFF-model-budget.md:19–27`.

| History | Baseline status | B2 cold | B2 cache hit |
|---|---:|---:|---:|
| Empty | 4,469 ms | 4,208 ms | 4,162 ms |
| Typical | 4,227 ms | 4,329 ms | 4,457 ms |
| Near ceiling | 4,515 ms | 5,045 ms | 4,142 ms |

Direct analysis costs of 110 ms and 824 ms justify caching under the orchestrator’s threshold. The handoff appropriately acknowledges timing noise and missing Windows/Linux, cold-disk, CPU and peak-memory measurements.

The benchmark requirement has substantially progressed. The cache implementation is the remaining acceptance blocker.

### B2-10 — Freshness condition remains too narrow

`BudgetReport.swift:86–91` checks whether newer recorded tokens exist only inside the 48-hour stale-calibration branch.

A calibration six hours old with token activity one hour ago therefore receives no such notice, contrary to `docs/HANDOFF-model-budget.md:137`.

Additionally, `docs/providers.md:114` still says doctor “names the cause.” That assertion remains stronger than the available diagnostics support.

## Install test change

**No new HIGH or CRITICAL regression identified.**

`scripts/tests/test_install_sh.py:62–69,195–198` restores the default SIGINT disposition in the child process. The existing test still sends SIGINT and checks installer behaviour. Production `install.sh` is unchanged.

The rationale in `docs/HANDOFF-model-budget.md:29` is credible. The change corrects inherited background-shell signal handling without weakening the test assertions.

A minor maintainability concern remains because `preexec_fn` applies to every invocation and is problematic in multithreaded test runners. This does not rise to a release-blocking severity here.

## Verification limits

- Independently inspected the actual HEAD, 14-file diff scope, implementation dependencies, tests and documentation.
- Compared both CSV header prefixes with `f446f83`.
- Did not build, execute tests, modify state or rerun benchmarks.
- Performance and installer rerun results are handoff evidence. I have not independently reproduced them.

## Verdict — FAIL

The ordinary reporting corrections are largely successful. B3 acceptance remains blocked by account isolation.

**Required for fix round 2:**

1. Resolve live account identity once, eliminate account-bearing `live:none` cache entries and suppress rejected-account activity metadata.
2. Guarantee restrictive cache permissions before publication, validate cached block structure and reject expired windows.
3. Protect call-count accumulation against integer overflow.
4. Complete the newer-token warning and qualify doctor documentation.
5. Add real status integration coverage for account switches, recording failure, unknown identity, transient salt failure, cache corruption and concurrent writers.

Re-review these outstanding items before treating `quotapilot.budget/1` as ready for B3 consumption.
---

## Orchestrator ruling (2026-12-14), fix round 2 of 2 (last)

All five "Required for fix round 2" items ACCEPTED as listed (NEW-01 identity resolved once, no account-bearing cache entry without identity, clear newestTokenAt for rejected accounts; 0600 before publication, structural validation, expired windows rejected on hit, recording flag refreshed; checked call-count addition; newer-token warning independent of calibration age, doctor docs qualified; status integration tests incl. transient salt failure, cache corruption, two writers). `preexec_fn` concern: LOW, accepted as is. If this round fails, B2 goes back to planning.
