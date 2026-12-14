# B2 review — CONDITIONAL PASS

Reviewed `model-budget` at `839f075`, against `88ffdb0` and the `companion-0.10` baseline `f446f83`. Read-only. No files modified.

The main B2 functionality is implemented. The most important remaining issue is that `status --json` can associate a previous account’s budget with the current account’s live quota. Several reporting and documentation issues also need correction before B3 consumes the schema.

| Severity | Confirmed | Suspected |
|---|---:|---:|
| CRITICAL | 0 | 0 |
| HIGH | 1 | 0 |
| MEDIUM | 5 | 1 |
| LOW | 6 | 0 |

## Findings

### B2-01 · HIGH · Confirmed — Status can expose another account’s budget

**Component:** CLI status, account isolation.

**Evidence:** `Sources/QuotaPilotCLI/main.swift:305–307,315–323,529–544`, `Sources/UsageCore/UsageHistory.swift:522,534`, `Sources/UsageCore/ModelBudget.swift:346–359`.

`statusObject` attaches a budget computed from the latest recorded history independently of the account returned by the live poll. Recording can be disabled or unsuccessful. The budget object exposes no account identity for consumers to check.

For example, record account A, disable history, switch to account B, then request `status --json` before A's window expires. The live windows belong to B, while the budget can still belong to A.

**Impact:** Incorrect remaining allowance, model attribution and projections. B3 could display these alongside B's live quota without detecting the mismatch.

**Fix:** Validate the historical account against the current account using the same salted history identity. Suppress mismatched windows and expose a reason when identity cannot be established. Keep standalone `budget` explicitly historical.

**Verification:** Integration tests covering account A → B with recording enabled, disabled, failed, and an unavailable live account. Assert no A-derived conversion appears under B.

### B2-02 · MEDIUM · Confirmed — Unexplained usage is presented too confidently

**Component:** CLI labels, calibration documentation.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:175–177`, `Sources/UsageCore/UsageAttribution.swift:306–318`, `Sources/UsageCore/ModelBudget.swift:140–144,279–280`, `docs/providers.md:96,110`, `CHANGELOG.md:5`.

The residual is labelled “not from this computer.” It can also represent missing local logs, unrated models, excluded account history or calibration error.

More importantly, providers.md says intervals involving other devices are excluded from calibration. Attribution sets `unattributedPercent` to zero whenever there is positive local weight. Concurrent remote usage is therefore indistinguishable from local consumption.

The handoff's real-history example, with stopped token recording and a fully unexplained split, illustrates the problem.

**Impact:** Users may incorrectly conclude another device consumed their allowance. Mixed local and remote activity can inflate the learned conversion rate.

**Fix:** Use “Unexplained by local logs” as the primary label. Preserve the existing JSON key for compatibility and document its actual meaning. Explain that mixed-device intervals cannot reliably be detected.

**Verification:** Test a growth interval containing rated local calls plus simulated additional remote consumption, and a ready calibration with missing current tokens.

### B2-03 · MEDIUM · Confirmed — Credit rounding can produce misleading zeroes

**Component:** CLI text and JSON precision.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:67–68,97–103,130–138,171–172`.

The model-share text uses `compact`, which rounds sub-thousand values to integers. JSON rounds model credits to one decimal and median credits per call to three decimals.

For GPT-6.2 Sol, 8,000 uncached input tokens cost 0.4 credits. The text displays `0 credits`. A sufficiently small positive credit amount also becomes zero in JSON.

**Impact:** Positive usage appears free. Published JSON values can be insufficient to reproduce the displayed projections.

**Fix:** Use `creditsText` or an adaptive formatter for all credit amounts. Preserve sufficiently precise positive values in JSON, preferably leaving display rounding to consumers.

**Verification:** Test 0.4, 0.04 and 0.0004 credits, including a positive median cost below 0.0005. Assert positive quantities remain distinguishable from zero.

### B2-04 · MEDIUM · Confirmed — Fast-tier projections can be unflagged

**Component:** Model outlook, JSON schema, estimate honesty.

**Evidence:** `Sources/UsageCore/ModelBudget.swift:289–308`, `Sources/UsageCore/BudgetReport.swift:39–41,102–104,181–183`, `docs/features.md:25`.

The outlook incorporates service-tier-adjusted credits from the entire lookback. Its accumulator retains `assumedRate` but discards Fast-tier information. The report checks Fast usage only in current-window shares and calibration samples.

A recent Fast call outside both sets can influence projected turns without producing any Fast warning.

