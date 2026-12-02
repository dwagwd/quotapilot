import hashlib
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_tools  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]


def make_release(directory, version, skip=(), sidecars=True, tamper=None):
    directory = Path(directory)
    for name in release_tools.required_assets(version):
        if name in skip:
            continue
        (directory / name).write_bytes(name.encode() * 10)
        if sidecars and name != f"QuotaPilot-{version}-source.zip":
            digest = hashlib.sha256((directory / name).read_bytes()).hexdigest()
            (directory / (name + ".sha256")).write_text(f"{digest}  {name}\n")
    if tamper:
        (directory / tamper).write_bytes(b"changed after its checksum was made")


class VersionTests(unittest.TestCase):
    def test_release_and_candidate_versions(self):
        self.assertEqual(release_tools.parse("0.9.16"), ("0.9.16", None))
        self.assertEqual(release_tools.parse("0.9.16-rc.1"), ("0.9.16", "rc.1"))
        self.assertFalse(release_tools.is_prerelease("0.9.16"))
        self.assertTrue(release_tools.is_prerelease("0.9.16-rc.2"))
        self.assertEqual(release_tools.numeric("0.9.16-rc.1"), "0.9.16")
        for bad in ["0.9", "v0.9.16", "0.9.16-beta", "0.9.16-rc", "0.9.16-rc.1+x", "1.2.3.4", ""]:
            with self.assertRaises(ValueError, msg=bad):
                release_tools.parse(bad)
        with self.assertRaises(ValueError):
            release_tools.numeric("0.9.70000")

    def test_workflow_publishes_candidates_as_prereleases_and_skips_the_bottle(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        self.assertIn("release_tools.py prerelease", workflow)
        self.assertIn("--prerelease", workflow)
        self.assertIn("needs.release.outputs.prerelease != 'true'", workflow, "a candidate has no Homebrew bottle")

    def test_homebrew_scripts_still_refuse_candidates(self):
        for name in ["add-bottle.sh", "pin-formula.sh"]:
            text = (ROOT / "scripts" / name).read_text()
            self.assertIn("^v[0-9]+\\.[0-9]+\\.[0-9]+$", text, name)


class SumsTests(unittest.TestCase):
    def test_sums_cover_every_file_including_the_installer(self):
        with tempfile.TemporaryDirectory() as tmp:
            make_release(tmp, "0.9.16")
            text = release_tools.build_sums(tmp, "0.9.16")
            names = [line.split("  ", 1)[1] for line in text.splitlines()]
            self.assertEqual(names, sorted(release_tools.required_assets("0.9.16")))
            self.assertIn("QuotaPilot-Setup-x64.exe", names)
            self.assertNotIn("SHA256SUMS.txt", names)
            self.assertTrue(all(not name.endswith(".sha256") for name in names))

    def test_missing_installer_blocks_the_list(self):
        with tempfile.TemporaryDirectory() as tmp:
            make_release(tmp, "0.9.16", skip=("QuotaPilot-Setup-x64.exe",))
            with self.assertRaisesRegex(ValueError, "QuotaPilot-Setup-x64.exe"):
                release_tools.build_sums(tmp, "0.9.16")

    def test_a_file_that_disagrees_with_its_checksum_blocks_the_list(self):
        with tempfile.TemporaryDirectory() as tmp:
            make_release(tmp, "0.9.16", tamper="QuotaPilot-Setup-x64.exe")
            with self.assertRaisesRegex(ValueError, "does not match"):
                release_tools.build_sums(tmp, "0.9.16")

    def test_a_stale_list_is_replaced_not_trusted(self):
        with tempfile.TemporaryDirectory() as tmp:
            make_release(tmp, "0.9.16")
            (Path(tmp) / "SHA256SUMS.txt").write_text("0" * 64 + "  QuotaPilot-0.9.16-source.zip\n")
            self.assertEqual(release_tools.main(["x", "sums", tmp, "0.9.16"]), 0)
            self.assertNotIn("0" * 64, (Path(tmp) / "SHA256SUMS.txt").read_text())

    def test_a_published_release_is_never_overwritten_by_a_rerun(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        draft = workflow[workflow.index("# A retry by workflow_dispatch"):workflow.index("flags=(--draft)")]
        self.assertIn("isDraft", draft)
        self.assertIn("exit 1", draft, "a published tag stops the run before any upload")
        self.assertEqual(draft.count("--clobber"), 1, "only the draft branch uploads over files")
        self.assertLess(draft.index("--clobber"), draft.index("exit 1"))
        # The jobs that follow run only when the first one succeeded, so they never reach a published release either.
        self.assertIn("needs: release", workflow)

    def test_runs_for_one_tag_never_overlap(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        head = workflow[:workflow.index("\njobs:")]
        self.assertIn("concurrency:", head)
        self.assertIn("group: release-${{ inputs.tag || github.ref_name }}", head)
        self.assertIn("cancel-in-progress: false", head)

    def test_the_release_stays_a_draft_until_the_last_job(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        create = workflow[workflow.index("flags=(--draft)"):workflow.index("  bottle:")]
        self.assertIn("--draft", create)
        self.assertEqual(workflow.count("--draft=false"), 1, "only the final job publishes")
        publish = workflow[workflow.index("  publish:"):]
        self.assertIn("needs: [release, bottle, cli]", publish)
        self.assertIn("release_tools.py sums", publish)
        self.assertLess(publish.index("release_tools.py sums"), publish.index("--draft=false"), "the list is written and checked first")
        earlier = [line for line in workflow[:workflow.index("  publish:")].splitlines() if "SHA256SUMS" in line and not line.strip().startswith("#")]
        self.assertEqual(earlier, [], "no earlier job writes or replaces the public list")



if __name__ == "__main__":
    unittest.main()
