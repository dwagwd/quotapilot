# QuotaPilot B1 scoped review

**Verdict: FAIL**

The rate card and basic attribution arithmetic are correct. However, B1 introduces a confirmed regression in `quotapilot history`, permits incompatible calibration samples to be combined, and has several correctness issues affecting budget estimates.

I reviewed the supplied diff against the plan and handoff, inspecting existing code only to confirm specific risks.

| Severity | Confirmed | Suspected |
|---|---:|---:|
| CRITICAL | 0 | 0 |
| HIGH | 3 | 0 |
| MEDIUM | 6 | 1 |
| LOW | 2 | 0 |

## Findings

### B1-01 — HIGH — Confirmed — Explicit token weighting is overridden

**Evidence:** `UsageAttribution.swift:133–136,265–276`, `HistoryCommand.swift:101–103,191–192,269`

Both new weighting options default to `true`. The existing `--weights tokens` caller changes only `settings.weights` to `.raw`.

Consequently, fully rated intervals still use credits or API prices, even when the user explicitly requests raw tokens. JSON continues to report `"weights":"tokens"`.

**Impact:** Existing CLI behavior and machine-readable output become incorrect for Codex and other priced agents.

**Fix:** Disable both new weighting options when the caller explicitly selects raw tokens. Preserve the new default behavior for priced attribution.

**Verification:** Run equal-token Astra/Luna sessions through `history --weights tokens --json`. Expect a 50/50 split. Repeat with two differently priced Claude models.

### B1-02 — HIGH — Confirmed — History summaries combine incompatible units

**Evidence:** `UsageAttribution.swift:268–293,333–339,369`, `HistoryCommand.swift:215,251,269,418`

The new implementation correctly selects one unit per interval. However, `AttributionPiece.weight` now contains credits, API dollars or weighted tokens. The existing summary adds those weights together without tracking their units.

For example, one session contributing 50 credits in a rated interval and 100,000 weighted tokens in a fallback interval receives an aggregate weight of 100,050.

The CLI also rounds weights to two decimal places, potentially displaying small API-cost weights as zero.

**Impact:** Summary weights become dimensionally meaningless. Interval percentages remain valid, but exported weights and their labels are misleading. The required API-price-ratio distinction is missing from existing output.

**Fix:** Preserve a consistent legacy weight field and expose the attribution unit separately, or aggregate weights separately by unit. Include the actual weighting method in interval exports.

**Verification:** Combine a fully rated interval with an unrated interval for the same session. Check summary, interval JSON and CSV for consistent units and appropriate precision.

### B1-03 — HIGH — Confirmed — Calibration combines different window durations

**Evidence:** `ModelBudget.swift:68–74,167–171,247`, `ModelBudgetTests.swift:264–275`

Calibration groups by window ID and account, then determines the window kind using only the first interval.

If the same account and window ID have four 300-minute intervals and four 10,080-minute intervals, the combined group can incorrectly reach `.ready`. An unsupported duration appearing first can also suppress otherwise valid samples.

`all()` selects the calibration without checking its window kind. Public `compute()` checks only readiness.

**Impact:** A five-hour conversion can be applied to a weekly allowance, materially distorting remaining credits and turns.

**Fix:** Group by `(account, windowID, BudgetWindowKind)`, reject unsupported durations before grouping, and validate all three fields at consumption.

**Verification:** Supply four intervals of each duration under the same ID and account. Neither calibration should become ready. Also test a mismatched ready calibration passed directly to `compute()`.

### B1-04 — MEDIUM — Confirmed — Current-window shares can include usage after the reading

**Evidence:** `ModelBudget.swift:170–175,190–200,239–248`

The split includes token buckets through `now`, while `usedPercent` belongs to `observedAt`.

For example, a reading from an hour ago reports 2% used. Subsequent local activity consuming an estimated 8% is included and scaled down to the earlier 2% reading. This can displace the models that actually contributed to that reading.

An unexpired weekly reading can remain eligible for days.

**Impact:** Stale readings produce misleading model shares and unexplained percentages.

**Fix:** Bound the split by `min(observedAt, now)` using the existing midpoint convention. Expose reading freshness separately. Reject expired windows in public `compute()` as well.

**Verification:** Add a large Astra bucket after a Sol-only reading. Confirm it cannot change attribution of that reading.

### B1-05 — MEDIUM — Confirmed — Account switches contaminate the model split

**Evidence:** `ModelBudget.swift:169–181,210–216,238–248`, `HANDOFF-model-budget.md:17`

Calibration separates account IDs, but the current-window split consumes every local Codex token bucket. The outlook uses the same unrestricted history.

After switching accounts, activity performed under account A can be attributed to account B and scaled to B's observed consumption.

**Impact:** The per-account calibration can be correct while its resulting model breakdown is incorrect. The handoff acknowledges this limitation, but the result carries no indication of account ambiguity.

**Fix:** Associate token buckets with a known account where possible. For historical data, exclude provably foreign activity and flag or suppress ambiguous splits around account changes.

