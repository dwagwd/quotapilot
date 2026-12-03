# Changelog

## 0.9.18

- **Claude desktop estimates.** When the five-hour and seven-day readings have different anchor times, the CLI and tray now count log activity since each window's own anchor, even when they reuse a saved calibration. Both desktop cards show the time of the anchor for each reading.
- **Source controls.** macOS refreshes the card when the setting changes and discards results that were started with the previous settings. The detailed card keeps its estimate label as the timer runs. The Windows tray tooltip shows an approximate percentage when the desktop estimate is its only quota source.
- **Diagnostics and calibration.** Turning off the desktop source also stops `doctor` from reading its samples and calibration. Concurrent app and CLI reads now save calibration through separate temporary files.

## 0.9.17

- **0.9.16 was never published.** Its Release workflow failed at the Homebrew bottle step, so the v0.9.16 release stays a draft and 0.9.17 carries the same changes. Fix: the bottle script now writes a Cellar path (which new Homebrew reports when the binaries name `/opt/homebrew`) as a quoted string instead of a symbol, with a test. Also: the permission-based history tests are skipped when run as root (the Linux CI container).
- **Claude desktop app usage, review fixes.** The same anchors are no longer recorded in the usage history again on every `status` run (they had carried a per-run account hash). Turning **Local agent logs** off on macOS now stops the estimator's log reading at once (it kept the old setting until restart), and the saved calibration is tied to the log folders in use. A seven-day anchor is refused when a weekly reset may have happened after it (inferred from a drop of the seven-day percentage, or from the status line's reset time projected by whole weeks; otherwise it is trusted for 24 hours). New switch `quotapilot config claude-desktop on|off` (on by default; Settings → Privacy in the macOS app and tray, all ten languages) and a `quotapilot doctor` section. No log is scanned when no reading is possible; calibration ignores pairs that straddle the lookback or a possible reset; a sample a few seconds in the future no longer blanks a window; the tray keeps the "connect the status line" hint next to an estimate; the macOS card no longer says "estimate" twice; `writeStatus` flags `selectedIsEstimate`.
- **Claude desktop app usage, between status-line readings (estimate).** Claude Code inside the Claude desktop app never runs the status line, so the Claude numbers went quiet. QuotaPilot now also reads the desktop app's own local file `plan-usage-history.json` (macOS `~/Library/Application Support/Claude/`, Windows `%APPDATA%\Claude\`, Linux `~/.config/Claude/`, overridable with `QUOTAPILOT_CLAUDE_DESKTOP_USAGE_FILE`): only each sample's time and its two plan percentages, format version 2 only; no credential, cookie, token or other app file, no network. The file is written mostly when the app starts, so between those anchors the current value is estimated from the Claude Code token logs since the anchor, scaled by the tokens per percentage point between recent anchors (without a calibration only the anchor is shown). The Claude Code status line stays authoritative and wins whenever it is fresh. These numbers are shown with "≈", greyed, with the note "Estimate · includes Claude desktop app usage, as of HH:MM" in all ten languages (macOS card and Windows/Linux tray; `status --json` has them in `claudeEstimate`, not in `windows`). The router, quota alerts, the forecast, the history pace and sharing never use an estimate. Anchors are recorded in the usage history with the source `claude-desktop-anchor` and appear as `estimateSamples` in `history export --format json`. See docs/providers.md and PRIVACY.md.
- **In-app update, fixes from the review.** Windows: the installer checks that its folder can be written before it stops the tray, test-renames every installed file after stopping it (a file in use aborts before anything is replaced), starts the tray again whatever happens and leaves a note the tray shows ("The last update did not finish", all ten languages); downloads end after 30 seconds of silence or 15 minutes in all, and the checksum list is read with a hard size limit; switching channel during a download cancels it instead of installing the old channel's release, then checks the new channel. The Homebrew update command is shown only for the copy the quotapilot formula installed. The website's Windows command downloads into a new folder, pins one release, checks `SHA256SUMS.txt` before running the installer, waits for the installer only and runs `status` only after a clean exit. `scripts/build-install.sh` keeps the working app until the new one is complete and checked, swaps with two renames, and takes a lock so two installs cannot share a folder. The Windows uninstall now recognises the status-line command Windows writes (backslashes) and puts the earlier one back.
- **Releases.** A release stays a draft until the Windows installer, command-line archives and bottle are attached; `SHA256SUMS.txt` is then written from the finished files and checked before the release is published. Tags like `v0.9.16-rc.1` are published as pre-releases without a Homebrew bottle. The Windows upgrade checks compare versions exactly, run the upgraded command-line tool, and inject failures (unwritable folder, file in use).
- **Recheck fixes.** History: `history off` reports success only if recording is still off after it waited for the lock; an interrupted write is replayed by a per-write batch id so two identical batches in one minute are never confused; old quota samples are thinned only where no token depends on them, so `--by task` is unchanged after compaction; "recent" burn needs samples over at least half the hour; Windows no longer removes a possibly live 0.9.15 lock directory. Update: the Windows file probe no longer renames installed files (it opens them for writing instead); a re-run of the release workflow never touches an already published release; the macOS install lock is a symlink holding the owner pid and the old-named app is removed only after the new one is in place; channel changes and the installer start share one lock; the Homebrew rule requires a real Homebrew prefix.
- **Usage history, fixes from the 0.9.15 review.** `quotapilot history off` now confirms that recording really stopped (it waits for a recorder that is mid-write and exits 1 if it cannot). A failed write no longer leaves the dedupe state ahead of the history: the batch is kept in the state until it is appended, then finished or skipped exactly once on the next run. Compaction never replaces an unreadable history with an empty file, reads in small chunks and skips lines over 1 MiB, and keeps each token bucket's task and quota interval, so `--by task` is the same after compaction. On Windows the history lock is now a real operating-system lock; a slow holder is never taken over. An agent quiet for more than a day no longer has its old tokens counted again. `tag run` ends only its own tag. A damaged salt stops recording and directory tags with an error instead of using a throwaway one. The dedupe state keeps salted hashes, not Grok's raw session ids (existing files are migrated). A forecast is labelled "recent" (last hour) only when samples cover that hour.
- **Updates inside the app, on every system.** Settings → General (macOS app and Windows/Linux tray, same wording in all ten languages) now has an **Updates** section: current version, latest version on your channel, time of the last check, **Check for updates**, and **Update now** when a newer version exists. **Update channel:** **Stable** (default, normal releases) or **Latest** (also pre-releases); the daily check uses it. The check is one request to the GitHub releases API (`/releases?per_page=30`, drafts ignored, newest by version) and still obeys **Check for updates automatically**; pre-release tags such as `0.9.15-rc.1` sort before `0.9.15`.
- **Update now:** a Windows copy installed with `QuotaPilot-Setup-x64.exe` downloads the installer and `SHA256SUMS.txt` from the same release (https, GitHub hosts only, every redirect checked), verifies SHA-256 and runs the installer with `/SILENT`; the installer closes the running tray, replaces it and starts QuotaPilot again (`packaging/windows/quotapilot.iss`). Nothing runs if the checksum is missing or wrong. A Windows zip copy cannot update itself and opens the release page. Homebrew on macOS shows `brew upgrade dwagwd/quotapilot/quotapilot` with a Copy button; a non-Homebrew macOS app opens the release page (releases have no macOS app download). Linux shows the tarball link and the unpack command; nothing replaces itself.
- New CLI commands: `quotapilot update check [--channel stable|latest] [--json]` and `quotapilot config update-channel stable|latest` (shown by `quotapilot config`).
- Desktop CI builds the installer from the same script twice and checks the upgrade over a running tray on a Windows runner; `windows-clean-test.yml` can check an upgrade between two published releases (`previous_tag`).

