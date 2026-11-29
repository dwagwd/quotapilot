"""Duplicate-key check for GitHub workflow files, using only the standard library.

PyYAML (and GitHub) silently accept a repeated key such as two `cli:` jobs and keep the last one, which hides a bad merge.
This reads each file by indentation, skips block scalars (`run: |`), and reports a key repeated under the same parent.
"""
import re
import sys
from pathlib import Path

KEY = re.compile(r"^(\s*)(?:- )?([A-Za-z0-9_.\"'-][^:#]*?):(?:\s|$)")


def duplicates(text):
    problems = []
    stack = []  # (indent, set of keys seen at that indent)
    block_indent = None
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        if block_indent is not None:
            if indent > block_indent:
                continue
            block_indent = None
        m = KEY.match(line)
        if not m:
            continue
        # A list item "- key:" starts a new mapping one level deeper than the dash.
        dash = line.lstrip().startswith("- ")
        key_indent = indent + (2 if dash else 0)
        while stack and stack[-1][0] > key_indent:
            stack.pop()
        if dash:
            while stack and stack[-1][0] >= key_indent:
                stack.pop()
        if not stack or stack[-1][0] < key_indent:
            stack.append((key_indent, set()))
        name = m.group(2).strip().strip("\"'")
        if name in stack[-1][1]:
            problems.append(f"line {number}: duplicate key '{name}'")
        stack[-1][1].add(name)
        rest = line.split(":", 1)[1].strip()
        if rest[:1] in ("|", ">"):
            block_indent = indent
    return problems


def check(paths):
    failed = []
    for path in paths:
        for problem in duplicates(Path(path).read_text(encoding="utf-8")):
            failed.append(f"{path}: {problem}")
    return failed


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    errors = check(sorted((root / ".github/workflows").glob("*.yml")) + sorted((root / ".github").glob("*.yml")))
    for e in errors:
        print(e)
    sys.exit(1 if errors else 0)
