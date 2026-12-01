#!/bin/bash
set -euo pipefail
PLUGIN_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$PLUGIN_ROOT/scripts/build.sh"
DIST_DIR="${QUOTAPILOT_DIST_DIR:-$HOME/Library/Caches/QuotaPilot/dist}"
APP="$DIST_DIR/QuotaPilot.app"
mkdir -p "$HOME/Applications"
# Quit this app gracefully before replacing its executable.
if pgrep -x QuotaPilot >/dev/null; then
    "$APP/Contents/MacOS/QuotaPilot" --quit
    for attempt in {1..30}; do
        if ! pgrep -x QuotaPilot >/dev/null; then break; fi
        sleep 0.1
    done
    if pgrep -x QuotaPilot >/dev/null; then
        echo 'Please quit QuotaPilot before reinstalling.' >&2; exit 1
    fi
fi
# Replace the pre-rename app if it is still installed.
LEGACY="$HOME/Applications/Codex Usage Widget.app"
if pgrep -x CodexUsageWidget >/dev/null && [ -x "$LEGACY/Contents/MacOS/CodexUsageWidget" ]; then
    "$LEGACY/Contents/MacOS/CodexUsageWidget" --quit || true
    for attempt in {1..30}; do pgrep -x CodexUsageWidget >/dev/null || break; sleep 0.1; done
fi
if [ -d "$LEGACY" ] && ! pgrep -x CodexUsageWidget >/dev/null; then rm -rf "$LEGACY"; fi
# Replace instead of merging, so files removed from the bundle (and stale signatures) do not linger. The working app is never removed
# before the new one is complete: the copy is made in a folder of its own, checked, and then swapped in with two renames inside
# ~/Applications (one file system). If a run is cut off between the renames, the next run puts the previous app back first.
INSTALLED="$HOME/Applications/QuotaPilot.app"
PREVIOUS="$HOME/Applications/.QuotaPilot.app.previous"
LOCK="$HOME/Applications/.QuotaPilot.install.lock"
# One install at a time: the lock is a folder (mkdir is atomic) holding the pid of the run that owns it.
if ! mkdir "$LOCK" 2>/dev/null; then
    owner="$(cat "$LOCK/pid" 2>/dev/null || true)"
    if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
        echo "Another QuotaPilot install is running (process $owner); try again when it has finished." >&2; exit 1
    fi
    rm -rf "$LOCK"
    mkdir "$LOCK" || { echo 'Could not take the install lock.' >&2; exit 1; }
fi
echo $$ > "$LOCK/pid"
STAGING=""
cleanup() { [ -n "$STAGING" ] && rm -rf "$STAGING"; rm -rf "$LOCK"; }
trap cleanup EXIT
# A cut-off earlier run: the app was moved aside and the new one never arrived.
if [ ! -e "$INSTALLED" ] && [ -d "$PREVIOUS" ]; then mv "$PREVIOUS" "$INSTALLED"; fi
rm -rf "$PREVIOUS"
STAGING="$(mktemp -d "$HOME/Applications/.QuotaPilot.app.installing.XXXXXX")"
ditto "$APP" "$STAGING" || { echo 'Copying the new app failed; the installed app is unchanged.' >&2; exit 1; }
# The copy must be the app that was built: its executable is there and identical.
for part in Contents/MacOS/QuotaPilot Contents/Info.plist; do
    if [ ! -e "$APP/$part" ]; then continue; fi
    if ! cmp -s "$APP/$part" "$STAGING/$part"; then
        echo "The copied app is incomplete ($part); the installed app is unchanged." >&2; exit 1
    fi
done
if [ -e "$INSTALLED" ]; then mv "$INSTALLED" "$PREVIOUS" || { echo 'Could not move the installed app aside; it is unchanged.' >&2; exit 1; }; fi
if ! mv "$STAGING" "$INSTALLED"; then
    [ -e "$PREVIOUS" ] && mv "$PREVIOUS" "$INSTALLED"
    echo 'Could not move the new app into place; the previous app was put back.' >&2; exit 1
fi
STAGING=""
rm -rf "$PREVIOUS"
echo "Installed: $HOME/Applications/QuotaPilot.app"
