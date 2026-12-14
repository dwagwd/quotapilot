# QuotaPilot 0.10.0 — Final Astra re-verification

**Release recommendation — HOLD.** Confirmed HIGH issues remain in account attribution, cache locking and output privacy.

Reviewed `6761b0f..da0dffc` on `model-budget`, including all four specified commits and the complete round-2 ruling. Inspected 529 tracked files for workstation identifiers. No builds, tests or repository modifications.

Paths below abbreviate `Sources/UsageCore/` as `Core/`, `Sources/UsageWidget/` as `Widget/`, `Sources/QuotaPilotCLI/` as `CLI/`, and `desktop/QuotaPilotTray/` as `Tray/`.

## Six required fixes

| ID | Status | Evidence and remaining action |
|---|---|---|
| R2-1 · QP-A-5 — Reached limits | **PARTIAL** | `Core/UsageHistory.swift:381–385`, `Core/BudgetReport.swift:294–316,408–453,493–499`. Production propagation and cold reconciliation work. Cache agreement still compares the explicit flag differently from effective exhaustion, and accepts missing live windows. See NEW-01. Normalize availability identically and require matching window coverage. |
| R2-2 · macOS ordering | **PARTIAL** | `Widget/main.swift:978–991,1391–1395,2152–2173`, `Core/BudgetPanel.swift:181–192`. Recording now precedes computation. Invalidation skips newly appearing windows and reset transitions involving a missing timestamp. A retained projection can survive exhaustion after a window disappears and returns. Compare against the displayed block as well as previous readings. |
| R2-3 · QP-A-1/2 — Account isolation | **PARTIAL** | `Core/UsageHistory.swift:477–481,570–594,617–618`, `Core/CodexAccountTimeline.swift:42–81`. Stamping requires subsequent confirmation, and recorded conflicting boundaries are rejected. Deduplication can still erase conflicting evidence. See account trace below. |
| R2-4 · QP-A-10 — Cache lock | **PARTIAL** | `Core/BudgetReport.swift:463`, `Core/HistoryIO.swift:73–76,93–95`. An existing directory is rejected initially, but a directory appearing between the two filesystem checks still reaches recursive removal. **HIGH data-loss risk.** Guard the entire cleanup loop with `legacyDirectory`, or remove cleanup from this acquisition path altogether. |
| R2-5 · Public identifiers and workstation privacy | **PARTIAL** | `CLI/main.swift:533,551–552,590–597`, `scripts/check-release.py:28–29,38–40`, `scripts/tests/test_release_hygiene.py:89`. Both output sanitization and tracked-file privacy remain incomplete. See QP-A-4 and QP-A-6. |
| R2-6 · End-to-end regression coverage | **FIXED** | `Tests/UsageCoreTests/EndToEndBudgetTests.swift:23–76,91–168`. Real transport decoding, production adapter, recording, simulated recording failure, warm cache, exhaustion, account switching and return are covered. The reset assertion at line 134 is weak because an absent window also passes. |

### Account attribution — remaining HIGH

A concrete sequence still defeats the timeline:

1. Account A has an existing primary reading.
2. A repeats that reading unchanged within the heartbeat. The recorder updates its confirmation time but suppresses the sample.
3. Account B reports another window at that same timestamp. Its transition is recorded.
4. The persisted timeline sees B alone at the disputed timestamp and can select B as the latest unambiguous account.

`Core/UsageHistory.swift:575–588` advances account state before deciding whether to append the sample. `Core/CodexAccountTimeline.swift:30–36,49–58` can only detect conflicts present in persisted history. `Core/ModelBudget.swift:392–402` consumes that decision.

**Smallest fix:** preserve provider-wide confirmation evidence independently of per-window deduplication, including equal-time conflicts. Add a regression using unchanged A and a different B window at the same timestamp.

The added transition test at `Tests/UsageCoreTests/SecondRoundAccountTests.swift:37–46` uses the same window for A→B→A, which already changes its per-window account.

## PARTIAL remainders

| ID | Status | Evidence and remaining action |
|---|---|---|
| QP-A-4 | **PARTIAL** | `Core/ModelAccounting.swift:98–108`, `Core/CompanionMood.swift:79–81`, `CLI/main.swift:590–597`, `Widget/main.swift:2001–2024,2997–2999`, `Core/HistoryCommand.swift:439–445`. GPT suffixes are restricted, but arbitrary Claude/Gemini/Grok suffixes and plain private window names still pass. CLI text, macOS UI/status and history export still echo raw identifiers. **HIGH privacy exposure.** Apply strict allowlists at every output boundary, including export. |
| QP-A-12 | **FIXED** | `Core/CompanionMood.swift:113–117`, `Tray/Core/CompanionMood.cs:174–178`, `Tray/TrayController.cs:369–398`. Both implementations require a fresh, exact, usable matching reading. Both failure branches reconcile resets. New matching tests exist in `CompanionMoodTests.swift:127` and `CompanionMoodTests.cs:21`. |
| QP-A-16 | **FIXED** | `Core/BudgetReport.swift:162–172`, `Core/BudgetPanel.swift:64–65`, `Tray/Core/Budget.cs:96–105`. Negative token estimates are rejected, credits use the specified tolerance, and direct Swift panel construction validates semantics. Shared fixture additions cover the requested cases. |
| QP-A-18 | **FIXED** | `Core/AgentTokenLedger.swift:557–561`. Every successful backward-probe read adds its actual byte count. |
| QP-A-19 | **FIXED** | `Sources/UsageTransport/Doctor.swift:24–25,35–36,145–148`, `Core/UsageHistory.swift:135–137`. Doctor uses the recording marker and environment setting to suppress inappropriate lag warnings. |
| QP-A-21 | **PARTIAL** | `Tests/UsageCoreTests/BudgetCommandTests.swift:478–515,774,811,829`, `Sources/UsageTransport/Client.swift:137–149,227–228`. Missing-home overrides are removed. Assertions inspect environment strings and reported output, without establishing actual filesystem isolation. Candidate discovery still lists version-manager directories before honoring explicit overrides. Move the override return before discovery and assert accessed paths through an instrumented filesystem where feasible. |
| QP-A-6 | **PARTIAL** | `scripts/release_files.py:18–29`, `scripts/check-release.py:28–29,38–40`, `scripts/tests/test_release_hygiene.py:89`, `docs/PLAN-model-budget.md:5`. Git enumeration now fails closed in a checkout. The tracked checker and its tests reproduce real owner, login, disk and workspace identifiers, and the plan retains the checkout directory name. Remove those literals using generic patterns and synthetic fixtures. |

