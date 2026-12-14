import re
import subprocess
import sys
import tempfile
import unittest
import unittest.mock as mock
from datetime import date, timedelta
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import privacy_patterns  # noqa: E402
import rate_age  # noqa: E402
import release_files  # noqa: E402

SCRIPTS = Path(__file__).resolve().parents[1]


class RateAgeTests(unittest.TestCase):
    today = date(2026, 12, 14)

    def age(self, days):
        return rate_age.check((self.today - timedelta(days=days)).isoformat(), self.today)

    def test_sixty_days_is_fine_and_sixty_one_warns(self):
        self.assertEqual(self.age(59), (None, None))
        self.assertEqual(self.age(60), (None, None))
        problem, warning = self.age(61)
        self.assertIsNone(problem)
        self.assertIn("61 days", warning)

    def test_an_invalid_or_future_date_fails(self):
        for bad in ("", "2026-13-40", "yesterday", None):
            self.assertIsNotNone(rate_age.check(bad, self.today)[0], bad)
        self.assertIn("future", rate_age.check("2026-12-15", self.today)[0])
        self.assertEqual(rate_age.check("2026-12-14", self.today), (None, None))

    def test_the_date_is_read_from_the_swift_source(self):
        source = (SCRIPTS.parent / "Sources/UsageCore/BudgetRates.swift").read_text()
        self.assertRegex(rate_age.read_date(source), r"^\d{4}-\d{2}-\d{2}$")
        self.assertIsNone(rate_age.read_date("nothing here"))


class ExportTests(unittest.TestCase):
    def test_untracked_files_and_prompts_never_ship(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "docs").mkdir()
            (root / "docs" / "a.md").write_text("tracked")
            (root / "docs" / "review.md").write_text("untracked")
            (root / "docs" / "x.prompt.txt").write_text("prompt")
            for command in (["git", "init", "-q"], ["git", "add", "docs/a.md", "docs/x.prompt.txt"]):
                subprocess.run(command, cwd=root, check=True, capture_output=True)
            old = release_files.ROOT
            release_files.ROOT = root
            try:
                names = [p.relative_to(root).as_posix() for p in release_files.public_files()]
                self.assertEqual(names, ["docs/a.md"])
                self.assertEqual(release_files.forbidden_files(), ["docs/x.prompt.txt"])
            finally:
                release_files.ROOT = old

    def test_a_directory_that_is_not_a_checkout_exports_every_allowlisted_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "docs").mkdir()
            (root / "docs" / "a.md").write_text("x")
            old = release_files.ROOT
            release_files.ROOT = root
            try:
                self.assertEqual([p.name for p in release_files.public_files()], ["a.md"])
            finally:
                release_files.ROOT = old


