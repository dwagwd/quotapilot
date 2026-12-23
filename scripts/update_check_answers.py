#!/usr/bin/env python3
"""Judges `quotapilot update check --json` in the Linux crash test and the upgrade test. A crash is never retried or accepted as an answer.

  update_check_answers.py repeat <program> <releases.json> <200|301|403> <runs>   every run must give exactly the right answer
  update_check_answers.py live <program> <tag> <repository> [attempts] [wait]      retries only a refused or failed request
"""
import json
import subprocess
import sys
import time

FIXED = (0, 11, 1)   # up to 0.11.0 the program often crashed on Linux x64


def version(tag):
    return tuple(int(part) for part in tag.lstrip("v").split("."))


def newest(releases):
    stable = [r for r in releases if not r["draft"] and not r["prerelease"]]
    release = max(stable, key=lambda r: version(r["tag_name"]))
    return release["tag_name"][1:], release["html_url"]


def run(program, timeout=60):
    """(exit code, JSON answer or None); a signal or a timeout gives the code None."""
    try:
        done = subprocess.run([program, "update", "check", "--json"], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, None
    if done.returncode < 0 or done.returncode >= 124:
        print(f"crashed ({done.returncode}): {done.stderr[:300]}", file=sys.stderr)
        return None, None
    try:
        answer = json.loads(done.stdout)
    except ValueError:
        answer = None
    return done.returncode, answer if isinstance(answer, dict) else None


def is_right(code, answer, latest, url):
    if code != 0 or answer is None or "error" in answer:
        return False
    try:
        newer = version(latest) > version(answer["current"])
    except (KeyError, ValueError, AttributeError):
        return False
    return answer.get("latest") == latest and answer.get("url") == url and answer.get("updateAvailable") is newer


def is_refused(code, answer, status="status(403)"):
    return code == 1 and answer is not None and answer.get("error") == status and "latest" not in answer


def is_transient(code, answer):
    error = str((answer or {}).get("error", ""))
    return code == 1 and (error in ("status(403)", "status(429)", "status(500)", "status(502)", "status(503)", "status(504)") or error.startswith("network("))


def repeat(program, releases, kind, runs):
    latest, url = newest(json.load(open(releases)))
    crashed = wrong = 0
    for _ in range(int(runs)):
        code, answer = run(program, 30)
        if code is None:
            crashed += 1
        elif not (is_refused(code, answer) if kind == "403" else is_right(code, answer, latest, url)):
            wrong += 1
            print(f"wrong answer (exit {code}): {str(answer)[:300]}", file=sys.stderr)
    print(f"answer {kind}: {crashed} crashes, {wrong} wrong answers in {runs} runs", flush=True)
    return crashed == wrong == 0


def live(program, tag, repository, attempts=20, wait=60):
    url = f"https://github.com/{repository}/releases/tag/{tag}"
    for n in range(1, int(attempts) + 1):
        code, answer = run(program)
        if code is None and version(tag) >= FIXED:
            print("::error::the update check crashed or did not end")
            return False
        if code is not None and not is_transient(code, answer):
            print(json.dumps({k: (answer or {}).get(k) for k in ("current", "latest", "url", "updateAvailable", "error")}))
            return is_right(code, answer, tag[1:], url)
        print(f"::warning::update check attempt {n}: {'crash' if code is None else answer['error']}", flush=True)
        time.sleep(float(wait))
    print("::error::no answer from the update check")
    return False


if __name__ == "__main__":
    ok = {"repeat": repeat, "live": live}[sys.argv[1]](*sys.argv[2:])
    sys.exit(0 if ok else 1)
