# codex-usage-widget

<!-- session-log-rule 2026-12-14 -->
## Session handoff and work log (Danny 2026-12-14)

- Start of every session (Claude, Codex or any agent): read `docs/HANDOFF.md` (current state) and the latest entries at the bottom of `docs/WORKLOG.md` before doing anything else.
- Before ending a session or handing off: append one entry to the bottom of `docs/WORKLOG.md` with date, session/thread, what was done, tests run and their real results, decisions, and the next step. Update `docs/HANDOFF.md` when the current state changed.
- WORKLOG is append-only: never rewrite or delete earlier entries. Commit both files locally with the work.
