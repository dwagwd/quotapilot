#!/usr/bin/env python3
"""Release helpers shared by the release workflow, check-release.py and their tests.

  release_tools.py prerelease VERSION        prints true for 1.2.3-rc.1, false for 1.2.3 (exit 1 for anything else)
  release_tools.py numeric VERSION           prints 1.2.3 (the part Windows and Inno Setup can store as a version resource)
  release_tools.py sums DIR VERSION          checks the release files in DIR and writes DIR/SHA256SUMS.txt from them

The sums are made from the files themselves, after everything has been built, and only when every file the update path needs is there
and agrees with its own .sha256: a release is never published with a list that is missing or stale."""
import hashlib
import re
import sys
from pathlib import Path

VERSION_RE = re.compile(r"^([0-9]+)\.([0-9]+)\.([0-9]+)(?:-(rc\.[0-9]+))?$")
SUMS_NAME = "SHA256SUMS.txt"


def parse(version):
    match = VERSION_RE.fullmatch(version)
    if not match:
        raise ValueError(f"not a release version: {version!r} (expected 1.2.3 or 1.2.3-rc.1)")
    return ".".join(match.group(1, 2, 3)), match.group(4)


def is_prerelease(version):
    return parse(version)[1] is not None


def numeric(version):
    core = parse(version)[0]
    if any(int(part) > 65535 for part in core.split(".")):
        raise ValueError("version parts must fit 16 bits for Windows")
    return core


def required_assets(version):
    return [f"QuotaPilot-{version}-source.zip", "QuotaPilot-Setup-x64.exe", "quotapilot-linux-x64.tar.gz",
            "quotapilot-linux-arm64.tar.gz", "quotapilot-windows-x64.zip"]


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_sums(directory, version):
    """The text of SHA256SUMS.txt for every release file in `directory`; raises ValueError when a file is missing or disagrees."""
    directory = Path(directory)
    parse(version)
    missing = [name for name in required_assets(version) if not (directory / name).is_file()]
    if missing:
        raise ValueError("release files missing: " + ", ".join(missing))
    lines = []
    for path in sorted(directory.iterdir()):
        if not path.is_file() or path.name == SUMS_NAME or path.name.endswith(".sha256") or path.name == "notes.md":
            continue
        digest = sha256(path)
        sidecar = path.with_name(path.name + ".sha256")
        if sidecar.is_file():
            recorded = sidecar.read_text().split()[:1]
            if recorded != [digest]:
                raise ValueError(f"{path.name} does not match its .sha256 file")
        lines.append(f"{digest}  {path.name}")
    return "\n".join(lines) + "\n"


def main(argv):
    try:
        if len(argv) == 3 and argv[1] == "prerelease":
            print("true" if is_prerelease(argv[2]) else "false")
        elif len(argv) == 3 and argv[1] == "numeric":
            print(numeric(argv[2]))
        elif len(argv) == 4 and argv[1] == "sums":
            (Path(argv[2]) / SUMS_NAME).write_text(build_sums(argv[2], argv[3]))
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except ValueError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
