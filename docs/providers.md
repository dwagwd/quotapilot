# Connecting other coding agents

**Fastest path:** open the menu bar icon → **Connect agents…**. It shows what is detected and connects Claude Code or Antigravity quota with one click (the bridge scripts ship inside the app), or stores a DeepSeek API key for the balance. Token usage for Codex, Claude Code, Gemini CLI and Grok Build TUI needs no setup: it is read from local session logs (see the All agents row). When Claude Code is pointed at DeepSeek, Kimi, GLM or Qwen through an Anthropic-compatible endpoint, its tokens are attributed to that model family.

All integrations are optional. Enable **Import other agents** in the gear menu after setup. A provider appears when its first valid snapshot arrives. Select it from the card title or add it to the multiple-quota list. No quotas are combined across providers.

| Provider | Integration | What it measures | Requirements / limitations |
|---|---|---|---|
| Codex | Managed local app-server | Actual plan quota; account-reported token counter | Existing Codex ChatGPT login |
| Claude Code | Official status-line JSON bridge | Five-hour and seven-day quota | A Claude Code version/account that emits `rate_limits`; active CLI session |
| Claude desktop app (supplement) | The app's own `plan-usage-history.json` plus local Claude Code logs | Approximate five-hour and seven-day percentages, always labelled as an estimate | The Claude desktop app; see [Claude desktop app usage](#claude-desktop-app-usage-estimate) |
| Antigravity CLI | Official status-line JSON bridge | Model/bucket quotas from `quota` | CLI status-line support; active CLI session. IDE-only installation is not enough |
| Gemini CLI | Local chat recordings (`~/.gemini/tmp/*/chats/**/*.jsonl`, or under `$GEMINI_CLI_HOME/.gemini` when that is set) | Tokens (input, cache, output, thoughts) and output speed per model | Token usage only; Gemini app plan quota is not exposed to local tools |
| Grok Build TUI (`grok`, [xai-org/grok-build](https://github.com/xai-org/grok-build)) | Local unified log (`$GROK_HOME/logs/unified.jsonl`, else `~/.grok/logs/unified.jsonl`) | Tokens (prompt, cache, completion, reasoning) | Token usage only, display only (never routing). The log has no model name or request start, so no per-model speed. See [Grok Build TUI](#grok-build-tui-what-it-writes-locally) |
| Grok Build Teams (formerly Cursor, id `cursor`) | Official Team Admin API collector | On-demand spend as a percentage of the enforced per-user spending cap | Team Admin API key and exact member email. **Not personal plan quota or included usage** |

Claude and Antigravity integrations are event-driven. The card can retain a past observation for reference. Routing requires a verified reading at most five minutes old and a reset window that is still open. When an explicit task rule names a quota-based agent with no current reading, the router falls back to an eligible agent. Token-only agents can still be named in a task rule.

**Antigravity quota:** Disabled buckets are omitted from the card and routing. A remaining count is shown on its own when the total is unavailable. Reconnect Antigravity in **Connect agents…** to update the bridge when `quotapilot doctor` reports **reconnect to update the bridge**. The next status-line observation replaces the legacy snapshot.

**Which Antigravity?** The bridge works with the Antigravity **CLI**, whose settings live in `~/.gemini/antigravity-cli/settings.json` (`%USERPROFILE%\.gemini\antigravity-cli\settings.json` on Windows). The Antigravity **desktop app** keeps its data in `~/.gemini/antigravity` and `~/.gemini/config` and has no status-line hook, so Coderation cannot read its quota; `quotapilot doctor` says "desktop app found, but it has no status-line usage hook" and nothing is written to those folders.

**Check what is connected:** `quotapilot doctor` and `quotapilot doctor --json` show the Claude Code and Antigravity bridge status, observation time, and whether the CLI was found on PATH. The Grok Build TUI line checks for its local token log and reports its file modification time when available. The Grok Build TUI account allowance and reset are available in Grok's `/usage` panel or dashboard. A Claude Desktop estimate appears separately, and Doctor reports when the match between the Code and Desktop accounts is unverified.

## Grok Build TUI: what it writes locally

Checked 2026-12-06 against the open-source tree (`xai-org/grok-build`, `SOURCE_REV` 559751f) and its user guide. That tree predates TUI 2.0, and the log of TUI 2.0 has not been checked with a real installation: if its format changed, tokens from it may be missing. Only files the Grok Build TUI writes for itself are read; nothing is started and no login, token or network call is involved.

- **Used: `logs/unified.jsonl`** in the Grok home (`$GROK_HOME` when set and not empty, else `~/.grok`). One JSON object per line (`ts`, `src`, `pid`, `ver`, `lvl`, `sid`, `msg`, `ctx`). Each model call writes a `shell.turn.inference_done` line whose `ctx` has `prompt_tokens` (the whole prompt, cache hits included), `cached_prompt_tokens`, `completion_tokens` and `reasoning_tokens` (any of them null when the call reported no usage; such a call counts for nothing). Coderation counts uncached input, cache reads, output and reasoning from those lines, once per `sid` + `loop_index` + `ts`. The file is capped at 5 MiB and trimmed by Grok Build TUI itself, so the token history it holds is the recent part only: the 24-hour card is complete, a 7- or 30-day statistic can be short for a heavy Grok user.
- **Not read: `sessions/<encoded-cwd>/<session-id>/usage.json`.** This is Grok Build TUI's durable per-session record (`grok usage <session-id>` prints it): session and per-turn `inputTokens`, `outputTokens`, `cachedReadTokens`, `cacheCreationTokens`, `reasoningTokens`, `modelCalls`, a cost in USD ticks (10^10 per dollar) and per-model rows. It would add model names, cost and longer history, but a forked session copies its parent's file and a finished turn can be folded into an earlier row, and the same call would also be counted by the unified log. Counting both without double counting needs a reconciliation step that is not built yet.
- **No limits or quota are written locally.** The credit balance and usage limit are fetched from the account when you open `/usage` in the TUI or the Grok dashboard. Coderation therefore shows Grok tokens only, never a percentage or a reset time, and the router never uses Grok.
- **Other files** (`summary.json`, `updates.jsonl`, `chat_history.jsonl`, `signals.json`, `plan.json`) hold the conversation and session signals; they are never opened.
- **Doctor:** `quotapilot doctor` reports `cliNotOnPath`, `waitingForLog` or `logFound` for Grok Build TUI from the `grok` program on PATH and the existence and modification time of `unified.jsonl` (nothing is started and the log is not read). The macOS Settings and the tray read the same report.

## Gemini CLI

Checked 2026-12-25 against the open-source tree (`google-gemini/gemini-cli`, `main`); not checked against a real account's `/stats`.

- **Folder:** `$GEMINI_CLI_HOME/.gemini/tmp` when that variable is set and not empty, else `~/.gemini/tmp`. An app started from the Dock or the Start menu may not see a variable that is set only in a shell profile.
- **Counted:** the tokens of each recorded model reply. A subagent's recording counts toward the session that started it; when that session has more than one recording file, the subagent shows as a session of its own (the totals are the same). A reply recorded without a model name takes the last model named in the same recording.
- **Not in the recordings:** the calls Gemini CLI makes to choose a model or to search the web. Its own `/stats` can therefore show more than Coderation.
- **Older versions:** Gemini CLI up to 0.38 wrote `.json` files, which are not read. They are converted when the session is resumed in a newer version.

## Claude desktop app usage (estimate)

Most people now run Claude Code inside the Claude desktop app, which never runs the status line, so the status-line numbers go quiet. Coderation therefore also reads one file the desktop app keeps for itself, `plan-usage-history.json`, and fills the gaps with an estimate. The Claude Code status line stays the authoritative source and wins whenever it has a fresh reading (or one newer than the desktop app's last entry) for a window; the estimate only appears for windows the status line does not currently cover.

- **Where:** macOS `~/Library/Application Support/Claude/plan-usage-history.json`, Windows `%APPDATA%\Claude\plan-usage-history.json`, Linux `$XDG_CONFIG_HOME/Claude/plan-usage-history.json` (`~/.config/Claude/` by default). Set `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE` to the full path of `plan-usage-history.json` if it lives elsewhere (any other file name is ignored). Only the macOS location was checked on a real install; the Windows and Linux locations follow the app's usual per-user config folders and are overridable.
- **What is read:** the file's format version (only `2` is accepted; anything else, or a damaged file, is ignored) and, for each sample, its time and two plan percentages (five-hour and seven-day). The organization id in each sample is used only to tell organizations apart (the newest sample's organization is the one shown); it is kept in memory as a hash made with a value that exists only for that run, never printed, saved, exported or sent. **What is not read:** credentials, cookies, tokens, and every other Claude app file. No network request is made.
- **Anchors, not live data:** the desktop app writes the file mostly when it starts, so a sample is an anchor. Between anchors Coderation adds the Claude Code tokens logged since the anchor (`~/.claude/projects`, input + cache writes + output; cache reads are not counted), divided by the tokens per percentage point it saw between recent anchors (the median of at least two recent anchor pairs, saved in `claude-desktop-calibration.json` as a few numbers). Without such a calibration, or with the agent-log setting off, only the anchor itself is shown. A five-hour anchor older than five hours, a seven-day anchor older than a week, or one the status line shows was followed by a reset is not used.
- **Labelling:** values are shown with "≈" and greyed, with the card note "Estimate · includes Claude desktop app usage, as of HH:MM" (all ten languages). In `status --json` they are in `claudeEstimate`, never in `windows`.
- **Reset limits (what the estimate cannot see):** the seven-day window resets on a fixed weekly rhythm, so Coderation infers it from a drop of the seven-day percentage between two anchors (or from the status line's own `resetsAt`), projects it forward by whole weeks and does not use an anchor written before a reset that may have happened since. With no inferred or observed weekly reset, a seven-day anchor is trusted for 24 hours only. A five-hour window starts with the first message, so its reset time is never known: the anchor is trusted for five hours at most, and a five-hour value can still describe a window that ended inside that time. Usage that is not in the Claude Code logs (chat in the desktop app, other devices) is only added when the app writes its next anchor.
- **Switch it off:** `quotapilot config claude-desktop off` (on by default; also in Settings → Privacy on macOS and in the tray's settings; `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE=off` does the same for one run). The agent-log setting also applies: with it off, no log is read and only anchors are shown. `quotapilot doctor` prints the resolved path and, while this source is enabled, whether the file exists, how many usable samples it holds, the age of the newest and the calibration state (never the organization).
- **Windows Store (MSIX) installs** of the Claude app may keep their data under `%LOCALAPPDATA%\Packages\<package>\LocalCache\Roaming\Claude\` instead of `%APPDATA%\Claude\`; this was not verified. On Windows, when none of the known places holds it, Coderation also looks (three folder levels deep, for that exact file name only) inside the `Claude*` and `Anthropic*` folders of `%LOCALAPPDATA%` and `%APPDATA%`; `doctor` lists every place it checked and where it found the file. If it is still not found, point `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE` at it.
- **Never used for decisions:** the router treats an estimate as unknown (`WindowItem.isEstimate`), quota alerts, the daily forecast, the pace in `history`, `share` and the community comparison never include one.
- **History:** anchors are recorded in the usage history with `"src": "claude-desktop-anchor"` under the window ids `claude:five_hour:desktop` and `claude:seven_day:desktop`; `history export --format json` lists them under `estimateSamples`, flagged `estimate: true`, apart from exact samples.

## Claude Code and Antigravity CLI

From this checkout (Python 3 required):

```sh
python3 scripts/setup-provider.py claude
# Or:
python3 scripts/setup-provider.py antigravity
```

The installer copies the bridge into the widget's local Application Support folder, backs up existing settings, and preserves the previous status-line shell command and its output. It does not read authentication files. Run it only for the provider you want to connect. Existing non-command status-line configurations require manual integration instead of being overwritten.

Restart or use the provider's CLI, enable imports in widget Settings, and wait for a status-line update. Missing quota fields remain unavailable; **context-window occupancy is never substituted for plan quota or cumulative token consumption**. Other providers' context token fields are deliberately not presented as a consumption rate.

**What the card says about the Claude Code status line (`quotapilot status --json`: `claude.state`; the tray decides the same from its own files).** The status line is run by Claude Code itself after a reply, so it only works on the computer where Claude Code runs. `~/.claude` alone does not prove that: a PC whose Claude sessions run remotely on another computer can hold hundreds of old log files. The states, most specific first: `notInstalled` (no Claude folder: nothing shown), `connected` (a reading arrived), `remote` (no session file below `projects` changed in the last 14 days: the status line cannot report from this computer, the desktop estimate is shown meanwhile and Coderation on the computer that runs Claude Code shows the real quota; the card does not ask to connect), `occupied` (`statusLine` is not a command object, or another type: never replaced; add the bridge by hand as above), `waiting` (the bridge is connected and the next reply writes the first reading) and `available` (Claude Code runs here and the slot is free: connect it from the menu, or automatically). Only file times and the `statusLine` field of the settings file are read, never contents of sessions. Automatic connection logs why it left an agent alone (`autoconnect.skip reason=notInstalled|alreadyConnected|statusLineOccupied`, for a whole pass `consentOff` or `cliReadFailed`), once per change.

**Claude and your login.** Coderation never reads or sends your Claude login or token (or any other subscription login token). Claude quota comes only from Claude Code's official status-line JSON: `rate_limits.five_hour` and `rate_limits.seven_day` with `used_percentage` and `resets_at` (https://code.claude.com/docs/en/statusline). Claude Code only includes `rate_limits` after the first API response of a session, so the bridge keeps the last real snapshot and never overwrites it with an empty one. The card shows the source ("Claude Code status line") and the time of the last update; older data is greyed with its time instead of an error, and with no data at all it asks you to connect the status line (**Connect agents…**). The bridge gives no `Claude Opus` / `Claude Sonnet` weekly windows and no plan name, only reports while a Claude Code session is active, and keeps rate history per session. Builds are ad-hoc signed, so macOS may ask once after each upgrade about Coderation's own keychain items (DeepSeek key, local-model keys).

Claude's documented status-line quota payload has no guaranteed account identity. We isolate its history by session ID; switching or interleaving sessions restarts the baseline conservatively. Antigravity uses a hash of its reported account identity, with session identity as fallback. Identity hashes and normalized quotas are kept locally; raw payloads, email, paths, prompts, and transcripts are not stored. Bridge rate history currently lasts for the widget process lifetime and resets after restart.

To remove a bridge, restore the timestamped `settings.json.usage-widget-backup-*` file in `~/.claude/` or `~/.gemini/antigravity-cli/`, or manually restore only the previous `statusLine` setting if you have made later unrelated changes. Disable imports in widget settings. Then remove the provider snapshot and copied bridge files if desired.

## Grok Build Teams (formerly Cursor)

Cursor was renamed to Grok Build on 2026-11-30 ([announcement](https://forum.cursor.com/raw/179623)). Coderation shows the new name. The id `cursor`, the script name, the saved reading `cursor.json`, pins, rules and history are unchanged, and so is the address the Team Admin API answers on. The terminal program `grok` is a separate entry, **Grok Build TUI** (id `grok`). An app installed as `Grok Build.app` or `Cursor.app` is detected; the new file name is our assumption, not something the vendor documents.

```sh
python3 scripts/cursor-collector.py --watch
```

The terminal asks for your exact team member email and **Team Admin API key**. The key is hidden on entry and held only in that collector's memory. It is never written to preferences, passed in command-line arguments, logged, or sent to a model. The collector calls only `https://api.cursor.com/teams/spend`, every 120 seconds, with failure backoff capped at five minutes. Redirects are rejected. Use Ctrl-C to stop; omit `--watch` for a single snapshot.

The calculation is `spendCents / (effectivePerUserLimitDollars × 100) × 100`. Included usage is excluded. A changed cap or billing-cycle start resets the baseline. No cap yields an unknown percentage. Values beyond the enforced cap are labeled “exceeded” with an unavailable percentage rather than clamped to a fictitious exact value. The endpoint does not provide a reset timestamp, so the card reports it as unknown. We do not infer a reset from calendar months.

For Grok Build (formerly Cursor), individual plan monitoring, per-model shared-plan quota attribution, and Antigravity IDE-only monitoring are **not supported** in this version. No browser-cookie extraction, credential scraping, or undocumented private endpoint is used.

## Budget by model (Codex)

On ChatGPT/Codex the models draw the shared 5-hour and weekly allowance at very different speeds. `quotapilot budget` converts what each model used into that allowance and shows what is left. Everything in it is an **estimate**; only the used percent of each window is a reading from OpenAI. It never changes routing and makes no network call (it reads the local usage history; `quotapilot record` refreshes it).

**Sources** (read 2026-12-14):

- OpenAI's ChatGPT rate card, [help.openai.com/en/articles/20001106](https://help.openai.com/en/articles/20001106): credits per 1M input, cached input and output tokens per model (Standard mode; Codex does not charge for cache writes; fast mode is usually 2x Standard; the reasoning effort does not change the rate).
- Plan limits, [help.openai.com/articles/20001516](https://help.openai.com/articles/20001516): the 5-hour estimates differ by about two orders of magnitude between models, the allowance "does not correspond to a fixed number of messages", and a weekly limit applies as well.

**Method.**

1. Codex calls in the local logs normally name their model and, when it is not Standard, their service tier; a call that names no model is counted as `unknown` and is not rated. Its tokens are weighted by the rate card (credits). When a window grew between two readings, the growth is split between the sessions by those credits (an unknown model uses the newest rate of its family and is flagged *assumed rate*; if any model in the interval has no rate at all, the interval keeps the old token weights, so units never mix).
2. **Calibration** learns, per account and window, how many percent of the window one credit costs: over the last 14 days, the growth of the reading divided by the credits used since the previous growth (a reading is rounded, so flat stretches before a tick count toward it). It needs at least 8 clean samples and 5 percentage points of total growth; below that `quotapilot budget` says "not enough data yet", shows the sample count and prints no conversion. The spread (median absolute deviation) is shown; a large one marks the figures *rough*.
3. For the current window it shows the used percent split by model, the part **unexplained by local logs** (JSON key `notFromThisComputerPercent`: other devices or the web, tokens the logs do not show, models without a rate, or calibration error), the remaining percent, the remaining credits, and for each model used in the last 14 days *about N more turns* (remaining credits over that model's typical credits per call) and *about N tokens*.

```sh
quotapilot budget                 # both Codex windows
quotapilot budget --window weekly # or 5h
quotapilot budget --json          # schema quotapilot.budget/1 (docs/usage-history.md); also the `budget` block of `status --json`
```

`quotapilot doctor` prints one calibration line per window (ready or not enough data, samples, age of the newest sample).

**Limits.**

- The rate card is for Business and Enterprise/Edu credits. Plus and Pro may weigh models differently; Coderation uses the card **only as ratios between models**, and the size of the allowance in credits is learned from this account's own readings (it is not published for Plus/Pro). OpenAI changes rates and model names often; the table carries its read date.
- The calibration is per account and per window. After an account switch the new account needs its own samples, and a window that began under another account is flagged (*partial account window*): use before the switch is not counted.
- Use from other devices or the web draws on the same allowance. When nothing local explains a growth, that interval is left out of the calibration and the share shows as *unexplained by local logs*; when local calls and remote use fall in the same interval Coderation cannot tell them apart, so the extra growth is read as local and the learned rate comes out too high (the *rough* flag may or may not catch it).
- Service tiers: `fast` and `priority` count 2x Standard; every other tier counts as Standard. The rate card also lists exceptions to the 2x rule and a separate Ultrafast price that Coderation does not model. Projections that include fast calls are flagged as mixing tiers. Models are shown as the logs name them (`gpt-6.2-sol`); JSON `model` is the canonical grouping id (`gpt-6-2-sol`) and `displayName` the logged spelling.
- Both windows apply: the plan-limits page says a call needs room in the 5-hour and the weekly window. Each window's *remaining credits* and *turns* are for that window alone; the real number is the smaller one.
- "Turns" and "tokens" are projections from recent use of each model; real use varies with prompt size, caching and reasoning. They are not a promise.
- Token history that stops (for example when macOS refuses the log folder) makes the split miss recent use; the output says so, and `quotapilot doctor` reports whether recent token use is missing from the history and how old the calibration is; it cannot tell why the logs stopped.
- Not covered: **Grok Build TUI** (the logs have tokens only and Grok writes no local allowance or reset; see above), **Claude Code** (Anthropic publishes no plan rate card; history attribution only weights models by API list-price ratios, labelled as such), and **Antigravity** (it already reports per-model buckets itself).

## Logs on an external disk

If `~/.codex`, `~/.claude` or another agent's log folder lives on an external or removable disk (for example a symlink to `/Volumes/...`), macOS asks once whether Coderation may "access files on a removable volume". Choose Allow. macOS ties that answer to the app's code signature. Homebrew builds are ad-hoc signed, so each new version is a new signature and macOS asks again after `brew upgrade`; the command-line tool asks separately. If you build Coderation yourself, an ad-hoc build asks again (the Files and Folders or Full Disk Access grant must be given again) after every reinstall; signing it with your own Developer ID (`QUOTAPILOT_SIGN_IDENTITY`, see docs/releasing.md) keeps the answer across updates.

## Data and freshness contract

Snapshots are restricted to `claude.json`, `antigravity.json`, and `cursor.json` in the `providers` folder of Coderation's state directory (`~/Library/Application Support/QuotaPilot` on macOS, `%LOCALAPPDATA%\QuotaPilot` on Windows, `$XDG_STATE_HOME/quotapilot` or `~/.local/state/quotapilot` on Linux). Files are written atomically with mode 0600, and the native importer accepts at most 256 KiB, 32 windows, a known provider, bounded identifiers, and a plausible observation timestamp. Provider IDs namespace every quota. Errors preserve the previous sample until it becomes stale; they never report zero usage. A gap over five minutes resets speed estimation.

## Official references

- [Claude Code status line fields](https://code.claude.com/docs/en/statusline)
- [Antigravity CLI status-line fields](https://antigravity.google/docs/cli/statusline/)
- [Grok Build Team Admin API](https://docs.grok.com/build/agents-window/account/teams/admin-api)

Adapters are covered by sanitized contract fixtures. Live account verification has been completed for Codex; Claude, Antigravity, and Grok Build Teams require an actual configured account for live acceptance testing. Documentation and API schemas can change independently of this project.

## Local models (Ollama, LM Studio, llama.cpp, oMLX, Strata)

These have no quota, so they appear as usage only (provider `local`, $0, plus a hypothetical cost on a reference cloud model). Off by default.

| Tool | How it is counted | Setup |
|---|---|---|
| llama.cpp | `GET /metrics` counters every 60 s (tokens and seconds; no request count) | start `llama-server` with `--metrics` |
| oMLX | `GET /admin/api/usage?range=today` every 60 s | none; API key in the Keychain (or `QUOTAPILOT_OMLX_API_KEY` for the CLI) only if the server has one |
| Ollama, LM Studio, Strata, other OpenAI/Anthropic-compatible servers | metering proxy on 127.0.0.1 (Ollama 11434 gives 11435, Strata 8080 gives 8081) | turn the proxy on for the backend and point the client at the proxy URL |

The proxy copies bytes unchanged and reads only usage and timing fields. A streamed OpenAI-style request without `stream_options.include_usage` is counted as a request without token counts. See [local-llm.md](local-llm.md).
