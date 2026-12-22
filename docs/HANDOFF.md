# Handoff

## 0.11.0 (2026-12-22): shown as Coderation, repository renamed the same day

Branch `claude/coderation-brand`, based on 83dff3e (origin/main, 0.10.2). Spec and pass marks: `docs/rename-reduced-scope.md`. Only the display name, images, docs and site change; identifiers of installed copies stay (`scripts/tests/test_kept_identifiers.py`). Both updaters accept release links under `dwagwd/quotapilot` and `dwagwd/coderation`.

State on 2026-12-23: gates were all green at 271615b (Swift 847 tests, 1 skipped). The first major Astra review of that commit is **FAIL**: 1 high (R01), 6 medium, 2 low; report `_reports/coderation/review-0.11.0-1.md` in the workspace root. All nine are fixed in the commit after it (list in `docs/WORKLOG.md`), not rechecked yet.

Next: run `_cache/coderation-brand/gates/pipeline2.sh` detached (never between 04:30 and 05:10; the Mac restarts at 05:00). It queues the full gates, Swift included, and starts the Astra recheck (`review-0.11.0-2.md`) only if they are all green. It never pushes. Read `pipeline.log` and `result.txt` beside it; a missing `result.txt` means the gates never ran.

Not verified yet: Swift tests after the fixes, the recheck, and GitHub CI, which is the first and only run of the C#, PowerShell and installer changes. Order after that: review PASS, push, CI green, release 0.11.0, confirm updates, rename the repository the same day with the checks in `docs/releasing.md`. npm publish needs the owner's separate yes.

The full rename with data migration (branch `claude/rename-coderation-2`) failed its fourth review and is abandoned; do not continue it.

## 0.10.2 (2026-12-19): Windows fixes

Always on top, language-switch crash and card clipping fixed (spec addendum in `docs/TRAY-ICON-SPEC.md`, tests in `WindowsFixesTests.cs`, 915/915 pass). Contains 0.10.1 too; 0.10.1 was never pushed to main. Waiting on: owner approval to push main + tag, independent review, then release steps in `docs/releasing.md`. Open risk: no native Windows high-DPI check yet.

## 0.10.1 (2026-12-17): tray percentage icon

Spec: `docs/TRAY-ICON-SPEC.md`. Second review: CONDITIONAL PASS (five findings fixed). Recorded risk: the icon is rendered at 32 px only and scaled by the system (QP-06, low, suspected); no measurement yet on a real Windows or Linux desktop. Waiting on: the owner looks at the icon on a real Windows 11 taskbar. 0.10.0 is released; the older notes below about holding it are history.

Current state: branch `model-budget` (0.10.0 per-model budget and companion), local commits only, not pushed, VERSION not bumped. The release is on hold until a final recheck of the B4-R2 list passes. Details and the table of what is real: `docs/HANDOFF-model-budget.md`. Review history: `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md`.

Before any push: squash the branch history (earlier commits add private details; check with `python3 scripts/check-release.py --commits v0.9.22..HEAD`). The private patterns live outside the repository (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`).