## 0.9.15

- Chinese: the refresh button now reads 立即重新整理 / 立即刷新; it reloads quota and never updated the app (in-app updates come next).
- **Usage history for balancing quota.** QuotaPilot now records a local, bounded time series of quota windows (Codex, Claude status line, Antigravity, Cursor) and of tokens per agent session: the macOS app records on each reading, and `quotapilot status`, `watch`, `route` and the new `record` record on each run (the Windows and Linux tray polls `status --json`, so it records too). Sessions and directories are stored as one-way hashes, never prompts or file contents. `quotapilot history [--agent] [--window 5h|wk] [--since 24h] [--by window|session|task|hour] [--json|--csv]` shows each window's pace, projected use and room left at the reset, how far it is ahead of an even burn, and which sessions or tasks used it (a quota change is split across the sessions active in that interval by token share); `quotapilot history export --format csv|json --out FILE` writes the full attributed history. `quotapilot tag LABEL` (or `QUOTAPILOT_TASK`, `tag run LABEL -- COMMAND`) names work so a pacer can read "Sol review" or "builder" use. `quotapilot history off` stops recording. Schema and details: [docs/usage-history.md](docs/usage-history.md).


## 0.9.14

- **Windows/Linux tray: Claude quota needs the status line once after upgrading.** The old Claude login path is gone, so after upgrading from 0.9.x the tray card shows no Claude quota until Claude Code's status line is connected. The tray menu now has **Connect Claude Code status line…**, which runs the bundled `setup-provider.py` with an installed Python (`py -3`, `python3` or `python`; it says so when none is installed), keeps your existing status line and writes a backup first. The Windows zip and installer ship the two scripts in `cli\scripts`. Python 3 is required; by hand: `py -3 cli\scripts\setup-provider.py claude`. See docs/providers.md.
- Claude status-line readings are checked for age: a window whose reset time has passed is dropped, a five-hour reading older than 6 hours is treated as unknown (a seven-day one stays valid until its reset), and unknown readings are never shared or used by the router. The status-line installer no longer loses your original status line when the previous bridge path contains spaces on Windows, and aborts without changes when it cannot read an earlier bridge. The bridge ignores snapshots that have no usable percentage, and the DeepSeek key in Claude Code's settings is read only while Automatic connection is on.
- **QuotaPilot no longer uses your Claude Code login.** The keychain item and `~/.claude/.credentials.json` are never read and the undocumented Claude usage endpoint is never called (macOS app, CLI and tray). Claude quota comes only from Claude Code's official status-line JSON (`rate_limits.five_hour` / `seven_day`) through the status-line bridge, plus local log token estimates. The "Show Claude plan usage" opt-in, its consent dialog and the menu toggle are gone; `quotapilot config claude-plan` is accepted and prints that it was retired. The macOS and tray cards show Claude's source and last update time, grey out stale data with its time instead of an error, and ask you to connect the status line when there is no data. The bridge keeps the last real snapshot when a status-line run has no `rate_limits`, works on Windows and Linux (per-OS state folder), accepts Antigravity's `remaining_amount` and `reset_in_seconds`, and existing bridge installs get the fixed script on the next launch. A DeepSeek key found in Claude Code's settings is used only after you agree. The Codex client now identifies itself as `quotapilot`. README lists where each provider's data comes from.
- **Windows tray card uses the system material, like the macOS card.** On Windows 11 the card background is Acrylic (Mica where Acrylic is unavailable) under a dark tint, with the system's rounded corners (`DWMWA_WINDOW_CORNER_PREFERENCE`); Windows 10 and Linux keep the solid dark card. Over the material the text colors are brighter than on the solid card so body text keeps at least 4.5:1 contrast (WCAG AA) over white, black, grey and tinted backdrops (checked in the tests). `QUOTAPILOT_TRAY_MATERIAL=off` forces the solid card.
- **API usage and cost from the official OpenAI and Anthropic usage APIs (admin keys), off by default.** Settings → Agents → "API usage and cost" (macOS app and the Windows/Linux tray) and `quotapilot api-usage` show today's and the last seven days' tokens, requests and cost per provider on the card/menu and in `status --json`. Keys are stored only in the system secret store (Keychain, Windows Credential Manager, `secret-tool`; refused when there is none), never in files, logs, status JSON, diagnostics or error text, only their last 4 characters are shown, and one click deletes them. Only `api.openai.com` and `api.anthropic.com` are contacted, redirects are refused, and the settings explain that admin keys are high-privilege and a separate usage-only key is recommended. See docs/api-usage.md.
- Tray Settings → Card: when no quota windows are detected yet, the "Show multiple quotas" list now explains why it is empty and where to look, instead of showing an empty box.
- **Windows/Linux tray: system readings on the card.** Settings → Card → CPU, GPU, memory and disk (and temperature where it can be read) now work, with the macOS wording and the same line on the card (`CPU 54% · GPU 8% · RAM 78% · Disk 96%`). Windows: CPU and memory from the system counters, disk from the Windows drive, GPU from the "GPU Engine" performance counters (the busiest engine, as in Task Manager). Linux: `/proc/stat`, `/proc/meminfo`, AMD `gpu_busy_percent`, and temperature from `thermal_zone`/`hwmon`. No administrator rights are needed; a reading that is not available shows "—". Windows has no temperature an ordinary user can read, so that option is hidden with a one-line note.
- **Windows: Codex and Claude Code are found without running commands.** The CLI looks for the Codex program in the Windows App packages (`Get-AppxPackage` for `*Codex*`, `*OpenAI*`, `*ChatGPT*`, then `codex*.exe` below the install folder) and the App Execution Alias in `%LOCALAPPDATA%\Microsoft\WindowsApps`, besides PATH, npm, winget and Scoop. Codex data is taken from the folder that really holds `sessions/**/rollout-*.jsonl` (`CODEX_HOME`, `%USERPROFILE%\.codex`, `%APPDATA%\Codex`, `%LOCALAPPDATA%\Codex`, packaged-app folders); Claude Code data from `CLAUDE_CONFIG_DIR` or `~/.claude`. `CODEX_HOME` is now honored on every system.
- New `quotapilot doctor [--json]` prints what was searched and found (paths and counts only). Settings → Agents (Windows/Linux tray and macOS) shows where each agent was found, with **Choose folder…** / **Choose codex.exe…** fallbacks (stored with `quotapilot config codex-home|codex-path|claude-home <path|auto>`), **Use automatic detection**, and **Copy diagnostics**.
- **Quota router for every detected agent, not only Codex and Claude.** Settings → Agents (macOS Agent collaboration window, CLI and the Windows/Linux tray) now build the router dropdowns from the agents QuotaPilot detects. "Quota router": Automatic plus "<Agent> first" for every agent that has quota windows (Codex, Claude, Antigravity, Cursor, ...). The per-task rules (web, review, plan, implement): Automatic or any detected agent, including those with token logs or a balance only (Gemini, Grok, DeepSeek, ...), which Automatic never picks because it has no remaining-quota number to rank them by. Automatic and "first" fall back to the agent with the most room. A rule or mode that names an agent that is no longer detected routes as Automatic and shows "<Name> (not detected)"; the stored value is kept.
- `quotapilot status --json` adds `router.routable` (id, name, detected, hasQuota) and `router.preference`; `quotapilot config mode` accepts `prefer:<agent>` and `config rule <task>` accepts any known agent id, with a clear error listing the known ids. Stored settings stay compatible: Codex and Claude keep `preferCodex`/`preferClaude`, other agents use a new `routerPrefer` key while `routerMode` reads `auto`, so a 0.9.x app opening the same settings never fails, and an unknown stored mode decodes as Automatic.

