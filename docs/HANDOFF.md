# Handoff

## 0.11.0 (2026-12-22): shown as Coderation, repository renamed the same day

Branch `claude/coderation-brand`, based on 83dff3e (origin/main, 0.10.2). Spec and pass marks: `docs/rename-reduced-scope.md`. Only the display name, images, docs and site change; identifiers of installed copies stay (`scripts/tests/test_kept_identifiers.py`). Both updaters accept release links under `dwagwd/quotapilot` and `dwagwd/coderation`.

State on 2026-12-23: the first major Astra review (271615b) was FAIL with nine findings. Recheck round 1 (1241411, all gates green, Swift 849 tests, 1 skipped) was FAIL again: R02, R04, R06, R08 and R09 fixed; R01, R03, R05, R07, the pinned identifiers and two runbook checks incomplete; report `_reports/coderation/review-0.11.0-2.md` in the workspace root. The rest is fixed in the commit after 1241411 (list in `docs/WORKLOG.md`), not rechecked yet.

Next: `_cache/coderation-brand/gates/pipeline3.sh` (never between 04:30 and 05:10; the Mac restarts at 05:00) queues the full gates, Swift included, and starts recheck round 2 (`review-0.11.0-3.md`) only if they are all green. It never pushes. Read `pipeline.log` and `result.txt` beside it; a missing `result.txt` means the gates never ran. Round 2 is the last recheck: if it is not a PASS, the orchestrator rules on what is left instead of another fix round.

Not verified yet: Swift tests after these fixes, recheck round 2, and GitHub CI, which is the first and only run of the C#, PowerShell and installer changes. Order after that: review PASS, push, CI green, release 0.11.0, confirm updates, rename the repository the same day with the checks in `docs/releasing.md`. npm publish needs the owner's separate yes.

The full rename with data migration (branch `claude/rename-coderation-2`) failed its fourth review and is abandoned; do not continue it.

## 0.10.2 (2026-12-19): Windows fixes

Always on top, language-switch crash and card clipping fixed (spec addendum in `docs/TRAY-ICON-SPEC.md`, tests in `WindowsFixesTests.cs`, 915/915 pass). Contains 0.10.1 too; 0.10.1 was never pushed to main. Waiting on: owner approval to push main + tag, independent review, then release steps in `docs/releasing.md`. Open risk: no native Windows high-DPI check yet.

## 0.10.1 (2026-12-17): tray percentage icon

Spec: `docs/TRAY-ICON-SPEC.md`. Second review: CONDITIONAL PASS (five findings fixed). Recorded risk: the icon is rendered at 32 px only and scaled by the system (QP-06, low, suspected); no measurement yet on a real Windows or Linux desktop. Waiting on: the owner looks at the icon on a real Windows 11 taskbar. 0.10.0 is released; the older notes below about holding it are history.

Current state: branch `model-budget` (0.10.0 per-model budget and companion), local commits only, not pushed, VERSION not bumped. The release is on hold until a final recheck of the B4-R2 list passes. Details and the table of what is real: `docs/HANDOFF-model-budget.md`. Review history: `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md`.

Before any push: squash the branch history (earlier commits add private details; check with `python3 scripts/check-release.py --commits v0.9.22..HEAD`). The private patterns live outside the repository (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`).
