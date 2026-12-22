#!/bin/bash
# Publish only site/data/ from HEAD to origin/main, without pushing any other local commit.
# Usage: scripts/publish-site-data.sh [--dry-run] [--skip-validate] [--allow-removals] [commit message]
# Refuses to publish when a record on origin/main would disappear.
set -euo pipefail

DRY_RUN=0
SKIP_VALIDATE=0
ALLOW_REMOVALS=0
MESSAGE=""
usage() { echo "Usage: $0 [--dry-run] [--skip-validate] [--allow-removals] [commit message]" >&2; exit 2; }
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --skip-validate) SKIP_VALIDATE=1 ;;
    --allow-removals) ALLOW_REMOVALS=1 ;;
    -*) echo "Unknown option: $arg" >&2; usage ;;
    *) MESSAGE="$arg" ;;
  esac
done
[ -n "$MESSAGE" ] || MESSAGE="Site data: daily check $(date +%F)"

TOPLEVEL="$(git rev-parse --show-toplevel)"
if [ "$(pwd -P)" != "$(cd "$TOPLEVEL" && pwd -P)" ]; then
  echo "Run this from the repository root: $TOPLEVEL" >&2
  exit 1
fi
GIT_DIR_PATH="$(git rev-parse --git-dir)"
for marker in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
  if [ -e "$GIT_DIR_PATH/$marker" ]; then
    echo "A merge, rebase, cherry-pick or revert is in progress ($marker); finish it first." >&2
    exit 1
  fi
done

git fetch --quiet origin main

WORK="$(mktemp -d "${TMPDIR:-/tmp}/publish-site-data.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export GIT_INDEX_FILE="$WORK/index"

git read-tree origin/main
git rm -r --cached -q -f --ignore-unmatch site/data
git read-tree --prefix=site/data/ "HEAD:site/data"
TREE="$(git write-tree)"
unset GIT_INDEX_FILE

if [ "$TREE" = "$(git rev-parse 'origin/main^{tree}')" ]; then
  echo "site data already live"
  exit 0
fi

CHANGED="$(git diff --name-only origin/main "$TREE")"
if [ -z "$CHANGED" ]; then
  echo "site data already live"
  exit 0
fi
if grep -v '^site/data/' <<<"$CHANGED" | grep -q .; then
  echo "Refusing to publish: paths outside site/data/ would change:" >&2
  grep -v '^site/data/' <<<"$CHANGED" >&2
  exit 1
fi

# A local branch that is behind origin/main must not wipe what is already live.
if [ "$ALLOW_REMOVALS" = 1 ]; then
  echo "Allowing removals (--allow-removals)."
elif ! command -v node >/dev/null 2>&1; then
  echo "node not found, cannot check for removed records; install Node.js." >&2
  exit 1
else
  node "$TOPLEVEL/scripts/check-site-data-removals.mjs" origin/main "$TREE"
fi

# Validation reads the working tree, so it only counts when that matches HEAD.
if [ "$SKIP_VALIDATE" = 1 ]; then
  echo "Skipping validation (--skip-validate)."
elif ! command -v node >/dev/null 2>&1; then
  echo "node not found, cannot validate site data; install Node.js or pass --skip-validate." >&2
  exit 1
elif ! git diff --quiet HEAD -- site/data; then
  echo "site/data has uncommitted changes, cannot validate HEAD's data; commit or stash them, or pass --skip-validate." >&2
  exit 1
else
  node site/scripts/validate-data.mjs
fi

echo "Changes to publish:"
git diff --stat origin/main "$TREE"

if [ "$DRY_RUN" = 1 ]; then
  echo "Dry run: nothing committed or pushed."
  exit 0
fi

COMMIT="$(git commit-tree "$TREE" -p origin/main -m "$MESSAGE")"
git push origin "$COMMIT:refs/heads/main"
echo "Pushed $COMMIT"