**Impact:** Users can receive projections based on Fast usage while assuming Standard pricing.

**Fix:** Carry Fast-tier provenance into each outlook item, include it in notes and text, and document mixed-tier projections.

**Verification:** Seed a Standard calibration and current window with a previous Fast-only usage bucket outside the calibration spans. Verify the affected outlook is flagged.

### B2-05 · MEDIUM · Confirmed — History CSV compatibility and documentation regression

**Component:** History export, companion-0.10 compatibility.

**Evidence:** `Sources/UsageCore/HistoryCommand.swift:289–295,397–406`, `docs/usage-history.md:67–69,115–119,129–136`, `CHANGELOG.md:5`.

Compared with `f446f83`, both CSV formats insert new columns before existing token columns. Positional readers now interpret credits or unit weights as input tokens.

The original CSV headers remain documented, and the earlier attribution description still presents fixed weights as the default. The new section also describes JSON-style `apiCostUSD` where CSV actually uses `api_cost_usd`.

This originated in B1 but B2 documents the changes as additive.

**Impact:** Existing scripts can silently report incorrect usage. The schema documentation contradicts itself.

**Fix:** Append columns after the existing column sequence or introduce an explicitly versioned CSV format. Update both existing header descriptions, the weighting explanation and CHANGELOG.

**Verification:** Compare both CSV headers and representative rows with the companion baseline. Test a positional legacy reader and a header-based reader.

### B2-06 · MEDIUM · Confirmed — Budget JSON can break the entire status response

**Component:** JSON robustness.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:67–68,97–103,265–266`, `Sources/UsageCore/ModelBudget.swift:253–265`, `Sources/UsageCore/HistoryCommand.swift:221–223`, `Sources/QuotaPilotCLI/main.swift:267–269,544`.

The formatter checks finiteness before multiplying by the rounding factor, although that multiplication can itself overflow. Aggregated token values are also emitted directly without a final finite-value check.

An invalid budget value can therefore make standalone JSON silently return `{}` with success, or make `status --json` fail entirely.

B1's extreme-value tests cover core computation, but the new serialization boundary introduces another failure path.

**Impact:** A malformed or extreme historical record can disrupt the existing tray and unrelated status consumers.

**Fix:** Make rounding overflow-safe, validate all emitted numeric fields, and ensure budget serialization failures degrade to a valid versioned empty or unavailable block. Avoid successful `{}` responses.

**Verification:** Exercise extreme finite inputs, overflowed sums and malformed records through `BudgetCommand.run`, `statusBlock`, and complete status serialization.

### B2-07 · MEDIUM · Suspected — Tray polling cost is underestimated

**Component:** Performance, Windows/Linux tray.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:20–21,125–126`, `Sources/UsageCore/UsageHistory.swift:161,182–205,220–221`, `Sources/UsageCore/ModelBudget.swift:338–361`, `desktop/QuotaPilotTray/TrayController.cs:18`, `docs/HANDOFF-model-budget.md:10,61`.

The tray polls every 60 seconds. Each JSON status call performs another history read, JSON decoding, sorting, attribution, calibration and outlook calculation.

The reported 0.137-second benchmark measures `ModelBudget.all` over already-loaded records. It excludes disk reading and record decoding. The history loader applies the date filter **after** decoding each record, potentially processing the entire retained file.

The normal size ceiling is 24 MiB, with a defensive read limit of 96 MiB.

**Impact:** Potential recurring CPU, latency and battery regression. No evidence yet of an actual timeout.

**Fix:** Benchmark the complete release-build path before deciding whether caching or an incremental history index is necessary. Skip unnecessary analysis where no supported quota readings exist.

**Verification:** Compare baseline and B2 end-to-end `status --json` latency, CPU and peak memory with empty, typical and near-ceiling histories on Windows and Linux. Include warm and cold runs.

### B2-08 · LOW · Confirmed — Internal lookup IDs leak into user-facing text

**Component:** Model display.

**Evidence:** `Sources/UsageCore/ModelAccounting.swift:70–86`, `Sources/UsageCore/BudgetReport.swift:35–37,171,182`, `Tests/UsageCoreTests/BudgetCommandTests.swift:60–61,160–167`.

The canonical lookup normalization replaces periods with dashes. The tests explicitly require users to see `gpt-6-2-sol` and `gpt-6-9-sol`.

**Impact:** Displayed names differ from Codex configuration and log identifiers, complicating recognition and copy/paste.

**Fix:** Keep canonical JSON `model` identifiers stable. Add a display name derived from the rate table or representative recorded identifier. Use it consistently in text, warnings and B3.

