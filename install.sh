#!/bin/sh
# QuotaPilot one-line installer for macOS and Linux.
#
#   curl -fsSL https://raw.githubusercontent.com/dwagwd/quotapilot/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/dwagwd/quotapilot/main/install.sh | sh -s -- --uninstall
#
# macOS: installs with Homebrew when it is present; without Homebrew it prints the one command to run and stops.
# Linux: downloads the latest release's quotapilot-linux-<arch>.tar.gz, checks its SHA-256 against the SHA256SUMS.txt of the same
#        release (a mismatch installs nothing) and puts `quotapilot` in ~/.local/bin (QUOTAPILOT_INSTALL_DIR overrides).
# Downloads only come from https://github.com/dwagwd/quotapilot/releases/download/<tag>/. Nothing is sent about you.
#
# Tests only: QUOTAPILOT_INSTALL_TEST_BASE=<directory or file:// URL> makes the script read <base>/latest.json and
# <base>/download/<tag>/<asset> instead of GitHub. It is for scripts/tests/test_install_sh.py and CI; never set it yourself.
set -eu

REPO="dwagwd/quotapilot"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
DOWNLOAD_BASE="https://github.com/$REPO/releases/download"
TEST_MODE=0
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
if [ -n "${QUOTAPILOT_INSTALL_TEST_BASE:-}" ]; then
  TEST_MODE=1
  base="$QUOTAPILOT_INSTALL_TEST_BASE"
  case "$base" in file://*) ;; *) base="file://$base" ;; esac
  API_URL="$base/latest.json"
  DOWNLOAD_BASE="$base/download"
  OS_NAME="${QUOTAPILOT_INSTALL_TEST_OS:-$OS_NAME}"
  ARCH_NAME="${QUOTAPILOT_INSTALL_TEST_ARCH:-$ARCH_NAME}"
fi

say() { printf '%s\n' "$*"; }
fail() { printf 'quotapilot install: %s\n' "$*" >&2; exit 1; }

usage() {
  say "Usage: install.sh [--uninstall]"
  say "  (no option)   install or update QuotaPilot"
  say "  --uninstall   remove QuotaPilot (Homebrew package on macOS, ~/.local/bin/quotapilot on Linux)"
}

ACTION=install
for arg in "$@"; do
  case "$arg" in
    --uninstall) ACTION=uninstall ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "unknown option: $arg" ;;
  esac
done

have() { command -v "$1" >/dev/null 2>&1; }

# fetch URL DEST: https only (file:// only in test mode), fails on HTTP errors.
fetch() {
  if have curl; then
    if [ "$TEST_MODE" = 1 ]; then
      curl -fsSL "$1" -o "$2"
    else
      curl -fsSL --proto '=https' --tlsv1.2 "$1" -o "$2"
    fi
  elif have wget && [ "$TEST_MODE" = 0 ]; then
    wget -q --https-only -O "$2" "$1"
  else
    fail "curl is needed (install curl and run this again)"
  fi
}

sha256_of() {
  if have sha256sum; then
    sha256sum "$1" | awk '{print tolower($1)}'
  elif have shasum; then
    shasum -a 256 "$1" | awk '{print tolower($1)}'
  elif have openssl; then
    openssl dgst -sha256 "$1" | awk '{print tolower($NF)}'
  else
    fail "no SHA-256 tool found (sha256sum, shasum or openssl); nothing was installed"
  fi
}

WORK=""
cleanup() { [ -n "$WORK" ] && rm -rf "$WORK"; return 0; }
trap cleanup EXIT INT TERM HUP

BREW_TAP_URL="https://github.com/$REPO"
BREW_ONE_LINER="brew tap dwagwd/quotapilot $BREW_TAP_URL && brew install dwagwd/quotapilot/quotapilot"

install_macos() {
  if ! have brew; then
    say "Homebrew was not found. QuotaPilot for macOS is installed with Homebrew."
    say "Install Homebrew from https://brew.sh, then run:"
    say ""
    say "  $BREW_ONE_LINER"
    say ""
    say "More: https://github.com/$REPO#readme"
    exit 0
  fi
  say "Installing QuotaPilot with Homebrew..."
  brew tap dwagwd/quotapilot "$BREW_TAP_URL"
  brew install dwagwd/quotapilot/quotapilot
  say "Done. Start the menu bar app with: quotapilot open --link"
}

