# QuotaPilot tray app (Windows and Linux)

`desktop/QuotaPilotTray/` is a small C# app (.NET 8, Avalonia 11) that gives Windows and Linux a tray icon and a quota card like the macOS menu bar app. This is milestone 1; see [desktop-parity-plan.md](desktop-parity-plan.md) for what follows.

## What it shows

- **Tray icon** with a tooltip for the tightest quota window, for example `Codex 92% · resets 1h 20m`.
- **Card** (about 320 px wide, dark like the macOS card; **always on top** by default, see below):
  - one row per quota window: agent, plan, window length, a usage bar with the percentage, and the time until reset. The bar turns amber from 75 % and red from 90 % or when the limit is reached;
  - tokens for the last 24 hours;
  - the router's suggested agent;
  - problems in plain words, for example "Codex not found. Install the desktop app or CLI."
- **Right-click menu**: Refresh, Open stats in terminal (`quotapilot stats`), Always on top, Start with Windows (Start at login on Linux), Settings…, About, Uninstall QuotaPilot…, Quit.
- The same ten languages as the macOS app (English, 繁體中文, 简体中文, 日本語, 한국어, Español, Français, Deutsch, Português (Brasil), Italiano), chosen from the system UI language or in Settings → General. Set `QUOTAPILOT_TRAY_LANG=zh-TW` (or `en`) to force one. `QuotaPilot.exe --show-card` opens the card right after the first read (used by the clean-Windows screenshot check).

## Settings

**Settings…** opens a window with the same five tabs and wording as the macOS Settings window: General, Card, Agents, Privacy & sharing, Advanced. Changes apply at once (no Apply button), Esc closes, and turning on Claude plan usage or agent logs asks for confirmation first, as on macOS. Options the tray cannot back yet stay visible but disabled with a one-line note, so the layout is the same on every system.

Where a setting is stored decides how it is changed:

- **Shared with the CLI and the macOS app** (agent logs, quota router mode, per-task rules): the tray runs `quotapilot config ...` and then reads `quotapilot config` back, so the window always shows the stored value and the card refreshes. The tray never writes the CLI's settings file and has no network code for this.
- **Tray only** (language, refresh interval, energy saver, always on top, card position, collapsed, card style, windows to show, order and pin, colors): `tray-settings.json` under `%LOCALAPPDATA%\QuotaPilot` (Linux: `~/.local/share/QuotaPilot`). The refresh interval is a whole number between 30 seconds and 24 hours; an invalid value is put back and the error stays visible until the next valid edit. Energy saver refreshes at most every 120 s, as on macOS. A new language rebuilds the menu, card and Settings window at once.
- **Start at login**: the existing autostart entry (registry value or `.desktop` file).

| Tab | Available now | Disabled (no backing yet) |
| --- | --- | --- |
| General | language, refresh interval, open at login, energy saver, automatic update checks, install updates automatically, quota alerts, report a problem | (none) |
| Card | card style (Detailed, Compact, Bars), show multiple quotas and which windows, quota order and pinned agent, custom text and background colors (hex fields with a swatch), live preview | card fields (reset time, rate, tokens, model, effort, total) and system readings (CPU, GPU, temperature, memory, disk) |
| Agents | detected agents with where Codex and its data were found, quota router mode, per-task rules, connect Antigravity quota, DeepSeek API key (system secret store, masked, one-click delete), import other agents' usage, connect agents automatically (asks first), connection guide link, API usage and cost | auto-continue (macOS app only for now; the page says so) |
| Privacy & sharing | agent logs, preview of what a share would send (`quotapilot share --json`, sends nothing) | daily sharing, what to share, delete shared stats (use `quotapilot share --forget` in a terminal) |
| Advanced | Local models… (opens `quotapilot local` in a terminal), log detail, open log folder, copy diagnostics | usage-speed interval and unit, export usage events |

## Always on top, position, collapse

Same as the macOS card. **Always on top** is in the tray menu (macOS wording; it is only in the menu there too) and is **on by default**, so the card is visible from the first launch:

