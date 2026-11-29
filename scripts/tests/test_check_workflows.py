import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import check_workflows  # noqa: E402


class DuplicateKeys(unittest.TestCase):
    def test_repeated_job_is_found(self):
        text = "jobs:\n  cli:\n    runs-on: x\n  bottle:\n    runs-on: y\n  cli:\n    runs-on: z\n"
        self.assertEqual(len(check_workflows.duplicates(text)), 1)

    def test_same_key_in_different_jobs_and_block_scalars_are_fine(self):
        text = ("jobs:\n  a:\n    steps:\n      - name: one\n        run: |\n          jobs:\n          jobs:\n      - name: two\n        run: x\n"
                "  b:\n    steps:\n      - name: one\n        run: y\n")
        self.assertEqual(check_workflows.duplicates(text), [])

    def test_repeated_step_key_is_found(self):
        text = "jobs:\n  a:\n    steps:\n      - name: one\n        run: x\n        run: y\n"
        self.assertEqual(len(check_workflows.duplicates(text)), 1)

    def test_all_repository_workflows_are_clean(self):
        self.assertEqual(check_workflows.check(sorted((ROOT / ".github/workflows").glob("*.yml"))), [])


if __name__ == "__main__":
    unittest.main()