uninstall_macos() {
  if have quotapilot && tty_available; then
    say "Removing QuotaPilot's settings and changes to other tools (it lists them and asks first)..."
    quotapilot uninstall </dev/tty || true
  fi
  if have brew && brew list --formula quotapilot >/dev/null 2>&1; then
    brew uninstall dwagwd/quotapilot/quotapilot
    say "QuotaPilot was removed."
  else
    say "QuotaPilot is not installed with Homebrew. If you installed the app another way, use menu bar icon > Uninstall QuotaPilot..."
  fi
}

tty_available() {
  [ "${QUOTAPILOT_INSTALL_NO_TTY:-0}" = 1 ] && return 1
  ( : </dev/tty ) 2>/dev/null
}

linux_arch() {
  case "$ARCH_NAME" in
    x86_64|amd64) echo x64 ;;
    aarch64|arm64) echo arm64 ;;
    *) fail "this CPU ($ARCH_NAME) has no prebuilt QuotaPilot; build from source: https://github.com/$REPO#readme" ;;
  esac
}

install_linux() {
  arch="$(linux_arch)"
  asset="quotapilot-linux-$arch.tar.gz"
  bin_dir="${QUOTAPILOT_INSTALL_DIR:-$HOME/.local/bin}"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/quotapilot-install.XXXXXX")"

  fetch "$API_URL" "$WORK/latest.json" || fail "could not read the latest release information"
  tag="$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$WORK/latest.json" | head -n 1)"
  # Only a plain release tag is accepted, so the download address can only be a QuotaPilot release asset.
  case "$tag" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "unexpected release tag: ${tag:-none}" ;;
  esac
  case "$tag" in *[!0-9v.]*) fail "unexpected release tag: $tag" ;; esac

  say "Downloading QuotaPilot $tag ($asset)..."
  fetch "$DOWNLOAD_BASE/$tag/SHA256SUMS.txt" "$WORK/SHA256SUMS.txt" || fail "could not download SHA256SUMS.txt"
  fetch "$DOWNLOAD_BASE/$tag/$asset" "$WORK/$asset" || fail "could not download $asset"

  expected="$(awk -v name="$asset" '{ n = $2; sub(/^\*/, "", n); if (n == name) { print tolower($1); exit } }' "$WORK/SHA256SUMS.txt")"
  [ -n "$expected" ] || fail "$asset is not listed in SHA256SUMS.txt; nothing was installed"
  actual="$(sha256_of "$WORK/$asset")"
  if [ "$expected" != "$actual" ]; then
    fail "checksum mismatch for $asset (expected $expected, got $actual); nothing was installed"
  fi
  say "Checksum verified."

  # Refuse an archive that could write outside the folder we extract to.
  tar -tzf "$WORK/$asset" > "$WORK/list.txt" || fail "$asset is not a readable archive; nothing was installed"
  while IFS= read -r entry; do
    case "$entry" in
      /*|*..*) fail "the archive holds an unsafe path ($entry); nothing was installed" ;;
    esac
  done < "$WORK/list.txt"
  mkdir "$WORK/x"
  tar -xzf "$WORK/$asset" -C "$WORK/x"
  [ -f "$WORK/x/quotapilot" ] || fail "the archive has no quotapilot program; nothing was installed"

  mkdir -p "$bin_dir"
  cp "$WORK/x/quotapilot" "$bin_dir/quotapilot.new"
  chmod 755 "$bin_dir/quotapilot.new"
  mv -f "$bin_dir/quotapilot.new" "$bin_dir/quotapilot"
  say "Installed $bin_dir/quotapilot"
  case ":$PATH:" in
    *":$bin_dir:"*) ;;
    *) say "Add it to your PATH:  export PATH=\"$bin_dir:\$PATH\"" ;;
  esac
  "$bin_dir/quotapilot" version || true
  say "Try: quotapilot status"
}

uninstall_linux() {
  bin_dir="${QUOTAPILOT_INSTALL_DIR:-$HOME/.local/bin}"
  target="$bin_dir/quotapilot"
  if [ ! -e "$target" ]; then
    say "No QuotaPilot found at $target; nothing to remove."
    return 0
  fi
  if tty_available; then
    say "Removing QuotaPilot's settings and changes to other tools (it lists them and asks first)..."
    "$target" uninstall </dev/tty || true
  fi
  rm -f "$target"
  say "Removed $target"
}

case "$OS_NAME" in
  Darwin)
    if [ "$ACTION" = uninstall ]; then uninstall_macos; else install_macos; fi ;;
  Linux)
    if [ "$ACTION" = uninstall ]; then uninstall_linux; else install_linux; fi ;;
  *)
    fail "unsupported system $OS_NAME. Windows: irm https://raw.githubusercontent.com/$REPO/main/install.ps1 | iex" ;;
esac
