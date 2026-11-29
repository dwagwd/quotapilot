# QuotaPilot tray app (Windows and Linux)

`desktop/QuotaPilotTray/` is a small C# app (.NET 8, Avalonia 11) that gives Windows and Linux a tray icon and a quota card like the macOS menu bar app. This is milestone 1; see [desktop-parity-plan.md](desktop-parity-plan.md) for what follows.

## What it shows

- **Tray icon** with a tooltip for the tightest quota window, for example `Codex 92% · resets 1h 20m`.
- **Card** (left click on the icon, about 360 px wide, follows the system light or dark mode):
  - one row per quota window: agent, plan, window length, a usage bar with the percentage, and the time until reset. The bar turns amber from 75 % and red from 90 % or when the limit is reached;
  - tokens for the last 24 hours;
  - the router's suggested agent;
  - problems in plain words, for example "Codex not found. Install the desktop app or CLI."
- **Right-click menu**: Refresh, Open stats in terminal (`quotapilot stats`), Show Claude plan usage, Start with Windows (Start at login on Linux), Settings…, About, Uninstall QuotaPilot…, Quit.
- English and Traditional Chinese, chosen from the system UI language or in Settings → General. Set `QUOTAPILOT_TRAY_LANG=zh-TW` (or `en`) to force one. `QuotaPilot.exe --show-card` opens the card right after the first read (used by the clean-Windows screenshot check).

## Settings

**Settings…** opens a window with the same five tabs and wording as the macOS Settings window: General, Card, Agents, Privacy & sharing, Advanced. Changes apply at once (no Apply button), Esc closes, and turning on Claude plan usage or agent logs asks for confirmation first, as on macOS. Options the tray cannot back yet stay visible but disabled with a one-line note, so the layout is the same on every system.

Where a setting is stored decides how it is changed:

- **Shared with the CLI and the macOS app** (Claude plan usage, agent logs, quota router mode, per-task rules, orchestrator): the tray runs `quotapilot config ...` and then reads `quotapilot config` back, so the window always shows the stored value and the card refreshes. The tray never writes the CLI's settings file and has no network code for this. The orchestrator control is enabled only when the installed `quotapilot` prints an `orchestrator:` line (newer CLI).
- **Tray only** (language, refresh interval, energy saver): `tray-settings.json` under `%LOCALAPPDATA%\QuotaPilot` (Linux: `~/.local/share/QuotaPilot`). The refresh interval is a whole number between 30 seconds and 24 hours; an invalid value is put back and the error stays visible until the next valid edit. Energy saver refreshes at most every 120 s, as on macOS. A new language rebuilds the menu, card and Settings window at once.
- **Start at login**: the existing autostart entry (registry value or `.desktop` file).

| Tab | Available now | Disabled (no backing yet) |
| --- | --- | --- |
| General | language, refresh interval, open at login, energy saver | automatic update checks, quota alerts |
| Card | read-only look at what the tray card shows (Bars style, every window) | card style, windows to show, order and pin, fields, system readings, colors |
| Agents | detected agents, Claude plan usage, quota router mode, per-task rules, orchestrator, connection guide link | connect Antigravity / DeepSeek, connect agents automatically, auto-continue, import other agents |
| Privacy & sharing | agent logs, preview of what a share would send (`quotapilot share --json`, sends nothing) | daily sharing, what to share, delete shared stats (use `quotapilot share --forget` in a terminal) |
| Advanced | Local models… (opens `quotapilot local` in a terminal) | usage-speed interval and unit, export usage events |

## How it works

The app does not read quota itself. Every 60 seconds, and when the card opens or you press Refresh, it runs the `quotapilot` command found next to it, in its `cli\` folder, or else on `PATH` with `status --json` and draws the result. Numbers and routing are therefore the same as in the CLI and the macOS app. A failed read keeps the last good rows on the card and adds a line saying what went wrong.

`Core/` holds the CLI runner, the JSON model, formatting and strings (no UI code, unit tested). `UI/` holds the views. `TrayController` ties them together; later windows share its CLI client and `Loc` strings.

## Privacy

The tray app makes no network requests and has no network code. It only starts the `quotapilot` command beside it (never itself: in the Windows zip and installer the command-line tool lives in a `cli\` folder because `QuotaPilot.exe` and `quotapilot.exe` would be the same name on a case-insensitive file system) and, on request, a terminal or your browser (About links). What the command itself reads and sends is described in [PRIVACY.md](../PRIVACY.md). "Start with Windows" writes one value under `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`; on Linux it writes `~/.config/autostart/quotapilot-tray.desktop`. Turning the option off removes it.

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
