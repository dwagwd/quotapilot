#!/usr/bin/env bash
# Runs `quotapilot update check` many times against a local HTTPS copy of the GitHub API and fails if the program ever crashes.
# For a disposable Linux machine with Docker (a GitHub runner): it changes /etc/hosts, nginx and the trusted certificates.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "Only for a GitHub runner: it changes system files." >&2; exit 2; }
runs="${1:-200}"
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
sudo apt-get update -qq && sudo apt-get install -y -qq nginx >/dev/null
gh api "repos/$GITHUB_REPOSITORY/releases?per_page=30" > "$work/releases.json"
docker run --rm -v "$PWD:/p" -w /p swift:6.2 swift build -c release --product quotapilot --static-swift-stdlib -Xswiftc -gnone 2>&1 | tail -3
cp .build/release/quotapilot "$work/quotapilot"

sudo openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=api.github.com -addext subjectAltName=DNS:api.github.com \
  -keyout /etc/nginx/k.pem -out /etc/nginx/c.pem 2>/dev/null
sudo cp /etc/nginx/c.pem /usr/local/share/ca-certificates/update-check-test.crt; sudo update-ca-certificates >/dev/null 2>&1
sudo mkdir -p /srv/api; sudo cp "$work/releases.json" /srv/api/; sudo chmod -R a+rX /srv/api
echo "127.0.0.1 api.github.com" | sudo tee -a /etc/hosts >/dev/null

serve() {
  local answer
  case "$1" in
    200) answer='default_type application/json; root /srv/api; rewrite ^ /releases.json break;';;
    403) answer='default_type application/json; return 403 "{\"message\":\"rate limit\"}";';;
    301) answer='default_type application/json; root /srv/api; if ($uri ~ ^/moved) { rewrite ^ /releases.json break; } if ($uri !~ ^/(moved|releases.json)) { return 301 https://api.github.com/moved; }';;
  esac
  printf 'server { listen 443 ssl http2; server_name api.github.com; ssl_certificate /etc/nginx/c.pem; ssl_certificate_key /etc/nginx/k.pem; location / { %s } }\n' \
    "$answer" | sudo tee /etc/nginx/sites-enabled/default >/dev/null
  local n got want="$1"; [ "$1" = 403 ] || want=200
  for n in 1 2 3 4 5; do sudo systemctl restart nginx && break; sudo pkill -x nginx || true; sleep 3; done
  sleep 1; got="$(curl -sL -o /dev/null -w '%{http_code}' https://api.github.com/x)"
  [ "$got" = "$want" ] || { echo "the test server answers $got, not $want" >&2; exit 1; }
}

failed=0
for kind in 200 301 403; do
  serve "$kind"; crashed=0; wrong=0
  expect='"latest"'; [ "$kind" = 403 ] && expect='status(403)'
  for _ in $(seq "$runs"); do
    rc=0; timeout 30 "$work/quotapilot" update check --json > "$work/out" 2> "$work/err" || rc=$?
    if [ "$rc" -ge 124 ]; then crashed=$((crashed+1)); cp "$work/err" "$work/crash"; elif ! grep -qF "$expect" "$work/out"; then wrong=$((wrong+1)); fi
  done
  echo "answer $kind: $crashed crashes, $wrong wrong answers in $runs runs"
  [ "$crashed$wrong" = 00 ] || failed=1
done
[ "$failed" = 0 ] || { head -c 500 "$work/crash" 2>/dev/null || true; exit 1; }
echo "UPDATE CHECK OK"
