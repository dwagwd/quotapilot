# Plan: in-app updates (macOS, Windows tray, Linux tray and CLI)

Status: approved by the maintainer, implementation on branch `in-app-update` (from 0.9.14 + the Chinese "Refresh now" label fix).

## Goals

1. Every Settings → General page (macOS app, Windows/Linux tray) shows, with the same wording in all 10 languages:
   current version, latest version on the chosen channel, time of the last check, a **Check for updates** button, and an
   **Update now** button when a newer version exists.
2. Two update channels. **Stable** (default) means GitHub releases with `prerelease=false`; **Latest** also takes `prerelease=true`.
   The channel is a stored setting and the existing daily check (tray `UpdateCheck`, macOS update check) uses it.
3. **Update now** installs where that can be done safely and otherwise says exactly what to do.
4. CLI: `quotapilot update check [--channel stable|latest] [--json]` and `quotapilot config update-channel stable|latest`.

## What exists today (checked in the 0.9.14 checkout)

- macOS: `Sources/UsageCore/AppUpdate.swift` (pure parsing, `teamID` empty so the signed-download path never runs),
  `Sources/UsageWidget/Updater.swift` (download/verify/swap, dormant), `checkForUpdates` in `Sources/UsageWidget/main.swift`
  (reads `/tags`, tells Homebrew users to run `brew upgrade quotapilot`). Menu items, but nothing in Settings.
- Tray: `desktop/QuotaPilotTray/Core/UpdateCheck.cs` reads `releases/latest`, `TrayController.CheckForUpdateAsync` notifies once
  per version and opens the release page. Nothing is downloaded.
- Release assets (verified with the GitHub API for v0.9.14): source zip, Homebrew bottle, `quotapilot-linux-{x64,arm64}.tar.gz`,
  `quotapilot-windows-x64.zip`, **`QuotaPilot-Setup-x64.exe`**, per-file `.sha256` and **`SHA256SUMS.txt`** (source zip and the
  installer line). **There is no macOS app zip**, so the macOS app can only be updated through Homebrew.
- `packaging/windows/quotapilot.iss`: per-user Inno Setup installer (`PrivilegesRequired=lowest`, `CloseApplications=yes`,
  `RestartApplications=no`), uninstaller `unins000.exe` beside `QuotaPilot.exe`.

## Design

### One request per check

`GET https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30` (one request, no account data, same headers as today).
Drafts are dropped, `prerelease=true` is dropped on Stable. The newest by **version** (not by list order) wins. A request is made
only on a manual "Check for updates", or on the daily check while **Check for updates automatically** is on. With the setting off,
nothing is requested in the background.

### Version comparison (shared rule, Swift and C#)

SemVer 2: numeric dotted core; a version with a prerelease suffix (`0.9.15-rc.1`) is **older** than the same core without one;
prerelease identifiers compare numerically when both are numbers, else as text, and a shorter list is older; `+build` is ignored.
Tags and file names must match the existing safe patterns (`^[0-9]+(\.[0-9]+){0,3}([-+][A-Za-z0-9.]{1,32})?$`).
A development build (`0.0.0`) never claims that a release is newer (kept).

### Channel setting

- macOS app and CLI: `WidgetSettings.updateChannel` (optional string, default stable), edited in Settings or by
  `quotapilot config update-channel`. The CLI writes the app's preferences when the app has them, as it does for other settings.
- Windows/Linux tray: `TraySettings.UpdateChannel` in `tray-settings.json`. The tray's window and its daily check use it.
  The CLI and the tray keep separate stores (like `update checks`), documented in `docs/desktop-tray.md`.
- Switching channel clears the cached "latest" so the page never shows a version from the other channel; a check runs at once.

### Settings → General section (all three UIs, same keys)

```
Updates
  Version             0.9.14
  Latest version      0.9.15  (Stable)        <- or "You are up to date" / "Not checked yet" / "Could not check"
  Last checked        Dec 1, 2026, 17:03
  Channel             [Stable v]  (Stable / Latest (includes pre-releases))
  [Check for updates]   [Update now]          <- Update now only when newer
  (note: what Update now will do on this install, e.g. the brew command + [Copy])
  [x] Check for updates automatically
```

Strings live in `Sources/UsageCore/UpdateLocalization.swift` (all 10 languages, merged into `L10n.table`), are mapped in
`desktop/tray-strings.map.json` and exported by `scripts/export-tray-strings.py` to `Strings.generated.cs`.
`LocalizationCompletenessTests` already fails when a language is missing.

### Install kinds and what "Update now" does

