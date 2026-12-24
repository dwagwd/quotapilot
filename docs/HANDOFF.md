# Handoff

## After 0.12.0 (unreleased)

- `doctor --json` reports `unlistedFolders` per source, as its text already does. Branch `claude/doctor-unlisted-folders`; add it to the CHANGELOG of the next version. No release for this alone.
- Same branch: `stats` warns when an agent's logs could not all be read and lists `incompleteSources` in its JSON; the health file is saved when a count changes.
- Same branch: Gemini reader corrections (`GEMINI_CLI_HOME`, subagents under their parent session, replies recorded without a model). Next version's plan and what is left: `docs/SPEC-0.13.0.md`; its open points are small. Independent review of these commits: PASS, six low findings (two fixed, the rest in the spec as 2.h).
- Same branch: prices by date (`DatedPrices.swift`): Gemini 3.8 Flash doubles on 2027-01-01, Gemini 4 Carbon and Argon cost half before 2026-12-01. Gemini 3.6 Flash is in the list too (same change). Independent review: PASS after a recheck; the low points left are in the spec (2.h). Four smaller Gemini models got their official price after that review (2.f; data and one test only). Release this before or soon after 2027-01-01.
- Same branch: window dollar estimate rebuilt (`WindowValue.swift`, `quotapilot value`, a section in the statistics window). Major review by Astra on 06eb7b1: FAIL (4 High, 5 Medium, 4 Low; report in the workspace root `_reports/coderation/review-0.13.0-astra.md`). All 13 are fixed in the next commit with tests; first recheck: 12 fixed, 2 partly, one new High (a window id whose length changed); these three are fixed too. Second recheck (the last round): FAIL, one new High (WV-11, resets seen before a length change were lost), fixed in code with a test but not yet reviewed. The estimate must not be released before an independent review of that fix; otherwise release 0.13.0 without section 3. Screenshots (3.18) with made-up figures, dark and light: workspace root `_reports/coderation/window-value-0.13.0/`.
  - Run on the owner's real history (3.17), 2026-12-25, release-mode build, after the review fixes: loading 0.14 s, computing 0.11 s. 75th over 25th percentile: Codex 5-hour 2.06 (138 segments), Codex weekly 2.74 (37), Claude weekly from the desktop app 2.41 (12); Claude 5-hour has 1 segment, so no amount. All under the limit of 3, all over 2, so each shows only a range.
  - Dropped: Codex 5-hour 4,552 for a reset and 58 for a drop, weekly 613 and 9. Almost all are idle readings at 0%, whose reset time slides along with the clock. Claude 5-hour 12 gaps and 9 drops, weekly 2 and 2.
  - 78 of 216 Codex 5-hour rises and 15 of 52 weekly ones had no tokens on this computer, so the plan is also used elsewhere and the figures are probably too low. The text says so.
- Branch `claude/actions-update`: every pinned GitHub Action moved to its Node 24 version; replaces Dependabot's pull request 1, which conflicts with main. It touches the site deployment workflow, so merge it when a site deployment can be watched.

## 0.12.0 (2026-12-24): usage by project, session, day and model

