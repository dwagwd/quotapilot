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



def cli_job():
    match = re.search(r"^  cli:\n(.*?)(?=^  \w[\w-]*:\n|\Z)", WORKFLOW, re.M | re.S)
    assert match, "release.yml has no cli job"
    return match.group(1)


class WindowsSigningTests(unittest.TestCase):
    """Signing is optional (off without the Certum secrets) and the secrets reach the signing tool only (docs/code-signing-policy.md)."""

    def test_the_secrets_are_used_only_in_the_cli_job(self):
        outside = WORKFLOW.replace(cli_job(), "")
        self.assertNotIn("CERTUM", outside)
        # No other workflow may read them either (the policy says only the release build does).
        for other in sorted((ROOT / ".github/workflows").glob("*.y*ml")):
            if other.name != "release.yml":
                self.assertNotIn("CERTUM", other.read_text(), f"{other.name} must not use the signing secrets")

    def test_the_step_secrets_depend_on_the_signing_flag(self):
        job = cli_job()
        self.assertIn("QP_CERTUM_EMAIL: ${{ env.QP_SIGN == '1' && secrets.CERTUM_EMAIL || '' }}", job)
        self.assertIn("QP_CERTUM_OTP: ${{ env.QP_SIGN == '1' && secrets.CERTUM_OTP_SEED || '' }}", job)

    def test_signing_is_off_without_both_secrets(self):
        job = cli_job()
        self.assertRegex(job, r"QP_SIGN: \$\{\{ \(matrix\.name == 'windows-x64' && secrets\.CERTUM_EMAIL != '' && secrets\.CERTUM_OTP_SEED != ''\) && '1' \|\| '0' \}\}")
        self.assertIn("if: runner.os == 'Windows' && env.QP_SIGN == '1'", job)

    def test_the_secrets_leave_the_environment_before_the_build(self):
        job = cli_job()
        removal = job.index("Remove-Item Env:QP_CERTUM_EMAIL, Env:QP_CERTUM_OTP")
        self.assertLess(removal, job.index("$swiftExe = (Get-Command swift.exe"))
        self.assertLess(removal, job.index("dotnet publish"))
        # The job-level environment carries only the on/off flag, never a secret value.
        job_env = job.split("    steps:", 1)[0]
        self.assertNotRegex(job_env, r"secrets\.\w+ *\|\||: \$\{\{ *secrets\.")

    def test_programs_are_signed_before_zipping_and_the_installer_is_verified(self):
        job = cli_job()
        self.assertLess(job.index("Invoke-QpSign $ownPrograms"), job.index("Compress-Archive -LiteralPath"))
        self.assertIn("'/Sqpsign=$q' + $ssign + '$q $f'", job, "Inno Setup placeholders must stay literal in PowerShell")
        self.assertIn("Confirm-Signed @((Resolve-Path -LiteralPath $setup).Path)", job)
        self.assertIn("verify /pa /tw", job)

    def test_the_signing_tool_is_pinned(self):
        match = re.search(r"cargo install ssign --version (\d+)\.(\d+)\.(\d+) --locked", cli_job())
        self.assertTrue(match, "ssign must be installed at a pinned version with its lock file")
        # ssign before 0.1.12 wrote timestamps Windows ignores and broke files whose size is not a multiple of 8.
        self.assertGreaterEqual(tuple(map(int, match.groups())), (0, 1, 12))

    def test_one_login_covers_every_signature(self):
        # A Certum one-time code works once; ssign's session cache lets ISCC's two signing calls reuse the first login.
        job = cli_job()
        self.assertIn("$env:XDG_RUNTIME_DIR = $ssignSession", job)
        self.assertLess(job.index("Remove-Item -LiteralPath $ssignSession"), job.index("Confirm-Signed @((Resolve-Path -LiteralPath $setup).Path)"))

    def test_the_installer_signs_only_when_asked(self):
        iss = (ROOT / "packaging/windows/quotapilot.iss").read_text()
        block = re.search(r"^#ifdef QPSign\n(.*?)^#endif", iss, re.M | re.S)
        self.assertTrue(block, "SignTool must sit inside #ifdef QPSign so unsigned builds (desktop.yml) still compile")
        self.assertIn("SignTool=qpsign", block.group(1))
        self.assertEqual(iss.count("SignTool="), 1)


if __name__ == "__main__":
    unittest.main()
