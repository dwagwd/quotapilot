# Coderation 0.12.0 — Third major release review

**Verdict: FAIL — hold the release.**

Reviewed `03ad802` against `origin/main` and the two intervening commits since `f843ab0`. The supplied diff matches the workspace, with 17 files changed, 1,216 additions and 21 deletions.

The fixes resolve most of the second review's findings. Two high-severity valuation defects remain, and the fractional-time-zone correction introduces a compatibility regression.

## Part 1 — Reassessment

| Finding | Status | File evidence |
|---|---|---|
| UM-01 Account transitions | **FIXED** | `UsageInsights.swift:98–107` excludes contradictory timestamps before selecting segment endpoints or baselines. |
| UM-02 Reset detection | **PARTIAL** | `UsageInsights.swift:126,143` preserves resets across completed segments. Line 125 still discards a known future reset after a long gap. |
| UM-03 Claude organizations | **PARTIAL** | `UsageInsights.swift:60–71` verifies window and percentage and considers recorded cross-window boundaries. Organization changes between polls can remain invisible. |
| UM-04 Unpriced coverage | **FIXED** | `StatsInsightsView.swift:47–55` displays both exclusion counts. `StatsLocalization.swift:12–13` supplies all ten translations. |
| UM-07 Fractional time zones | **PARTIAL** | `UsageStatsStore.swift:64–67,242–263` corrects newly booked quarter-hour rows but misinterprets legacy hourly buckets and retains hourly activity filtering. |
| UM-09 Memory | **FIXED** | `AgentTokenLedger.swift:471,520,560–564,644,713–717` drains temporary objects around scanner reads. The builder's release measurements substantiate the improvement. |
| UM-12 Empty-day hovering | **FIXED** | `StatsInsightsView.swift:118–122` clears selection on exit, failed conversion, outside-plot movement and empty dates. |
| UM-13 Menu tooltips | **FIXED** | `UsageWidget/main.swift:1425,1439` preserves explanatory text and dates during refresh. |
| UM-14 JSON price dates | **FIXED** | `QuotaPilotCLI/main.swift:817,896–898,1328–1329` supplies both fields. Independently confirmed using the release binary. |
| UM-15 English CLI dates | **NOT FIXED — accepted decision** | `QuotaPilotCLI/main.swift:262` consistently selects English. Revised `SPEC-usage-monitor.md:92` explicitly permits this. Closed as a requirement change. |
| UM-16 Future-dated events | **PARTIAL** | `QuotaPilotCLI/main.swift:213` supplies the upper bound, but `UsageInsights.swift:267–286` applies it after deduplication. |

**Summary — 6 fixed, 4 partial, 1 intentionally rejected and accepted.**

## Part 2 — Remaining defects and regressions

### High — UM-02: A long gap can erase a known future reset

**Evidence — `UsageInsights.swift:118–126,143–146`**

The previous consecutive-segment counterexample is fixed. The new regression test at `UsageInsightsTests.swift:312–322` passes.

However, the `hidden` branch still clears `knownReset` when restarting after a long gap, even when the previously recorded reset remains in the future.

Consider a five-hour window with these readings and priced token buckets between observations.

| Elapsed seconds | Used | Recorded reset |
|---:|---:|---:|
| 0 | 0% | 4,200 |
| 3,900 | 5% | Unknown |
| 4,500 | 10% | Unknown |
| 5,100 | 15% | Unknown |
| 5,700 | 20% | Unknown |

At 3,900 seconds, the gap exceeds one hour. Line 125 restarts the segment and clears the known reset.

The resulting calculation accepts three five-point segments, including the one crossing 4,200 seconds. It can publish a dollar estimate despite A2 requiring exclusion of that crossing segment.

**Required correction:** Preserve a still-valid known reset when restarting solely because of an observation gap. Add this regression fixture.

### High — UM-03: Organization switches between polls can still contaminate estimates

**Evidence — `UsageInsights.swift:60–71`, `ClaudeDesktopUsage.swift:149–176,464–465`, `UsageWidget/main.swift:718–725,1669`, `QuotaPilotCLI/main.swift:341,1277`**

The estimator correctly rejects unmatched desktop observations already present in usage history.

However, the desktop parser filters out every organization except the newest one before returning anchors. Both the history recorder and the new valuation callers consume this filtered result.

Consider a desktop file containing the following observations when Coderation next polls.

| Time | Organization | Five-hour usage | Weekly usage |
|---:|---|---:|---:|
| 0 | A | 0% | — |
| 600 | A | 5% | — |
| 900 | B | — | 70% |
| 1,200 | A | 10% | — |
| 1,800 | A | 15% | — |

If Coderation did not poll while B was current, B never reaches the recorded history. The parser returns all four A observations, and the estimator sees no contradictory mark. Tokens used during B's interval can contribute to A's valuation.

The new test at `UsageInsightsTests.swift:324–335` manually inserts the contradictory history record, so it cannot detect this case.

There is also unnecessary ambiguity in the matching tolerance at line 65. History preserves the original timestamp and percentage (`UsageHistory.swift:626–628`), yet observations differing by almost one second and half a percentage point can match.

**Required correction:** Preserve organization-change timestamps from the desktop file for boundary detection without persisting organization identifiers. Verify the behavior with a real two-organization parser fixture and tighten observation matching.

