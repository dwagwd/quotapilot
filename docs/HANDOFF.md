# Handoff

## 0.10.1 (2026-12-17): tray percentage icon

Spec: `docs/TRAY-ICON-SPEC.md`. Second review: CONDITIONAL PASS (five findings fixed). Recorded risk: the icon is rendered at 32 px only and scaled by the system (QP-06, low, suspected); no measurement yet on a real Windows or Linux desktop. Waiting on: the owner looks at the icon on a real Windows 11 taskbar. 0.10.0 is released; the older notes below about holding it are history.

Current state: branch `model-budget` (0.10.0 per-model budget and companion), local commits only, not pushed, VERSION not bumped. The release is on hold until a final recheck of the B4-R2 list passes. Details and the table of what is real: `docs/HANDOFF-model-budget.md`. Review history: `docs/RECHECK-2026-12-14-astra-0.10.0-r2.md`.

Before any push: squash the branch history (earlier commits add private details; check with `python3 scripts/check-release.py --commits v0.9.22..HEAD`). The private patterns live outside the repository (`QUOTAPILOT_PRIVATE_PATTERNS`, default `~/.config/quotapilot/private-patterns.txt`).
