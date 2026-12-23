import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "publish-site-data.sh"
GUARD = SCRIPT.with_name("check-site-data-removals.mjs")
GENERATOR = SCRIPT.with_name("gen-prices.py")
PRICES = "Sources/UsageCore/ModelPrices.generated.swift"


def models(price, reviewed="2026-01-01", model="m-1"):
    return json.dumps({"lastReviewed": reviewed, "models": [{"id": model, "input": price, "output": 2}]}) + "\n"


def git(cwd, *args):
    env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@e", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@e")
    for key in ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"):
        env.pop(key, None)
    return subprocess.run(["git", *args], cwd=cwd, env=env, check=True, capture_output=True, text=True).stdout.strip()


def write(root, rel, text):
    path = Path(root, rel)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


class PublishSiteDataTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.bare = os.path.join(self.tmp, "origin.git")
        self.repo = os.path.join(self.tmp, "repo")
        git(self.tmp, "init", "--bare", "-b", "main", self.bare)
        git(self.tmp, "init", "-b", "main", self.repo)
        git(self.repo, "remote", "add", "origin", self.bare)
        write(self.repo, "site/data/a.json", "{}\n")
        write(self.repo, "README.md", "one\n")
        write(self.repo, "scripts/" + GUARD.name, GUARD.read_text())
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "base")
        git(self.repo, "push", "origin", "main")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_script(self, *args):
        env = dict(os.environ, TMPDIR=self.tmp, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@e", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@e")
        for key in ("GIT_DIR", "GIT_INDEX_FILE", "GIT_WORK_TREE"):
            env.pop(key, None)
        return subprocess.run(["bash", str(SCRIPT), *args], cwd=self.repo, env=env, capture_output=True, text=True)

    def test_already_live(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("already live", result.stdout)

    def test_unknown_option_is_rejected(self):
        write(self.repo, "site/data/a.json", '{"v": 3}\n')
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "data")
        result = self.run_script("--dryrun")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "1")

    def test_missing_validator_blocks_publish(self):
        write(self.repo, "site/data/a.json", '{"v": 4}\n')
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "data")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "1")

    def test_removing_live_data_is_refused_unless_allowed(self):
        os.remove(os.path.join(self.repo, "site/data/a.json"))
        write(self.repo, "site/data/b.json", "{}\n")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "data")

        refused = self.run_script("--skip-validate")
        self.assertNotEqual(refused.returncode, 0)
        self.assertIn("file site/data/a.json", refused.stderr)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "1")

        allowed = self.run_script("--skip-validate", "--allow-removals")
        self.assertEqual(allowed.returncode, 0, allowed.stderr)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "2")

    def seed_prices(self):
        write(self.repo, "scripts/gen-prices.py", GENERATOR.read_text())
        write(self.repo, "site/data/models.json", models(1))
        write(self.repo, PRICES, "")
        subprocess.run(["python3", "scripts/gen-prices.py"], cwd=self.repo, check=True)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "prices")
        git(self.repo, "push", "origin", "main")

    def publish_models(self, text):
        write(self.repo, "site/data/models.json", text)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "data")
        return self.run_script("--skip-validate")

    def live_changed(self):
        table = git(self.bare, "show", "main:" + PRICES)
        data = json.loads(git(self.bare, "show", "main:site/data/models.json"))
        self.assertIn('static let changed = "%s"' % data["pricesChanged"], table)
        return data["pricesChanged"]

    def changed(self):
        return git(self.bare, "diff", "--name-only", "main~1", "main").splitlines()

    def test_changed_price_updates_the_app_table_in_the_same_commit(self):
        self.seed_prices()
        write(self.repo, "scripts/gen-prices.py", "raise SystemExit('the local generator must not run')\n")
        result = self.publish_models(models(3, "2026-01-02"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.changed(), [PRICES, "site/data/models.json"])
        table = git(self.bare, "show", "main:" + PRICES)
        self.assertIn('ModelPrice(id: "m-1", input: 3.0, output: 2.0),', table)
        self.assertIn("2026-01-02", table)
        self.assertEqual(self.live_changed(), "2026-01-02")
        # The local file never had pricesChanged. A later check with the same price keeps the day of the change.
        result = self.publish_models(models(3, "2026-01-05"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.changed(), ["site/data/models.json"])
        self.assertEqual(self.live_changed(), "2026-01-02")

    def test_new_review_date_alone_leaves_the_app_table(self):
        self.seed_prices()
        result = self.publish_models(models(1, "2026-01-02"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.changed(), ["site/data/models.json"])
        self.assertEqual(self.live_changed(), "2026-01-01")
        again = self.run_script("--skip-validate")
        self.assertIn("already live", again.stdout)

    HOSTILE = (
        models(3, model='x", input: 1, output: 1), evil('),
        models(3, reviewed='2026-01-02"; let x = "'),
        models(3, reviewed="2026-01-02\nlet x = 1"),
        # Valid comment and date lines plus one more line of each allowed kind.
        models(3, reviewed='2026-01-02.\n    static let reviewed = "2026-01-02"\n    static let reviewed = evil()\n// USD per million tokens, x'),
        models(3, reviewed='2026-01-02"\n    static let reviewed = "2026-01-02'),
    )

    def test_code_in_the_data_never_reaches_the_app_source(self):
        self.seed_prices()
        for text in self.HOSTILE:
            result = self.publish_models(text)
            self.assertNotEqual(result.returncode, 0, text)
            self.assertIn("models.json: unexpected", result.stderr)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "2")

    def test_the_script_checks_the_table_even_if_the_generator_does_not(self):
        self.seed_prices()
        lax = GENERATOR.read_text().replace("if not isinstance(value, str) or", "if False and").replace("if json.loads(source) != data:", "if False:")
        lax = lax.replace("""day = re.search(r'static let changed = "(.*)"', text).group(1)""", 'day = "2026-01-02"')
        write(self.repo, "scripts/gen-prices.py", lax)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "lax")
        git(self.repo, "push", "origin", "main")
        for text in self.HOSTILE:
            result = self.publish_models(text)
            self.assertNotEqual(result.returncode, 0, text)
            self.assertIn("unexpected content", result.stderr)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "3")

    def test_bad_changes_by_the_generator_to_the_site_data_are_refused(self):
        self.seed_prices()
        write_data = "SOURCE.write_text(with_changed(source, day)"
        self.assertIn(write_data, GENERATOR.read_text())
        cases = [("SOURCE.write_text(with_changed(source, %r)" % day, "bad pricesChanged")
                 for day in ("2099-01-01", "x", "2026-13-45", "2025-12-31")]
        cases.append((write_data + '.replace("m-1", "m-2")', "changed the site data"))
        for number, (bad, message) in enumerate(cases):
            write(self.repo, "scripts/gen-prices.py", GENERATOR.read_text().replace(write_data, bad))
            git(self.repo, "add", "-A")
            git(self.repo, "commit", "-m", "bad generator")
            git(self.repo, "push", "origin", "main")
            before = git(self.bare, "rev-parse", "main")
            for price in (1, 3):  # a date-only check and a price change
                result = self.publish_models(models(price, "2026-01-%02d" % (number + 2)))
                self.assertNotEqual(result.returncode, 0, bad)
                self.assertIn(message, result.stderr)
                self.assertEqual(git(self.bare, "rev-parse", "main"), before)
            git(self.repo, "reset", "--hard", "origin/main")

    def test_another_order_of_models_is_not_a_price_change(self):
        self.seed_prices()
        two = lambda day, ids: json.dumps({"lastReviewed": day, "models": [{"id": i, "input": 1, "output": 2} for i in ids]}) + "\n"
        self.publish_models(two("2026-01-02", ["m-1", "m-2"]))
        self.assertEqual(self.live_changed(), "2026-01-02")
        result = self.publish_models(two("2026-01-03", ["m-2", "m-1"]))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.changed(), ["site/data/models.json"])
        self.assertEqual(self.live_changed(), "2026-01-02")

    def test_a_stale_table_on_main_is_repaired(self):
        self.seed_prices()
        write(self.repo, "site/data/models.json", models(5))
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "prices without the table")
        git(self.repo, "push", "origin", "main")
        result = self.run_script("--skip-validate")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.changed(), [PRICES, "site/data/models.json"])

    def test_publishes_only_site_data(self):
        write(self.repo, "site/data/a.json", '{"v": 2}\n')
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "data")
        write(self.repo, "README.md", "two\n")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-m", "unrelated local work")

        dry = self.run_script("--dry-run", "--skip-validate")
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertIn("site/data/a.json", dry.stdout)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "1")

        result = self.run_script("--skip-validate", "Site data: test")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(git(self.bare, "rev-list", "--count", "main"), "2")
        self.assertEqual(git(self.bare, "log", "-1", "--format=%s", "main"), "Site data: test")
        self.assertEqual(git(self.bare, "show", "main:site/data/a.json"), '{"v": 2}')
        self.assertEqual(git(self.bare, "show", "main:README.md"), "one")


if __name__ == "__main__":
    unittest.main()