**Verification:** Test dotted, dashed, dated, assumed-family and unknown identifiers. Confirm canonical grouping remains unchanged.

### B2-09 · LOW · Confirmed — Schema documentation differs from actual output

**Component:** `quotapilot.budget/1`.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:58,98–104`, `Sources/UsageCore/ModelBudget.swift:262–263,277,289–306`, `docs/usage-history.md:168–174`.

Several discrepancies remain.

- `tokensLeft` rounds to nearest, while the documentation says rounded down.
- `tokenHistoryBehind` uses `> 6h`, while documentation specifies six hours or more.
- Unrated models can have null credits and percentages even when `converted` is true.
- Outlook requires a rated model with positive calls and credits, and may be limited by an account switch.
- `newestTokenAt` can be null, and it covers the loaded history horizon.

**Impact:** Strict downstream decoders or B3 views may implement incorrect assumptions.

**Fix:** Document field types, nullability, eligibility, rounding and boundary semantics explicitly. Choose one six-hour boundary and apply it consistently.

**Verification:** Add contract fixtures for ready, insufficient, unrated, expired, empty and exact-threshold cases. Validate documentation examples against the emitted structure.

### B2-10 · LOW · Confirmed — Freshness and doctor messages overpromise

**Component:** Doctor, CLI diagnostics.

**Evidence:** `Sources/UsageCore/BudgetReport.swift:48–59,140–145,155,180,214–234`, `Sources/UsageTransport/Doctor.swift:31–38`, `docs/providers.md:104,112`, `docs/HANDOFF-model-budget.md:103`.

- The earlier handoff requires identifying when calibration predates the newest recorded token. B2 only checks calibration age against 48 hours.
- Doctor omits newest-sample age on the insufficient-data path even if samples exist.
- Expired readings can produce a ready doctor calibration while `budget` shows no current window.
- Empty outlook is described as no model usage, although unrated or zero-call buckets can also cause it.
- Doctor cannot always identify the cause of missing token history.

**Impact:** Confusing troubleshooting and inconsistent freshness information.

**Fix:** Separate calibration readiness from current-window availability, report sample age when available, and distinguish missing usable samples from missing activity. Use qualified diagnostic wording.

**Verification:** Test expired windows, disabled recording, stale calibration, newer tokens, insufficient samples and exclusively unrated recent models.

### B2-11 · LOW · Confirmed — Provider documentation needs tighter limitations

**Component:** Sources, README/CHANGELOG consistency.

**Evidence:** `docs/providers.md:81,89–96,108–112`, `Sources/UsageCore/BudgetRates.swift:101–112`, `CHANGELOG.md:5`.

The linked [OpenAI rate card](https://help.openai.com/en/articles/20001106) supports the principal Standard rates, cache-write exclusion and usual Fast multiplier. It also documents Fast exceptions and separate Ultrafast pricing. The implementation treats every tier except `fast` and `priority` as Standard.

The [plan-limits source](https://help.openai.com/articles/20001516) supports the substantial model differences and emphasizes that both applicable windows must have allowance remaining.

Additional documentation issues include the broad unsupported-attribution statement immediately before the new Codex section, and the assertion that every logged call carries model and tier information.

**Impact:** Users can overestimate coverage or interpret individual-window projections as immediately available turns.

**Fix:** Document unsupported tiers, incomplete model metadata, fallback assumptions and the requirement that both windows permit continued usage. Scope the preceding unsupported statement explicitly to Cursor.

**Verification:** Cross-check the published limitations against the rate lookup and tier-normalization code. Include an unsupported-tier fixture.

### B2-12 · LOW · Confirmed — CLI argument handling and disabled-history guidance

**Component:** Executable dispatch.

**Evidence:** `Sources/QuotaPilotCLI/main.swift:13–14,1081–1094,1236–1240`, `Sources/UsageCore/BudgetReport.swift:153–155,246–266`.

I reproduced both behaviours using the existing debug executable with an isolated, non-writable home.

- `quotapilot --json budget` returns text despite the executable recognizing `--json` globally.
- With `QUOTAPILOT_HISTORY=0`, empty-history output still recommends `record` or `status`, which cannot populate the history under that setting.

The documented `budget --json` ordering works.

**Impact:** Unexpected scripting behaviour and ineffective recovery instructions.

**Fix:** Forward the global JSON preference consistently and provide recording-disabled guidance when applicable.

**Verification:** Execute both JSON flag orders and empty-history commands under the environment override and the disabled marker.

### B2-13 · LOW · Confirmed — Tests leave executable and schema boundaries uncovered

**Component:** Test coverage.

**Evidence:** `Tests/UsageCoreTests/BudgetCommandTests.swift:189–213,215–235`, `desktop/QuotaPilotTray.Tests/ParserTests.cs:30–42`.

The executable wiring test searches source strings. The status test constructs a synthetic dictionary and round-trips it through JSON. Neither exercises the real status command with populated history and a live-account mismatch.

The 13 new Swift tests provide useful coverage of ordinary cases. Missing cases include rough calibration output, stale calibration, scaled shares, converted windows containing unrated models, numeric serialization extremes and disabled recording.

**Impact:** Several reporting regressions above can pass the current suite.

**Fix:** Add isolated executable integration tests and reusable JSON contract fixtures alongside the existing unit tests.

**Verification:** Demonstrate that the relevant tests fail before each fix and pass afterwards.

## Acceptance assessment

| Requirement | Result |
|---|---|
| `budget` text and JSON, both window filters | PASS |
| Estimate label, sample count, spread and calibration age | PASS with reporting corrections |
| Insufficient data prints no conversion | PASS |
| Versioned `quotapilot.budget/1` object | PASS with schema corrections |
| Status backward compatibility | CONDITIONAL — account isolation and serialization |
| Existing tray parser ignores added block | PASS |
| macOS application compatibility | PASS by inspection |
| Doctor calibration lines | PASS with diagnostic corrections |
| Model display | Needs correction |
| Four README translations | PASS |
| CHANGELOG and provider/history documentation | Needs correction |
| No new budget network dependency or routing change | PASS by inspection |
| Polling performance | Unverified |
| B3 localization and UI | Correctly deferred |

### Insufficient-data behaviour

The ordinary insufficient-data path is sound. `BudgetReport.swift:86–110,185–191` suppresses conversion percentages, remaining credits and outlook when calibration is unavailable. The text retains the recorded quota and explains the sample requirements.

Retaining rate-card credits in JSON is reasonable under the handoff's distinction between token accounting and allowance conversion. Consumers must gate allowance projections on `converted`.

### Desktop compatibility

The tray uses named-property access in `desktop/QuotaPilotTray/Core/StatusModel.cs:55–62`. The new parser test confirms the additive key is ignored.

The macOS application does not consume this CLI status block for its card. Its existing diagnostics path calls `DoctorReport.complete` directly from `Sources/UsageWidget/SettingsWindow.swift:337,714`. I found no B2 change to companion mood selection, routing, notifications or card rendering.

## Verification performed

- Inspected the actual branch, 16-file B2 diff, plan, handoff, core dependencies and companion baseline.
- Checked the official rate-card and plan-limit sources independently.
- Ran the existing debug executable against an isolated, non-writable home. Confirmed empty JSON, empty text, invalid-window exit code 2, global JSON argument behaviour and disabled-history guidance.
- Reviewed the supplied 734 Swift, 96 Python and 20 tray-parser test results as handoff evidence.

I did not rerun the full build, test suites, populated-history fixtures or performance benchmark because this was a read-only review. The reported suite results remain independently unverified.

## Verdict

**CONDITIONAL PASS.**

Require B2-01 through B2-06 to be corrected and regression-tested before treating the budget block as ready for B3. Measure B2-07 before release. Resolve the remaining documentation, display and contract issues while the schema has no shipping UI consumers.

The core conversion and ordinary insufficient-data behaviour are credible. The priority is ensuring that the correct account's budget reaches consumers, that reported uncertainty is honest, and that a budget failure cannot disrupt existing status functionality.
---

## Orchestrator ruling (2026-12-14)

Reviewer: Codex CLI gpt-6.3-astra, effort medium, scoped diff.

- B2-01..B2-06: ACCEPTED, fix with the listed regression tests. B2-05: append the new CSV columns after the existing ones (no reordering); fix docs and CHANGELOG.
- B2-07: ACCEPTED. Measure end-to-end release-build `status --json` on empty, typical (a copy of the local history) and near-ceiling (synthetic ~24 MiB) histories, baseline (companion-0.10) vs B2. If B2 adds more than 100 ms warm, cache the budget block keyed by the history file size + mtime (state dir, 0600) or compute it at most once per minute.
- B2-08..B2-13: ACCEPTED (LOW), fix now while no UI consumes the schema. Display model ids as found in the logs (gpt-6.2-sol), not canonical lookup ids.
- Fix round 1 of 2.