class PatternTests(unittest.TestCase):
    """Only generic patterns and fictitious fixtures live here. Real owner, login, machine and disk literals are in the untracked private
    pattern file (QUOTAPILOT_PRIVATE_PATTERNS), which the release checker reads; these tests use a temporary one with invented names."""

    def hits(self, text, private=()):
        return bool(privacy_patterns.hits(text, privacy_patterns.compile_all(private)))

    # Sample text is assembled from pieces so that no tracked line matches a pattern by itself.
    mac = "/" + "Users" + "/"
    linux = "/" + "home" + "/"
    vol = "/" + "Volumes" + "/"

    def test_personal_paths_and_hosts_are_found(self):
        for bad in (self.mac + "alice/Library/x", self.linux + "bob/project/", "C:\\" + "Users" + "\\Alice\\AppData\\x", self.vol + "Backup Disk/files",
                    "host Mac-box" + ".local was", "lab-pc" + ".lan ", self.vol + "Work/coding/app"):
            self.assertTrue(self.hits(bad), bad)

    def test_private_patterns_come_from_a_file_outside_the_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "patterns.txt"
            path.write_text("# comment\n\n\\bZebulon\\b\n(?i:\\bplum ?disk\\b)\n")
            private = privacy_patterns.load_private(path)
            self.assertEqual(len(private), 2)
            for bad in ("on Zebulon's machine", "the Plum disk", "the plumdisk"):
                self.assertTrue(self.hits(bad, private), bad)
                self.assertFalse(self.hits(bad), "not a generic pattern: " + bad)
            self.assertFalse(self.hits("nothing special", private))
            self.assertEqual(privacy_patterns.load_private(Path(folder) / "missing.txt"), [])
            with mock.patch.dict("os.environ", {"QUOTAPILOT_PRIVATE_PATTERNS": str(path)}):
                self.assertEqual(privacy_patterns.private_path(), path)

    def test_no_file_is_exempt_from_the_scan_and_binary_files_are_skipped(self):
        compiled = privacy_patterns.compile_all([r"\bZebulon\b"])
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "scripts").mkdir()
            (root / "scripts" / "check-release.py").write_text("Zebulon")
            (root / "scripts" / "other.py").write_text("fine")
            (root / "art.png").write_bytes(b"\x89PNG Zebulon")
            found = privacy_patterns.scan_files(root, [Path("scripts/check-release.py"), Path("scripts/other.py"), Path("art.png")], compiled)
            self.assertEqual(found, ["scripts/check-release.py"], "a script named like the checker is scanned like any other")

    def test_the_tracked_scripts_hold_no_private_literal_of_their_own(self):
        # The checker, this test and the pattern module are scanned by the real run with the real private file; here the generic patterns
        # must at least find nothing in them.
        compiled = privacy_patterns.compile_all([])
        scripts = [Path("scripts") / "check-release.py", Path("scripts") / "privacy_patterns.py", Path("scripts") / "tests" / "test_release_hygiene.py"]
        self.assertEqual(privacy_patterns.scan_files(SCRIPTS.parent, scripts, compiled), [])

    def test_commit_scan_reports_added_lines_only_and_never_the_value(self):
        compiled = privacy_patterns.compile_all([r"\bZebulon\b"])
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            def git(*args):
                subprocess.run(["git", "-C", str(root), "-c", "user.name=t", "-c", "user.email=t@example.com", *args], check=True, capture_output=True)
            git("init", "-q")
            (root / "a.txt").write_text("hello\nZebulon was here\n")
            git("add", "a.txt"); git("commit", "-q", "-m", "one")
            (root / "a.txt").write_text("hello\n")
            (root / "b.txt").write_text("clean\n")
            git("add", "-A"); git("commit", "-q", "-m", "two")
            found = privacy_patterns.scan_commits(root, "HEAD~1..HEAD", compiled)
            self.assertEqual(found, [], "the second commit removes the literal; removed lines are not added lines")
            found = privacy_patterns.scan_commits(root, "HEAD~1", compiled)
            self.assertEqual([(name, count) for _, name, count in found], [("a.txt", 1)])

    def test_a_failed_git_listing_in_a_checkout_does_not_fall_back_to_the_filesystem(self):
        import release_files, tempfile, unittest.mock as mock, pathlib
        with mock.patch("subprocess.run", side_effect=OSError("no git")):
            if (release_files.ROOT / ".git").exists():
                with self.assertRaises(RuntimeError):
                    release_files.tracked_files()
            with tempfile.TemporaryDirectory() as folder, mock.patch.object(release_files, "ROOT", pathlib.Path(folder)):
                self.assertIsNone(release_files.tracked_files(), "a source archive has no .git")

    def test_placeholders_and_code_are_not(self):
        for fine in ("/Users/dan/x", "~/.local/state/quotapilot", "settings.local.json", "/home/linuxbrew/.linuxbrew/", "quotapilot.local.signals",
                     "/Volumes/External/coding", "C:\\Users\\me\\AppData\\"):
            self.assertFalse(self.hits(fine), fine)


if __name__ == "__main__":
    unittest.main()
