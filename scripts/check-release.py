#!/usr/bin/env python3
"""Static release hygiene checks; never prints matching secret values."""
import json
import os
import re
import subprocess
import sys
from release_files import ROOT, FILES, public_files, forbidden_files, tracked_files

if "--commits" in sys.argv:
    # Scan the lines that commits in a range add (`git log -p`): what would be published by pushing them. Never prints a matching value.
    import privacy_patterns as _pp
    _range = sys.argv[sys.argv.index("--commits") + 1:][:1]
    if not _range:
        sys.exit("usage: check-release.py --commits <revision-range>")
    _found = _pp.scan_commits(ROOT, _range[0], _pp.compile_all(_pp.load_private()))
    for _commit, _name, _count in _found:
        print(f"{_commit} {_name}: {_count} added line(s) match a private pattern")
    print(f"{len(_found)} finding(s) in {_range[0]}")
    sys.exit(1 if _found else 0)

required = list(FILES) + [".codex-plugin/plugin.json", ".github/workflows/ci.yml"]
for name in required:
    assert (ROOT / name).is_file(), f"Missing release file: {name}"
version = (ROOT / "VERSION").read_text().strip()
from release_tools import parse as parse_release_version
parse_release_version(version)  # 1.2.3 or 1.2.3-rc.N
core_version = parse_release_version(version)[0]
manifest = json.loads((ROOT / ".codex-plugin/plugin.json").read_text())
assert manifest["name"] == "quotapilot"
assert manifest["version"].split("+")[0] == version, "Plugin and app versions differ"
assert "MIT License" in (ROOT / "LICENSE").read_text()
# Machine-specific paths, real credentials, private key material and anything in the private pattern file (see privacy_patterns.py).
import privacy_patterns
private_patterns = privacy_patterns.load_private()
compiled_patterns = privacy_patterns.compile_all(private_patterns)
if not private_patterns:
    print(f"Notice: no private patterns at {privacy_patterns.private_path()}; only the generic patterns were checked.")
from datetime import date as _date
from rate_age import check as check_rate_age, read_date as rate_read_date
_rates_problem, _rates_warning = check_rate_age(rate_read_date((ROOT / "Sources/UsageCore/BudgetRates.swift").read_text()), _date.today())
assert not _rates_problem, _rates_problem
if _rates_warning:
    print("WARNING:", _rates_warning)
assert not forbidden_files(), "Review prompt files are tracked (never public): " + ", ".join(forbidden_files())
# Every tracked file is scanned, with no exemption (the checker and its tests included); outside a git checkout, the export list is used.
_tracked = tracked_files()
_scanned = sorted(_tracked) if _tracked is not None else [p.relative_to(ROOT) for p in public_files()]
_leaks = privacy_patterns.scan_files(ROOT, _scanned, compiled_patterns)
assert not _leaks, "Potential private data in: " + ", ".join(_leaks)
# A bad merge can leave a job or step key twice in a workflow; GitHub and PyYAML silently keep the last one.
from check_workflows import check as check_workflows
duplicate_keys = check_workflows(sorted((ROOT / ".github/workflows").glob("*.yml")))
assert not duplicate_keys, "Workflow files repeat a key:\n" + "\n".join(duplicate_keys)
# Uninstall: the Windows installer, the CLI and the tray must agree on the names they share.
iss = (ROOT / "packaging/windows/quotapilot.iss").read_text()
swift_uninstall = (ROOT / "Sources/UsageCore/Uninstall.swift").read_text()
app_id = re.search(r"^AppId=\{\{([0-9A-F-]{36})\}$", iss, re.M)
assert app_id, "quotapilot.iss has no AppId={{GUID}} line"
assert f"{{{app_id.group(1)}}}_is1" in swift_uninstall, "Uninstall.swift looks for a different installer entry than quotapilot.iss writes"
assert f"{{{app_id.group(1)}}}_is1" in iss, "quotapilot.iss [Code] looks up a different uninstall entry than AppId (the upgrade over a running tray finds the install folder there)"
assert app_id.group(1) in (ROOT / ".github/workflows/windows-clean-test.yml").read_text(), "windows-clean-test.yml checks a different uninstall entry than quotapilot.iss"
assert f"{{{app_id.group(1)}}}_is1" in (ROOT / "install.ps1").read_text(), "install.ps1 uninstalls a different installer entry than quotapilot.iss writes"
assert "PrivilegesRequired=lowest" in iss, "The Windows installer must not need administrator rights"
assert "OutputBaseFilename=QuotaPilot-Setup-x64" in iss, "Installer asset name changed"
assert "InitializeUninstall" in iss and "uninstall --yes" in iss, "The installer's uninstaller must run `quotapilot uninstall --yes`"
run_value = re.search(r'ValueName = "([^"]+)"', (ROOT / "desktop/QuotaPilotTray/Core/Autostart.cs").read_text())
assert run_value and f'static let runValueName = "{run_value.group(1)}"' in swift_uninstall, "The Run value name in Uninstall.swift differs from the tray's"
assert f'ValueName: "{run_value.group(1)}"' in iss, "The installer writes a different Run value than the tray"
for workflow in ("release.yml", "windows-clean-test.yml"):
    assert "QuotaPilot-Setup-x64.exe" in (ROOT / ".github/workflows" / workflow).read_text(), f"{workflow} does not handle QuotaPilot-Setup-x64.exe"
