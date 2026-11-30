# Plan: quota router for every detected agent

Goal: the router mode and the per-task rules list every agent QuotaPilot detects (Antigravity, Cursor, Gemini, Grok, DeepSeek, ...),
not only Codex and Claude, with one behaviour on macOS, the CLI and the Windows/Linux tray.

## Design

- **Routable agent** = `{id, name, detected, hasQuota}`. `hasQuota` agents have quota windows (today: Codex, Claude, Antigravity,
  Cursor, from their windows) and take part in Automatic. Agents with only token logs or a balance (Gemini, Grok, DeepSeek, ...)
  are `detected` but not `hasQuota`: they can be chosen in a rule or as "<Agent> first", and Automatic never picks them, because
  with no remaining-quota number there is nothing to rank them by.
- Codex and Claude are always in the lists (so the long-standing choices never vanish); every other agent only when detected.
- **Router mode** options: Automatic, plus "<Agent> first" for each routable agent. Stored form: `auto`, `preferCodex`, `preferClaude`
  (unchanged) and `prefer:<id>` for others. Settings JSON keeps `routerMode` with legacy values only; another agent is written to a new
  key `routerPrefer` and `routerMode` is `auto`, so a 0.9.x app (strict enum decoding) never fails on new settings. `RouterMode` also
  decodes an unknown value as `auto`.
- **Rules**: `taskRules` is already `[String: String]`; any agent id is stored as is. 0.9.x reads unknown ids as Automatic.
- **Missing agent**: a rule/mode that names an agent that is no longer detected routes as Automatic (reason `ruleMissing`; for a mode,
  the preferred agent has no room so the normal fallback applies) and the UI shows "<Name> (not detected)"; the stored value is kept.
- **status --json** `router.routable`: `[{id, name, detected, hasQuota}]`, `router.preference` (raw mode string). The tray builds both
  dropdowns from it. `quotapilot config` prints `mode: prefer:<id>` and `rule <task>: <id>`; the tray parser takes the first word.
- **CLI**: `config mode <auto|preferCodex|preferClaude|prefer:<agent>>`, `config rule <task> <auto|agent>`; unknown agent ids give an
  error listing the known ids.

## Milestones

1. **Core** (`AgentRouter`, `WidgetSettings`, `QuotaForecast`): generalise headroom/decide/assign to any agent; `RouterPreference`,
   `RoutableAgent`, `AgentCatalog`; tolerant decoding. Done when `swift test` has 3+ agent, missing-agent and legacy-decoding tests.
2. **CLI + status JSON**: `routable` list, `config mode|rule`, text output. Done when a config round-trip test passes.
3. **macOS Settings**: popups built from the routable list, "(not detected)" entries, localized labels (new keys in all 10 languages).
4. **Tray**: `StatusParser` reads `routable`; `CliConfig` accepts any mode/rule word; Settings → Agents builds the dropdowns from the list;
   strings exported with `scripts/export-tray-strings.py`. Done when dotnet tests (parsing, dropdown building, round-trip) pass and
   PNGs of the Agents tab are rendered.
5. **Docs/CHANGELOG**; run `swift test`, `dotnet test`, `scripts/check-release.py`, `export-tray-strings.py --check`.

Local model servers (`local:<server>`) are not part of main's router; they stay with the Steady-burn work.

Order: 1 → 2 → 3 and 4 (independent after 2) → 5.