**Verification:** Construct overlapping account A and B windows with distinct models. Ensure B's breakdown does not silently include A's activity.

### B1-06 — MEDIUM — Confirmed — Unsafe numeric conversion can trap

**Evidence:** `ModelBudget.swift:171,193–205,219–222`

A ready calibration is accepted without verifying that its conversion rate is positive and finite. The subsequent conversion to `Int` is unchecked.

A decoded ready calibration with a zero rate and a positive-cost model produces infinity followed by a Swift runtime trap at `Int(...)`. Extremely small positive rates can similarly exceed `Int.max`.

Negative `usedPercent` can also produce negative model shares and remaining percentages above 100.

**Impact:** Invalid external or persisted inputs can crash a consumer or produce nonsensical estimates. Ordinary recorder-generated input is partially protected by `UsageHistory.swift:548`.

**Fix:** Validate finite, bounded percentages and positive finite conversion rates. Check the resulting turns value before integer conversion. Suppress invalid conversions.

**Verification:** Test zero, negative, extremely small and non-finite conversion values, negative usage, 100% consumption and an overflowing turns estimate.

### B1-07 — MEDIUM — Confirmed — Turns estimate uses a bucket median

**Evidence:** `ModelBudget.swift:128–131,210–222`, `ModelBudgetTests.swift:351–367`, `HANDOFF-model-budget.md:14`

The specification requests median credits per call. The implementation takes an unweighted median of bucket averages.

Consider three buckets:

| Calls | Total credits | Credits per call |
|---:|---:|---:|
| 100 | 100 | 1 |
| 1 | 100 | 100 |
| 1 | 100 | 100 |

The implementation returns 100 credits per call. The call-weighted approximation returns 1.

**Impact:** A model used heavily in short bursts can receive a dramatically inaccurate turns estimate.

**Fix:** Use a weighted median of bucket averages with `calls` as multiplicity, documenting the approximation. Exact per-call medians require retaining finer-grained data.

**Verification:** Add the skewed distribution above. Update the existing test, which currently enforces the bucket-median decision.

### B1-08 — MEDIUM — Confirmed — Backward scanning can lose an active fast tier

**Evidence:** `AgentTokenLedger.swift:500–521,538–544`, `ModelBudgetTests.swift:175–196`

Backward scanning stops once a parsed token event predates `windowStart`, regardless of unresolved `pendingTier` entries.

A fast setting in an older chunk can therefore be missed when a newer chunk contains both an out-of-window event and an in-window event without another tier declaration. The missing tier is also unavailable to subsequent incremental reads.

**Impact:** Fast calls can be recorded at standard cost, undercounting credits by 50%.

**Fix:** Resolve outstanding tier context for retained events before stopping, with an appropriate bounded context-search strategy.

**Verification:** Extend the large-file scanner fixture with an older token event in the newer chunk, place the fast setting in a preceding chunk, and use a nonzero window start. Verify both the retained call and a subsequent append remain fast.

### B1-09 — MEDIUM — Confirmed — Lookback admits future observations

**Evidence:** `ModelBudget.swift:68,210,239–245`, `UsageHistory.swift:567`

Calibration and outlook enforce only the lower lookback boundary. Future intervals and token buckets are eligible. The recorder explicitly accepts token timestamps up to five minutes ahead.

Additionally, `all()` chooses the newest quota record before applying its future-time guard, so an invalid future record can hide an otherwise valid current reading.

**Impact:** Clock skew or imported history can affect calibration, sample counts and predicted turns, or suppress a valid window.

**Fix:** Enforce an explicit upper time boundary consistently. Filter invalid future quota observations before selecting the latest reading.

**Verification:** Add a future eighth calibration interval, a future-only model bucket and a valid reading followed by a far-future reading.

### B1-10 — MEDIUM — Suspected — Quadratic outlook accumulation on large histories

**Evidence:** `ModelBudget.swift:209–216,234–248`, `BudgetRates.swift:84–90`

The per-model tuple is copied from the dictionary into a local variable, its array is appended to, and the tuple is assigned back. Swift copy-on-write can repeatedly copy the growing array while the dictionary retains its previous value.

The complete attribution history is also processed before applying the 14-day calibration cutoff, and family fallback reparses the entire rate table on every lookup.

**Impact:** Potentially substantial CPU and allocation costs for long-running installations, particularly when computing both windows repeatedly.

**Fix:** Mutate a dictionary value in place through its defaulted subscript. Precompute newest family rates, reuse model lookups and restrict attribution input to the required lookback plus necessary boundary samples.

**Verification:** Benchmark 10,000, 50,000 and 100,000 buckets concentrated on one model in a release build. Measure elapsed time and allocations before and after changing accumulation. The quadratic behavior requires runtime confirmation.

### B1-11 — LOW — Confirmed — Window filtering exceeds the documented scope

**Evidence:** `ModelBudget.swift:231–245`, `HANDOFF-model-budget.md:15`

`all()` accepts any window beginning with `codex:` that has a supported duration. The handoff explicitly limits output to `codex:primary` and `codex:secondary`.

