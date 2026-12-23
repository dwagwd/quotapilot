# Delivery spec: Cursor is now Grok Build (planned for 0.11.2)

## Facts, checked 2026-12-23
- Cursor was renamed on 2026-11-30: the app is the "Grok Build desktop app", the terminal product (`grok`) is the "Grok Build TUI". https://forum.cursor.com/raw/179623
- Team Admin API is unchanged for us: `POST https://api.cursor.com/teams/spend`, Basic auth, same fields we read (`teamMemberSpend`, `email`, `spendCents`, `effectivePerUserLimitDollars`, `subscriptionCycleStart`). No end date for the host given. https://docs.grok.com/build/agents-window/account/teams/admin-api
- The TUI home is still `~/.grok` or `GROK_HOME`. https://docs.grok.com/build/settings/reference
- Legacy Cursor plans keep working; new plans are Free/Plus/Premium/Super/Ultra. https://docs.grok.com/build/agents-window/account/pricing/legacy-cursor-plans
- Not confirmed: the installed app's file name, whether the desktop app still uses `~/.cursor`, and whether TUI 2.0 still writes `logs/unified.jsonl` in the format we parse.

## Changes
1. Shown name of id `cursor`: "Grok Build". Text that explains it says "Grok Build (formerly Cursor)" once.
2. Shown name of id `grok` (terminal): "Grok Build TUI", so the two never look the same.
3. Install detection also accepts `Grok Build.app` in both Applications folders; `Cursor.app` and `.cursor` stay.
4. macOS, CLI, Windows and Linux tray, every language, README x8, docs/providers.md, skill text, collector prompts.
5. Unchanged: ids `cursor`/`grok`, `cursor.json`, saved pins and rules, history, `scripts/cursor-collector.py`, the API host. `site/` waits for the owner.

## Acceptance
- Old settings (pin `cursor`, rule `cursor`, a stored `cursor.json`, old history) load and show the same numbers under the new name: tests on Swift and C#.
- No product text says only "Cursor" outside history, the "formerly" notes and the kept ids: scripted search, 0 hits.
- `cursor` and `grok` have different names in every language and every list: test.
- Detection: tests for old app, new app, both, neither.
- TUI 2.0 log format: no real 2.0 log is available here, so the limitation is stated in docs/providers.md.
- check.sh, CI and Desktop green; screenshots of the card and settings; independent review PASS.
