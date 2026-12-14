# B3 + B2-R re-verification — CONDITIONAL PASS

Reviewed `89453ea..5fcfe67` (`HEAD`), read-only, limited to the ten specified findings and their ruling.

**6 FIXED · 4 PARTIAL · 0 NOT FIXED**

Both original cross-account disclosure paths have been addressed. The strict-cache correction is complete. Four residual issues remain, including tray reset handling when refreshes fail.

## Findings

| Finding | Severity | Verdict | Evidence and assessment |
|---|---|---|---|
| B3-01 | HIGH | **FIXED** | `Sources/UsageCore/BudgetPanel.swift:142–177`, `Sources/UsageWidget/main.swift:549–555,982,2124–2143`. Separate live identity, immediate invalidation, generation checks and refresh-gate bypass are implemented. Startup, logout, delayed completion and A→B→A have regression coverage. |
| B3-02 | HIGH | **PARTIAL** | `desktop/QuotaPilotTray/UI/BudgetWindowHost.cs:15–33`, `desktop/QuotaPilotTray/TrayController.cs:273–278,313–315,324–337`. The controller owns one window, replaces account figures and closes unavailable budgets. Expiry is evaluated only on successful refreshes or opening. Repeated failed reads can leave an existing window displaying expired figures indefinitely. The cross-account portion is fixed. |
| B2R-01 | MEDIUM | **FIXED** | `Sources/UsageCore/BudgetReport.swift:76–79,104,280–308`, `Tests/UsageCoreTests/BudgetCommandTests.swift:610–629`. Required recording and numeric readings, exact ID/kind pairing, percentage ranges and reset validation are enforced. Existing account and freshness checks remain. Eleven additional corruption cases exercise cache rejection. |
| B3-03 | MEDIUM | **FIXED** | `Sources/UsageWidget/main.swift:438–440,450,1063–1085,2101–2112`. Styled groups and individual bar labels use the shared budget tooltip path. Collapsed overrides supply empty window IDs. |
| B3-04 | MEDIUM | **PARTIAL** | `Sources/UsageWidget/main.swift:596–616,2101–2128,2138–2142`, `Sources/UsageWidget/StatsWindow.swift:73`. Completion and invalidation immediately rebuild tooltips. Expiry filtering works when strings are rebuilt, but the countdown depends on card visibility and quota freshness transitions. No independent budget-expiry invalidation guarantees removal from already-installed tooltips. |
| B3-05 | MEDIUM | **PARTIAL** | `Sources/UsageWidget/BudgetSection.swift:30–49`, `desktop/QuotaPilotTray/UI/BudgetWindow.cs:77–98`, `docs/HANDOFF-model-budget.md:117`. Badges are repeated beside the usage heading and remaining-credit line. A long list of bars or outlook rows can still scroll both badges out of view. The requirement for visible qualification wherever conversions appear remains unmet in that case. |
| B3-06 | MEDIUM | **FIXED** | `desktop/QuotaPilotTray/UI/BudgetWindow.cs:41,65–70,90–98`, `desktop/QuotaPilotTray.Tests/BudgetTests.cs:127–146`. Stacked name/detail presentation removes competing column widths. The ten-language headless test measures arranged bounds at width 400 with long identifiers. Real-desktop verification remains a release test as ruled. |
| B3-07 | LOW | **FIXED** | `desktop/QuotaPilotTray/Core/Budget.cs:28–36,50–51`, `desktop/QuotaPilotTray.Tests/BudgetTests.cs:54–77`. Exact `/1` schema and matching supported window kinds are required. Invalid entries are skipped without discarding the surrounding status. |
| B3-08 | LOW | **PARTIAL** | `Sources/UsageCore/BudgetPanel.swift:102–103`, `Sources/UsageCore/BudgetLocalization.swift:34–36,58,82–83`, `desktop/QuotaPilotTray/Core/Budget.cs:108–124,148–149`, `desktop/QuotaPilotTray/Core/Strings.generated.cs:2569`. Spanish and quota-period wording, localized tray decimals and singular forms are improved. Both platforms incorrectly display French zero remaining turns as **one**. |
| B3-09 | LOW | **FIXED** | `desktop/QuotaPilotTray/UI/BudgetWindow.cs:27,38–41`, `desktop/QuotaPilotTray.Tests/BudgetTests.cs:150–159`. Explicit 44 × 44 minimum dimensions and arranged-bounds assertions are present. Escape and cancellation remain available. |

## Remaining corrections

1. **B3-02:** Revalidate the open budget window against wall-clock reset times independently of successful status retrieval. Test expiry while consecutive reads fail.
2. **B3-04:** Invalidate installed budget tooltips when their own reset deadline passes, including while the card is hidden.
3. **B3-05:** Pin an estimate qualification or repeat it beside independently visible conversion rows. Verify scrolling with a long model list.
4. **B3-08:** Preserve the actual number in singular translations. The French zero branch currently selects a literal `environ 1 tour de plus`. Zero is a valid computed result (`Sources/UsageCore/ModelBudget.swift:323–326`). Add zero-count assertions on both platforms.

## New HIGH/CRITICAL regressions

**None identified** within the requested scope. The remaining B3-02 issue concerns expired-cycle figures. I found no surviving cross-account disclosure through the reviewed successful snapshot transitions.

## Verification limits

Builder-reported results are `check.sh` exit 0, 773 Swift tests with one skipped, and 768 tray tests passed. I inspected the implementation and regression tests without rerunning either suite or modifying the workspace.

## Acceptance decision

**CONDITIONAL PASS.** The original account-isolation blockers and strict-cache defect are resolved. Close the four partial findings in the remaining fix round before unconditional B3 approval and advancement to B4.
---

## Orchestrator ruling (2026-12-14), fix round 2 of 2

CONDITIONAL PASS accepted; the four partials are fixed in round 2:
- B3-02/B3-04 expiry: a timer at the earliest `resetsAt` of the shown windows (tray window and macOS tooltips/Stats) drops expired windows without waiting for a successful read.
- B3-05: one non-scrolling Estimate line pinned above the scrolling content (tray: outside the ScrollViewer; macOS: pinned section header), in addition to the existing badges.
- B3-08: French (and any language where 0 takes the plural) uses the plural for zero; test 0/1/2 for all ten languages.
Then B3 is approved without a further recheck if check.sh and tray tests are green; the B4 Astra major review covers these lines.