### Medium — UM-07: Legacy hourly history can disappear from cost reports

**Evidence — `UsageStatsStore.swift:57–67,238–265`, `ModelAccounting.swift:184–201`**

The new midnight test passes for newly recorded events.

The compatibility issue is that `modelSpan` derives bucket width entirely from the querying time zone. A legacy hourly bucket in Kolkata is consequently treated as lasting 15 minutes.

For example:

| Item | Local time |
|---|---|
| Legacy hourly bucket | 23:30–00:30 |
| Actual recorded event | 00:10 |
| Query begins | 00:00 |
| Inferred bucket end | 23:45 |

The event disappears from `dailyModelUsage` and `statsInput`. The new `providerStart` adjustment also excludes the corresponding provider hour, preventing fallback recovery.

This contradicts the legacy-hourly compatibility statement in `SPEC-usage-monitor.md:87`. Changing time zones after recording creates a similar problem.

Additionally, `UsageStatsStore.swift:246–250` still counts every activity slot in the overlapping hour. A 23:50 event can therefore contribute active minutes to today's report despite its tokens being excluded.

The statistics window can also show different token populations in its headline and cost report because `StatsWindow.swift:105–109` continues to obtain headline totals from hourly storage.

**Required correction:** Persist or otherwise distinguish bucket widths, handle legacy storage explicitly, and filter boundary activity slots consistently. Add a legacy-store fixture and assertions covering both sides of midnight, including active minutes.

### Low — UM-16: Future duplicates can change in-range totals

**Evidence — `UsageInsights.swift:267–286`, `AgentTokenLedger.swift:129–142,684`**

The upper bound excludes standalone future events. Deduplication still executes before range filtering and merges usage into the first occurrence.

A valid Claude call containing 10 output tokens followed by a future-dated rewrite with the same message and request identifiers containing 100 tokens produces an in-range row containing 100 tokens.

Reversing their order can remove the valid call entirely.

The test at `UsageInsightsTests.swift:347–350` covers a standalone future event only.

**Required correction:** Apply both time bounds before merging duplicate events. Test both input orders.

### Low — New regression: An entirely ambiguous window can produce an empty valuation row

**Evidence — `UsageInsights.swift:82–87,98–101,155–157`**

The initial eligibility check precedes ambiguity filtering.

If the primary window has only an A observation contradicted by a simultaneous secondary B observation, and a later secondary observation confirms A, the primary window passes the first eligibility check. All its readings are then rejected inside `measure`, which still returns a zero-segment `WindowValue`.

This does not produce an incorrect dollar amount, but partially reintroduces the empty-row behavior addressed by UM-08.

Move the final eligibility check after ambiguity filtering.

### Low — Release documentation is stale

`docs/WORKLOG.md:302–306` still records the failed fractional-zone assertion, its removal, approximately 4 GB memory consumption and an explicit instruction against releasing.

The assertion is now present at `UsageInsightsTests.swift:344` and passed independently. The builder also supplied newer memory measurements.

Append the current verification results before release handoff.

## Builder's answers

**UM-15 — Accepted.** The CLI-wide English-language policy is internally consistent, and revised D1 explicitly documents it. I would not require localized CLI dates for 0.12.0.

**UM-09 — Accepted.** The implementation matches the reported cause. `Portable.swift:15–21` also confirms the autorelease helper has a platform-neutral fallback.

| Release workload | Before | After |
|---|---:|---:|
| `stats --by day --hours 168` | 4.0 GB | 138 MB |
| `stats --by project --hours 168` | 4.1 GB | 190 MB |

These builder-supplied measurements resolve the previous memory concern for the measured workload. The reported 60–85-second runtime remains a usability limitation, but I would not make it a release blocker.

## Verification performed

| Check | Result |
|---|---|
| Diff against `origin/main` | Confirmed, 17 files, +1,216/−21 |
| Diff since `f843ab0` | Confirmed, 10 files, +112/−31 |
| `git diff --check origin/main` | Clean |
| Existing macOS `UsageInsightsTests` bundle | 30 passed, 1 blocked by filesystem permissions |
| Four newly added regression tests | All passed |
| Existing `LocalizationCompletenessTests` bundle | 5 passed |
| All three `stats --by` JSON modes | Both price dates confirmed |
| `local stats --json` | Both price dates confirmed |
| `stats --json` and `value --json` | Both price dates confirmed |

The blocked test requires creating a temporary Claude project directory. The read-only sandbox denied that operation.

The builder reports 893 tests, one skipped, zero failures and a successful release build. I did not rebuild, access personal usage logs, independently benchmark memory, exercise physical pointer movement, or verify Linux and Windows builds. The remaining counterexamples are source-level traces.

## Release recommendation

**Do not tag 0.12.0 on `03ad802`.**

Before release:

1. Resolve the known-reset and desktop-organization counterexamples with regression tests.
2. Correct legacy bucket compatibility and range consistency.
3. Filter events before deduplication and suppress entirely ambiguous valuation rows.
4. Update the worklog and require green release-platform CI.

The memory improvement and completed price-date integration are substantial. The remaining valuation defects still permit incorrect dollar estimates under identifiable conditions.
