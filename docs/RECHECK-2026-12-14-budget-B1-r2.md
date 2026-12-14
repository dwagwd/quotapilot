# QuotaPilot B1 — Round 2 re-verification

**Verdict: CONDITIONAL PASS**

Reviewed `b897abc..80f643e` (HEAD), strictly limited to the orchestrator’s round-2 ruling.

| Item | Result | Evidence and assessment |
|---|---|---|
| NEW-01 — Backward context bound | **FIXED** | `AgentTokenLedger.swift:529–533,606–646`. Reads are capped to the remaining allowance and counted immediately, including newline-free chunks. Retained partial lines are bounded. `ModelBudgetFixTests.swift:255–294` covers 24, 20 and 70 MiB fixtures. |
| Scan-health path privacy | **FIXED** | `AgentTokenLedger.swift:300–309,366–367`, `AgentScanHealth.swift:39–50,62–66`, `Doctor.swift:227–238,277–281`. Raw paths removed from scan-health reports, persistence, logging and doctor output. Regression coverage at `ModelBudgetFixTests.swift:459–488`. |
| B1-06 — Numeric overflow residual | **FIXED** | `ModelBudget.swift:255–281`. Non-finite credits are rejected, and intermediate shares and totals are checked before scaling. `ModelBudgetFixTests.swift:314–327` exercises `greatestFiniteMagnitude`, oversized credits and JSON encoding. |
| B1-10 — Performance evidence | **FIXED** | `BudgetRates.swift:123–145`, `ModelBudget.swift:250–255,292–294`, `UsageAttribution.swift:229,282`. Per-model caching implemented. `HANDOFF-model-budget.md:27–35` records all three requested release-build measurements. |
| B1-14 item 1 — Initial empty scan | **PARTIAL** | `AgentScanHealth.swift:53–57,72–76`, `ModelBudgetFixTests.swift:490–503`. An initial empty scan warns when a historical token watermark exists. Existing log files without a watermark remain uncovered. |
| B1-14 item 2 — Separate process status | **FIXED** | `AgentScanHealth.swift:18–31,39–41,62–66`, `UsageWidget/main.swift:1343`, `QuotaPilotCLI/main.swift:192`, `Doctor.swift:124,227–238,277–281`. Independent app/CLI persistence and reporting. Cross-process isolation tested at `ModelBudgetFixTests.swift:472–476`. |

## Remaining condition

**B1-14 item 1 — MEDIUM**

The ruling requires an initial empty-scan warning when log files exist. The implementation uses historical token recording as a proxy for their existence.

A first app scan can therefore remain silent when:

- Codex logs exist but are inaccessible to the app.
- No Codex token watermark has previously been recorded.

The regression test explicitly expects silence without a watermark. It does not establish the existing-logs/no-watermark case.

Acceptance requires either covering that case or an explicit orchestrator decision accepting the watermark proxy.

## B1-10 evidence

The handoff records the requested release-build timings.

| Buckets | `compute` | `all` |
|---:|---:|---:|
| 10,000 | 4 ms | 18 ms |
| 50,000 | 16 ms | 69 ms |
| 100,000 | 32 ms | 137 ms |

Allocation measurements were not required by the round-2 ruling.

## New regressions

- **HIGH:** None identified.
- **CRITICAL:** None identified.

## Final decision

**CONDITIONAL PASS — 5 FIXED, 1 PARTIAL.**

The HIGH scanner regression is resolved. B1-14 item 1 is the sole remaining acceptance condition. Item 3 remains deferred as instructed and does not affect this verdict.

Verification was read-only and static. I did not execute tests or independently reproduce the recorded benchmarks.
---

## Orchestrator ruling (2026-12-14): B1 APPROVED

B1-14 item 1: the watermark proxy is ACCEPTED. When macOS refuses the folder, the listing reads as empty, so QuotaPilot cannot see whether log files exist; the only evidence available to the app is that it booked tokens from that source before. A fresh install with no grant stays silent in the app log; risk recorded, covered by doctor's `codexTokenRecording` line comparing against the newest log file when the CLI can read it. Item 3 deferred (the maintainer's one-time grant after the 0.10.0 install). No open CRITICAL/HIGH. B1 approved; B2 may start.
