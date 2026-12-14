"""Privacy patterns shared by the release checker and its tests.

Tracked code holds only generic patterns. Anything specific to a person or a machine (an owner's name, a login, a disk or workspace
name) lives in an untracked file outside the repository, one regular expression per line: the path in the environment variable
QUOTAPILOT_PRIVATE_PATTERNS, else ~/.config/quotapilot/private-patterns.txt. Blank lines and lines starting with # are ignored.
Nothing here ever prints a matching value, only where it was found.

The generic patterns are assembled from fragments so that this file does not contain text that matches them (the checker scans every
tracked file, itself included).
"""
import os
import re
import subprocess
from pathlib import Path

_SLASH = "/"
_PLACEHOLDER_USERS = r"(?i:someone|example|you|name|user|me|dan|a|u|x|runner|linuxbrew|library|\.\.\.)\b"
_WIN_PLACEHOLDERS = r"(?i:dan|me|name|user|you|someone|example|\.\.\.)\b"
_VOLUME_PLACEHOLDERS = r"(?:Macintosh HD|Data|External|tools|PrivateClient|\.\.\.)\b"

# Home directories (macOS, Linux, Windows) are allowed only with the obvious placeholder names tests and docs use; a local host name
# (a name ending in a local domain suffix) is a machine name; a mounted volume with a path below it is somebody's disk.
GENERIC = [
    _SLASH + "Users" + _SLASH + "(?!" + _PLACEHOLDER_USERS + r")[^/\s]+/",
    _SLASH + "home" + _SLASH + "(?!" + _PLACEHOLDER_USERS + r")[^/\s]+/",
    r"[A-Za-z]:\\" + "Users" + r"\\(?!" + _WIN_PLACEHOLDERS + r")[^\\\s]+\\",
    _SLASH + "Volumes" + r"/[^\n]+/coding/",
    _SLASH + "Volumes" + "/(?!" + _VOLUME_PLACEHOLDERS + r")[A-Za-z0-9 _.-]+/[^\s]",
    r"\b[A-Za-z][A-Za-z0-9-]*\.(?:local|lan|home\.arpa)(?![\w./-])",
    r"sk-[A-Za-z0-9_-]{20,}", r"gh[pousr]_[A-Za-z0-9]{20,}", "-----BEGIN [A-Z ]*PRIVATE " + "KEY-----",
]

BINARY_SUFFIXES = {".png", ".icns", ".ico", ".jpg", ".jpeg", ".gif", ".pdf", ".zip", ".gz", ".woff", ".woff2", ".ttf", ".otf", ".mp3", ".wav", ".mp4", ".mov"}


def private_path():
    return Path(os.environ.get("QUOTAPILOT_PRIVATE_PATTERNS") or Path.home() / ".config" / "quotapilot" / "private-patterns.txt")


def load_private(path=None):
    """The private regular expressions, or [] when the file does not exist."""
    path = Path(path) if path else private_path()
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError:
        return []
    return [line.strip() for line in lines if line.strip() and not line.lstrip().startswith("#")]


def compile_all(private):
    return [re.compile(p) for p in list(GENERIC) + list(private)]


def hits(text, compiled):
    """Indexes of the patterns that match anywhere in `text`."""
    return [i for i, pattern in enumerate(compiled) if pattern.search(text)]


def scan_files(root, paths, compiled):
    """Relative names of text files in which any pattern matches (nothing is exempt, this file included)."""
    found = []
    for path in paths:
        full = Path(root) / path
        if full.suffix.lower() in BINARY_SUFFIXES or full.is_symlink() or not full.is_file():
            continue
        try:
            text = full.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        if hits(text, compiled):
            found.append(str(path))
    return found


def scan_commits(root, revision_range, compiled):
    """Commits in the range (`git log -p`) whose added lines match a pattern: a list of (short hash, file, number of matching lines)."""
    out = subprocess.run(["git", "-C", str(root), "log", "-p", "--no-color", "--no-ext-diff", "--format=%x00%h", revision_range],
                         capture_output=True, check=True, timeout=300).stdout.decode("utf-8", "replace")
    found = []
    for block in out.split("\x00")[1:]:
        commit, _, body = block.partition("\n")
        current, counts = None, {}
        for line in body.splitlines():
            if line.startswith("+++ "):
                current = line[4:].removeprefix("b/")
            elif line.startswith("+") and current is not None and hits(line[1:], compiled):
                counts[current] = counts.get(current, 0) + 1
        found += [(commit.strip(), name, count) for name, count in counts.items()]
    return found