| Install kind | Detection | Update now |
|---|---|---|
| Windows installer | `unins000.exe` beside `QuotaPilot.exe` | Download `QuotaPilot-Setup-x64.exe` and `SHA256SUMS.txt` from the release, verify SHA-256, run `/SILENT`, installer closes and replaces the running tray, then starts it again |
| Windows zip / portable | no `unins000.exe` | No self-update. Opens the release page, with a note saying so |
| macOS, Homebrew | executable path under a `Cellar` or Homebrew prefix | Shows `brew upgrade dwagwd/quotapilot/quotapilot` with a **Copy** button |
| macOS, other | an app bundle outside Homebrew | The release has no macOS app asset, so: release page plus the brew instructions, stated explicitly. If a future release carries a signed macOS zip and `AppUpdate.teamID` is set, the existing verified download-and-swap path is used |
| Linux tray / CLI | everything else | Shows the download link and the tarball name for this CPU, plus the extract command; no self-replace |

### Windows installer update, safely

- Only `https`; the first request must be `github.com`; redirects (GitHub serves release assets from
  `objects.githubusercontent.com` / `release-assets.githubusercontent.com`) are followed by hand, each hop checked: https and host
  `github.com` or `*.githubusercontent.com`, at most 5 hops, size cap (200 MB) and a timeout.
- Asset names are fixed (`QuotaPilot-Setup-x64.exe`, `SHA256SUMS.txt`) and taken from the release JSON of the version being
  installed (browser_download_url must belong to that release tag). The file must be listed in `SHA256SUMS.txt` of the same release,
  whose hash is compared with the downloaded bytes. Missing line, wrong hash or missing sums file means nothing runs.
  The SHA-256 digest GitHub reports for the asset in the API is compared too when present.
- Temp files in a new folder under the user's temp dir (`QuotaPilot-update-<random>`), removed after the run or on failure.
- The installer is started with `ProcessStartInfo` and `ArgumentList` (no shell, no string concatenation):
  `/SILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS /TASKS=` is not used for tasks (Inno keeps the
  previous task choices on upgrade, `UsePreviousTasks`). `/SILENT` shows progress, no prompts.
- `quotapilot.iss`: `CloseApplications=yes` plus `CloseApplicationsFilter=QuotaPilot.exe` so the Restart Manager closes the
  running tray; `RestartApplications=yes` offers to restart it, and a `[Run]` entry (`skipifsilent` removed, replaced by a
  `Check: IsUpdateRun`) starts `QuotaPilot.exe` after a silent upgrade only when the tray was running before. Stale `taskkill` fallback
  in `PrepareToInstall` when the Restart Manager could not close it. The tray exits itself right after it starts the installer.
- Verification beyond unit tests can only be done on Windows: `windows-clean-test.yml` gets an "upgrade from the previous release"
  job (install previous installer silently, start the tray, run the new installer `/SILENT` while it runs, check the version in the
  registry, the replaced `QuotaPilot.exe` and that a new tray process exists).

### macOS app

The unified check replaces the `/tags` request. Result states: up to date, newer available (notification once per version, as now),
failed. "Update now" does the table row above. The menu keeps its items, now fed from the same state.

### CLI

- `quotapilot update check [--channel stable|latest] [--json]`: one request, prints current, latest, channel, whether newer, the
  release URL and the install-specific instruction (brew command, Windows installer note, Linux tarball URL). Exit 0 on success
  (also when up to date), 1 when the check failed. `--json` gives the same fields.
- `quotapilot config update-channel stable|latest` (and `config` prints `update-channel: stable`).

## Privacy

`PRIVACY.md` is rewritten for the one request (`releases?per_page=30`: version numbers, links, file names and digests; no account
data), the channel, and the Windows installer download (only on click on Update now: two files from github.com, nothing sent
besides the HTTPS request itself).

## Tests

- Swift (`UsageCoreTests/UpdateChannelTests.swift`): version order incl. prerelease tags, channel filtering and highest-version
  selection, unsafe tags, SHA256SUMS parse and verify (good, bad, missing line, missing file), redirect host policy, install-kind
  detection from paths (Homebrew prefixes, app bundle, Linux), update plan per kind, settings round trip, CLI argument validation,
  strings complete (existing completeness test plus a key list).
- C# (`QuotaPilotTray.Tests/UpdateTests.cs`): the same list for the tray plus install-kind (installer vs zip), the installer
  argument list (no shell), temp-folder cleanup and the model's state machine with a fake downloader; SettingsModel channel
  persistence; `UpdateStrings` complete in 10 languages.
- Render PNGs of the tray Settings → General page with the update section (up to date, newer on Stable, installer install, zip install).
- CI: `ci.yml` and `desktop.yml` on the branch, `scripts/check.sh` locally.

## Out of scope / unverified

- A real silent upgrade on Windows (needs the Windows runner, see above) and a signed macOS download (no signed macOS builds exist).
- No CHANGELOG version bump: entries go under **Unreleased**.
