# coderation

Coderation shows how much of your AI coding plans is left (Codex, Claude Code, Grok Build and more). This package runs its command-line tool without installing it:

```bash
npx coderation            # any arguments are passed through
npx coderation --help
```

The package has **no dependencies, no install script and no telemetry**. On the first run it downloads the
official release for your platform from `https://github.com/dwagwd/coderation/releases`, checks its SHA-256
against the `.sha256` file published with that release, keeps it in your user cache folder and runs it.
It looks for a newer release once a day (after a failed look, again an hour later); without a network the
version already there keeps working.

- **Linux (x64, arm64) and Windows (x64):** downloaded automatically.
- **macOS:** Coderation is a menu bar app there. Install it with
  `brew tap dwagwd/quotapilot https://github.com/dwagwd/coderation && brew install dwagwd/quotapilot/quotapilot`.
  When it is installed, `npx coderation` runs its command-line tool.

Coderation was called QuotaPilot before, so its command, files and settings below still carry that name.

| Variable | Meaning |
|---|---|
| `QUOTAPILOT_NPX_VERSION` | Run this version, for example `0.11.2`, instead of the newest |
| `QUOTAPILOT_NPX_BASE_URL` | Folder on github.com to download from instead |
| `QUOTAPILOT_NPX_CACHE` | Cache folder |

To remove everything this package downloaded, delete `~/.cache/quotapilot-npx` (Linux) or
`%LOCALAPPDATA%\quotapilot-npx` (Windows). With `XDG_CACHE_HOME` set it is `$XDG_CACHE_HOME/quotapilot-npx`;
with `QUOTAPILOT_NPX_CACHE` set it is that folder.

Source and issues: https://github.com/dwagwd/coderation
