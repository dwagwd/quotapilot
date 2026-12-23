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
# When the API fails or is rate-limited (60 requests an hour per address), the Location header of this redirect names the tag.
REDIRECT_URL="https://github.com/$REPO/releases/latest"
DOWNLOAD_BASE="https://github.com/$REPO/releases/download"
TEST_MODE=0
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
if [ -n "${QUOTAPILOT_INSTALL_TEST_BASE:-}" ]; then
  TEST_MODE=1
  base="$QUOTAPILOT_INSTALL_TEST_BASE"
  case "$base" in file://*) ;; *) base="file://$base" ;; esac
  API_URL="$base/latest.json"
  REDIRECT_URL="$base/latest-redirect.txt"
  DOWNLOAD_BASE="$base/download"
  OS_NAME="${QUOTAPILOT_INSTALL_TEST_OS:-$OS_NAME}"
  ARCH_NAME="${QUOTAPILOT_INSTALL_TEST_ARCH:-$ARCH_NAME}"
fi

say() { printf '%s\n' "$*"; }
fail() { printf 'quotapilot install: %s\n' "$*" >&2; exit 1; }

usage() {
  say "Usage: install.sh [--uninstall]"
  say "  (no option)   install or update Coderation"
  say "  --uninstall   remove Coderation (Homebrew package on macOS, ~/.local/bin/quotapilot on Linux)"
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
NEW_FILE=""
cleanup() {
  [ -n "$NEW_FILE" ] && rm -f "$NEW_FILE"
  [ -n "$WORK" ] && rm -rf "$WORK"
  return 0
}
# An interrupt cleans up and then stops; the script never carries on after Ctrl-C.
trap cleanup EXIT
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM
trap 'cleanup; exit 129' HUP

# latest_tag_from_redirect: prints the tag named by the releases/latest redirect. The page itself is never loaded: each Location header is
# read and checked. After the repository was renamed the old address answers with the new address first and only then with the tag, so a few
# hops are followed, but only between the two names of this repository on github.com.
latest_tag_from_redirect() {
  hop_url="$REDIRECT_URL"
  hop=1
  while [ "$hop" -le 4 ]; do
    if [ "$TEST_MODE" = 1 ]; then
      # Tests: latest-redirect.txt is the first answer, latest-redirect-2.txt the second, and so on.
      [ "$hop" -eq 1 ] || hop_url="${REDIRECT_URL%.txt}-$hop.txt"
      fetch "$hop_url" "$WORK/redirect.txt" || return 1
    else
      have curl || return 1
      curl -fsSI --proto '=https' --tlsv1.2 "$hop_url" -o "$WORK/redirect.txt" || return 1
    fi
    location="$(sed -n 's/^[Ll][Oo][Cc][Aa][Tt][Ii][Oo][Nn]:[[:space:]]*//p' "$WORK/redirect.txt" | tr -d '\r' | tail -n 1)"
    case "$location" in
      https://github.com/dwagwd/quotapilot/releases/latest|https://github.com/dwagwd/coderation/releases/latest)
        hop_url="$location" ;;
      https://github.com/dwagwd/quotapilot/releases/tag/*|https://github.com/dwagwd/coderation/releases/tag/*)
        # The shortest match, so that everything after the first /releases/tag/ is checked.
        found="${location#https://github.com/dwagwd/*/releases/tag/}"
        case "$found" in ''|*[/?#]*) return 1 ;; esac
        printf '%s\n' "$found"
        return 0 ;;
      *) return 1 ;;
    esac
    hop=$((hop + 1))
  done
  return 1
}

BREW_TAP_URL="https://github.com/$REPO"
BREW_ONE_LINER="brew tap dwagwd/quotapilot $BREW_TAP_URL && brew install dwagwd/quotapilot/quotapilot"

install_macos() {
  if ! have brew; then
    say "Homebrew was not found. Coderation for macOS is installed with Homebrew."
    say "Install Homebrew from https://brew.sh, then run:"
    say ""
    say "  $BREW_ONE_LINER"
    say ""
    say "More: https://github.com/$REPO#readme"
    exit 0
  fi
  say "Installing Coderation with Homebrew..."
  # A tap that exists stays as it is: Homebrew refuses to tap it again under the other of the repository's two names.
  brew tap | grep -qx dwagwd/quotapilot || brew tap dwagwd/quotapilot "$BREW_TAP_URL"
  brew install dwagwd/quotapilot/quotapilot
  say "Done. Start the menu bar app with: quotapilot open --link"
}

uninstall_macos() {
  if have quotapilot && tty_available; then
    say "Removing Coderation's settings and changes to other tools (it lists them and asks first)..."
    quotapilot uninstall </dev/tty || true
  fi
  if have brew && brew list --formula quotapilot >/dev/null 2>&1; then
    brew uninstall dwagwd/quotapilot/quotapilot
    say "Coderation was removed."
  else
    say "Coderation is not installed with Homebrew. If you installed the app another way, use menu bar icon > Uninstall Coderation..."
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
    *) fail "this CPU ($ARCH_NAME) has no prebuilt Coderation; build from source: https://github.com/$REPO#readme" ;;
  esac
}