## New defects introduced in this round

### NEW-01 — MEDIUM · Confirmed — Reconciled cache can conceal recovery

**Evidence:** `Core/BudgetReport.swift:350,421–429,435–453,493–499`.

Reconciliation removes a window when recorded and live cycles disagree. The resulting empty or incomplete block is cacheable. Subsequent cache agreement iterates only stored windows, so a newly recorded valid live window can remain absent for 120 seconds.

Additionally, a live reading at 100% with `limitReached == false` is reconciled to `true`, then rejected on its next cache lookup.

**Fix:** compare effective exhaustion consistently and reject cache entries missing a live budget window. Avoid caching results temporarily stripped because history lagged the poll.

### NEW-02 — MEDIUM · Confirmed — Sanitized window IDs collide

**Evidence:** `Core/CompanionMood.swift:67–76`, `CLI/main.swift:533`, `Tray/Core/QuotaAlerts.cs:86–93,177–179`.

Distinct provider windows outside the allowlist become the same `<agent>:other` identifier. For example, multiple Antigravity buckets share an ID. The tray keys pace and alert-cycle state by that identifier, allowing one window to affect another's alerts.

**Fix:** retain approved product identifiers and assign distinct, stable, privacy-safe opaque identifiers to unknown windows consistently across consumers.

### NEW-03 — HIGH · Confirmed — Privacy checker republishes protected details

**Evidence:** `scripts/check-release.py:28–29,38–40`, `scripts/tests/test_release_hygiene.py:89`, `scripts/release_files.py:4–8,36–52`.

Commit `060241a` introduces the actual workstation identifiers into two tracked, exportable scripts. The checker explicitly exempts both scripts from inspection.

**Impact:** the public source inventory still discloses the information the ruling required removed.

**Fix:** replace real literals with generic detection patterns and fictitious examples. Verify the complete tracked inventory independently of checker exclusions.

## Accepted-risk documentation

**Verified** at `docs/HANDOFF-model-budget.md:19`. It documents inherited Windows ACLs, stream-only tray truncation, and the deferred cold-path benchmark with the earlier 824 ms measurement. These risks were excluded from implementation review as requested.

## Verdict — FAIL

Hold 0.10.0 under the orchestrator’s final-round ruling. The remaining HIGH findings include account-boundary ambiguity, reachable recursive cache-lock deletion, raw identifier disclosure and tracked workstation information.

The handoff’s assertion that all required fixes are complete is unsupported by the reviewed HEAD.

---

## Orchestrator ruling and re-plan (2026-12-15)

The round-2 rule applies: a HIGH is still open after two fix rounds, so 0.10.0 is held and the remaining work is re-planned instead of patched a third time. The re-plan narrows each item to a single, testable change and is done by a fresh builder.

Rulings:

- R2-4 cache lock: ACCEPTED (HIGH). The budget cache lock path performs no cleanup at all; a stale lock is simply not taken.
- R2-3 account attribution: ACCEPTED (HIGH). Before recording a provider-wide transition, persist the previous account's unpersisted confirmation sample; equal-timestamp different accounts are ambiguous. Regression: unchanged A + different window of B at the same timestamp.
- NEW-03 / QP-A-6: ACCEPTED (HIGH). Tracked files hold only generic patterns and fictitious fixtures. Real literals live in an untracked local pattern file outside the repo (env `QUOTAPILOT_PRIVATE_PATTERNS`, default under the user config folder); the checker scans every tracked file with no exemptions and also scans the commits to be pushed. The branch history is squashed before push so no pushed commit contains the literals.
- QP-A-4: PARTIALLY ACCEPTED. In scope for 0.10.0: every output added or changed by this release (budget JSON, panel, cache, companion CLI text and JSON, status --json models/windows) uses the allowlist, with the same suffix list for all families. Out of scope, recorded as risk: pre-0.10 local-only surfaces (menu labels, user-requested history export) that show the user's own provider names on the user's own machine; follow-up after release.
- NEW-02: ACCEPTED. Unknown windows get a stable opaque id `<agent>:x<8 hex of salted hash>`, used by every consumer.
- NEW-01 / R2-1: ACCEPTED. Cache agreement uses effective exhaustion on both sides, rejects an entry missing a live window, and stripped results are not cached.
- R2-2: ACCEPTED. Invalidation compares against the displayed block, so new, vanished or reset-without-timestamp windows invalidate.
- QP-A-21: override return moves before discovery; instrumented filesystem assertion DEFERRED (risk: test-only).
- R2-6: tighten the reset assertion so an absent window fails.

Next: one fresh-builder round, then a final Astra recheck of this list only. If a HIGH is still open, the decision on how to ship goes to the maintainer.
