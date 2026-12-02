import pathlib
import re
import subprocess
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / ".github/workflows/release.yml").read_text()


def publish_job():
    match = re.search(r"^  publish:\n(.*?)(?=^  \w[\w-]*:\n|\Z)", WORKFLOW, re.M | re.S)
    assert match, "release.yml has no publish job"
    return match.group(1)


class PublishJobTests(unittest.TestCase):
    def test_publish_job_works_outside_the_checkout(self):
        # v0.9.17's first publish failed with "mkdir: assets: File exists": the job checks out the tag, and the repository has an assets/ folder.
        job = publish_job()
        tracked = {line.split("/")[0] for line in subprocess.run(["git", "-C", str(ROOT), "ls-files"], capture_output=True, text=True, check=True).stdout.splitlines()}
        self.assertIn("assets", tracked, "the collision this test guards against no longer exists; update the test")
        for command in re.findall(r"^\s*mkdir(?: -p)? (\S+)", job, re.M):
            self.assertTrue(command.strip('"').startswith("$RUNNER_TEMP"), f"publish job creates {command} inside the checkout")
        for name in tracked:
            self.assertNotRegex(job, rf"(?m)^\s*mkdir(?: -p)? \"?{re.escape(name)}\b", f"publish job would collide with the repository's {name}")
        self.assertNotRegex(job, r"--dir assets\b")


if __name__ == "__main__":
    unittest.main()
