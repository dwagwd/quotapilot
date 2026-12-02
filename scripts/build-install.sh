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
# Replace instead of merging, so files removed from the bundle (and stale signatures) do not linger. The working app is never removed
# before the new one is complete: the copy is made in a folder of its own, checked, and then swapped in with two renames inside
# ~/Applications (one file system). If a run is cut off between the renames, the next run puts the previous app back first.
INSTALLED="$HOME/Applications/QuotaPilot.app"
PREVIOUS="$HOME/Applications/.QuotaPilot.app.previous"
LOCK="$HOME/Applications/.QuotaPilot.install.lock"
# One install at a time. The lock is a symbolic link whose target is the pid of the run that owns it: ln -s creates it atomically and
# with its owner already in place, so there is no moment when a live lock looks ownerless.
# A leftover real directory at the lock path would make ln -s create the link inside it and silently bypass the lock: remove it first, and
# check afterwards that the lock is our own link.
if [ -d "$LOCK" ] && [ ! -L "$LOCK" ]; then rm -rf "$LOCK"; fi
take_lock() { ln -s "$$" "$LOCK" 2>/dev/null && [ "$(readlink "$LOCK" 2>/dev/null || true)" = "$$" ]; }
if ! take_lock; then
    owner="$(readlink "$LOCK" 2>/dev/null || true)"
    if [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null; then
        echo "Another QuotaPilot install is running (process $owner); try again when it has finished." >&2; exit 1
    fi
    # A dead run's lock: move it aside (atomic) and check that it was the dead one's before dropping it, then try once more.
    aside="$LOCK.stale.$$"
    if mv "$LOCK" "$aside" 2>/dev/null; then
        if [ "$(readlink "$aside" 2>/dev/null || true)" = "$owner" ]; then rm -f "$aside"
        else mv -n "$aside" "$LOCK" 2>/dev/null || rm -f "$aside"; fi
    fi
    take_lock || { echo 'Another QuotaPilot install is starting; try again.' >&2; exit 1; }
fi
STAGING=""
cleanup() { if [ -n "$STAGING" ]; then rm -rf "$STAGING"; fi; rm -f "$LOCK"; }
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
# The pre-rename app goes only now that the new one is in place, so a failed install never leaves the person with neither.
if [ -d "$LEGACY" ] && ! pgrep -x CodexUsageWidget >/dev/null; then rm -rf "$LEGACY"; fi
echo "Installed: $HOME/Applications/QuotaPilot.app"