## 0.9.13

- macOS card: drag it from anywhere on the card, not only from blank space (buttons and the title menu still work), with the system's own window drag, so it moves as smoothly as any window. The drag hint says so in all 10 languages.

## 0.9.12

- Windows tray (the same code builds for Linux from source): **quota alerts** and **automatic update checks** now work (Settings → General, macOS wording and rules). Alerts: one notification per window and reset cycle at 90% used or when the observed pace would run the quota out before it resets; Windows shows a notification-area balloon (toast), Linux uses `notify-send`, a click shows the card. Update checks are on by default as on macOS: one request a day to the GitHub releases API for the latest version number, a notification once per new version linking to the release page. See PRIVACY.md and docs/desktop-tray.md.
- Windows tray: the same ten languages as the macOS app (English, 繁體中文, 简体中文, 日本語, 한국어, Español, Français, Deutsch, Português (Brasil), Italiano), in the tray menu, card, About and Settings. The strings are generated from the macOS tables, so wording stays identical on every system; Settings → General lists each language by its own name plus Follow system.
- Windows tray card: new **Always on top** item in the tray menu (macOS wording, on by default). The card stays visible above other windows without taking focus, can be dragged, remembers its position (pulled back onto a visible screen if a monitor was removed) and collapses with the `–` button to a title row, as on macOS. Off keeps the popup that hides when it loses focus.
- Tray Settings → Card now works for the display-only options: card style (Detailed, Compact, Bars), show multiple quotas and which windows, quota order and pinned agent, custom text and background colors, with a live preview. Card fields and system readings are still disabled.
- Tray card never shows raw error keys such as `claudeLoginMissing`: every error the CLI reports has plain wording in English and Traditional Chinese, and an unknown one gets a readable sentence with the key in brackets.
- Tray Settings window is opaque and its fields are visible on light desktops, the "start at login" help no longer shows the registry path, and the orchestrator row (not in the macOS Settings) is gone.
- **Complete uninstall on every system.** `quotapilot uninstall [--keep-data] [--dry-run] [--yes] [--json]` lists, then removes, everything QuotaPilot created: settings, history and the shared-stats id, caches, the start-at-login entry (Windows `Run` value, Linux autostart file, macOS login item and LaunchAgents), saved keys in the macOS keychain, and the changes it made to other tools: the Claude Code and Antigravity status line goes back to the command you had before the bridge, skills QuotaPilot generated are removed, and so is the `claude-tools` MCP entry in Codex's `config.toml`. Only QuotaPilot's own entries are touched, each edited file is copied to `<name>.quotapilot-uninstall-backup-<time>` first, and the bridge scripts are kept if a revert fails. Asks first on a terminal (`--yes` to skip, `--dry-run` to only list). Exit codes: 0 done, 1 a step failed, 2 not confirmed, 3 the macOS app is running, 4 declined. Entries that are not exactly what QuotaPilot writes are left alone and reported, and symlinked config files are edited where they really live.
- macOS: **Uninstall QuotaPilot…** in the menu (all ten languages) shows what will be removed, runs the same cleanup, moves the app to the Trash and removes a `~/.local/bin/quotapilot` link that points into it. A Homebrew install gets the cleanup and the command `brew uninstall dwagwd/quotapilot/quotapilot` instead of being trashed.
- Windows: a per-user installer, `QuotaPilot-Setup-x64.exe` (no administrator rights, Inno Setup), with a Start menu entry, an optional "start at sign-in" and an entry in Settings > Apps whose uninstaller first runs `quotapilot uninstall --yes` and then removes the files. Its SHA-256 is in `SHA256SUMS.txt`. The zip has the same layout now: `QuotaPilot.exe` (the tray app) at the top and the command-line tool with its DLLs in `cli\`.
- Windows tray: **Uninstall QuotaPilot…** in the menu runs the installer's uninstaller, or `quotapilot uninstall --yes`, then tells you the folder can be deleted.
- The Windows clean-install check now installs and uninstalls silently and fails if any file, `Run` value, Settings > Apps entry or changed setting is left behind.

## 0.9.11

- Windows and Linux tray: new **Settings…** window with the same five tabs and wording as the macOS one (General, Card, Agents, Privacy & sharing, Advanced). Changes apply at once and turning on Claude plan usage or agent logs asks first. Language (follow system, English, 繁體中文), refresh interval, energy saver and start at login work now; Claude plan usage, agent logs, quota router mode, per-task rules and orchestrator are changed through `quotapilot config` and read back so the window shows the stored value. Options without a backing yet (card layout, sharing, usage-speed, update checks and others) are shown disabled with a note. Details in docs/desktop-tray.md.

## 0.9.10

- macOS Settings redesigned as five tabs (General, Card, Agents, Privacy & sharing, Advanced). Changes apply right away, with no Apply button; Esc closes the window. Turning on Claude plan usage, agent logs or automatic agent connection asks for confirmation first, as the first launch does. Changes made from the menu bar while Settings is open are kept, colour changes are applied smoothly while dragging, and an invalid refresh interval is put back with the error shown.

## 0.9.9

- Windows tray card now looks like the macOS card: dark rounded card, "All agents" token total in the title, one block per agent with its plan, and a thin bar per window with `5h`/`wk`, percent and `↻` countdown. A hide button sits next to refresh.
- Windows and Linux tray: asks once, as the macOS app does, before reading Claude Code's saved login to show Claude plan usage; the tray menu has a "Show Claude plan usage" switch. Before, Claude never appeared on Windows unless `quotapilot config claude-plan on` was run by hand.
- Windows: Codex installed with npm (the native `codex.exe` inside `node_modules\@openai\codex\vendor`, also under nvm-windows, Volta or pnpm), winget or Scoop is now found. Before, only a `codex.exe` on PATH was found, so npm installs showed "Codex not found".

## 0.9.8

- **Windows tray app** (docs/desktop-tray.md): `QuotaPilotTray.exe` in the Windows zip shows a tray icon with the tightest quota in its tooltip and a quota card (usage bars, reset countdowns, tokens, suggested agent, errors in plain words), English and Traditional Chinese, open at login. It runs the bundled `quotapilot` and has no network code of its own. The same code builds for Linux (not in the release tarball yet).
- Code signing: the SignPath Foundation application was declined for now, so Windows builds stay unsigned; Windows may show a SmartScreen warning (More info, Run anyway). Check the SHA-256 on the release page (docs/code-signing-policy.md).

## 0.9.7

- Windows: `quotapilot.exe` carries product name and version information, and the release notes and website link the new code signing policy (docs/code-signing-policy.md; free signing through the SignPath Foundation program has been applied for).
- Privacy policy: links to the privacy policies of the services QuotaPilot contacts when you turn features on, and states that the statistics window and `quotapilot compare` download the public community file.

## 0.9.6

- Windows: the command-line zip now includes the Swift and Foundation runtime DLLs and the Microsoft C++ runtime it needs, so `quotapilot.exe` starts on a PC without Swift installed (it failed with "FoundationNetworking.dll was not found"). Keep all files in the zip together in one folder. Every release is now started from the extracted zip with only Windows system folders on PATH before it is published. Third-party notices for the bundled runtime are in the zip.
- Docs: macOS asks once for "files on a removable volume" when agent logs live on an external disk; explained in docs/providers.md.

## 0.9.5

- Same as 0.9.4, which was tagged but not released because a build check rejected a date-only change in the bundled price table. The check now compares prices only.

## 0.9.4

- Every interface text is now available in all 10 languages (Japanese, Korean, Spanish, French, German, Brazilian Portuguese and Italian added for update, sharing-consent, privacy, task and diagnostics texts). Hints name the real menu items in each language.

## 0.9.3

- Fewer macOS permission prompts for "Claude Code-credentials". Claude Code rewrites that keychain item when it refreshes its token, which can drop "Always Allow" and make macOS ask again. QuotaPilot now uses Claude Code's status-line quota (when connected and updated within five minutes) and does not touch the keychain at all; otherwise it reads the item once per token lifetime, keeps the token in memory only, checks `~/.claude/.credentials.json` first, never re-reads an expired or rejected token until Claude Code has written a new one (detected from the item's modification time, which needs no permission), and after a refused read waits six hours. Menu: **Retry Claude login access** appears when access is needed. `quotapilot watch` and one-shot commands share the same logic (`watch` used to read the item every refresh).

## 0.9.2

- Settings: the four tool buttons sit in two rows instead of one truncated row, and an error message is no longer hidden behind them.
- The local-runs sharing confirmation shows the exact data in a scrolling box, so it fits on screen with many models.
- 41 interface texts (Settings, statistics, community comparison, menus) are now in all 10 languages; a test keeps placeholders and coverage in check.
- Local models window: help texts are no longer shown twice.
- Website `/models/`: an explanation when a filter matches nothing, a hint in the cost calculator before numbers are entered, and full width on desktop.

## 0.9.1

- Windows: local model metering is not available yet (macOS and Linux only). `quotapilot local ...` says so on Windows and never writes or compacts the event log there; before, compaction could crash the Windows build.
- Fixed a race in the metering proxy where a response to a HEAD request could be read as having a body and swallow the next call's metering.

## 0.9.0

- With **Local models** off, QuotaPilot no longer contacts any local backend (status, probes, the Local models window, engine version probes) and never reads the oMLX key from the Keychain or sends it.
- Website: a model ranking at `/models/` (English and Traditional Chinese): every cloud model's list price, blended price, cache price, context, community-measured speed and rating, and local models by chip, memory and engine from shared reports (none shown until 3 people report a combination, with an honest empty state). Filter by type, provider, budget or your hardware, sort any column, and use the calculators: monthly cost for your usage (type it or paste `quotapilot stats --json`, read in the browser only) in your currency with an optional exchange rate, and an electricity calculator with your price per kWh, watts and hours. Two search pages are generated from the data: local LLM speed by Mac chip and LLM API price comparison. No benchmark scores are stored or shown; a smartness column exists only as a hidden empty slot.
- Sharing local runs (a separate opt-in choice, off by default and not part of a default share): per local model, the public model name, size and quantization, the inference engine and version, this computer's chip (Apple silicon by name, other computers only by vendor), memory size rounded up to a standard tier, a GPU core bucket, the operating system and the median tokens per second. The app checks model names against public open-weight families and drops anything else, and skips engines running on another machine. Ticking it shows exactly what would be sent (also `quotapilot share --only localRuns`). The collector keeps only fixed-list values; the site aggregates them by model, engine, chip and memory tier and publishes a row from 3 people (1-2 people: a rounded preliminary figure). See `PRIVACY.md` and `docs/local-llm.md`.
- Electricity cost of local runs: enter your price per kWh (empty by default; no country default), pick a currency (defaults to the system region's) and, if you like, the device power in watts (defaults to a typical value for your chip: Apple base 20 W, Pro 40, Max 70, Ultra 120, others 100; an estimate, since macOS cannot read real power without sudo) and an exchange rate for USD cloud prices. The Local part of the statistics window, the Local models window and `quotapilot local stats` then show the electricity cost of the measured inference time, per 30 days and per million tokens, beside the hypothetical cloud cost. Hidden, with a prompt to enter the price, while it is empty. New: `quotapilot local hardware`, `quotapilot local config electricity|currency|power|rate`. Texts in all 10 interface languages. See `docs/local-llm.md`.

## 0.8.0

- Local model usage (off by default): Ollama, LM Studio, llama.cpp, oMLX and Strata. Shows requests, input and output tokens, prompt and generation tokens per second, active time and a hypothetical equivalent cost on a reference cloud model (setting; default `claude-sonnet-5-5`) in the statistics window, the menu (**Local today**), a new **Local models…** window and `quotapilot stats` / `quotapilot local`. llama.cpp (`--metrics`) and oMLX are read automatically; a metering proxy (127.0.0.1 only, bytes passed through unchanged, only usage and timing fields read, prompts never stored) covers every other OpenAI- or Anthropic-compatible server. macOS app and, for the CLI proxy and pollers, Linux; the CLI still builds on Windows. While on, local-model calls in Codex and Claude Code logs are not booked twice. Texts in all 10 interface languages. See `docs/local-llm.md`.
- Cost and usage statistics, computed on this Mac from the model names and token counts already in your agents' logs (nothing new is read, and none of it is shared). The Usage statistics window and `quotapilot stats` (also in `--json`) show the equivalent API price at vendor list prices, the cache hit rate and what the cache saved, a bar of where the tokens went (cache read, new input, output, reasoning), shares and prices by agent and by model, call counts, and approximate active time. The menu bar has one line, **Today ≈ $X API-equivalent**. Subscription users do not pay this amount.
- Prices come from official vendor pages recorded in `site/data/models.json` (new `cacheRead` / `cacheWrite` fields; OpenAI prices and GPT-6.2 Astra / Sol added) and are bundled by `scripts/gen-prices.py`. Models without a price are shown as not priced and left out of the total; models run locally (Ollama, LM Studio, `name:tag` ids) are labelled Local at $0.
- Statistics files from earlier versions still load; usage recorded before this version has no model and is listed as an unknown model.
- Texts in all 10 interface languages.

## 0.7.0

- Quota alerts now include the router's suggestion. When Codex or Claude reaches 90% or would run out before reset, the same notification says whether to switch to the other agent (with how much it has left) or that both are low and which resets first. Still one notification per reset cycle, off by default, and it uses no quota. Texts in all 10 interface languages.

## 0.6.9

- QuotaPilot finds the Codex CLI when it was installed through Volta, Bun, pnpm, mise, asdf, nvm or fnm, even though a menu bar app started by the system has a minimal PATH. The Codex process is started with its own folder on PATH, so npm-installed launchers that need `node` also work.
- When Claude plan usage cannot be read, the card now says why (login not found, login expired, or usage unavailable) instead of only showing the data as stale. Turning Claude plan usage off clears the message.
- If you only use Claude Code, the card no longer shows an empty "Codex" card with a Codex error: it points to **Show Claude plan usage** under Connections and privacy…, and another agent's row shows that agent's own token total instead of the Codex account counter.
- `quotapilot` prints readable messages instead of internal error codes. `--json` output keeps the codes.
- `quotapilot watch` keeps one Codex connection open instead of starting a new one on every refresh.
- `quotapilot route --hours 6 review` and `quotapilot --only speed share` read their arguments correctly.
- Daily anonymous sharing tries again after about 3 hours when the network or the collector's server fails, instead of waiting a full day.
- Japanese, Korean, Spanish, French, German, Portuguese (Brazil) and Italian now have proper texts for "Codex not found" and "Sign in to Codex", and for the Claude plan messages.

## 0.6.8

- Security: the Claude Code login and the DeepSeek key are sent through a session that stores nothing. Earlier versions let macOS keep those requests, with their Authorization header, in the app's URL cache under ~/Library/Caches; 0.6.8 clears that cache on launch.
- Compare with the community: the statistics window and the new `quotapilot compare` show your output speed per model and how many tokens your plan window holds, next to the community median. Rows appear only once 3 people share the same model or plan; nothing is sent to compare.
- First launch also offers anonymous daily sharing (unticked); the install note mentions Claude Code.
- Reading agent logs is about 5 times faster and uses far less memory (a heavy day of Claude Code and Codex logs: 2 s instead of 10 s of CPU); `quotapilot watch` reads only what was appended since its last refresh.
- Linux and Windows: every push runs an acceptance check on Linux x64, Linux ARM64 and Windows x64 (works, uploads, privacy, CPU and memory). Plan and status: docs/linux-windows.md.
- Collector (already live): reports, counters and visit records are stored in Cloudflare D1 instead of Workers KV, which lifts the daily caps that came from KV's 1,000 writes a day. Older data stays readable and deletable.
- Website: the home page shows the app; the published site counts visits with Cloudflare Web Analytics (no cookies); the GitHub page links the website.

## 0.6.7

- Sharing privacy: a report names a model only when it belongs to a public family; private deployments and locally named models are left out on your computer and refused by the collector. The request no longer carries the system's user agent or interface language.
- `quotapilot open` starts the menu bar app from the terminal after a Homebrew install; `quotapilot open --link` also adds it to `~/Applications` so Spotlight finds it.
- Menu bar: items are grouped (card, everyday windows, tasks and records, anonymous sharing, updates), and a new **About QuotaPilot** submenu links the website, the GitHub page and the issue form.
- After sharing, the app and `quotapilot share` point to the community numbers on AI Quota Watch.
- Website: every plan and reset page shows how to install the app; the empty community section says how many more people are needed and links example data.
- Faster statistics backfills: avoid copying the growing call-deduplication table and quota history for every observation; preserve streamed updates and independent snapshots.
- Compact and Bars cache shared token/speed totals until their time window or source data changes, and avoid resetting unchanged titles and progress bars.
- Optional system readings poll only the selected sensors, reuse the temperature client and skip hidden/sleeping-card polling.
- History backfill stops when log collection is disabled and resumes from completed files. Cancelled reads do not skip unprocessed usage. Save statistics on a normal quit.
- Recover unscanned usage after widget downtime. The CLI honors saved collection choices; standalone Claude credential access is opt-in, and the app exposes it in Settings.
- Website: complete installation commands, platform-specific actions, working project-path hosting and standalone previews, durable visitor rollups and a corrected page-top link.

## 0.6.6

- First launch now asks before QuotaPilot reads Claude Code's saved login (Claude plan usage) or edits other agents' settings files (automatic connection). A new install starts with both off; an existing install keeps its choices and is asked to confirm them once. **Connections and privacy…** in the menu bar changes them later.
- Homebrew bottle: releases now include a prebuilt package built on GitHub's runners, so `brew install` no longer has to compile on Macs the bottle covers.
- Website: `/resets/` index pages, the Chinese home page links the Chinese reset history, and a test checks every internal link.
- Privacy policy: who runs the service and how to reach us, where data is processed, and what changed.
- Windows CI now runs the test suite.
- Website: third-party benchmark numbers (intelligence, speed, cost per task) are no longer republished. The model radar, effort ladder and effort pages are gone; the calculator now compares monthly API cost from each vendor's own price list and links to Artificial Analysis for benchmarks.
- Website report form: Cloudflare Turnstile is on.
- README rewritten around what the app does, with the full feature list moved to `docs/features.md`; both READMEs link the live website.
- Website data re-checked on 2026-11-12: Claude Fable 5.2 and Gemini 4 Carbon API prices, the announced Gemini price increases, and two reported plan tiers.

## 0.6.5

- **Command-line tool for Linux and Windows, built by GitHub:** each release now carries `quotapilot` for Linux (x64, ARM64) and Windows (x64; it also runs on ARM PCs) as a single file with a SHA-256 checksum, compiled on GitHub's own runners, so no personal machine is involved. The macOS app is still compiled by Homebrew on your Mac.
- **AI Quota Watch install box:** it picks Linux, Windows or macOS from your browser (locally, nothing is sent) and shows the matching command; buttons switch system and direct GitHub download links are listed for every platform.
- CI also builds and tests on Linux ARM.

## 0.6.3

- **Built on your Mac, no prebuilt app:** Homebrew now compiles QuotaPilot from source (`brew install dwagwd/quotapilot/quotapilot`, about two minutes) instead of installing a signed download. Update with `brew upgrade quotapilot`; the menu bar still tells you when a new version is tagged. The in-app downloader stays off because no signed builds are published.
- **Delete what you shared:** `quotapilot share --forget`, the menu bar's **Delete my shared stats…** and a link on the website delete every anonymous report from that computer or browser on the collector.
- **Prompt and cache statistics:** shared reports add new input, cache-read and cache-write token totals; AI Quota Watch shows each model's prompt-to-output ratio and cache share once 3 people report it.
- **Only the data the stats need:** the collector and the GitHub issue path share one field list; text fields accept only known values (no free text, so the site form's app field is now a list), numbers are range-checked, times are cut to the hour, and reports are kept 31 days instead of 35.
- **Choose what to share:** a **What to share** menu (speed, prompt and cache tokens, plan quota, limit events) and `quotapilot share --only …`; PRIVACY.md lists how long each kind of data is kept.
- **Protection against poisoned data:** the collector refuses reports dated in the future or more than 8 days back; the stats drop impossible numbers (speed above 4× the model's benchmark or 2,000 tok/s, calls over 15 minutes, absurd prompt or quota totals) before they reach a row; and a public "feels worse" warning now needs 5 people, 3 of whom say so.
- **Anonymous sharing only:** `--github` / `--submit` and the website's GitHub fallback are gone, the community workflow no longer reads GitHub issues, and the issue template is removed. Reports go only to the anonymous collector.
- **Stronger privacy for everyone who shares:** the hour-of-day chart of limit events now needs 3 different people per provider like every other row (before, it could show one person's working hours).
- Builds no longer embed the build machine's folder paths, and the build refuses to package a binary that still contains one.
- AI Quota Watch: the top strip now separates when sources were checked by hand, when community data was compiled, and when the page last loaded (it no longer says LIVE / "Data just now"). Plan rows label price, usage multiple and limits separately, so a third-party price on an otherwise official row is visible. The model radar leaves unknown values unscored (dashed outline with a "?" marker) instead of scoring them 0. The report form shows the exact payload before **Send anonymously**. Links to #sections land below the sticky top bar, also on first load.
- AI Quota Watch: the calculator opens with a workload pick: set a quality bar, then see the cheapest and the fastest priced model that clear it, with the reason and limits one click away. Models without a score or a verified price are listed as not compared instead of being ranked. Presets set a suggested quality bar.

## 0.6.2

- **`quotapilot` command comes with the app:** the app bundle now includes the CLI (`QuotaPilot.app/Contents/Helpers/quotapilot`) and the Homebrew cask puts it on `PATH`, so `quotapilot share` works right after `brew install --cask`.
- **Auto-continue resumes the right session:** the interrupted Codex session is noted when the limit is first reached, and only that session is resumed after the reset. If several sessions were active, QuotaPilot asks you to resume manually instead of guessing. It resumes only when every quota window has a fresh reading below the limit, and gives up if the account changed.
- **Routing:** an agent that is at its limit is no longer chosen for work now, even when its reset is minutes away.
- **Token counts:** a Claude Code reply that is rewritten while it streams is counted with its final token numbers instead of the first partial line.
- Privacy notice rewritten around the current defaults (log reading, background update downloads, collector vs. GitHub sharing).
- AI Quota Watch: community rows need three different people, visit counting no longer loses concurrent visits and visitor hashes expire after 8 days, table sorting works from the keyboard, and the report form keeps your report with a retry and GitHub option when the collector is down.

## 0.6.1

- **Anonymous sharing:** `quotapilot share` and **Share anonymous stats daily** now send reports to the AI Quota Watch collector instead of filing GitHub issues. No GitHub account is involved; the collector keeps only a keyed hash of a random id for this computer, never your IP address, and deletes reports after 35 days. `--github` or `--submit` still file an issue.
- AI Quota Watch moved to https://aiquotawatch.pages.dev/ (Cloudflare Pages, with the collector at `/api`).
- Claude Max plans show as Max 5x or Max 20x (from Claude Code's rate-limit tier) in the card, status and shared reports. Claude rate history restarts once after updating.

## 0.6.0

- **Updates inside the app:** QuotaPilot checks GitHub once a day (turn off with **Check for updates automatically** in the menu bar), downloads a new version in the background with progress in the menu, verifies the SHA-256 digest, code signature, Developer ID team and notarization, and notifies once. **Restart to update** then swaps it in within seconds and keeps your settings. A failed download retries once; nothing installs without your click.
- **AI Quota Watch:** the project website now lives in `site/` (plan quotas for GPT, Claude, Grok and Gemini, Codex reset history, reasoning-effort comparisons, community stats).
- **`quotapilot share` (opt-in):** previews anonymous speed per model and reasoning effort, quota percentage against tokens used per 5-hour or weekly window, and limit hits, then shares them only if you confirm. `--submit` files the report with the GitHub CLI; **Share anonymous stats daily** in the menu bar (off by default) does it once a day. No prompts, paths, project names or account ids.
- **Gemini CLI and Grok CLI token logs** are read for the All agents totals (Gemini also gives output speed per model).
- Speed samples record the model and reasoning effort; Claude Code thinking tokens are counted as reasoning.
- On Windows, links open without passing through `cmd`.

- Fix Claude quota rate, pace forecast and quota alerts: Claude's usage endpoint returns a slightly different sub-second reset time on almost every request, which restarted the rate history on each refresh (so Claude never showed a rate or forecast) and could re-send the 90% alert. Reset times within 60 seconds now count as the same reset.
- `quotapilot --help` and `--version` work as flags; fractional `--hours` are shown as `30m` or `1.5h` instead of `0h`/`1h`.

## 0.5.0

Renamed to **QuotaPilot** (repository `dwagwd/quotapilot`; old links redirect). Adds the cross-platform `quotapilot` CLI with Linux builds.

- **Fixes from a full review:** re-running the Claude/Antigravity status-line setup after the rename no longer makes the bridge call itself (it now wraps what the old bridge wrapped); turning "Import other agents" off stays off; Settings keeps quota windows of a provider that is temporarily offline; lengthening the observation window or re-enabling agent logs rescans instead of showing too few tokens; `quotapilot config` changes now reach the macOS app; `status.json`, `history.json` and `tokens.json` are user-only (0600) and the data folder 0700; reinstalling replaces the app instead of merging into it; Codex request timeouts and retries fire while a menu is open; installing a bridge no longer blocks the UI and times out; a hung original status-line command no longer crashes the bridge; reroute notifications are not repeated after a restart; Cursor spend over the cap shows 100% instead of nothing; Claude plan history is kept per account; `--hours` rejects invalid values; saving the DeepSeek key updates it in place instead of delete-then-add.
- Fix repeated keychain prompts for "Claude Code-credentials": Claude Code rewrites that item on every token refresh, which reset the app's "Always Allow". The token is now read through `/usr/bin/security` and cached until it expires.
- **System readings (optional):** CPU %, GPU %, temperature (°C or °F, hottest die sensor on Apple silicon), RAM % and disk % on the card, each chosen in Settings; sampled every 5 s (15 s with energy saver) only while shown.
- **App icon:** a quota gauge with a paper-plane needle, drawn by `scripts/make-icon.swift` (`assets/AppIcon.icns`).
- The Settings window fits the screen, scrolls, resizes, and zooms (pinch, or − / 100% / + in its title bar).
- **Choose what each agent line shows** (Settings): reset time, quota rate, tokens, output tok/s, model, effort and the all-agent total can each be turned off.
- Compact and Bars styles now follow Settings: custom text color, and the quota selection (per agent; a selected window the backend no longer reports, such as an old Codex secondary window, keeps that agent visible). Each agent line adds its output tok/s and current model/effort (e.g. `opus-5-5/med`, `gpt-6.1-sol/medium`); Claude effort comes from Claude Code's log.
- Fix intermittent link failures and a possible wrong app binary: the app and CLI products were `QuotaPilot` and `quotapilot`, the same file on case-insensitive disks. The app product is now `QuotaPilotApp`.
- The card's headline token rate is now output tok/s (decode lower bound) instead of all tokens per second; the all-token figure, dominated by cache reads, is labelled "consumption incl. cache" in the tooltip, and the Codex account row says "incl. cache".
- **Output speed (decode lower bound):** per model call, output tokens (including reasoning) divided by the call's wall time — from the prompt or tool result to the end of the response (Codex `token_usage_record`, Claude Code's last block of each message). Shown in the All agents tooltip, a new chart in Usage statistics, and `quotapilot status/stats`. Because the time includes prefill and time to first token, it is a lower bound on decode (TG) tok/s; the existing token/s figures remain total tokens over wall-clock time.
- **Current model and reroute detection:** shows the model each agent is using (Codex: requested model and reasoning effort from the session log; Claude Code: the model that actually answered). When Codex reports a `model_reroute` (the server answered with a different model than requested, e.g. for content it flags as high-risk), the card marks the agent with ⚠︎, sends a notification, and `status.json` / `quotapilot status` list the reroute with its reason.
- **Windows and Linux: the `quotapilot` command-line tool.** `status`, `watch`, `route <web|review|plan|implement>`, `stats` and `config` work on macOS, Linux and Windows: Codex quota through the Codex app server, Claude plan usage through the Claude Code login (`~/.claude/.credentials.json`, or the keychain on macOS), token breakdowns from local logs, and the same quota router and task rules. The core no longer depends on Apple-only APIs. The menu bar app remains macOS-only.
- Fix Codex quota going stale: request rate limits before `account/read`, which current Codex app servers do not answer first.
- **Renamed to QuotaPilot** (app, executable, bundle ID `io.github.dwagwd.quotapilot`, data folder `~/Library/Application Support/QuotaPilot`, build variables `QUOTAPILOT_*`). The first launch moves the old data folder (leaving a symlink for installed bridges), copies preferences, and moves a saved DeepSeek key; the install script removes the old app.
- **Per-second rates:** choose seconds as the rate unit (tokens/s, %/s); small quota rates get more decimals.
- The 30-day statistics backfill reads file by file and resumes after a restart.
- **Quota order** (Settings): as detected, most used, resets soonest or by name, plus pinning one agent to the top; applies to the compact, bar and detailed extra rows.
- **Task routing rules** (Agent collaboration): choose Codex, Claude or Automatic separately for web/research, code review, planning, and implementation/other work. Rules fall back to the other agent when the chosen one is under 10% quota; `status.json` exposes `router.byTask`, which the skills follow.
- **Orchestrator mode** (Agent collaboration): `orchestrate-codex` lets Claude Code plan, write a spec, have Codex implement with `codex exec --sandbox workspace-write`, then verify the diff and checks itself and send focused fixes back (up to three rounds); `orchestrate-claude` is the same with Codex planning and Claude Code implementing (`claude -p --permission-mode acceptEdits`). Workers never commit or delegate.
- **Card style** (Settings): Detailed (original), Compact (one line per agent such as `Claude  5h 37% ↻2h39m  wk 96% ↻4h29m  ≈2%/h 780M`, with the all-agent token total in the title), or Bars (a small bar per limit). In Detailed, the selected window's sibling limits stay on the same line.
- **Agent collaboration** (menu bar → Agent collaboration…, each option off until chosen): a `codex-review` skill lets Claude Code get an independent read-only review from `codex exec`; a `claude-review` skill lets Codex get one from `claude -p` in plan mode; separately, Codex can use Claude Code's tools over MCP (`claude mcp serve`), which is not a Claude review. Skills check the quota router first, and a delegated run never delegates again (`AGENT_DELEGATION_DEPTH`).
- **Quota router** (Automatic / Codex first / Claude first): every 5-hour and weekly window counts, the tightest window decides an agent's headroom, a window resetting within 30 minutes counts as replenished, and agents under 10% are skipped. `status.json` exposes `router` (`agent`, `reason`, per-agent `headroom`).
- **Usage statistics window** (menu bar → Usage statistics…): 24h / 7d / 30d totals and averages per hour, token curves per provider with an input / cache / output / reasoning breakdown, and quota-used curves with percentage points consumed per hour for every window. History is kept for 35 days in `usage-stats.json`; the first launch backfills 30 days of agent logs and earlier Codex quota checkpoints.
- **Claude Pro/Max plan usage without a status line:** the 5-hour and weekly limits come from the same usage endpoint Claude Code uses, with the Claude Code login (macOS asks once for keychain access). Works for the Claude desktop app and remote sessions. Connected providers are added to the card automatically the first time.
- The All agents row lists the top providers (for example `Codex 1.7B · Claude 780M`).
- **Open at login** option (Settings), using a macOS login item.
- **Connect detected agents automatically** (Settings, on by default): on launch and every 30 minutes the widget installs the Claude Code / Antigravity status-line bridge where the status line is free or a shell command (keeping the old command and backing up settings), turns on provider imports, and reads the DeepSeek balance with a keychain key or the key Claude Code uses for api.deepseek.com.
- **All agents token row:** totals tokens across Codex and Claude Code from local session logs, split into input, cache read, cache write, output and reasoning, per provider. Claude Code pointed at DeepSeek, Kimi, GLM or Qwen is attributed to that model family. Only token counts are read.
- **Remaining quota:** the reset line shows the remaining percentage next to the countdown.
- **Auto-continue (optional, off by default):** when a full Codex window resets, run `codex exec resume` once for the session that was interrupted, in its project folder; output goes to `auto-continue.log`.
- **Connect agents…** menu: one-click Claude Code / Antigravity quota bridges (bundled in the app), and a DeepSeek balance from an API key kept in the login keychain.
- Find the Codex CLI inside newer ChatGPT desktop builds (`Resources/codex-cli/`). Previously the widget stopped updating after the ChatGPT app moved the CLI.

## 0.4.0

- Release tooling: optional universal (arm64 + x86_64) builds, Developer ID signing with the hardened runtime, notarization and stapling in `package.sh`, and a Homebrew cask template.
- Add optional quota alerts (off by default): a system notification once per reset cycle when a quota reaches 90% or would run out before reset at the current pace.
- Archive the usage event log at 20 MB as `usage-events-<UTC time>.jsonl`; exports include archives.
- Keep unreadable task/observation ledgers as `*.corrupt-<time>.json` instead of overwriting them; repair torn JSONL lines, roll back failed appends, and cap the unsent event buffer.
- Translate token, bridge, and account-mismatch error codes in event history, and clear account-mismatch failures once identities match again.
- Add a pace forecast: the quota rate tooltip shows the projected usage at reset, or when the window reaches 100% first; the rate turns orange when it would run out before reset, and `status.json` exposes `forecast`.
- Add per-source freshness diagnostics with last attempt/success times, data age, retries, and bridge snapshot errors.
- Add a local Codex task ledger for task metadata, elapsed time, retries, and verification outcome.
- Add an append-only usage event ledger with account checkpoints, data gaps, account switches, quota resets, source corrections, and source recovery events.
- Save account quota and token-counter snapshots separately from task consumption; do not infer per-task usage from account-wide changes.
- Add local JSON/JSONL exports for task records, linked account observations, and the long-term usage event stream.

## 0.3.1 — First public source release

- Correct provider-specific freshness/tooltips and suppress unrelated Codex errors on other providers.
- Reject invalid percentages consistently and hide expired quota rates in status snapshots.
- Support reinstalling when the existing app runs from a different location.
- Create provider settings backups and temporary files with private permissions from the outset.
- Report the actual app version during app-server initialization.
- Publish source installation instructions, checksums, and the release audit scope.

## 0.3.0

- Ten interface languages plus automatic system selection.
- Compact percentage-rate notation with explicit percentage-point definitions.
- Optional additional quota rows, RGB text/background controls, and energy saver.
- Cache rates, suspend hidden UI updates, and update only countdown text on timer ticks.
- Optional official Claude Code/Antigravity CLI status-line bridges and Cursor Teams spend-cap collector.
- Backward-compatible preference migration, bridge validation, and private GitHub CI preparation.

## 0.2.0

- Added a settings gear in both card sizes and an editable settings window.
- Added English, Traditional Chinese, Simplified Chinese, and follow-system language modes.
- Added configurable 1-minute to 30-day observation windows and independent minute/hour/day rate units.
- Added account token consumption alongside plan quota consumption; each uses its own reported counter.
- Display backend plan labels and restart quota observation when the plan changes.
- Preserve quota when token usage is unsupported or times out; migrate existing quota history.
- Prepared MIT licensing, contributor/privacy/security guidance, macOS CI, and sanitized source/app packaging.

## 0.1.0

- Initial native floating card, quota windows, reset countdown, hourly quota rate, and Codex launch plugin.
- Added local persistence, stale-data behavior, subprocess recovery, and single-instance startup.