- the card stays above other windows, is not in the taskbar and does not take focus when it appears;
- drag it by its background; the position is remembered in `tray-settings.json` and pulled back onto a visible screen on the next start (a removed monitor does not strand it);
- the `–` button collapses it to the title row (first window and its percentage, `⌄` expands) and the state is remembered; the right edge stays where it was;
- a click on the tray icon hides or shows it.

With the item off the card is a popup near the tray that hides when it loses focus, as in 0.9.11. On Linux "always on top" is a hint to the window manager (some Wayland compositors ignore it and do not let a program place a window).

### Card styles

Settings → Card → Card style, as on macOS: **Detailed** (the first window large with a bar and its reset line; with "Show multiple quotas" the other windows follow as compact lines), **Compact** (one line per agent: `Claude  5h 24% ↻2h10m  wk 95% ↻4h5m`) and **Bars** (default in the tray; one bar per limit). The window ticks choose which windows show (nothing ticked shows all), the order is as detected, most used, resets soonest or by name with an optional pinned agent first, and Colors → Custom sets text and background. The card redraws at once.

### Quota alerts and update checks

**Show quota as** (Settings → Card): **Used** (default) or **Remaining**, the same setting as on macOS and `quotapilot config quota-display remaining|used`. It changes the percentages, bars and tooltip of the card ("8% left" instead of "92%"; estimates keep "≈"; amount-only rows such as "12 remaining" are the same in both). Quota alerts keep their own wording ("92% used").

**Windows per agent** (Settings → Card): **Each window** (default) shows every quota window of an agent (5 h and weekly) on the card and the collapsed card; **Tightest only** shows the one that runs out first, with its tag. Windows are never added together. Ticking a window in the list chooses its agent. Unlike *Show quota as*, this is kept in the tray's own settings file and does not change `quotapilot status` (the CLI has its own `quotapilot config windows-per-agent`).

