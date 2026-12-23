#!/usr/bin/env python3
"""Normalize official provider output. Never read credentials or conversation logs."""
import argparse
import datetime as dt
import hashlib
import json
import math
import os
from pathlib import Path
import sys
import tempfile
import time

PROVIDERS = ("claude", "antigravity", "cursor")


def state_dir():
    """The per-user Coderation folder, the same one the app and the CLI use on this system (Portable.stateDirectory)."""
    home = Path.home()
    if sys.platform == "darwin":
        return home / "Library/Application Support/QuotaPilot"
    if sys.platform.startswith("win"):
        base = os.environ.get("LOCALAPPDATA")
        return (Path(base) if base else home / "AppData/Local") / "QuotaPilot"
    base = os.environ.get("XDG_STATE_HOME")
    return (Path(base) if base else home / ".local/state") / "quotapilot"


SUPPORT = state_dir() / "providers"


def number(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) else None


def timestamp(value):
    if number(value) is not None:
        return value
    if isinstance(value, str):
        try:
            return dt.datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
        except ValueError:
            pass
    return None


def normalize(provider, data, now=None, identity=None):
    now = time.time() if now is None else now
    buckets = {}

    def add(key, name, used, reset=None, duration=None, plan=None, disabled=False, remaining_amount=None):
        used = number(used)
        if used is not None and not 0 <= used <= 100:
            used = None
        bucket = {"limitName": name[:160], "planType": plan,
                  "primary": {"usedPercent": used, "resetsAt": reset, "windowDurationMins": duration}}
        if disabled:
            bucket["disabled"] = True
        if remaining_amount is not None:
            bucket["primary"]["remainingAmount"] = remaining_amount
        buckets[f"{provider}:{str(key)[:100]}"] = bucket

    if provider == "claude":
        # Official status-line JSON: rate_limits.five_hour / rate_limits.seven_day with used_percentage and resets_at
        # (https://code.claude.com/docs/en/statusline). The status line has no account identifier, so session isolation is
        # deliberately conservative: different sessions never share a rate baseline.
        identity = data.get("session_id")
        limits = data.get("rate_limits") or {}
        for key, duration in (("five_hour", 300), ("seven_day", 10080)):
            window = limits.get(key)
            if isinstance(window, dict):
                add(key, "Claude Code", window.get("used_percentage"), timestamp(window.get("resets_at")), duration)
    elif provider == "antigravity":
        identity = data.get("email") or data.get("conversation_id") or data.get("session_id")
        for key, window in (data.get("quota") or {}).items():
            if not isinstance(window, dict):
                continue
            name = "Antigravity · " + key
            if window.get("disabled") is True:
                add(key, name, None, disabled=True)
                continue
            amount = number(window.get("remaining_amount"))
            if amount is not None and amount < 0:
                amount = None
            remaining = number(window.get("remaining_fraction"))
            if remaining is None and amount is not None:
                totals = (number(window.get(k)) for k in ("limit_amount", "total_amount", "max_amount", "quota_amount"))
                total = next((n for n in totals if n is not None and n > 0), None)
                if total is not None:
                    remaining = amount / total
            used = (1 - remaining) * 100 if remaining is not None and 0 <= remaining <= 1 else None
            reset = timestamp(window.get("reset_time"))
            if reset is None and number(window.get("reset_in_seconds")) is not None and window["reset_in_seconds"] >= 0:
                reset = now + window["reset_in_seconds"]
            add(key, name, used, reset, plan=data.get("plan_tier"), remaining_amount=amount)
    elif provider == "cursor":
        # Only exact member matches, never the first fuzzy search result.
        matches = [m for m in data.get("teamMemberSpend", []) if m.get("email") == identity]
        if len(matches) != 1:
            raise ValueError("Grok Build team member not found uniquely")
        member = matches[0]
        limit = number(member.get("effectivePerUserLimitDollars"))
        spent = number(member.get("spendCents"))
        used = spent / limit if limit and limit > 0 and spent is not None else None
        name = "Grok Build · on-demand spend cap" + (" (exceeded)" if used is not None and used > 100 else "")
        # Spend can pass the cap; show it as full instead of dropping the reading.
        add("spend", name, min(used, 100) if used is not None and used >= 0 else used)
        # Billing cycle and cap changes invalidate rate history, without inventing a reset date.
        identity = f"{identity}:{data.get('subscriptionCycleStart')}:{limit}"
    else:
        raise ValueError("Unsupported provider")
    if not isinstance(identity, str) or not identity:
        raise ValueError("Missing session/account identity")
    snapshot = {"provider": provider, "account": hashlib.sha256(identity.encode()).hexdigest(),
                "updatedAt": now, "limits": {"rateLimitsByLimitId": buckets}}
    if provider == "antigravity":
        snapshot["quotaSchemaVersion"] = 2
    return snapshot


def write_snapshot(snapshot, directory=SUPPORT):
    # Claude Code only includes rate_limits after the first API response of a session. A run without any window must not replace
    # the last real snapshot with an empty one.
    windows = snapshot["limits"]["rateLimitsByLimitId"].values()
    if not any(w["primary"]["usedPercent"] is not None or
               (snapshot["provider"] == "antigravity" and
                (w.get("disabled") or w["primary"].get("remainingAmount") is not None))
               for w in windows):
        return  # no usable quota fields; preserve the last observation
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    path = directory / (snapshot["provider"] + ".json")
    fd, temporary = tempfile.mkstemp(prefix=".snapshot-", dir=directory)
    try:
        with os.fdopen(fd, "w") as output:
            json.dump(snapshot, output, allow_nan=False)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("provider", choices=PROVIDERS)
    parser.add_argument("--member-email", help="Exact Grok Build (formerly Cursor) team member email")
    args = parser.parse_args()
    raw = sys.stdin.buffer.read(262145)
    if len(raw) > 262144:
        raise ValueError("Input exceeds 256 KiB")
    snapshot = normalize(args.provider, json.loads(raw), identity=args.member_email)
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # the Windows console code page cannot print the separators
    write_snapshot(snapshot)
    values = [b["primary"]["usedPercent"] for b in snapshot["limits"]["rateLimitsByLimitId"].values()]
    print({"cursor": "Grok Build"}.get(args.provider, args.provider.capitalize()) + " · " + " / ".join("—" if v is None else f"{v:.0f}%" for v in values))

if __name__ == "__main__":
    try:
        main()
    except Exception:
        # Do not expose raw payloads, paths, or credentials in the terminal status line.
        print("Usage unavailable")
        sys.exit(1)
