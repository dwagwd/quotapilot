#!/bin/bash
# check-old-data.sh OLD_CLI NEW_CLI: settings, a reading and history written by an older Coderation command line are read by a newer one
# with the same numbers, and the older one still reads them after the newer one has saved a setting. macOS; nothing of the real user is touched.
set -euo pipefail
OLD=$1; NEW=$2; H=$(mktemp -d); trap 'rm -rf "$H"' EXIT
run() { env HOME="$H" QUOTAPILOT_HOME="$H" QUOTAPILOT_CODEX_PATH=/none "$@"; }
D="$H/Library/Application Support/QuotaPilot"
for a in "agent-logs off" "claude-plan off" "claude-desktop off" "bridges on" "mode prefer:cursor" "rule web cursor" "rule plan gemini" "rule review grok"; do
  # shellcheck disable=SC2086
  run "$OLD" config $a >/dev/null
done
mkdir -p "$D/providers"; T=$(date +%s)
echo "{\"provider\":\"cursor\",\"account\":\"a\",\"updatedAt\":$T,\"limits\":{\"rateLimitsByLimitId\":{\"cursor:spend\":{\"limitId\":\"cursor:spend\",\"limitName\":\"Cursor\",\"primary\":{\"usedPercent\":25,\"windowDurationMins\":43200,\"resetsAt\":$((T+900000))}}}}}" > "$D/providers/cursor.json"
# Everything but the agent's name (first two columns of the reading) must be equal.
numbers() { run "$1" status | sed 1d | sed -E 's/^(Cursor|Grok Build) +//'; run "$1" history | sed -E 's/^  (cursor|Grok Build) (30d) +/  \2 /'; }
config() { run "$1" config | grep -E '^(mode|rule|bridges|agent-logs|claude-desktop)'; }
numbers "$OLD" > "$H/n1"; config "$OLD" > "$H/c1"
grep -q '30d 25%' "$H/n1"; grep -q 'used 25%' "$H/n1"; grep -q '^rule web: cursor' "$H/c1"
echo "$(run "$OLD" version) wrote the data; $(run "$NEW" version) reads it"
numbers "$NEW" > "$H/n2"; config "$NEW" > "$H/c2"; diff "$H/n1" "$H/n2"; diff "$H/c1" "$H/c2"
run "$NEW" status | grep -q '^Grok Build 30d 25%'
run "$NEW" config rule implement cursor >/dev/null
sed 's/^rule implement: auto/rule implement: cursor/' "$H/c1" > "$H/c3"
numbers "$OLD" > "$H/n4"; config "$OLD" > "$H/c4"; diff "$H/n1" "$H/n4"; diff "$H/c3" "$H/c4"
echo "OLD DATA OK: same numbers and rules both ways"
