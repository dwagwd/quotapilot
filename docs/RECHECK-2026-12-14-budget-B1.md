# QuotaPilot B1 — Fix re-verification

**Verdict: FAIL**

The three original HIGH findings are fixed. However, the backward scanner introduces an unbounded context-search regression, scan-health diagnostics expose filesystem paths, and the original recording failure remains unconfirmed.

I verified `67cac55^..HEAD`. HEAD is `67cac55`, so this review covers only the fix commit, excluding the preceding handoff and review commits.

## 1. Findings summary

| Result | Count |
|---|---:|
| FIXED | 11 |
| PARTIAL | 4 |
| NOT FIXED | 0 |
| NEW HIGH | 1 |
| NEW CRITICAL | 0 |

## 2. Re-verification of B1-01 through B1-15

| ID | Severity | Result | Evidence and assessment |
|---|---|---|---|
| B1-01 | HIGH | **FIXED** | `HistoryCommand.swift:191–192`, `UsageAttribution.swift:141–145`. Explicit raw weighting disables both pricing mechanisms. Codex and Claude regression tests at `ModelBudgetFixTests.swift:69–94`. |
| B1-02 | HIGH | **FIXED** | `UsageAttribution.swift:295–309,358–372`, `HistoryCommand.swift:251–253,289–296,398–405,421–425`. Legacy weights remain consistent. Credits and API dollars accumulate separately. JSON and CSV expose weighting methods and six-decimal unit weights. |
| B1-03 | HIGH | **FIXED** | `ModelBudget.swift:90–96,241–244,339–341`. Calibration groups by window ID, account and duration kind. Both consumption paths validate compatibility. Regression tests at `ModelBudgetFixTests.swift:135–157`. |
| B1-04 | MEDIUM | **FIXED** | `ModelBudget.swift:234–251,307–309`. Split ends at `min(observedAt, now)`, expired windows are rejected and reading age is exposed. |
| B1-05 | MEDIUM | **FIXED** | `ModelBudget.swift:245–251,284–287,334–338`. Detected account switches establish a cutoff for both the split and outlook. Partial windows are flagged. This remains dependent on recorded account transitions because token buckets lack account identity. |
| B1-06 | MEDIUM | **PARTIAL** | `ModelBudget.swift:81–84,234–236,267–276,281,297–302`. Invalid input percentages, nonpositive rates and overflowing integer conversions are guarded. Very large finite rates can still produce non-finite model shares. See below. |
| B1-07 | MEDIUM | **FIXED** | `ModelBudget.swift:23–31,184–190,289–299`. Call-weighted median implemented and approximation documented. The 100/1/1 regression fixture is covered at `ModelBudgetFixTests.swift:205–215`. |
| B1-08 | MEDIUM | **PARTIAL** | `AgentTokenLedger.swift:569–618`, `ModelBudgetFixTests.swift:219–239`. Older tier context is recovered and retained for incremental reads. The required 8 MiB bound is ineffective for long lines. |
| B1-09 | MEDIUM | **FIXED** | `ModelBudget.swift:92–96,287,323–330`. Future intervals, outlook buckets and quota samples are filtered before selection. Regression coverage at `ModelBudgetFixTests.swift:243–257`. |
| B1-10 | MEDIUM | **PARTIAL** | `ModelBudget.swift:285–295,323–327`, `BudgetRates.swift:68–79,97–98`. In-place mutation removes the identified array-copy pattern. Family rates are precomputed and attribution is restricted. The requested release-build scaling and allocation measurements are absent. |
| B1-11 | LOW | **FIXED** | `ModelBudget.swift:316,330`. Explicit primary/secondary allowlist. Experimental-window exclusion tested at `ModelBudgetFixTests.swift:272–276`. |
| B1-12 | LOW | **FIXED** | `HANDOFF-model-budget.md:41–46`, `ModelBudgetFixTests.swift:280–293`. Copied-history results recorded and all 13 rate triples independently asserted. |
| B1-13 | MEDIUM | **FIXED** | `UsageAttribution.swift:241–251`, `ModelBudget.swift:99–145,326–328`. Flat intervals contribute to the denominator. Unexplained growth, incompatible samples and resets break spans. Old versus new results are documented at `HANDOFF-model-budget.md:41–46`. |
| B1-14 | HIGH | **PARTIAL** | `AgentScanHealth.swift:29–55`, `AgentTokenLedger.swift:341–360`, `Doctor.swift:123–125,226–241`, `HANDOFF-model-budget.md:48–54`. Diagnostics added, but the installed app’s denial and post-reinstall recovery remain unverified. Initial empty scans can still be silent in the app log. |
| B1-15 | MEDIUM | **FIXED** | `AppLog.swift:61–73`, `ModelBudgetFixTests.swift:406–411`, `HANDOFF-model-budget.md:39`. XCTest redirects shared logging to a temporary directory. The handoff reports the real CLI log remained unchanged during a full check. |