assert "SHA256SUMS.txt" in (ROOT / ".github/workflows/release.yml").read_text(), "The installer's SHA-256 must go into SHA256SUMS.txt"
assert 'case "uninstall"' in (ROOT / "Sources/QuotaPilotCLI/main.swift").read_text(), "quotapilot has no uninstall command"

# The formula links the CLI that the website's install steps invoke; it must point where build.sh puts it.
formula = (ROOT / "Formula/quotapilot.rb").read_text()
build = (ROOT / "scripts/build.sh").read_text()
# A release candidate is not in the formula: Homebrew keeps following the newest stable release (the tag the formula already names).
if parse_release_version(version)[1] is None:
    formula_version = version
else:
    pinned = re.search(r'tag: "v([0-9]+\.[0-9]+\.[0-9]+)"', formula)
    assert pinned, "Formula has no stable tag: next to revision:"
    formula_version = pinned.group(1)
cli_path = re.search(r'bin\.install_symlink prefix/"QuotaPilot\.app/(Contents/[^"]+)"', formula)
assert cli_path, "Formula does not link the quotapilot command"
assert f'"$APP/{cli_path.group(1)}"' in build, "build.sh does not place the CLI where the formula links it"
assert f'tag: "v{formula_version}"' in formula, "Formula does not build the current VERSION"
# A bottle block belongs to one release: bumping the version must drop the old one (scripts/add-bottle.sh adds the new one).
bottle_root = re.search(r'^  bottle do\n\s*root_url "([^"]+)"', formula, re.M)
assert not re.search(r"^  bottle do$", formula, re.M) or bottle_root, "Formula bottle block has no root_url"
if bottle_root:
    # The repository's name before and after its rename (the old one redirects).
    expected_roots = [f"https://github.com/dwagwd/{name}/releases/download/v{formula_version}" for name in ("quotapilot", "coderation")]
    assert bottle_root.group(1) in expected_roots, f"Formula bottle is for {bottle_root.group(1)}, not v{formula_version}; remove the bottle block when bumping the version"
# The tag alone can be moved; the formula must also pin the commit.
PLACEHOLDER_REVISION = "0" * 40
revision = re.search(r'revision: "([0-9a-f]{40})"', formula)
assert revision, "Formula has no 40-character revision: next to tag:"
revision = revision.group(1)


def tag_commit(tag):
    """Return (state, commit): state is 'ok', 'missing' (tag absent) or 'nogit' (git or repository unavailable)."""
    try:
        inside = subprocess.run(["git", "rev-parse", "--git-dir"], cwd=ROOT, capture_output=True, text=True)
        if inside.returncode != 0:
            return "nogit", None
        found = subprocess.run(["git", "rev-parse", "--verify", "--quiet", f"refs/tags/{tag}^{{commit}}"], cwd=ROOT, capture_output=True, text=True)
    except FileNotFoundError:
        return "nogit", None
    if found.returncode != 0:
        return "missing", None
    return "ok", found.stdout.strip()


def remote_tag_commit(tag):
    """Ask origin for the tag: returns ('ok', commit), ('missing', None) or ('unreachable', None)."""
    try:
        found = subprocess.run(["git", "ls-remote", "--tags", "origin", f"refs/tags/{tag}^{{}}", f"refs/tags/{tag}"],
                               cwd=ROOT, capture_output=True, text=True, timeout=60,
                               env={**os.environ, "GIT_TERMINAL_PROMPT": "0"})
    except (FileNotFoundError, subprocess.TimeoutExpired):
        return "unreachable", None
    if found.returncode != 0:
        return "unreachable", None
    refs = {}
    for line in found.stdout.splitlines():
        parts = line.split()
        if len(parts) == 2:
            refs[parts[1]] = parts[0]
    # The peeled ref is the commit of an annotated tag; a lightweight tag only has the plain ref.
    commit = refs.get(f"refs/tags/{tag}^{{}}") or refs.get(f"refs/tags/{tag}")
    return ("ok", commit) if commit else ("missing", None)


state, commit = tag_commit(f"v{formula_version}")
if state == "nogit":
    print("Notice: git is unavailable here; skipped the formula revision check.")
else:
    if state == "missing":
        state, commit = remote_tag_commit(f"v{formula_version}")
    head = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    # The release workflow builds the tag commit itself; its formula is pinned by the next commit (docs/releasing.md).
    if state == "ok" and os.environ.get("QUOTAPILOT_RELEASE_BUILD") == "1" and commit == head and revision == PLACEHOLDER_REVISION:
        print(f"Notice: building tag v{formula_version} itself; the formula is pinned by the next commit.")
    elif state == "ok":
        assert revision != PLACEHOLDER_REVISION, f"Tag v{formula_version} exists; run scripts/pin-formula.sh v{formula_version} and commit the result"
        assert revision == commit, f"Formula revision {revision} differs from v{formula_version} commit {commit}"
    elif state == "unreachable":
        print(f"Notice: tag v{formula_version} is not present locally and origin could not be queried; cannot verify the formula revision.")
    elif revision != PLACEHOLDER_REVISION:
        print(f"Notice: tag v{formula_version} does not exist locally or on origin; cannot verify the formula revision.")
# The tray app's string tables are generated from the macOS Swift tables; a stale file would ship wrong or missing text.
subprocess.run([sys.executable, str(ROOT / "scripts" / "export-tray-strings.py"), "--check"], check=True)
print(f"Release hygiene passed ({len(public_files())} source files, version {version}).")
