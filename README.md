# Coderation

**English** · [繁體中文](README.zh-TW.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md) · [Français](README.fr.md) · [Deutsch](README.de.md)

<p align="center"><img src="assets/social-preview.png" width="720" alt="Coderation: know your Codex and Claude Code quota before you hit the limit. The card shows the remaining quota and the reset countdown of each agent."></p>

> **Using a version before 0.11.0 (QuotaPilot)?** Please update now: older versions no longer see updates, because this repository was renamed on 2026-12-23. If your app shows no update, [download the latest version](https://github.com/dwagwd/coderation/releases/latest); on macOS run `brew update && brew upgrade dwagwd/quotapilot/quotapilot`. Then quit and reopen the app. If you built it from source, get the new source and build it again.

[![Latest version](https://img.shields.io/github/v/tag/dwagwd/coderation?label=version)](https://github.com/dwagwd/coderation/releases/latest) [![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) ![Free and open source](https://img.shields.io/badge/free-open%20source-brightgreen) ![macOS · Windows · Linux](https://img.shields.io/badge/platforms-macOS%20%C2%B7%20Windows%20%C2%B7%20Linux-lightgrey) [![Stars](https://img.shields.io/github/stars/dwagwd/coderation?style=social)](https://github.com/dwagwd/coderation/stargazers)

**Know how much Codex and Claude Code quota you have left, when it resets, and which agent to use next.** Free and open source: a native macOS menu bar card, a Windows tray app, and a `quotapilot` command for macOS, Linux and Windows. No account, no telemetry.

- **Every limit at a glance.** The 5-hour and weekly windows of Codex and Claude Code, with percentage left and reset countdown, plus optional Antigravity, Cursor Teams, Gemini CLI and Grok CLI.
- **Pace forecast and alerts.** Burn rate per hour, where you will be at reset, an alert before you run out, and a notification the moment a quota resets.
- **Budget by model.** How much of the shared Codex window each model used, and about how many more turns are left ([new in 0.10.0](CHANGELOG.md)).
- **Switch to the agent that has room.** A router that names the agent with quota left, for you or your scripts (`quotapilot route review`).
- **Pilot, a small companion.** A paper plane whose mood follows your quota, and a share card when your quota resets.
- **Private by default.** Reads usage locally and never reads or sends your login tokens. Optional anonymous sharing shows exactly what it would send, then lets you compare your speed and plan with the community.

<img src="assets/screenshot-card.png" width="380" alt="Coderation card showing Claude and Codex quota, token rates and reset countdowns">

## Quick start

macOS and Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh
```

Windows (PowerShell, no administrator rights):

```powershell
irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1 | iex
```

Then run `quotapilot status`. On macOS, `quotapilot open --link` starts the menu bar app; on Windows the tray app starts after setup. Prefer Homebrew, or want to know what the scripts do first? See [Install details](#install-details).

<!-- sponsor:start --><!-- sponsor:end -->

**[AI Quota Watch](https://aiquotawatch.pages.dev/)** is the project's website: plan limits, reset history and community-measured speed for ChatGPT, Claude, Gemini and Grok, every number with its source ([site source](site/)).

[All features](docs/features.md) · [Privacy](PRIVACY.md) · [Contributing](CONTRIBUTING.md) · [MIT license](LICENSE)

Unofficial community project. Not affiliated with or endorsed by OpenAI, Anthropic, Google, or Cursor. Product names belong to their respective owners.

## How it compares

Other good tools watch AI coding usage too. This is a short, neutral guide to which one fits, based on each project's own README on 2026-12-15. Tell us in an issue if something here is out of date.

| Tool | What it is | Platforms | Pick it when |
|---|---|---|---|
| **Coderation** | Menu bar card, tray app and CLI that read the live plan limits of Codex and Claude Code | macOS, Windows, Linux | You switch between Codex and Claude Code and want limits, forecasts and a "which agent next" hint in one place |
| [CodexBar](https://github.com/steipete/CodexBar) | Menu bar app for the limits of a very wide range of AI coding providers | macOS, Linux desktop | You want as many providers as possible in one menu bar |
| [ccusage](https://github.com/ccusage/ccusage) | Command-line reports built from the local logs of Claude Code, Codex and other agent CLIs | Any system with Node.js | You want token and cost reports by day, month or session in the terminal |
| [Claude Code Usage Monitor](https://github.com/Maciek-roboblog/Claude-Code-Usage-Monitor) | Live terminal dashboard for Claude Code token use with predictions | Any system with Python | You only use Claude Code and like a full-screen terminal view |

## FAQ

**Is it free?** Yes. MIT license, no paid tier, no account.

**Does it need my Claude or ChatGPT login?** No. Codex quota comes from your own Codex CLI; Claude quota comes from Claude Code's status line. Coderation never reads or sends any subscription login token.

**Does it use up my quota?** No. It only reads usage. It starts a model turn only if you turn on auto-continue.

**Does anything leave my computer?** Not unless you turn on anonymous sharing, which is off by default and shows what it would send first. [Privacy](PRIVACY.md)

**Which languages?** The apps come in ten interface languages, including English, Chinese, Japanese, Korean, Spanish, French and German.

**How do I remove it?** Every platform has a complete uninstall. See [Uninstall](#uninstall).

## Install details

Both one-line scripts look up the latest version number through `api.github.com` (or, if that is rate-limited, the redirect of `github.com/dwagwd/quotapilot/releases/latest`). On Windows and Linux they download the file from `github.com/dwagwd/quotapilot/releases/download/` only, check its SHA-256 against that release's `SHA256SUMS.txt` and install nothing if it does not match. On Windows it runs `QuotaPilot-Setup-x64.exe` for your user (no administrator rights); on Linux it puts the `quotapilot` command in `~/.local/bin` (a download that holds anything but plain files is refused). On macOS the script only runs Homebrew: the install goes through Homebrew, which checks the bottle's own SHA-256 from the formula, not `SHA256SUMS.txt` (without Homebrew the script prints the one `brew` command and stops). Read the scripts first if you like: [install.sh](install.sh), [install.ps1](install.ps1). To remove Coderation again: `curl -fsSL https://raw.githubusercontent.com/dwagwd/coderation/main/install.sh | sh -s -- --uninstall` (macOS, Linux) or `& ([scriptblock]::Create((irm https://raw.githubusercontent.com/dwagwd/coderation/main/install.ps1))) -Uninstall` (Windows).

**macOS with Homebrew** (what the macOS one-liner runs):

```sh
brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation
brew install dwagwd/quotapilot/quotapilot
quotapilot open --link
```

**Already installed before the rename?** Skip the `brew tap` line, because Homebrew refuses to add the same tap again under the new address; your existing tap keeps working. Update with `brew update && brew upgrade dwagwd/quotapilot/quotapilot`.

**Already installed before the rename?** Skip the `brew tap` line, because Homebrew refuses to add the same tap again under the new address; your existing tap keeps working. Update with `brew update && brew upgrade dwagwd/quotapilot/quotapilot`.

On Apple Silicon Macs with macOS 15 or later, Homebrew installs a prebuilt package in a few seconds. On other Macs it builds Coderation from source (about two minutes, needs the Xcode Command Line Tools). `quotapilot open --link` starts the menu bar app and adds a link in `~/Applications`, so the app is listed in that folder; Finder shows its file name, QuotaPilot. Update with `brew upgrade quotapilot`, or check from the app (Settings → General → Updates) or the command line (`quotapilot update check`; `quotapilot config update-channel latest` also offers pre-releases). On Windows, the installer copy of the tray can update itself with **Update now**. Linux and Windows: [get the command-line tool](#windows-and-linux-the-quotapilot-cli).

## Why Coderation

- **Native and light.** AppKit and Swift, no browser runtime. In a one-minute local measurement the app used about 27 MiB of memory and 0.05% of one CPU core ([how it was measured](docs/validation.md#resource-measurement)).
- **It asks first.** The first launch asks before it touches another agent's settings file. Codex quota needs neither, and Coderation never reads or sends your Claude login or token (or any other subscription login token).
- **Nothing leaves your Mac unless you say so.** No telemetry. Anonymous sharing is off by default, shows exactly what it would send, and can be deleted later. [Privacy details](PRIVACY.md)
- **It never spends your quota.** It reads usage; it does not start model turns (unless you turn on auto-continue) and never redeems reset credits.

### Why not just generate a widget?

AI assistants can now build a small quota widget from a prompt. Coderation is a maintained, open-source alternative:

- **Native on macOS.** AppKit and Swift, built natively rather than as a web view, plus the `quotapilot` command on macOS, Linux and Windows.
- **No extra account.** No Coderation account or API key, and Codex quota works without a Claude account. It uses your own Codex CLI for Codex, and Claude Code's own status line for Claude quota. Coderation never reads or sends your Claude login or token (or any other subscription login token).
- **Open source, MIT.** You can read every line that touches your login, and every release ships SHA-256 checksums.
- **Kept working.** Tested in CI on every code change on macOS, Linux x64, Linux ARM64 and Windows x64.
- **Built for switching agents.** Codex and Claude Code side by side, with a router that tells you which one has room. Optional Antigravity quota, token or spend tracking for Gemini CLI, Grok CLI and Cursor Teams, and local models on macOS and Linux ([provider support](docs/providers.md)).

## Where each provider's data comes from

Coderation never reads or sends your Claude login or token (or any other subscription login token). Everything below is either local, or the official API of the provider with a key you chose to give.

| Provider | Source | What leaves your computer |
|---|---|---|
| Codex | The official Codex app-server (`codex app-server`) run with your own Codex, plus local session logs | Nothing from Coderation: only your own Codex talks to OpenAI |
| Claude | Claude Code's status line (`rate_limits`), plus local logs for token estimates | Nothing |
| Claude (desktop app, estimate) | The Claude desktop app's own `plan-usage-history.json` (read only: timestamps and the two plan percentages), plus local Claude Code logs; shown as "≈ estimate", never used for routing or alerts | Nothing |
| Antigravity | Its status line, through the optional bridge | Nothing |
| Gemini CLI, Grok CLI | Local logs only (token counts) | Nothing |
| Cursor | The official Team Admin API with your admin key and member email (`scripts/cursor-collector.py`, opt-in) | The key goes only to `api.cursor.com` |
| DeepSeek | The official balance API with your key (Keychain, or a key found in Claude Code's settings after you agree) | The key goes only to `api.deepseek.com` |
| OpenAI and Anthropic API usage | The official admin usage APIs with a separate admin key (off by default) | The key goes only to the provider's own host |
| Local models | Your own local servers (Ollama, LM Studio, llama.cpp, oMLX) | Nothing |

## Features

**See your quota**
- Plan quota per 5-hour and weekly window for Codex and Claude Code, with remaining percentage and reset countdown.
- Optional quota from Antigravity, Cursor Teams and a DeepSeek balance; token usage from Gemini CLI and Grok CLI. [Provider support](docs/providers.md)
- A draggable card that collapses to a small capsule, in Detailed, Compact or Bars style, with up to five quotas at once.

**Know before it runs out**
- Burn rate in percentage points per hour, and a forecast of where you will be at reset.
- Optional alerts at 90% used or when the current pace would run out before the reset, and one notification when a quota resets (on by default; `quotapilot config reset-notify off` turns it off). Nothing is requested for this: it only compares the readings Coderation already takes.
- Optional auto-continue: resume an interrupted Codex session once the window resets.
- Budget by model for Codex: how much of the shared 5-hour and weekly window each model used, what is left, and about how many more turns that is (`quotapilot budget`, Stats window, tray window). These are estimates; see [providers](docs/providers.md).

**Use the agent that has room**
- A quota router that picks Codex or Claude for web research, review, planning and implementation, and falls back when one is low.
- Review and orchestrator skills so one agent plans and checks while the other implements.
- `quotapilot route review` prints the agent to use, for your own scripts.

**Look back**
- Usage statistics for 24 hours, 7 days and 30 days, with token totals per agent and model.
- Local task records and an account event log you can export.

**Share and compare (all optional)**
- Pilot, a paper-plane companion whose mood follows your quota, with a 1200 x 630 share card when a quota resets (`quotapilot companion --share card.png`).
- `quotapilot compare` puts your speed and plan quota next to the community medians and sends nothing; `quotapilot share` previews anonymous numbers before anything is sent.

Ten interface languages. The complete list is in [docs/features.md](docs/features.md).

## Windows and Linux: the `quotapilot` CLI

The menu bar app is macOS-only. **On Windows, install with `QuotaPilot-Setup-x64.exe` (or unzip the release and double-click `QuotaPilot.exe`) for the tray icon and quota card** (see [docs/desktop-tray.md](docs/desktop-tray.md)); `cli\quotapilot.exe` is the command-line tool. On **macOS, Linux and Windows** the `quotapilot` command shows the same data and router:

```sh
quotapilot status            # quota per agent, tokens (24 h), routing by task
quotapilot watch             # refresh in the terminal every 60 s
quotapilot route review      # prints codex or claude, or the agent a rule names (exit 3 if both are low)
quotapilot stats --hours 168 # tokens by agent and purpose for 7 days
quotapilot history --since 24h --by task   # quota burn, forecast and who used it (recorded locally, see docs/usage-history.md)
quotapilot budget            # Codex budget by model: used % per model, what is left, about N more turns (estimates, see docs/providers.md)
quotapilot config rule web codex           # or any detected agent: antigravity, gemini, ...
quotapilot config mode prefer:antigravity  # "<agent> first" (agents with quota numbers); auto, preferCodex, preferClaude also work
quotapilot status --json     # for scripts and skills
quotapilot companion         # Pilot's mood (cruising, alert, worried, grounded, celebrating, unknown) from the quota left; --share FILE.png writes a share image
quotapilot share             # opt-in: preview anonymous speed/quota numbers, then share them with AI Quota Watch
quotapilot compare           # your speed and plan quota next to the community medians (sends nothing)
quotapilot uninstall         # list, then remove everything Coderation created (settings, autostart, changes to other tools)
```

On macOS the Homebrew formula puts `quotapilot` on `PATH` (the tool ships inside the app at `QuotaPilot.app/Contents/Helpers/quotapilot`). On Linux and Windows, download the archive for your platform (Linux x64 or ARM64, Windows x64) from the [latest release](https://github.com/dwagwd/coderation/releases/latest) and verify it against the accompanying `.sha256` file. On Windows, run `QuotaPilot-Setup-x64.exe` (installs for your user only, no administrator rights) or extract `quotapilot-windows-x64.zip` into one folder and keep its layout: `QuotaPilot.exe` (tray app) and the license files at the top, `quotapilot.exe` and the bundled DLLs in `cli\`. To build from source, run `swift build -c release --product quotapilot` with Swift 6.2 or later (binary in `.build/release/`).

[Code signing policy](docs/code-signing-policy.md)

It needs the Codex CLI on `PATH` for Codex quota. Claude quota comes from Claude Code's status line (no login or token is read; `quotapilot config claude-plan` is retired and does nothing). The CLI honors the app’s saved collection choices on macOS; `quotapilot config agent-logs off` disables local log scanning. Settings are stored in `~/.local/state/quotapilot/cli-config.json` (Linux) or `%LOCALAPPDATA%\QuotaPilot\cli-config.json` (Windows); on macOS the app's settings are used.

Every push runs an acceptance check on Linux x64, Linux ARM64 and Windows x64 (works, uploads, privacy, CPU and memory). Status and plans: [docs/linux-windows.md](docs/linux-windows.md).


## Build and install

Requirements: macOS 13+, Swift 5.9+ / Xcode Command Line Tools, Python 3 for tests and packaging, and Codex desktop or CLI signed in with a ChatGPT account. The core Codex app is native and does not require Python; optional provider bridges use Python 3.

**Quick install:** use the Homebrew commands at the top. On Apple Silicon with macOS 15 or later they install a prebuilt package; on other Macs they build Coderation from source.

**From source:** clone the repository:

```sh
git clone https://github.com/dwagwd/coderation.git quotapilot
cd quotapilot
```

Then build and launch:

```sh
./scripts/check.sh
./scripts/build-install.sh
./scripts/launch.sh
```

The app is installed at `~/Applications/QuotaPilot.app`. Reopening it reveals the existing instance. Turn on **Open at login** in Settings to start it with macOS. Use the menu bar item to hide/show, refresh, pin, or quit.

Click the **gear** to configure language, observation window, rate units, additional quotas, RGB colors, energy saving, and provider imports, then **Apply**. Click the card title to select a quota window. Drag blank space to move the card. Hover over each rate for its source and actual observed duration.

Use the menu bar item to open **Source diagnostics…**, start or finish a Codex task record, review task/event history, or export either ledger. Account-wide quota and token observations stay separate from task consumption; see [the prototype notes](docs/task-ledger.md).

A Codex plugin manifest and launch skill are included. See [Codex plugin setup](docs/plugin.md).

## What the numbers mean

| Metric | Source | Calculation and scope |
|---|---|---|
| Plan quota | `account/rateLimits/read` | Observed percentage-point increase in the selected quota window. The displayed plan is backend-reported. |
| Account tokens | `account/usage/read` → `summary.lifetimeTokens` | Observed increase in the account-wide reported cumulative token counter. This is not a per-model measurement. |
| Reset countdown | `resetsAt` | Time until the backend-provided reset; reaching zero does not assume the reset occurred. |

**Tokens are not converted into quota using fixed multipliers.** Models and plans can consume quota differently. Shared quota buckets do not expose attribution to each model, so the widget reports actual bucket changes and does not label them as one model's usage. A distinct Spark bucket is separate from the main shared Codex bucket.

Rates are estimates: differences are divided by elapsed observation time, including idle time, and scaled to the selected display unit. “Per day” scales the observed pace; it is not a promise of future consumption. The footer shows the requested observation window, and tooltips show each metric's actual observed duration.

The default is the latest hour, shown per hour. Warmup requires the shorter of 5 minutes or the requested window. Shorter-than-requested observations are labeled estimates. No historical samples are invented when extending the window. Counters can update late; zero token rate means no reported increase, not proof of zero model activity.

Quota resets, decreases, plan changes, account switches, clock reversal, or gaps over 5 minutes restart the affected observation segment. Token counter corrections and account switches similarly restart token observation. Up to 31 days of samples are kept while collecting; stopped or offline installations retain their last files until collection resumes or the files are removed. An interrupted multi-day session therefore does not produce a continuous multi-day rate.

Missing or unsupported token data shows `—` while quota continues to work. API-key-only accounts may not expose these ChatGPT usage endpoints. Codex authentication stays with Codex; the widget never reads or copies authentication files or starts model turns.

## Development and packaging

```sh
./scripts/check.sh     # Swift tests + source export hygiene
./scripts/build.sh     # Build/sign locally, without installing
./scripts/package.sh   # Architecture-specific app ZIP + portable source ZIP
```

Builds use `~/Library/Caches/QuotaPilot/` by default. Override `QUOTAPILOT_BUILD_CACHE`, `QUOTAPILOT_TEST_CACHE`, or `QUOTAPILOT_DIST_DIR` as needed. `CODEX_USAGE_CODEX_PATH` selects a custom Codex executable when launching the native executable directly.

Builds are ad-hoc signed on the machine that compiles them (set `QUOTAPILOT_SIGN_IDENTITY` to sign with your own Developer ID). No signed app is published. The only prebuilt macOS package is the Homebrew bottle, built on GitHub's runners; `./scripts/build.sh` compiles locally. The manual GitHub Actions packaging workflow only creates ad-hoc artifacts for testing. [Release checklist](docs/releasing.md)

## Local data and removal

Samples and diagnostic snapshots are stored in `~/Library/Application Support/QuotaPilot/` (Linux: `~/.local/state/quotapilot/`, Windows: `%LOCALAPPDATA%\QuotaPilot\`). On macOS, preferences use the `io.github.dwagwd.quotapilot` defaults domain. Avoid uploading these files or unredacted screenshots to public issues. No daemon is installed; a login item exists only if you turn on **Open at login**.

## Uninstall

Every system has a complete uninstall that removes the program, its settings and history, the start-at-login entry, and the changes Coderation made to other tools (the Claude Code and Antigravity status line is put back to what you had, skills Coderation generated and the `claude-tools` entry in Codex's `config.toml` are removed; each file it edits is backed up first, and only Coderation's own entries are touched).

- **macOS:** menu bar icon > **Uninstall Coderation…**. It lists what will be removed, then removes it, moves the app to the Trash and quits. Installed with Homebrew? The same menu item removes settings and connections and gives you the last step: `brew uninstall dwagwd/quotapilot/quotapilot`.
- **Windows:** Settings > Apps > Installed apps > Coderation > Uninstall (installer), or the tray menu's **Uninstall Coderation…**. With the zip, use the tray menu or `quotapilot uninstall`, then delete the folder.
- **Linux (and any system):** `quotapilot uninstall` (lists first and asks; `--yes` skips the question, `--dry-run` only lists, `--keep-data` keeps settings and history, `--json` for scripts). Then delete the `quotapilot` binary and the tray folder if you have them. Exit codes: 0 done or nothing to do, 1 a step failed, 2 not confirmed, 3 the macOS app is running (quit it first), 4 declined. Anything Coderation did not write itself (a status line that only looks like a bridge, a Codex `claude-tools` entry in another form, a symlinked skill) is left alone and reported; symlinked config files are edited where they really live.

## Status

The current version is on the badge at the top; changes are in [CHANGELOG.md](CHANGELOG.md). Codex and Claude Code are used daily by the maintainers. The Antigravity and Cursor bridges are experimental and tested with fixtures only. CI builds and tests on macOS 15, Linux x64 and ARM64, and Windows x64; macOS 13 and 14, Intel Macs and Windows on ARM should work but are not tested by CI. See [validation scope](docs/validation.md).

If Coderation is useful to you, a star helps other people find it. Found a problem? [Open an issue](https://github.com/dwagwd/coderation/issues/new/choose) (the app has the same link: menu → About Coderation → Report a problem…). Ideas, questions and feedback are welcome as [an idea or feedback issue](https://github.com/dwagwd/coderation/issues/new?template=feature_request.yml).