## 3. New HIGH regression

### NEW-01 — HIGH — Context search can exceed 8 MiB without limit

**Evidence:** `AgentTokenLedger.swift:273,521–522,594–611`

The search limit counts completed line bodies instead of actual bytes read.

```swift
guard let firstNewline = chunk.firstIndex(of: 0x0A)
else { tail = chunk; cursor = start; continue }
```

That `continue` bypasses both the `contextRead` increment and the limit check.

A sufficiently large JSONL record preceding unresolved in-window events therefore causes the scanner to:

- Read arbitrarily far beyond the intended 8 MiB limit.
- Retain an increasingly large `tail`.
- Repeatedly append accumulated data, potentially causing substantial copying and memory pressure.

Even ordinary records can exceed the intended limit because the check happens after reading a complete 4 MiB chunk.

The existing test at `ModelBudgetFixTests.swift:219–239` uses a 5 MiB filler and verifies successful context recovery. It does not exercise exhaustion of the search budget.

**Required correction:** Account for actual newly read bytes immediately after each read, constrain each context read to the remaining allowance, and bound retained partial-line data. Add a regression fixture containing a newline-free record substantially larger than 8 MiB.

## 4. Remaining partial findings

### B1-06 — Finite input can still generate NaN

**Evidence:** `ModelBudget.swift:267–276`

A ready calibration with `Double.greatestFiniteMagnitude` as its rate satisfies `usableRate`.

With a 50-credit model:

```text
raw = 50 × greatestFiniteMagnitude / 1000 → infinity
factor = usedPercent / infinity          → 0
share = infinity × 0                    → NaN
```

The integer trap from the original finding is addressed. The remaining invalid arithmetic can still corrupt estimates and prevent ordinary JSON encoding.

Guard intermediate shares and totals for finiteness before scaling.

### B1-10 — Performance verification remains incomplete

**Evidence:** `ModelBudgetFixTests.swift:261–268`, `HANDOFF-model-budget.md:36`

The new test checks 60,000 buckets against a ten-second threshold. This is useful regression protection, but it cannot establish scaling or allocation behavior.

The requested 10,000/50,000/100,000 release-build comparison is missing. Repeated canonicalization and rate lookup also remain in the accumulation loops.

The original suspected copy-on-write mechanism appears corrected by inspection.

### B1-14 — Recording diagnosis and visibility remain incomplete

**Evidence:** `HANDOFF-model-budget.md:49–53`, `AgentScanHealth.swift:35–46`

The handoff explicitly identifies the installed app’s TCC denial as a hypothesis. Successful scanning from another process establishes that the scanner can follow the symlink, but does not establish the installed app’s effective permissions.

Three gaps remain:

1. **Initial empty scan:** An empty scan logs a warning only when the previous state was `ok` with files. An initial empty scan produces no warning.
2. **Shared app/CLI status:** Both processes write the same status file. A successful CLI scan can replace the app’s denied status, obscuring the precise distinction being diagnosed.
3. **Recovery:** Persistence of the privacy grant across reinstalls and advancement of the installed app’s Codex watermark have not been demonstrated.

The diagnostics materially improve visibility, but the original recording failure cannot yet be closed.

## 5. Targeted regression checks

