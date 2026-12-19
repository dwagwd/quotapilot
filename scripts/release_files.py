"""Allowlisted, credential-free source export shared by release checks and packaging."""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
DIRECTORIES = ("Sources", "Tests", "scripts", "skills", ".github", ".codex-plugin", "docs", "assets", "packaging",
               # Website, collector and Homebrew formula, so the archive can reproduce what the workflows deploy.
               "site", "collector", "Formula",
               # Windows and Linux tray app (C#, Avalonia); build output stays out.
               "desktop")
# Local tool state (Wrangler cache with account details, editor/agent folders) and build output never ship.
SKIPPED_PARTS = {"node_modules", "_site", "__pycache__", "bin", "obj", "TestResults"}
# Pages that site/scripts/build-pages.mjs regenerates (ignored in site/.gitignore).
GENERATED = ("site/plans/", "site/effort/", "site/resets/", "site/models/", "site/zh/", "site/zh-hans/", "site/ja/", "site/ko/", "site/es/", "site/fr/", "site/de/", "site/sitemap.xml", "site/robots.txt")
FILES = ("Package.swift", "VERSION", "LICENSE", "README.md", "README.zh-TW.md", "README.zh-CN.md", "README.ja.md", "README.ko.md", "README.es.md", "README.fr.md", "README.de.md", "install.sh", "install.ps1", "CONTRIBUTING.md", "SECURITY.md", "PRIVACY.md", "CHANGELOG.md", ".gitignore")
# Local review prompts and similar scratch files never ship, tracked or not.
FORBIDDEN_SUFFIXES = (".prompt.txt",)


def tracked_files():
    """The paths git tracks (relative to the repository), or None when this is not a git checkout (a source archive or a test copy)."""
    import subprocess
    try:
        out = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z"], capture_output=True, check=True, timeout=60).stdout
    except (OSError, subprocess.SubprocessError):
        # In a git checkout a failed listing must stop the export: falling back to the filesystem would ship untracked files.
        if (ROOT / ".git").exists():
            raise RuntimeError("git ls-files failed in a git checkout; refusing to export from the filesystem")
        return None
    return {Path(name) for name in out.decode("utf-8", "surrogateescape").split("\0") if name}


def public_files():
    """The files of the public source export: the allowlisted ones that git tracks (untracked review notes, prompts and scratch files never
    ship). Outside a git checkout every allowlisted file counts."""
    tracked = tracked_files()

    def shipped(p):
        return tracked is None or p.relative_to(ROOT) in tracked

    files = [ROOT / name for name in FILES if (ROOT / name).is_file() and shipped(ROOT / name)]
    for name in DIRECTORIES:
        base = ROOT / name
        if base.is_dir():
            for p in base.rglob("*"):
                inner = p.relative_to(base).parts
                if not p.is_file() or p.is_symlink() or p.suffix in {".pyc", ".log", ".jsonl"} or p.name.endswith(FORBIDDEN_SUFFIXES):
                    continue
                if SKIPPED_PARTS.intersection(inner) or any(part.startswith(".") for part in inner[:-1]) \
                        or p.relative_to(ROOT).as_posix().startswith(GENERATED) or not shipped(p):
                    continue
                files.append(p)
    return sorted(files)


def forbidden_files():
    """Tracked files that must never be public (review prompts)."""
    tracked = tracked_files()
    return sorted(str(p) for p in (tracked or ()) if p.name.endswith(FORBIDDEN_SUFFIXES))