**Impact:** An additional Codex window with the same duration can unexpectedly appear in the shared-budget view.

**Fix:** Explicitly allow the two supported identifiers, or formally document and test a broader contract.

**Verification:** Add a `codex:experimental` window with a 300-minute duration and verify exclusion.

### B1-12 — LOW — Confirmed — B1 validation evidence is incomplete

**Evidence:** `PLAN-model-budget.md:38`, `HANDOFF-model-budget.md:3–19`, `ModelBudgetTests.swift:44–55`

The milestone requires a calibration run against a temporary copy of local history, with numeric results recorded in the review. The supplied handoff contains no such results.

The rate-table tests also check only selected numeric entries and the overall count. A transcription error in several remaining entries would pass.

**Impact:** Real-history readiness and performance remain unverified. Future rate changes have incomplete regression protection.

**Fix:** Record anonymized calibration numbers from the required copied-history run and add an independent expected-value fixture for all 13 model triples.

**Verification:** Record interval count, total delta, total credits, conversion, MAD, rough flag and calibration age for both windows.

## Checks that passed

| Area | Result |
|---|---|
| Rate table | All 13 entries and all 39 numeric rates match the supplied specification. |
| Credit formula | Correct million-token divisor. Cache writes are free. Reasoning is not double-counted. |
| Canonical matching | Existing normalization supports the tested case, prefix, date, dot and dash variants. |
| Family fallback | Correct newest numeric major/minor selection for the documented families. Assumed rates are flagged. |
| Fast tier | `fast` and `priority` correctly multiply credits by two. Explicit `default` clears fast mode. |
| Interval weighting | Standard positive-weight buckets use a consistent unit within each interval. One unknown model triggers whole-interval fallback. |
| Acceptance ratio | Astra and Luna produce the expected 80:1 input/output ratio. |
| Other agents | Fully priced intervals use API-cost ratios. Unpriced or local buckets trigger fallback. |
| History compatibility | Optional tier decoding, omission for standard tiers, rekeying and tier-aware compaction are correct. Existing dedupe identity is preserved. |
| Calibration arithmetic | Eight-interval and five-point thresholds, ratio of sums, MAD and strict roughness threshold are correct for homogeneous valid samples. |
| Reset handling | Known resets count and estimated resets are excluded. |
| Budget arithmetic | Ordinary remaining-credit conversion, proportional scaling and insufficient-data suppression are correct. |
| Routing | No routing or network changes in the reviewed diff. |

## Additional calibration concern

The existing attribution engine discards zero-delta intervals at `UsageAttribution.swift:235`. The new calibration consumes only positive-delta intervals.

With rounded quota readings, genuine token consumption during unchanged readings can consequently disappear from the calibration denominator. This can bias estimated percentage consumption per credit upward. The magnitude depends on actual sampling and provider rounding behavior.

I would explicitly evaluate this during the required local-history validation before deciding whether to aggregate consecutive flat readings into calibration spans.

## Verification limits

This was a read-only static review. I did not modify files, execute `scripts/check.sh`, benchmark the implementation or create a temporary history copy.

The handoff reports 692 Swift tests, one skipped and zero failures. I have not independently reproduced those results. The rate comparison was against the supplied specification.

## Final decision

**FAIL — B1 requires corrections before acceptance.**

The immediate blockers are **B1-01, B1-02 and B1-03**. They affect existing user-visible behavior and the correctness of the conversion itself. Address the remaining calculation and recording issues, add regression tests, and complete the required real-history calibration validation before B2 relies on this backend.
---

## Orchestrator ruling (2026-12-14)

Reviewer: Codex CLI gpt-6.3-astra, effort medium, read-only, scoped diff (the Claude reviewer path in codex-review.sh again wrote a 73-byte stub).

- B1-01..B1-11: ACCEPTED, fix all with regression tests as the reviewer's verification lines describe.
- B1-12: ACCEPTED. The builder's local-history numbers (5h 246 intervals, 553 pp/1,000 credits, MAD 127; weekly 107 intervals, 94.5 pp/1,000 credits, MAD 25) go into HANDOFF; add the full 13-row expected fixture.
- Zero-delta concern: ACCEPTED as B1-13 (MEDIUM). Calibrate over runs of consecutive samples that include flat (zero-delta) intervals, so tokens used while the rounded reading did not move are in the denominator; exclude a run when any interval in it grew with no local tokens (other device/web) or crosses a reset/account change. Re-run the local-history check and report old vs new numbers.
- Added B1-14 (HIGH, found by the orchestrator during B1 validation): on one test machine the Codex token buckets stopped being recorded shortly before a new version was installed (the recorder's Codex watermark stopped moving), and the Codex sessions folder there is a symlink to a removable external volume. Find the cause (removable-volume access lost after a reinstall, symlink handling, a scanner cap, or other), make a failed or empty Codex log scan visible (app log line and doctor), and fix what is in our code.
- Added B1-15 (MEDIUM): tests write to the real `~/Library/Application Support/QuotaPilot/logs/cli.log` (1,009 fake-codex lines on 2026-12-13). Isolate test logging.