Both are in Settings → General with the macOS wording. **Quota alerts** (off by default, as on macOS) send one notification per kind (90% used, or "would run out") for each window and reset cycle: at 90% used, or when, at the pace observed over the last hour, it would run out before it resets (same rules as macOS; the text is "92% used · Reset 1h 20m" or "100% in 2h 0m · before reset at this pace"). `status --json` carries no pace, so the tray measures it from its own readings: the "run out" alert needs about a quarter of an hour of observation after the tray starts, with at least two points of movement, and the 90% alert works at once. Which alerts were sent for which reset cycle is kept in `tray-state.json` next to `tray-settings.json`, so a restart does not repeat them. The macOS suggestion line ("Consider switching to ...") is not included. Windows uses a notification-area balloon (`Shell_NotifyIcon`), which Windows 10 and 11 show as a normal toast, needs no installer or app registration and reports clicks; Linux uses `notify-send` when it is installed (nothing otherwise). Clicking an alert shows the card. **Automatic update checks** (on by default) look once a day for a newer release on your update channel, notify once per version, and a click opens Settings → General; see [Updates](#updates) below.

### Languages

The tray has no string tables of its own. `scripts/export-tray-strings.py` reads the macOS Swift tables (`Sources/UsageCore/*Localization.swift`) and writes `desktop/QuotaPilotTray/Core/Strings.generated.cs`; `desktop/tray-strings.map.json` says which macOS key each tray key takes its text from. Strings only the tray needs (Windows wording, tray menu, tray-only notes) live in `Sources/UsageCore/TrayLocalization.swift` in all ten languages, so macOS stays the single source. After changing any of those files run `python3 scripts/export-tray-strings.py`; `--check` (run by the Desktop workflow, `scripts/check-release.py` and a unit test) fails when the generated file is stale. The system language maps as on macOS: zh-TW/HK/MO/Hant to Traditional, other zh to Simplified, any pt to Brazilian Portuguese, and ja, ko, es, fr, de, it by language; anything else is English.

## How it works

The app does not read quota itself. Every 60 seconds, and when the card opens or you press Refresh, it runs the `quotapilot` command found next to it, in its `cli\` folder, or else on `PATH` with `status --json` and draws the result. Numbers and routing are therefore the same as in the CLI and the macOS app. A failed read keeps the last good rows on the card and adds a line saying what went wrong.

`Core/` holds the CLI runner, the JSON model, formatting and strings (no UI code, unit tested). `UI/` holds the views. `TrayController` ties them together; later windows share its CLI client and `Loc` strings.

## Privacy

The tray app makes no network requests of its own, with one exception: while **Check for updates automatically** is on (the default, as on macOS) it makes one HTTPS request a day to `https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30` to read version numbers, release page links and file checksums (no account data; a check downloads and installs nothing). **Update now** on a Windows installer copy additionally downloads the installer and `SHA256SUMS.txt` from that GitHub release, after you click it, or without a click only when you turned on Install updates automatically (see [Updates](#updates)). Turn the setting off in Settings → General and it makes no request at all, and **Install updates automatically** (off by default) then does nothing either. With both on, the installer and `SHA256SUMS.txt` of a newer normal release are also downloaded without a click, when you are away (see [Updates](#updates)). Otherwise it has no network code. It only starts the `quotapilot` command beside it (never itself: in the Windows zip and installer the command-line tool lives in a `cli\` folder because `QuotaPilot.exe` and `quotapilot.exe` would be the same name on a case-insensitive file system) and, on request, a terminal or your browser (About links). What the command itself reads and sends is described in [PRIVACY.md](../PRIVACY.md). "Start with Windows" writes one value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`; on Linux it writes `~/.config/autostart/quotapilot-tray.desktop`. Turning the option off removes it.

## Install

- **Windows, installer (recommended)**: run `QuotaPilot-Setup-x64.exe` from the release page. It installs for your user only (no administrator rights) into `%LOCALAPPDATA%\Programs\QuotaPilot`, adds a Start menu entry and optionally starts QuotaPilot when you sign in, and appears in Settings > Apps.
- **Windows, zip**: extract `quotapilot-windows-x64.zip` into a folder and double-click `QuotaPilot.exe`. The command-line tool and its DLLs are in the `cli\` folder (`cli\quotapilot.exe`). Neither is signed yet (SignPath application in progress), so SmartScreen may ask for confirmation.
- **Linux**: the release tarball does not include the tray app yet (planned). Build it with the .NET 8 SDK: `dotnet publish desktop/QuotaPilotTray -c Release -r linux-x64 --self-contained -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true`, and put `quotapilot` (from the CLI archive) next to the result `QuotaPilotTray`. GNOME shows tray icons only with an AppIndicator extension; KDE, XFCE and others work out of the box. The runtime needs `libicu`.

## Uninstall

Every route removes the same things, and nothing is left behind except the files you made yourself:

- **Windows, installer**: Settings > Apps > Installed apps > QuotaPilot > Uninstall (or **Uninstall QuotaPilot…** in the tray menu, which starts the same uninstaller). It first runs `cli\quotapilot.exe uninstall --yes`, then deletes the program files, the Start menu entry and its own Settings > Apps entry. `unins000.exe /KEEPDATA` (in the install folder) keeps your settings and history.
- **Windows zip and Linux**: **Uninstall QuotaPilot…** in the tray menu asks once, runs `quotapilot uninstall --yes`, shows what was removed and tells you the folder can now be deleted; or run `quotapilot uninstall` in a terminal (it lists, then asks; `--dry-run` only lists, `--keep-data` keeps settings and history). Then delete the folder you extracted.
- What `quotapilot uninstall` removes: `%LOCALAPPDATA%\QuotaPilot` (Linux: `~/.local/state/quotapilot` and `~/.local/share/QuotaPilot`), the `QuotaPilot` value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (Linux: `~/.config/autostart/quotapilot-tray.desktop`), and the changes made to Claude Code, Codex and Antigravity: the status line is put back to the command you had before the bridge, skills QuotaPilot generated are deleted, and the `claude-tools` MCP entry QuotaPilot added to `~/.codex/config.toml` is removed. Only QuotaPilot's own entries are touched; each edited file is first copied to `<name>.quotapilot-uninstall-backup-<time>`. Exit codes: 0 done (or nothing to do), 1 a step failed, 2 not confirmed (no `--yes`, no terminal or no answer), 3 the macOS app is running, 4 you answered no. A folder that holds the running program is never deleted. If a step fails, the installer's uninstaller stops before removing files (silent run) or asks, so `cli\quotapilot.exe uninstall` remains available to finish.

## Build and test

```sh
dotnet test desktop/QuotaPilotTray.Tests          # parsing, formatting, strings, autostart, settings, card and Settings rendering
dotnet run --project desktop/QuotaPilotTray       # tray app (needs quotapilot on PATH, or QUOTAPILOT_TRAY_CLI=<path>)
```

The tests include a headless Avalonia rendering of the card for several fixtures, themes and languages, and of every Settings tab in English and Traditional Chinese (`settings-<n>-<tab>-<lang>.png`). PNGs are written to `screenshots/` beside the test binary (or to `QUOTAPILOT_SCREENSHOT_DIR`) and uploaded by the `Desktop` workflow as artifacts. The fixtures in `desktop/QuotaPilotTray.Tests/Fixtures/` follow the real `quotapilot status --json` output, including `clientMissing` and a reached limit.

## Known limits (milestone 1)

- The card opens at the bottom right of the primary screen's work area rather than exactly at the icon.
- No notifications, statistics window or card styles yet. Settings covers what the CLI already stores; the disabled options in the table above come with later milestones.
- Linux packaging and Windows code signing are open.

## System readings on the card

Settings → Card → "System readings on the card" adds one muted line under the quotas. CPU and memory come from the operating system's own counters, disk is the used share of the system drive, and GPU is the busiest engine of the "GPU Engine" performance counters on Windows (AMD `gpu_busy_percent` on Linux; other Linux GPUs show "—"). Temperature is offered only where an ordinary user can read it (Linux `thermal_zone`/`hwmon`); on Windows it is hidden. Readings are taken every 5 seconds while a reading is selected, and nothing is sampled when none is.

## Card background (system material)

On Windows 11 the card's background is the system's Acrylic (Mica if Acrylic is not available): what is behind the card shows through, blurred, under a dark tint, like the macOS card's HUD material. The card keeps its own dark tint and slightly brighter text on top of it, so body text stays at least 4.5:1 against any backdrop; no image backgrounds are used. Windows 10 and Linux show the solid dark card. Set `QUOTAPILOT_TRAY_MATERIAL=off` to force the solid card. Custom colors (Settings → Card) replace the material tint with your solid colors.

## Updates

Settings → General has an **Updates** section (the macOS Settings window has the same one, with the same words in all ten languages): current version, latest version on the chosen channel, last check, **Check for updates**, **Update now** (only when a newer version exists), the **Update channel** and the automatic-check switch.

- **Channels.** **Stable** (default) offers GitHub releases with `prerelease=false`; **Latest** also offers pre-releases (`0.9.16-rc.1`). The tray stores the channel in `tray-settings.json` (`UpdateChannel`); the command-line tool has its own (`quotapilot config update-channel stable|latest`, used by `quotapilot update check`). Version order is SemVer: a pre-release sorts before its release. Switching the channel forgets what the other channel found and checks again.
- **Check.** One request to `releases?per_page=30` (drafts dropped, newest by version, safe tags only, links on `github.com/dwagwd/quotapilot` only). The result and the time are kept in `tray-state.json`, so Settings shows them without a new request. The daily check obeys **Check for updates automatically**; the button always asks.
- **Update now** depends on how this copy was installed:

| Install | Detection | What happens |
|---|---|---|
| Windows installer (`QuotaPilot-Setup-x64.exe`) | `unins000.exe` beside `QuotaPilot.exe` | Downloads `QuotaPilot-Setup-x64.exe` and `SHA256SUMS.txt` of the same release (https; first link `github.com/dwagwd/quotapilot/releases/download/<tag>/`, redirects only to github.com or `*.githubusercontent.com`, at most 5, each checked; size caps), compares SHA-256 (the line in `SHA256SUMS.txt`, and GitHub's reported digest when present), then runs the installer with `/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /RELAUNCH=1` (no shell, argument list). The installer stops this tray, replaces the files and starts QuotaPilot again. The files are in `%TEMP%\QuotaPilot-update-<id>` and are deleted afterwards (an earlier run's leftovers older than 10 minutes are removed at the next start). Missing line, wrong hash, wrong host or a failed download: nothing runs and the reason is shown. |
| Windows zip | no `unins000.exe` | Cannot update itself: opens the release page and says so. |
| Linux | any other system | Shows the tarball link for this CPU and the command (`curl -fLO <url> && tar -xzf <file>`), and opens the release page. Nothing replaces itself. |

- **Release notes, progress, restart.** When a newer release exists, Settings shows a plain-text summary of the release's notes (the GitHub release body with HTML, images, links and Markdown marks removed; at most 8 lines and 600 characters, cut at a word) under the status line, before **Update now**. While the Windows installer copy downloads, the status shows the percentage (`Downloading the update: 42%`; no percentage when the size is unknown) and **Cancel download** stops it at once: nothing runs, the temporary folder is deleted and the page says "Download cancelled. Nothing was changed." When the verified installer starts, the page says **Restarting QuotaPilot…** (the installer stops the tray and starts it again). After the restart Settings shows "Updated to QuotaPilot X" once and a notification says so too (the tray remembers the version of its last run in `tray-state.json`). Any failure (`upd.err.*`) is one line plus **Try again**, which starts the update again; a failed check also offers **Try again**.
- **Install updates automatically** (off by default; `AutoUpdate` in `tray-settings.json`; it also needs **Check for updates automatically** on, and with that off nothing is downloaded at all). A Windows installer copy then downloads, verifies (the same SHA-256 path as above) and installs a newer release by itself, without a click. It does so only when everything says nobody is using the computer: no Settings window open, no status read, no check or update running, **no keyboard or mouse input for 10 minutes** (Windows `GetLastInputInfo`; a system that cannot say counts as busy) and no `quotapilot` command-line process running from the install folder. At most one try is made per daily check: if the moment is not idle, later refreshes of that check ask again, and once a try has started (or failed because files were in use) the next one is at the next daily check. The installer is started with `/NOCLOSEAPPLICATIONS` (the manual one uses `/CLOSEAPPLICATIONS`), so it never closes another program; files in use end the run with `failed:files-in-use`, which is not held against the release. Only normal releases are installed unattended: on the Latest channel a pre-release only notifies. Every other install kind (zip, Homebrew, macOS app, Linux) only notifies, with a line saying that this install is not updated automatically. Anything that ends an automatic or manual run without an installed update (a failure, a bad checksum, **Cancel download**, an installer that returned an error) blocks automatic installs of that release (`AutoUpdateFailed` in `tray-state.json`) until you click **Update now** or **Try again** and it succeeds. A pending marker is written just before the installer starts, so an installer that kills the tray and never reports (a crash, a power cut, an antivirus) also counts as a failed attempt; "Updated to X" at the next start clears it. A failed automatic install is told by a notification at once and, the next day, by "The automatic update did not finish". Switching the channel still cancels a running download (UPD-07), and the installer's result note is still read at start (UPD-01). The decision table is `AutoUpdatePolicy` (C#) / `AutoUpdate.decide` (Swift), tested with the same cases, and `UpdateDriver` (the daily check, the notification and the install decision) has fake-based tests. The command line and the macOS app have their own `quotapilot config auto-update on|off` (notify only; `config show` prints it); the Windows tray does not read it and uses the switch in Settings → General.
- **Report a problem** (Settings → General, all ten languages). Copies the redacted diagnostics (what Copy diagnostics copies: `quotapilot doctor` plus the last 200 redacted log lines) to the clipboard, then opens `https://github.com/dwagwd/quotapilot/issues/new?template=bug_report.yml` in the browser and says "paste them into the form". Nothing is sent by QuotaPilot and the address carries no data of yours; if the copy fails, the form still opens and the page says so.

On macOS (not the tray): Homebrew installs show `brew upgrade dwagwd/quotapilot/quotapilot` with a Copy button (pre-releases are not in Homebrew: release page); other app copies open the release page, because releases carry no macOS app download. The macOS app's own signed download-and-swap code stays off until signed builds exist (`AppUpdate.teamID`).

The upgrade logic of the installer (`[Code]` in `packaging/windows/quotapilot.iss`: detect the running tray by its full path, stop it in a silent run, restart it) works in this order, because the tray that started the installer is gone once it is stopped: the install folder must be writable first (otherwise setup exits with code 1 while the tray still runs, and the tray shows the error); then the tray is stopped and every installed file is test-renamed (a file that is in use or protected aborts setup before anything is replaced); whatever happens after that, setup starts the installed tray again and, when no update happened, leaves `update-result.txt` (`failed:<reason>`) next to `tray-state.json`. The tray reads and deletes that note when it starts and shows "The last update did not finish" in Settings. A failure in the middle of copying is rolled back by Inno Setup before this runs. Switching the channel while a download or verification is running cancels it: the other channel's installer never starts, no error is shown, and the new channel is checked when the old work has ended. Downloads end after 30 seconds without data or 15 minutes in all, and the checksum list is read in pieces and refused above 64 KB. The same logic is exercised on a Windows runner by the **Desktop** workflow (two installers built from the same script) and, between two published releases, by **Windows clean test** (`previous_tag`).

## Codex, DeepSeek, Antigravity and the log

- **Which Codex program.** The tray never starts Codex itself; `quotapilot` does, as `codex app-server`. From the Windows app package only an exact `resources\codex.exe` is used (never `codex-code-mode-host.exe`, `codex-command-runner.exe` or the desktop app's own `Codex.exe`). A program that exits before it answers is set aside and the next one is tried; if none works the card says to install the CLI (`npm install -g @openai/codex`) or to use Settings → Agents → Choose codex.exe. `quotapilot doctor` shows every place that was checked.
- **A Codex app that runs on another computer** (a remote client) has no session files here: the Agents page says "no session files here (normal if your Codex app runs on another computer)". Quota still comes from the CLI when one is installed.
- **The "All agents" total.** The title of the card (`quotapilot status --json` has `tokens.total` and `tokens.known`) sums the tokens that the Codex and Claude Code session logs **on this computer** hold for the last 24 hours. A PC whose Codex and Claude sessions run on another computer (a remote client) has none, so the title shows "All agents —" with the reason as its tooltip, never "0" (zero would claim that no tokens were used). The macOS card does the same. The real number is on the computer that runs the agents.
- **Claude Code on another computer.** The Agents page says "not used on this computer (the status line works only where Claude Code runs)" when `~\.claude` holds no session file newer than 14 days, "status line connected, waiting for the first reading" when the bridge is in place, and "status line used by another tool" for a `statusLine` that is not a command. The card's note matches (see docs/providers.md). The tray decides this from `settings.json` (only the `statusLine` field) and the file times below `projects`; the automatic connection's skip reasons are in `tray.log` (`autoconnect.skip`).
- **Antigravity** uses the same documented status-line bridge as Claude Code (`scripts/setup-provider.py antigravity`, needs Python 3). **Import other agents' usage** shows Antigravity and Cursor windows on the card once a bridge has written a reading; readings past their reset, or undated ones older than six hours, are unknown and not shown.
- **DeepSeek** shows the prepaid balance from `https://api.deepseek.com/user/balance` only. The key goes to the system secret store through `quotapilot deepseek key set --stdin` (never on a command line, never kept by the tray) and the window shows `••••abcd`.
- **Log.** `logs\` next to the tray settings holds `cli.log`, `app.log` (macOS) and `tray.log`, about 1 MB each with three older copies. See PRIVACY.md for what is never written. `quotapilot logs --tail 100` prints the newest lines of all of them together.

### Gaps against the macOS Settings window

Card fields (reset countdown, rate, tokens, model, effort), daily sharing with its categories and "delete shared stats", the usage-speed interval and unit, export of usage events, and auto-continue are macOS-only for now and stay disabled with a one-line note.