install_linux() {
  arch="$(linux_arch)"
  asset="quotapilot-linux-$arch.tar.gz"
  bin_dir="${QUOTAPILOT_INSTALL_DIR:-$HOME/.local/bin}"
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/quotapilot-install.XXXXXX")"

  tag=""
  if fetch "$API_URL" "$WORK/latest.json"; then
    tag="$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$WORK/latest.json" | head -n 1)"
  fi
  if [ -z "$tag" ]; then
    tag="$(latest_tag_from_redirect || true)"
  fi
  [ -n "$tag" ] || fail "could not read the latest release information"
  # Only a plain release tag is accepted, so the download address can only be a QuotaPilot release asset.
  case "$tag" in
    v[0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "unexpected release tag: ${tag:-none}" ;;
  esac
  case "$tag" in *[!0-9v.]*) fail "unexpected release tag: $tag" ;; esac

  say "Downloading Coderation $tag ($asset)..."
  fetch "$DOWNLOAD_BASE/$tag/SHA256SUMS.txt" "$WORK/SHA256SUMS.txt" || fail "could not download SHA256SUMS.txt"
  fetch "$DOWNLOAD_BASE/$tag/$asset" "$WORK/$asset" || fail "could not download $asset"

  expected="$(awk -v name="$asset" '{ n = $2; sub(/^\*/, "", n); if (n == name) { print tolower($1); exit } }' "$WORK/SHA256SUMS.txt")"
  [ -n "$expected" ] || fail "$asset is not listed in SHA256SUMS.txt; nothing was installed"
  actual="$(sha256_of "$WORK/$asset")"
  if [ "$expected" != "$actual" ]; then
    fail "checksum mismatch for $asset (expected $expected, got $actual); nothing was installed"
  fi
  say "Checksum verified."

  # Refuse an archive that could write outside the folder we extract to, and any entry that is not a plain file or folder
  # (a symlink or hardlink could make quotapilot a copy of some other file).
  tar -tzf "$WORK/$asset" > "$WORK/list.txt" || fail "$asset is not a readable archive; nothing was installed"
  tar -tvzf "$WORK/$asset" > "$WORK/listv.txt" || fail "$asset is not a readable archive; nothing was installed"
  while IFS= read -r entry; do
    case "$entry" in
      -*|d*) ;;
      *) fail "the archive holds an entry that is not a plain file (${entry%% *}); nothing was installed" ;;
    esac
  done < "$WORK/listv.txt"
  while IFS= read -r entry; do
    case "$entry" in
      /*|*..*) fail "the archive holds an unsafe path ($entry); nothing was installed" ;;
    esac
  done < "$WORK/list.txt"
  mkdir "$WORK/x"
  tar -xzf "$WORK/$asset" -C "$WORK/x"
  if [ -n "$(find "$WORK/x" ! -type f ! -type d 2>/dev/null)" ]; then
    fail "the archive holds an entry that is not a plain file; nothing was installed"
  fi
  if [ ! -f "$WORK/x/quotapilot" ] || [ -L "$WORK/x/quotapilot" ]; then
    fail "the archive has no quotapilot program; nothing was installed"
  fi

  mkdir -p "$bin_dir"
  NEW_FILE="$bin_dir/quotapilot.new"
  cp "$WORK/x/quotapilot" "$NEW_FILE"
  chmod 755 "$NEW_FILE"
  mv -f "$NEW_FILE" "$bin_dir/quotapilot"
  NEW_FILE=""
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
    say "No Coderation found at $target; nothing to remove."
    return 0
  fi
  if tty_available; then
    say "Removing Coderation's settings and changes to other tools (it lists them and asks first)..."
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
