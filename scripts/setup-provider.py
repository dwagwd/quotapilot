#!/usr/bin/env python3
"""Install a status-line bridge while retaining the user's current status line command."""
import argparse
import ast
import json
import os
import re
import tempfile
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from provider_bridge import state_dir  # noqa: E402  (the same per-OS folder the app and the CLI use)


def previous_bridge(command, posix):
    """The path of an older bridge script named in a status line command, with any surrounding quotes removed, or None."""
    try:
        words = shlex.split(command or "", posix=posix)
    except ValueError:
        return None
    # On Windows (posix=False) shlex keeps the quotes around a path with spaces, so strip them before using it as a Path.
    found = next((w for w in words if re.search(r"[/\\]bridges[/\\][a-z0-9_-]+-statusline\.py[\"']?$", w)), None)
    return Path(found.strip("\"'")) if found else None


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # a piped Windows console would use the ANSI code page
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("provider", choices=["claude", "antigravity"])
    args = parser.parse_args()
    base = Path.home() / (".claude" if args.provider == "claude" else ".gemini/antigravity-cli")
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    config = base / "settings.json"
    original_bytes = config.read_bytes() if config.exists() else None
    try:
        data = json.loads(original_bytes.decode("utf-8")) if original_bytes is not None else {}
    except ValueError:
        raise SystemExit("The settings file is not valid JSON; not touching it. Fix it and run again.")
    if not isinstance(data, dict):
        raise SystemExit("The settings file is not a JSON object; not touching it.")
    # An absent field is a free status line; a present one is the person's choice and is only wrapped when it is a command
    # (`false`, `null`, a string or a list are never replaced). An empty object counts as free.
    if "statusLine" in data and not isinstance(data["statusLine"], dict):
        raise SystemExit("Existing status line setting is not a command object (it is " + json.dumps(data["statusLine"])[:20] + "); not overwriting it. Configure it by hand using docs/providers.md.")
    old = data.get("statusLine", {})
    bridge = state_dir() / "bridges"
    bridge.mkdir(parents=True, exist_ok=True, mode=0o700)
    script = bridge / (args.provider + "-statusline.py")
    # Always ship the current normalizer, also when the bridge is already installed (an update of an existing install).
    shutil.copyfile(Path(__file__).with_name("provider_bridge.py"), bridge / "provider_bridge.py")
    # Prefer the stable system launcher; sys.executable may point inside a versioned Xcode bundle.
    python = "/usr/bin/python3" if os.path.exists("/usr/bin/python3") else sys.executable
    if os.name == "nt":
        command = subprocess.list2cmdline([python, str(script)])
    else:
        command = shlex.quote(python) + " " + shlex.quote(str(script))
    if old.get("command") == command:
        print("Bridge already installed."); return
    original = old.get("command")
    previous = previous_bridge(original, os.name != "nt")
    if previous:
        # An older bridge (also from before the rename): wrap what it wrapped, never the bridge itself.
        old_script = previous
        if not old_script.exists():
            raise SystemExit("Existing status line points at a bridge that cannot be found (" + str(old_script) + "); not overwriting it. Fix or remove that statusLine entry and run again.")
        text = old_script.read_text(encoding="utf-8")
        # Current bridges store it as ORIGINAL = ...; earlier ones inlined it as `if <literal>:`.
        match = re.search(r"^ORIGINAL = (.*)$", text, re.M) or re.search(r"^if (.+):\s*$", text, re.M)
        try:
            original = ast.literal_eval(match.group(1)) if match else None
        except (ValueError, SyntaxError):
            raise SystemExit("Could not read the original status line from the existing bridge; keeping it unchanged. Remove the bridge entry manually and run again.")
        if match is None:
            raise SystemExit("Could not read the original status line from the existing bridge; keeping it unchanged. Remove the bridge entry manually and run again.")
        if not isinstance(original, str) or re.search(r"[/\\]bridges[/\\]", original):
            original = None  # the old bridge wrapped nothing (ORIGINAL = None) or another bridge
    if old and (old.get("type") != "command" or not isinstance(old.get("command"), str)):
        raise SystemExit("Existing status line is not a shell command; configure manually using docs/providers.md.")
    shutil.copyfile(Path(__file__).with_name("provider_bridge.py"), bridge / "provider_bridge.py")
    script.write_text('''import json, subprocess, sys
ORIGINAL = ORIGINAL_VALUE
from provider_bridge import normalize, write_snapshot
raw = sys.stdin.buffer.read(262145)
try:
    if len(raw) > 262144: raise ValueError()
    write_snapshot(normalize(PROVIDER, json.loads(raw)))
except Exception:
    pass
if ORIGINAL:
    try:
        result = subprocess.run(ORIGINAL, shell=True, input=raw, timeout=10)
    except subprocess.TimeoutExpired:
        sys.exit(1)
    sys.exit(result.returncode)
else:
    print(PROVIDER.capitalize() + " usage -> desktop widget")
'''.replace("PROVIDER", repr(args.provider)).replace("ORIGINAL_VALUE", repr(original)))
    if config.exists():
        backup = base / ("settings.json.usage-widget-backup-" + str(time.time_ns()))
        backup_fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(backup_fd, "wb") as output:
            output.write(config.read_bytes())
    data["statusLine"] = {**old, "type": "command", "command": command}
    # Another program (or the person) may have edited the file since it was read: then nothing is written.
    def unchanged():
        return (config.read_bytes() if config.exists() else None) == original_bytes
    changed = "The settings file changed while the bridge was being installed; nothing was written. Run again."
    if not unchanged():
        raise SystemExit(changed)
    fd, temporary = tempfile.mkstemp(prefix=".usage-widget-", dir=base)
    try:
        with os.fdopen(fd, "w") as output:
            output.write(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
            output.flush()
            os.fsync(output.fileno())
        # The last look, immediately before the swap: an edit made while the temporary file was being written must not be lost.
        if not unchanged():
            raise SystemExit(changed)
        os.replace(temporary, config)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    print("Bridge installed. Enable 'Import other agents' in widget Settings. Existing status line preserved.")

if __name__ == "__main__":
    main()
