# B3 + B2-R review — FAIL

**Two HIGH findings block acceptance.** Both concern displaying another account’s budget. The implementation otherwise covers most of B3, but B2-R still accepts some malformed cache entries.

Reviewed branch `model-budget`, `12b48e3..85753b1`, including the supplied diff, surrounding implementation, specifications, companion-0.10 comparison, localization tables, and available screenshots. Read-only throughout.

| Severity | Confirmed | Suspected |
|---|---:|---:|
| CRITICAL | 0 | 0 |
| HIGH | 2 | 0 |
| MEDIUM | 4 | 1 |
| LOW | 3 | 0 |

## Findings

### B3-01 — HIGH — Confirmed — macOS account isolation

**Evidence** — `Sources/UsageWidget/main.swift:497–498,547–555,974–983,2103–2109`

The widget restores `history.account` from disk. `refreshBudget` treats that value as the live account, including during startup and unsuccessful login attempts.

A successful account switch also leaves `budgetBlock` and `statsModel.budget` intact. The refresh gate can defer replacement, and an outstanding computation for account A can publish after account B becomes active.

**Impact** — Stats and tooltips can expose account A’s model usage and remaining budget while B is active. Without a successful live account read, the exposure can persist beyond the handoff’s anticipated minute.

**Fix** — Track a separately confirmed live identity. Immediately invalidate both displayed blocks when identity changes or becomes unavailable. Associate background requests with an identity and generation, discard obsolete completions, and let identity changes bypass the ordinary refresh interval.

**Verification** — Test startup with persisted A and no login, A→B inside 60 seconds, A→B during a delayed computation, logout, and A→B→A. Assert that no obsolete block is published or displayed.

### B3-02 — HIGH — Confirmed — Tray budget window lifetime

**Evidence** — `desktop/QuotaPilotTray/TrayController.cs:271–274,306–312`; `desktop/QuotaPilotTray/UI/BudgetWindow.cs:19–34`

`OpenBudget()` creates an independent window from a snapshot. The controller retains no reference to it. Subsequent status updates change the card and menu state without updating or closing existing budget windows.

**Impact** — An open window continues displaying account A’s figures indefinitely after switching to B, receiving `unavailable`, or passing a quota reset. Disabling the menu does not remove the existing disclosure.

**Fix** — Manage the budget window through the controller. Update it on successful refreshes and immediately clear or close it when the account changes or the budget becomes unavailable. Remove references on close.

**Verification** — Open the window with A, deliver B, then an unavailable snapshot. Inspect the existing window after each transition. Repeat across a reset and with repeated menu activation.

### B2R-01 — MEDIUM — Confirmed — Strict cache decode remains incomplete

**Evidence** — `Sources/UsageCore/BudgetReport.swift:72–80,94–104,214–220,279–297,329–341`; `Sources/UsageCore/ModelBudget.swift:247–248`

The new decoder correctly rejects missing required keys and many wrong types. However:

- `recording: Recording?` permits a missing or null recording object, although the status producer supplies it.
- `usedPercent`, `remainingPercent`, and `observedAt` accept null through `BudgetNull`. The previous validator required numeric values.
- The decoded window receives no validation of its supported ID, window kind, or percentage range.

For example, replacing a valid cached window’s `usedPercent` with `null` leaves all current acceptance checks satisfied.

**Impact** — Malformed status entries can still be served. Some malformed readings pass checks that existed before B2-R. Refreshing `recording` after acceptance masks that particular defect without converting the malformed cache into a miss.

**Fix** — Define a strict status-cache representation with required recording and nonnullable current-reading fields. Enforce supported window identities and basic numeric invariants through typed decoding. Retain the existing account, freshness, and reset checks.

**Verification** — Extend `testStrictDecodeTurnsEveryIncompleteCachedBlockIntoAMiss` with missing/null recording, null current readings, unsupported window IDs and kinds, and out-of-range percentages. Assert recomputation through `statusBlock`, including a changed `generatedAt`.

### B3-03 — MEDIUM — Confirmed — macOS styled card tooltips omit budgets

**Evidence** — `Sources/UsageWidget/main.swift:436–448,609,1059–1077,1086`

Detailed card tooltips receive `budgetTooltip`. Compact and bars-style fields have their own tooltip assignments in `renderStyled`, which contain only the existing quota and model information.

**Impact** — Hovering directly over a Codex row in those styles does not provide the requested budget detail. The parent tooltip does not consistently compensate for a child’s explicit tooltip.

**Fix** — Append the corresponding budget text to the styled group and individual bar-row tooltips. Preserve the collapsed-card path.

**Verification** — Exercise detailed, compact, bars, and collapsed modes with both Codex windows and a non-Codex provider. Assert that the three expanded styles expose the appropriate estimate and collapsed content remains unchanged.

