# Plan: Windows detection without commands, system readings on Windows/Linux, empty multi-quota list

Follows `PLAN-multi-agent-router.md`. Three independent milestones, each its own commit(s); the order is 1, 2, 3.

## Milestone 1: detect Codex and Claude Code without asking the user to run commands

Problem: on Windows the CLI/tray can miss Codex (Store/MSIX app, App Execution Alias, non-default data folder) and the user is told
to run commands to fix it.

Design (one implementation in `UsageCore/AgentLocator.swift`, compiled on every platform, probes injected so it is unit-testable):

- **Codex program**: override (`config codex-path`) > env `QUOTAPILOT_CODEX_PATH` > PATH / npm / winget / scoop (existing) >
  Windows App packages: one `powershell -NoProfile -Command "Get-AppxPackage -Name '<pattern>' | ForEach-Object InstallLocation"`
  per pattern (`*Codex*`, `*OpenAI*`, `*ChatGPT*`), then a bounded search for `codex*.exe` below each InstallLocation >
  the App Execution Alias `%LOCALAPPDATA%\Microsoft\WindowsApps\codex.exe`. The alias is a reparse point that `stat`/`isExecutableFile`
  reject, so existence is tested by listing the WindowsApps folder (which shows it) and the process is started through that path.
- **Codex data**: override (`config codex-home`) > `CODEX_HOME` > `%USERPROFILE%\.codex` > `%APPDATA%\Codex` > `%LOCALAPPDATA%\Codex` >
  `%APPDATA%\OpenAI\Codex`, `%LOCALAPPDATA%\OpenAI\Codex` > MSIX-redirected folders under `%LOCALAPPDATA%\Packages\<Codex|OpenAI|ChatGPT package>\LocalCache\Roaming|Local`.
  The first folder that really contains `sessions/**/rollout-*.jsonl` wins; if none does, the first existing folder is reported as "found, no sessions yet".
- **Claude Code data**: override (`config claude-home`) > `CLAUDE_CONFIG_DIR` > `~/.claude` > `%APPDATA%\Claude` > `%LOCALAPPDATA%\Claude`; the winner contains `projects/**/*.jsonl`.
- The resolved roots feed the token-log scanner (CLI and macOS app) and `CODEX_HOME` is passed to the Codex child.
- **`quotapilot doctor [--json]`**: prints what was searched and found (program, data folders with file counts, overrides). Paths and counts only:
  no file contents, no credentials.
- **Tray Settings → Agents**: per agent the found program/folder (from `doctor --json`), "Choose folder…" / "Choose codex.exe…" buttons that store the
  choice with `quotapilot config codex-home|codex-path|claude-home <path>` (and "Use automatic detection" clears it), and "Copy diagnostics"
  (runs `doctor`, copies the text). **macOS Settings → Agents** gets the same rows/buttons (NSOpenPanel).
- Done when: locator tests (alias, Appx, MSIX folders, rollout detection, precedence), doctor output tests (no secrets), dotnet tests for the doctor parser
  and the model actions, PNG of the Agents tab, all suites green.

## Milestone 2: system readings on the card (Windows/Linux)

Settings → Card has CPU, GPU, temperature, memory and disk disabled on Windows/Linux. Implement them without admin rights:

- CPU %: delta of `GetSystemTimes` (Windows) / `/proc/stat` (Linux). Memory %: `GlobalMemoryStatusEx` / `/proc/meminfo`. Disk %: used share of the system drive
  (`DriveInfo`), like macOS.
- GPU %: Windows performance counters category "GPU Engine" (sum of `Utilization Percentage` per engine type 3D/Compute, max over adapters), absent → "—"; Linux: `/sys/class/drm/card*/device/gpu_busy_percent` (AMD) when readable.
- Temperature: only where readable without admin (Linux `/sys/class/thermal`, `hwmon`); Windows has no reliable non-admin source, so the option is hidden with a one-line note.
- The card shows the same `CPU 54% · GPU 8% · 64°C · RAM 78% · Disk 96%` line; settings are tray-local (`TraySettings`), checkboxes enabled; °C/°F unit enabled.
- Done when: pure formatters/readers tested with fixtures (`/proc` text, counters), settings persistence, card render PNG.

## Milestone 3: "Show multiple quotas" with no windows

The list under "Show multiple quotas" is empty when no quota windows are detected: show a short explanation (and where to fix it) instead.
Done when: a model test and a render PNG with no windows.
