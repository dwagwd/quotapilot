import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "gen-prices.py"
spec = importlib.util.spec_from_file_location("gen_prices", SCRIPT)
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)


class GeneratedPricesTest(unittest.TestCase):
    def test_generated_swift_matches_models_json(self):
        # The daily data job may bump lastReviewed without touching prices; only prices must match.
        import re
        strip = lambda text: re.sub(r"(Reviewed |reviewed = \")\d{4}-\d{2}-\d{2}", r"\1DATE", text)
        self.assertEqual(strip(gen.TARGET.read_text(encoding="utf-8")), strip(gen.render()),
                         "run python3 scripts/gen-prices.py and commit the result")

    def test_cache_prices_never_exceed_input(self):
        import json
        for m in json.loads(gen.SOURCE.read_text(encoding="utf-8"))["models"]:
            if m.get("cacheRead") is not None:
                self.assertLessEqual(m["cacheRead"], m["input"], m["id"])


class ChangedDateTest(unittest.TestCase):
    """Runs a copy of the generator on its own small data set."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.script = root / "scripts" / "gen-prices.py"
        self.source = root / "site" / "data" / "models.json"
        self.table = root / "Sources" / "UsageCore" / "ModelPrices.generated.swift"
        for path in (self.script, self.source, self.table):
            path.parent.mkdir(parents=True)
        self.script.write_text(SCRIPT.read_text(encoding="utf-8"), encoding="utf-8")
        self.write("2026-01-01", {"a": 1, "b": 2})
        self.assertEqual(self.run_script(), 0)

    def write(self, day, prices, **extra):
        rows = [{"id": k, "input": v, "output": 9} for k, v in prices.items()]
        self.source.write_text(json.dumps(dict({"lastReviewed": day, "models": rows}, **extra)), encoding="utf-8")

    def run_script(self, *args):
        return subprocess.run([sys.executable, str(self.script), *args], capture_output=True).returncode

    def changed(self):
        day = json.loads(self.source.read_text(encoding="utf-8"))["pricesChanged"]
        self.assertIn('static let changed = "%s"' % day, self.table.read_text(encoding="utf-8"))
        return day

    def test_the_date_moves_only_with_a_price(self):
        self.assertEqual(self.changed(), "2026-01-01")
        for day, prices, expected in (("2026-01-02", {"a": 1, "b": 2}, "2026-01-01"),
                                      ("2026-01-03", {"b": 2, "a": 1}, "2026-01-01"),
                                      ("2026-01-04", {"a": 1, "b": 3}, "2026-01-04"),
                                      ("2026-01-05", {"a": 1}, "2026-01-05")):
            self.write(day, prices)
            self.assertEqual(self.run_script(), 0)
            self.assertEqual(self.changed(), expected)
            self.assertEqual(self.run_script("--check"), 0)

    def test_check_finds_a_stale_table_and_a_wrong_date(self):
        self.assertEqual(self.run_script("--check"), 0)
        self.write("2026-01-01", {"a": 5, "b": 2}, pricesChanged="2026-01-01")
        self.assertEqual(self.run_script("--check"), 1)
        self.write("2026-01-01", {"a": 1, "b": 2}, pricesChanged="2025-01-01")
        self.assertEqual(self.run_script("--check"), 1)
        self.write("2026-01-01", {"a": 1, "b": 2})
        self.assertEqual(self.run_script("--check"), 1)