### B3-04 — MEDIUM — Confirmed — Refresh completion leaves stale macOS tooltips

**Evidence** — `Sources/UsageWidget/main.swift:603–617,1059–1077,1093,1641–1649,2103–2109`

Tooltip strings are constructed before the background refresh starts. Completion updates the stored block and Stats model, but does not rebuild the installed AppKit tooltip strings. The countdown normally updates individual labels without executing a full render.

**Impact** — Stats may show a new budget while the card still shows the previous result. Initial availability, expiry, and account-switch cleanup can wait for another unrelated render. Energy Saver also permits a 120-second polling interval.

**Fix** — Extract a side-effect-free tooltip refresh and invoke it on the main thread after accepting or invalidating a budget. Validate window expiry before presentation. Avoid invoking the full `render()` solely for budget completion because it also performs alert and recording work.

**Verification** — Complete a background computation without another poll or render. Assert immediate tooltip availability, then invalidate the block and assert immediate removal.

### B3-05 — MEDIUM — Confirmed — Estimate label can scroll out of view

**Evidence** — `Sources/UsageWidget/BudgetSection.swift:28–55`; `Sources/UsageWidget/StatsWindow.swift:50–54`; `desktop/QuotaPilotTray/UI/BudgetWindow.cs:22–34,46–70`; `docs/HANDOFF-model-budget.md:98`

Both UIs place the only estimate label at the top of each window’s section inside scrolling content.

**Impact** — With many models, a short viewport, or increased text size, the user can see conversion figures after the Estimate badge has scrolled away. This violates the explicit requirement to keep the estimate qualification visible wherever converted numbers appear.

**Fix** — Use a persistent or pinned estimate heading, or repeat the qualification alongside independently visible conversion groups.

**Verification** — Populate a long model list, reduce the viewport, and scroll through the outlook rows. Confirm the estimate qualification remains visible at every position containing conversions.

### B3-06 — MEDIUM — Suspected — Tray layout under long translations

**Evidence** — `desktop/QuotaPilotTray/UI/BudgetWindow.cs:22,59–67`; `desktop/QuotaPilotTray.Tests/BudgetTests.cs:130–141`

The outlook grid uses `*,Auto`, allowing the translated detail column to consume its preferred width before allocating space to the model name. The minimum window width is 400 pixels. The headless test examines text objects without checking their measured bounds.

**Impact** — Longer German, French, Spanish, or Italian outlook strings combined with long model IDs may compress the model name into an unreadable column or clip content.

**Fix** — Constrain the detail column or switch to stacked name/detail presentation below a width threshold.

**Verification** — Render all ten languages at minimum width, with large system text and long model identifiers. Assert positive usable widths, wrapping, and no horizontal overflow. This needs a real layout check before confirmation.

### B3-07 — LOW — Confirmed — Tray parser accepts unsupported schemas and invents a window type

**Evidence** — `desktop/QuotaPilotTray/Core/Budget.cs:27–30,48,120–124`; `desktop/QuotaPilotTray.Tests/BudgetTests.cs:54–68`

The parser accepts every schema starting with `quotapilot.budget/`, including `/9` and malformed suffixes. Missing or mistyped `window` defaults to `"5h"`, and every unfamiliar kind is displayed as five-hour.

**Impact** — An incompatible future format or damaged weekly entry can produce misleading labels and conversions.

**Fix** — Accept supported schema versions explicitly, tolerate additive fields within them, and skip unsupported window kinds. If a fallback is necessary, derive it from a validated ID.

**Verification** — Test `/1`, `/9`, an empty suffix, missing window kind on `codex:secondary`, and invalid window kinds. Confirm the rest of the status snapshot remains usable.

### B3-08 — LOW — Confirmed — Localization and numerical wording

**Evidence** — `Sources/UsageCore/BudgetLocalization.swift:25–33,53–56,75–78`; `desktop/QuotaPilotTray/Core/Budget.cs:105–107,129–133`

Placeholder coverage is complete, but several user-facing details need improvement:

- English produces “about 1 more turns” and “about 1 tokens.” Other languages have similar singular-form problems.
- Spanish `modelo fuera de la tarifa` is awkward and obscures the meaning of an unlisted model. Prefer `modelo no incluido en la tabla de tarifas`.
- Japanese `ウィンドウ`, Korean `창`, and Chinese `窗口` in the account-switch note can read as an application window. A quota period is clearer.
- Tray percentages and credits use invariant decimal formatting, causing inconsistent punctuation with macOS in decimal-comma languages.

**Impact** — Reduced linguistic clarity and cross-platform consistency. I found no obvious reversal of remaining versus used quota or other materially incorrect translation.

