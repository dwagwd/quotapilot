#!/bin/bash
# Install the hourly look for announced resets (scripts/x-watch.mjs) as a launchd job on this Mac.
# Usage: scripts/install-x-watch.sh [--publish | --remove]
# Without --publish it scans and logs only. --publish also pushes site/data/notices.json to main: ask the owner first.
set -euo pipefail
LABEL=com.d4nny.coderation-x-watch
HOME_DIR="$HOME/Library/Application Support/coderation-x-watch"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/coderation-x-watch.log"
case "${1:-}" in ""|--publish|--remove) ;; *) echo "Usage: $0 [--publish | --remove]" >&2; exit 2 ;; esac
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "${1:-}" = --remove ]; then rm -f "$PLIST"; echo "removed $LABEL"; exit 0; fi

# The job runs its own copy, so switching branches here does not change it. Publishing needs a clone with push access:
# the main checkout, not a worktree that may be deleted.
REPO="$(dirname "$(cd "$(git rev-parse --git-common-dir)" && pwd -P)")"
mkdir -p "$HOME_DIR" "$(dirname "$PLIST")" "$(dirname "$LOG")"
cp "$(dirname "$0")/x-watch.mjs" "$HOME_DIR/x-watch.mjs"
python3 - "$PLIST" "$LABEL" "$LOG" "$(command -v node)" "$HOME_DIR/x-watch.mjs" --state "$HOME_DIR/state.json" ${1:+--repo "$REPO" --publish} <<'PY'
import os, plistlib, sys
path, label, log, *args = sys.argv[1:]
job = {"Label": label, "ProgramArguments": args, "StartInterval": 3600, "RunAtLoad": True, "ProcessType": "Background",
       "Nice": 10, "LowPriorityIO": True, "StandardOutPath": log, "StandardErrorPath": log,
       "EnvironmentVariables": {"PATH": os.path.dirname(args[0]) + ":/opt/homebrew/bin:/usr/bin:/bin", "GIT_TERMINAL_PROMPT": "0"}}
with open(path, "wb") as f: plistlib.dump(job, f)
PY
plutil -lint "$PLIST" >/dev/null
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "installed $LABEL (hourly, ${1:-scan only}); log: $LOG"
