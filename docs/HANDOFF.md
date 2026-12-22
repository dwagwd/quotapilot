# Handoff

## 0.11.0 (2026-12-22): shown as Coderation, repository renamed the same day

Branch `claude/coderation-brand`, based on 83dff3e (origin/main, 0.10.2). Spec and pass marks: `docs/rename-reduced-scope.md`. Only the display name, images, docs and site change; identifiers of installed copies stay (`scripts/tests/test_kept_identifiers.py`). Both updaters accept release links under `dwagwd/quotapilot` and `dwagwd/coderation`.

A detached script (`_cache/coderation-brand/gates/pipeline.sh` in the workspace root) queues the gates and, only if they are all green, starts the Astra review once Codex quota returns (23:35). It never pushes. To resume: read `pipeline.log` and `result.txt` beside it, then `_reports/coderation/review-0.11.0-1.md`. A missing `result.txt` means the gates never ran. The script stops if the branch changes after the gates.

Gates at 3197e04: Swift 847 tests, site and collector green; one Python test failed because its fixture lacked the site-data guard added in a7cd2f2 (main CI is red for the same reason). Fixture fixed; the non-Swift gates are rerun, the Swift result is reused because no Swift file changed since.

Not verified yet: that rerun, major Astra review, GitHub CI (the only proof for the C# and installer changes). Order: review PASS, push, CI green, release 0.11.0, confirm updates, then rename the repository the same day with the checks in `docs/releasing.md`. npm publish needs the owner's separate yes.

The full rename with data migration (branch `claude/rename-coderation-2`) failed its fourth review and is abandoned; do not continue it.

## 0.10.2 (2026-12-19): Windows fixes

Always on top, language-switch crash and card clipping fixed (spec addendum in `docs/TRAY-ICON-SPEC.md`, tests in `WindowsFixesTests.cs`, 915/915 pass). Contains 0.10.1 too; 0.10.1 was never pushed to main. Waiting on: owner approval to push main + tag, independent review, then release steps in `docs/releasing.md`. Open risk: no native Windows high-DPI check yet.

## 0.10.1 (2026-12-17): tray percentage icon

Spec: `docs/TRAY-ICON-SPEC.md`. Second review: CONDITIONAL PASS (five findings fixed). Recorded risk: the icon is rendered at 32 px only and scaled by the system (QP-06, low, suspected); no measurement yet on a real Windows or Linux desktop. Waiting on: the owner looks at the icon on a real Windows 11 taskbar. 0.10.0 is released; the older notes below about holding it are history.

Current state: branch `model-budget` (0.10.0 per-model budget and companion), local commits only, not pushed, VERSION not bumped. The release is on hold until a final recheck of the B4-R2 list passes. Details and the table of what is real: `docs/HANDOFF-model-budget.md`. Review history: `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md`.

Before any push: squash the branch history (earlier commits add private details; check with `python3 scripts/check-release.py --commits v0.9.22..HEAD`). The private patterns live outside the repository (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`).