| Area | Result | Evidence |
|---|---|---|
| Developer ID signing | **PASS** | `scripts/build.sh:56–59`. The identity branch retains hardened runtime, secure timestamp and helper-before-app signing. |
| Release packaging | **PASS** | `scripts/package.sh:4,11,16–19`. Existing build invocation, signature verification and notarization identity requirement remain intact. |
| Ad-hoc signing | **UNVERIFIED** | `scripts/build.sh:60–64`. The identifier-only designated requirements are confined to ad-hoc builds. Grant persistence remains unverified. |
| Scan-health path privacy | **FAIL** | `AgentScanHealth.swift:38–44`, `AppLog.swift:14–35,118`, `Doctor.swift:170–176,228–233,274–278`. External paths survive redaction. |
| Scan-health secret handling | **PARTIAL** | `AgentTokenLedger.swift:316–328`. Error details contain domains and numeric codes. Existing log redaction covers common credential patterns, but arbitrary path components are still emitted. |
| Backward context bound | **FAIL — HIGH** | `AgentTokenLedger.swift:595–611`. Long lines bypass the byte counter. |

### Scan-health privacy issue

The new logging fields explicitly include:

```swift
"folder": report.root,
"resolved": report.resolvedRoot
```

The existing redactor replaces the home-directory prefix and recognized secret patterns. It does not remove arbitrary external volume names or directory components.

For example, a resolved path such as `/Volumes/PrivateClient/ProjectName/sessions` can appear in app logs and doctor output. `agent-scan.json` also persists the original paths.

This violates the requested path-privacy condition. I classify the confirmed disclosure as **MEDIUM** because the reviewed code writes local diagnostics and I found no new external transmission or demonstrated credential disclosure.

Use source identifiers, state, counts, error codes and a symlink indicator instead of raw paths.

## 6. Calibration evidence

The handoff records the following copied-history comparison.

| Metric | 5h old | 5h new | Weekly old | Weekly new |
|---|---:|---:|---:|---:|
| Intervals/spans | 246 | 215 | 107 | 76 |
| Total delta | 1,136 | 738 | 180 | 107 |
| Total credits | 2,055 | 1,472 | 1,905 | 1,299 |
| Percentage points / 1,000 credits | 553 | 501 | 94.5 | 82.4 |
| MAD | 127 | 115 | 25 | 13.7 |
| Rough | No | No | Unspecified | No |

**Evidence:** `HANDOFF-model-budget.md:41–46`.

The newest clean sample was approximately 125 hours old. The handoff also acknowledges that the two runs used different observation times, so the changes cannot be attributed exclusively to flat-interval aggregation.

## 7. Verification limits

This was a read-only static re-verification. I inspected the fix commit, regression tests, handoff, logging implementation and release packaging path. I did not execute tests, benchmark the implementation, sign binaries, modify TCC permissions or access live usage history.

## Final decision

**FAIL — B1 is not ready for acceptance.**

The original HIGH arithmetic and CLI blockers are resolved. The remaining acceptance blockers are:

1. Enforce the backward scanner’s actual 8 MiB bound.
2. Remove raw filesystem paths from scan-health diagnostics.
3. Complete B1-14 by preserving app-specific scan visibility and confirming recording recovery.

The residual numeric overflow and missing performance evidence should also be closed before B2 depends on these estimates.
---

## Orchestrator ruling (2026-12-14), fix round 2 of 2

- NEW-01 (HIGH): ACCEPTED. Count actual bytes read, cap each read to the remaining allowance, bound the retained partial line; regression fixture with a newline-free record far over 8 MiB.
- Scan-health path privacy (MEDIUM): ACCEPTED. No raw paths in agent-scan.json, app log or doctor: source id, state, counts, error code, a symlink/external-volume flag only.
- B1-06 residual: ACCEPTED. Finite checks on intermediate shares/totals; test with greatestFiniteMagnitude.
- B1-10: ACCEPTED as evidence work: release-build timing at 10k/50k/100k buckets recorded in HANDOFF; cache canonical/rate lookups per model in the loops.
- B1-14 items 1–2: ACCEPTED (warn on an initial empty scan when log files exist; separate status per process: app vs CLI). Item 3 (recovery after the maintainer grants access to the installed app): DEFERRED with risk recorded — it needs the maintainer's one-time Privacy & Security grant after the 0.10.0 install; verified then by doctor's codexTokenRecording line.
