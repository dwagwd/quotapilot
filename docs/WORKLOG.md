# Work log (append only)

## 2026-12-15 · B4-R2 builder (Sonnet thread)

Done: the nine accepted items of the Astra recheck ruling (cache lock without cleanup, held account confirmation before a transition, private patterns outside the repository and a commit scan, one family allowlist for outputs, opaque ids for unknown windows, effective-exhaustion cache agreement and no caching of stripped results, invalidation against the displayed block, early return for the explicit Codex program, tighter end-to-end reset assertion).

Tests run: `scripts/check.sh` (swift test 830 run, 1 skipped, 0 failures; python unittest 108, OK; check-release OK; site and collector checks OK), `dotnet test desktop/QuotaPilotTray.Tests` (851 passed), `scripts/tests/test_release_hygiene.py` (12 OK), `scripts/check-release.py` OK, `check-release.py --commits v0.9.22..HEAD` reports 19 findings in old commits (expected until the squash).

Decisions: unknown window ids hash the plain id with the history install salt (read only, a per-process random value when no salt file exists); the checker scans every tracked file including itself, so generic patterns are built from fragments.

Next: final Astra recheck of the B4-R2 list; squash the history before any push.

## 2026-12-15 · B4-R3 builder (Sonnet thread)

Done: NEW-04 (held confirmation only from a current-account reading not older than the newest confirmation), NEW-05 (persistent install salt file, test-isolated), NEW-06 (live-window filter in UsageCore, used by the widget and the status path), QP-A-4 plan fields (only catalog plans, else null). Each has its own regression test (see HANDOFF-model-budget.md).

Tests run: check.sh green (swift test 836 run, 1 skipped, 0 failures; python 108 OK; release check, site and collector OK); dotnet test 851 passed; test_release_hygiene 12 OK; check-release --commits 20d8151..HEAD 0 findings.

Decisions: a separate `install-salt` file rather than the history salt, so output ids never depend on history recording; tests get a throwaway folder when `QUOTAPILOT_HOME` is unset.

Next: recheck of these four items only; squash the history before any push.

## 2026-12-15 · B4-R4 builder (Sonnet thread)

Done: NEW-07 (install-salt initialisation under a dedicated lock file `install-salt.lock`, non-cleanup HistoryLock mode, re-read under the lock, atomic 0600 publish, empty or malformed file repaired), NEW-08 (a reset-less window is not "new" in the displayed-block comparison), NEW-09 (tests that can reach the salt inject one explicitly through `IsolatedInstallSalt`; XCTest detection kept as fallback).

Tests run: `scripts/check.sh` exit 0; `dotnet test desktop/QuotaPilotTray.Tests` 851 passed; `check-release.py` OK; `check-release.py --commits 714f101..HEAD` 0 findings; no install-salt file in the real app support folder afterwards.

Decisions: the salt lock never removes anything; when the lock cannot be taken the value is random for the process only.

Next: recheck of these three items; squash the history before any push.
