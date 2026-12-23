import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import update_check_answers as checks  # noqa: E402

PAGE = "https://github.com/dwagwd/coderation/releases/tag/v"
GOOD = {"current": "0.11.1", "latest": "0.11.1", "url": PAGE + "0.11.1", "updateAvailable": False}
LIMITED = {"current": "0.11.1", "error": "status(403)"}


class UpdateCheckAnswersTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.releases = self.folder / "releases.json"
        self.releases.write_text(json.dumps([{"tag_name": f"v{v}", "html_url": PAGE + v, "draft": False, "prerelease": p}
                                             for v, p in (("0.9.22", False), ("0.11.1", False), ("0.12.0", True))]))

    def program(self, *steps):
        """A stand-in for quotapilot: one (exit code, answer) per run, the last one repeated; the code "abort" kills it."""
        path = self.folder / "quotapilot"
        path.write_text(f"""#!{sys.executable}
import json, os, pathlib
count = pathlib.Path({str(self.folder / 'count')!r}); n = int(count.read_text()) if count.exists() else 0; count.write_text(str(n + 1))
steps = json.loads({json.dumps(steps)!r}); code, answer = steps[min(n, len(steps) - 1)]
if code == "abort": os.abort()
print(json.dumps(answer), flush=True); raise SystemExit(code)
""")
        path.chmod(0o755)
        (self.folder / "count").unlink(missing_ok=True)
        return str(path)

    def quiet(self, call, *arguments):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return call(*arguments)

    def repeat(self, kind, *steps):
        return self.quiet(checks.repeat, self.program(*steps), self.releases, kind, 2)

    def live(self, tag, *steps):
        return self.quiet(checks.live, self.program(*steps), tag, "dwagwd/coderation", 3, 0)

    def test_right_answers_pass(self):
        self.assertTrue(self.repeat("200", (0, GOOD)))
        self.assertTrue(self.repeat("301", (0, GOOD)))
        self.assertTrue(self.repeat("403", (1, LIMITED)))
        self.assertTrue(self.repeat("200", (0, {**GOOD, "current": "0.11.0", "updateAvailable": True})))

    def test_wrong_answers_fail(self):
        for kind, code, answer in (("200", 0, {"latest": None, "url": None}), ("301", 1, {"latest": "0.0.1"}), ("403", 0, {"error": "status(403)"}),
                                   ("200", 1, GOOD), ("200", 0, {**GOOD, "url": PAGE + "0.9.22"}), ("200", 0, {**GOOD, "updateAvailable": True}),
                                   ("403", 1, {"error": "status(500)"}), ("200", 0, [])):
            self.assertFalse(self.repeat(kind, (code, answer)), (kind, code, answer))

    def test_one_crash_fails(self):
        self.assertFalse(self.repeat("200", ("abort", None), (0, GOOD)))

    def test_live_never_retries_a_crash_of_a_fixed_version(self):
        self.assertFalse(self.live("v0.11.1", ("abort", None), (0, GOOD)))

    def test_live_retries_a_refused_request_and_old_crashes(self):
        self.assertTrue(self.live("v0.11.1", (1, LIMITED), (1, {"error": "network(\"timeout\")"}), (0, GOOD)))
        old = {**GOOD, "current": "0.11.0", "latest": "0.11.0", "url": PAGE + "0.11.0"}
        self.assertTrue(self.live("v0.11.0", ("abort", None), (0, old)))

    def test_live_fails_on_a_wrong_answer_or_none(self):
        self.assertFalse(self.live("v0.11.1", (0, {**GOOD, "latest": None}), (0, GOOD)))
        self.assertFalse(self.live("v0.11.1", (1, {"error": "unreadable"}), (0, GOOD)))
        self.assertFalse(self.live("v0.11.1", (1, LIMITED)))


if __name__ == "__main__":
    unittest.main()