Released (tag `v0.12.0` at 68c3244). The major review ended with a PASS after two re-checks. Without the window dollar estimate (owner's decision; to be redone later). Gemini and Antigravity figures are not verified with real data.

## Website as a card wall (2026-12-24)

Branch `claude/site-card-wall`, from origin/main 350c2ea, merged with main 9158246. Live since 2026-12-24 13:20 Taipei (99ccd06), approved by the owner. Spec: workspace root `docs/SPEC-2026-12-24-coderation-card-wall.md`.

- Done: the home page in 8 languages. `site/scripts/home-cards.mjs` writes the price, date, plan and download cards into the HTML between two markers; `home.js` fills the two reset cards. The old home content lives at `/tools/`.
- Done: ranking and price pages as cards in 8 languages; major review 1 said FAIL (3 high, 8 medium, 4 low), all 15 findings answered. Report: workspace root `_reports/coderation-card-wall-2026-12-24/review-astra.md`.
- When a reset is only for some plans or runs out, add its time to `LIMITED_AT` or `USE_BY` in `site/assets/home-core.js` (a wording check catches the common cases).
- Final re-check (0ba8c7e) PASS, no open conditions. Live check: last entry of `docs/WORKLOG.md`. Next: watch visits and downloads.

## 0.11.3 (2026-12-24): log reading without filling the memory

Released 2026-12-24 (tag v0.11.3 on 7822987, Homebrew bottle 0b7afb9) under the standing release rule: major review PASS, GitHub green on the tagged commit. Only the memory fix for reading agent logs on macOS; spec `docs/SPEC-0.11.3-memory.md`, results in `docs/WORKLOG.md`. Upgrade from 0.11.2 tested on macOS, Linux and Windows.
R113-01, 02 and 04 (smaller readers with the same cause) are fixed on `claude/usage-monitor` (9e660b5), for 0.12.0. 

## Owner decisions of 2026-12-23, npm launcher and price table

On main and live since 2026-12-24 (350c2ea). No app version.

- Branch protection on main now requires the five jobs that really exist: `macos (macos-15)`, `linux (ubuntu-latest)`, `linux (ubuntu-24.04-arm)`, `windows`, `install-sh`. Administrators can still push directly. Pull requests that touch only `site/` get no such checks and need an administrator merge.
- The renamed homepage stays.
- npm: package `coderation` in `packaging/npm` (spec `docs/npx-wrapper-spec.md`). `quotapilot` on npm belongs to somebody else. It follows new releases by itself, so releases need no npm publish. Signing in and publishing is the owner's own step.
- Price table: `scripts/publish-site-data.sh` adds `Sources/UsageCore/ModelPrices.generated.swift` to the daily data commit when a price changed. The owner agreed to this on 2026-12-23. The scheduled job runs its own copy from another checkout, replaced with the version from main on 2026-12-24; replace it again whenever the script changes here.
- The usage monitor is 0.12.0 (see the top of this file).

- npm launcher and price table: recheck PASS (`_reports/coderation/review-npm-2.md`, workspace root).
- Price dates: "last checked" and "last changed" dates next to the model prices, homepage in 8 languages and the ranking and price comparison pages in en and zh. Reviews `review-dates-1.md` and `review-dates-2.md`, all findings closed. `priceDates` lives in `site/scripts/stamp-dates.mjs` and, word for word, in `site/assets/app.js`.

Next: the owner signs in to npm and publishes `packaging/npm`; then test `npx coderation` from the registry, add it to the README and update `docs/rename-reduced-scope.md`. Known: the Japanese homepage scrolls 4 px sideways at 390 px, not from the dates; handed to the site redesign.

## Usage monitor additions (branch `claude/usage-monitor`, later than 0.11.2; local only)

Usage by project, session or day, and a daily per-model chart. Spec: `docs/SPEC-usage-monitor.md` (B, C). The window dollar estimate (part A) was removed for 0.12.0 and is to be redone later (last version with it: `7945b59` on the local branch `claude/usage-monitor`; open findings UM-02 and UM-03 in `docs/REVIEW-2026-12-24-usage-monitor-astra3.md`).

## 0.11.2 (2026-12-23): Cursor shown as Grok Build

Released 2026-12-23 22:12 (Taipei) with its Homebrew bottle, under the standing release rule: third release review PASS (9 of 9 fixed), GitHub checks green on the tagged commit. Spec and pass marks: `docs/SPEC-0.11.2-grok-build.md`. Only shown names changed: `cursor` is "Grok Build", `grok` is "Grok Build TUI"; ids, files and the API address stay. Upgrade tests from 0.11.1 passed on Windows, macOS and Linux (`docs/WORKLOG.md`). Open: the installed Grok Build app name, its data folder and the TUI 2.0 log format are not confirmed from an official source or a real account; `scripts/gen-prices.py` is not part of the daily data job. The website is unchanged and waits for the owner.

## 0.11.1 (2026-12-23): Linux crash fix, links to the renamed repository

0.11.0 is released and the repository is `dwagwd/coderation` since 2026-12-23 12:18 local; never create a repository named `quotapilot` again, or the old addresses stop redirecting. Results: last entry of `docs/WORKLOG.md`. Branch `claude/coderation-brand` holds 0.11.1: `quotapilot update check` no longer crashes on Linux x64, visible links use the new address.

Next: full gates, major review, CI green, release as in `docs/releasing.md`, then `upgrade-test.yml` and `windows-clean-test.yml` from v0.11.0 to v0.11.1. Waiting on the owner: keep or restore the renamed homepage (no `site/` changes until then; a push to main touching `site/` or `collector/` deploys), the branch protection's two check names that no longer exist, and npm publish.

## 0.11.0 (2026-12-22): shown as Coderation, repository renamed the same day

Branch `claude/coderation-brand`, based on 83dff3e (origin/main, 0.10.2). Spec and pass marks: `docs/rename-reduced-scope.md`. Only the display name, images, docs and site change; identifiers of installed copies stay (`scripts/tests/test_kept_identifiers.py`). Both updaters accept release links under `dwagwd/quotapilot` and `dwagwd/coderation`.

State on 2026-12-23: the first major Astra review (271615b) was FAIL with nine findings. Recheck round 1 (1241411, all gates green, Swift 849 tests, 1 skipped) was FAIL again: R02, R04, R06, R08 and R09 fixed; R01, R03, R05, R07, the pinned identifiers and two runbook checks incomplete; report `_reports/coderation/review-0.11.0-2.md` in the workspace root. The rest is fixed in 7a88527 (all gates green, Swift 849 tests). Recheck round 2 (`review-0.11.0-3.md`) is CONDITIONAL PASS: pin two more identifiers (done in the next commit), GitHub CI green including the Windows installer tests, and the runbook gates.

Done since: review PASS, merged, released and renamed.

The full rename with data migration (branch `claude/rename-coderation-2`) failed its fourth review and is abandoned; do not continue it.

## 0.10.2 (2026-12-19): Windows fixes

Always on top, language-switch crash and card clipping fixed (spec addendum in `docs/TRAY-ICON-SPEC.md`, tests in `WindowsFixesTests.cs`, 915/915 pass). Contains 0.10.1 too; 0.10.1 was never pushed to main. Waiting on: owner approval to push main + tag, independent review, then release steps in `docs/releasing.md`. Open risk: no native Windows high-DPI check yet.

## 0.10.1 (2026-12-17): tray percentage icon

Spec: `docs/TRAY-ICON-SPEC.md`. Second review: CONDITIONAL PASS (five findings fixed). Recorded risk: the icon is rendered at 32 px only and scaled by the system (QP-06, low, suspected); no measurement yet on a real Windows or Linux desktop. Waiting on: the owner looks at the icon on a real Windows 11 taskbar. 0.10.0 is released; the older notes below about holding it are history.

Current state: branch `model-budget` (0.10.0 per-model budget and companion), local commits only, not pushed, VERSION not bumped. The release is on hold until a final recheck of the B4-R2 list passes. Details and the table of what is real: `docs/HANDOFF-model-budget.md`. Review history: `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md`.

Before any push: squash the branch history (earlier commits add private details; check with `python3 scripts/check-release.py --commits v0.9.22..HEAD`). The private patterns live outside the repository (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`).