**Fix** — Add singular/plural formatting, clarify the quota-period terminology, and use the selected language’s numerical conventions.

**Verification** — Snapshot localized output for zero, one, two, fractional credits, and thousands in all ten languages.

### B3-09 — LOW — Confirmed — Tray close target lacks the requested minimum size

**Evidence** — `desktop/QuotaPilotTray/UI/BudgetWindow.cs:31–33`

The Close button uses padding without an explicit minimum 44-point target. Its size depends on the Avalonia theme and font.

**Impact** — The requested accessibility target is not guaranteed. The macOS section itself introduces no interactive controls.

**Fix** — Apply a minimum 44 × 44 logical-unit hit area to the tray button if enforcing the requested cross-platform target.

**Verification** — Inspect the arranged button bounds under Windows and Linux themes and confirm keyboard dismissal still works.

## Checks that passed

| Area | Result |
|---|---|
| B2-R structural decoding | Required nested keys, wrong-typed fields, fractional integers, and unknown-key removal are substantially improved. |
| Cache identity and expiry | Salted live-account key, 120-second TTL, future timestamp rejection, account scope, and reset expiry checks remain present. |
| macOS threading | History analysis runs on a utility queue. Published state changes return to the main queue. |
| Refresh gate | Busy flag and 60-second ordinary refresh gate are present. No obvious permanently stuck normal-return path. |
| Avalonia threading | Existing UI dispatch and awaited refresh flow are preserved. No confirmed cross-thread UI access introduced. |
| Tray menu | Disabled initially without a budget, updated on successful snapshots, and reconstructed from the last snapshot on language changes. Failed reads retain the last successful reading. |
| Display guards | Both implementations suppress conversion rows for `converted=false` and suppress unavailable blocks. The explicitly permitted sample-count line remains. |
| Residual | Correctly labelled “Unexplained by local logs” on both platforms. |
| Model names | Logged display name preferred, with canonical fallback. |
| Localization completeness | Independently checked all **24 Swift budget keys × 10 languages**, exact placeholder multisets, generated tray parity, and all ten menu labels. Passed. The handoff’s count of 25 includes the derived menu string. |
| HIG | System text styles, semantic colors, SF Symbols, 8-point layout rhythm, accessible bar/outlook labels, and no new animation. Reviewed supplied light/dark and insufficient-data screenshots. |
| Companion regression | No direct changes to Pilot, sharing, routing, reset detection, or notification algorithms. Collapsed macOS tooltip override and tray collapsed content remain intact. |

## Test coverage

The supplied `check-b3.log` confirms **768 Swift tests, one skipped, zero failures**. The builder reports **745 tray tests passed**. I did not rerun either build or test suite under the read-only restriction.

The new tests provide useful coverage of serialization, fake-account executable cache hits, localized presentation, insufficient data, tolerant parsing, and headless window construction.

The principal missing tests are:

1. Live macOS identity transitions and delayed asynchronous completion.
2. Existing tray windows during account changes, unavailable snapshots, and resets.
3. Actual tooltip installation across all card styles.
4. Null mandatory cache fields and semantic cache corruption.
5. Scrolled estimate visibility, measured localized layouts, and actual accessibility properties. The tray test named `TheWindowShowsEveryWindowWithItsEstimateLabelAndBarsHaveNames` checks visible text but never asserts bar automation names.

## Acceptance decision

**FAIL.** Resolve B3-01 and B3-02 before acceptance. B2R-01 also needs correction to satisfy the strict-cache requirement. Recheck the display and lifecycle findings with targeted regression tests before advancing B3 as approved to B4.
---

## Orchestrator ruling (2026-12-14), fix round 1 of 2

Reviewer: Codex CLI gpt-6.3-astra, effort medium, scoped diff 12b48e3..3995534.

- B3-01, B3-02 (HIGH): ACCEPTED. Identity + generation on macOS (clear on change/unknown, discard stale completions, identity change bypasses the gate); tray budget window owned by the controller, refreshed on good snapshots and cleared/closed on account change, unavailable or reset.
- B2R-01: ACCEPTED. Required `recording`, non-null current readings, supported window id/kind and 0–100 ranges enforced in the strict cache type.
- B3-03, B3-04, B3-05: ACCEPTED (B3-05: pin the Estimate label or repeat it next to each converted group).
- B3-06: ACCEPTED as a layout fix (stacked name/detail below a width threshold) with a measured-bounds headless test; real-desktop check stays in the release test.
- B3-07, B3-08, B3-09: ACCEPTED (B3-08: plurals where the language has them, 用量期間/期間 style wording for the account note, locale number formatting in the tray).
- Housekeeping done by the orchestrator: a late B2 commit (85753b1) that only added 20 old untracked review prompt files was un-committed (they stay untracked, as before). No code change.
