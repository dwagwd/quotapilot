"""install.sh against a local fake release directory (QUOTAPILOT_INSTALL_TEST_BASE, a test-only override).

Proves: a good release installs the CLI, a wrong checksum is refused and nothing is installed, a missing checksum entry is refused,
an unsafe archive is refused, the macOS path only prints the brew command without Homebrew, and --uninstall removes the binary.
Also a syntax check of install.sh (and a shellcheck run when shellcheck is installed) and static checks of install.ps1."""
import hashlib
import io
import json
import os
import re
import shutil
import signal
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "install.sh"
TAG = "v9.9.9"
FAKE_CLI = "#!/bin/sh\necho \"quotapilot fake 9.9.9 $*\"\n"


def make_archive(path, members):
    with tarfile.open(path, "w:gz") as tar:
        for name, data in members.items():
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mode = 0o755
            tar.addfile(info, io.BytesIO(data))


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


class InstallShTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="qp-install-test-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.release = self.tmp / "release"
        self.assets = self.release / "download" / TAG
        self.assets.mkdir(parents=True)
        (self.release / "latest.json").write_text(json.dumps({"tag_name": TAG, "name": TAG}))
        self.bin = self.tmp / "bin"
        self.home = self.tmp / "home"
        self.home.mkdir()

    def archive(self, arch="x64", members=None):
        name = f"quotapilot-linux-{arch}.tar.gz"
        make_archive(self.assets / name, members or {"quotapilot": FAKE_CLI.encode(), "LICENSE": b"MIT"})
        return name

    def sums(self, entries):
        (self.assets / "SHA256SUMS.txt").write_text("".join(f"{digest}  {name}\n" for name, digest in entries))

    def run_script(self, *args, os_name="Linux", arch="x86_64", extra_env=None, path=None):
        env = {
            "HOME": str(self.home), "TMPDIR": str(self.tmp), "PATH": path or os.environ["PATH"],
            "QUOTAPILOT_INSTALL_TEST_BASE": str(self.release), "QUOTAPILOT_INSTALL_TEST_OS": os_name,
            "QUOTAPILOT_INSTALL_TEST_ARCH": arch, "QUOTAPILOT_INSTALL_DIR": str(self.bin), "QUOTAPILOT_INSTALL_NO_TTY": "1",
        }
        env.update(extra_env or {})
        # A job started in the background (`cmd &` from a non-interactive shell, as a CI wrapper or check.sh run in the background does) starts
        # with SIGINT ignored, and an ignored signal stays ignored in the script, so the Ctrl-C test never saw its signal. The script gets the
        # default action back, as it has when a person runs it.
        return subprocess.run(["sh", str(SCRIPT), *args], env=env, capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL,
                              preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))

    def test_good_release_installs_the_cli(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name)), ("QuotaPilot-Setup-x64.exe", "0" * 64)])
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertIn("Checksum verified", result.stdout)
        installed = self.bin / "quotapilot"
        self.assertTrue(os.access(installed, os.X_OK))
        self.assertEqual(installed.read_text(), FAKE_CLI)
        self.assertEqual(list(self.tmp.glob("quotapilot-install.*")), [], "the temporary download folder is removed")

    def test_arm64_picks_the_arm_archive(self):
        x64 = self.archive("x64", {"quotapilot": b"#!/bin/sh\necho x64\n"})
        arm = self.archive("arm64", {"quotapilot": b"#!/bin/sh\necho arm64\n"})
        self.sums([(x64, sha(self.assets / x64)), (arm, sha(self.assets / arm))])
        result = self.run_script(arch="aarch64")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("arm64", (self.bin / "quotapilot").read_text())

    def test_wrong_checksum_is_refused_and_nothing_is_installed(self):
        name = self.archive()
        self.sums([(name, "f" * 64)])
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("checksum mismatch", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())
        self.assertFalse(self.bin.exists() and any(self.bin.iterdir()), "no file of any name was written")

    def test_a_tampered_archive_is_refused(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        make_archive(self.assets / name, {"quotapilot": b"#!/bin/sh\necho evil\n"})  # changed after the list was written
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("checksum mismatch", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_an_asset_missing_from_the_checksum_list_is_refused(self):
        name = self.archive()
        self.sums([("something-else.zip", sha(self.assets / name))])
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not listed", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_a_missing_checksum_file_is_refused(self):
        self.archive()
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_an_unsafe_archive_is_refused_even_with_a_matching_checksum(self):
        name = self.archive(members={"quotapilot": FAKE_CLI.encode(), "../escape": b"x"})
        self.sums([(name, sha(self.assets / name))])
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsafe path", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())
        self.assertFalse((self.tmp / "escape").exists())

    def link_archive(self, kind):
        name = "quotapilot-linux-x64.tar.gz"
        with tarfile.open(self.assets / name, "w:gz") as tar:
            data = FAKE_CLI.encode()
            info = tarfile.TarInfo("real")
            info.size = len(data)
            info.mode = 0o755
            tar.addfile(info, io.BytesIO(data))
            link = tarfile.TarInfo("quotapilot")
            link.type = kind
            link.linkname = "/etc/hostname" if kind == tarfile.SYMTYPE else "real"
            link.mode = 0o755
            tar.addfile(link)
        return name

    def test_a_symlink_entry_is_refused(self):
        name = self.link_archive(tarfile.SYMTYPE)
        self.sums([(name, sha(self.assets / name))])
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not a plain file", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_a_hardlink_entry_is_refused(self):
        name = self.link_archive(tarfile.LNKTYPE)
        self.sums([(name, sha(self.assets / name))])
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("not a plain file", result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_the_latest_redirect_is_used_when_the_api_fails(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        (self.release / "latest.json").unlink()
        (self.release / "latest-redirect.txt").write_text(
            f"HTTP/2 302\r\nlocation: https://github.com/dwagwd/quotapilot/releases/tag/{TAG}\r\n\r\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
        self.assertEqual((self.bin / "quotapilot").read_text(), FAKE_CLI)

    def test_the_redirect_tag_is_validated_like_the_api_tag(self):
        (self.release / "latest.json").unlink()
        (self.release / "latest-redirect.txt").write_text("location: https://github.com/dwagwd/quotapilot/releases/tag/v1.0.0-evil\n")
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected release tag", result.stderr)

    def redirects(self, *locations):
        """The API fails and releases/latest answers with these Location headers, one per request."""
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        (self.release / "latest.json").unlink(missing_ok=True)
        for number, location in enumerate(locations, 1):
            suffix = "" if number == 1 else f"-{number}"
            (self.release / f"latest-redirect{suffix}.txt").write_text(f"HTTP/2 302\r\nlocation: {location}\r\n\r\n")
        return self.run_script()

    def test_the_redirect_is_followed_after_the_repository_was_renamed(self):
        # Seen on a renamed GitHub repository: 301 to the new name's releases/latest, then 302 to the tag.
        for locations in ([f"https://github.com/dwagwd/coderation/releases/tag/{TAG}"],
                          ["https://github.com/dwagwd/coderation/releases/latest", f"https://github.com/dwagwd/coderation/releases/tag/{TAG}"]):
            with self.subTest(hops=len(locations)):
                result = self.redirects(*locations)
                self.assertEqual(result.returncode, 0, result.stderr + result.stdout)
                self.assertEqual((self.bin / "quotapilot").read_text(), FAKE_CLI)
                (self.bin / "quotapilot").unlink()

    def test_redirects_anywhere_else_are_refused(self):
        latest = "https://github.com/dwagwd/coderation/releases/latest"
        for locations in ([f"https://github.com/someone/coderation/releases/tag/{TAG}"],
                          [f"http://github.com/dwagwd/coderation/releases/tag/{TAG}"],
                          [f"https://github.com.example.com/dwagwd/coderation/releases/tag/{TAG}"],
                          [f"https://example.com/https://github.com/dwagwd/coderation/releases/tag/{TAG}"],
                          [latest, f"https://github.com/someone/coderation/releases/tag/{TAG}"],
                          [latest, f"https://github.com/dwagwd/coderation/releases/tag/{TAG}/more"],
                          [f"https://github.com/dwagwd/quotapilot/releases/tag/x/releases/tag/{TAG}"],
                          [latest, f"https://github.com/dwagwd/coderation/releases/tag/x/releases/tag/{TAG}"],
                          ["https://github.com/dwagwd/coderation/releases"],
                          [latest] * 5):
            with self.subTest(locations=locations):
                result = self.redirects(*locations)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse((self.bin / "quotapilot").exists())
            for file in self.release.glob("latest-redirect*.txt"):
                file.unlink()

    def fake_chmod(self, body):
        fakes = self.tmp / "fakes"
        fakes.mkdir()
        tool = fakes / "chmod"
        tool.write_text("#!/bin/sh\n" + body)
        tool.chmod(0o755)
        return str(fakes) + os.pathsep + os.environ["PATH"]

    def test_a_failed_copy_step_leaves_no_new_file_behind(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        result = self.run_script(path=self.fake_chmod("exit 1\n"))
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((self.bin / "quotapilot.new").exists())
        self.assertFalse((self.bin / "quotapilot").exists())

    def test_ctrl_c_cleans_up_and_stops_the_script(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        result = self.run_script(path=self.fake_chmod("kill -INT $PPID\nsleep 1\nexit 0\n"))
        self.assertEqual(result.returncode, 130, result.stderr + result.stdout)
        self.assertNotIn("Installed", result.stdout)
        self.assertFalse((self.bin / "quotapilot.new").exists())
        self.assertFalse((self.bin / "quotapilot").exists())
        self.assertEqual(list(self.tmp.glob("quotapilot-install.*")), [])

    def test_an_odd_release_tag_is_refused(self):
        (self.release / "latest.json").write_text(json.dumps({"tag_name": "v1.0.0/../../evil"}))
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected release tag", result.stderr)

    def test_unknown_option_and_unsupported_cpu(self):
        self.assertNotEqual(self.run_script("--frobnicate").returncode, 0)
        result = self.run_script(arch="riscv64")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no prebuilt", result.stderr)

    def test_uninstall_removes_the_binary(self):
        name = self.archive()
        self.sums([(name, sha(self.assets / name))])
        self.assertEqual(self.run_script().returncode, 0)
        result = self.run_script("--uninstall")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.bin / "quotapilot").exists())
        self.assertEqual(self.run_script("--uninstall").returncode, 0, "a second uninstall is not an error")

    def test_macos_without_homebrew_prints_the_command_and_stops(self):
        empty = self.tmp / "emptybin"
        empty.mkdir()
        for tool in ("sh", "uname", "mktemp", "rm", "awk", "sed", "head", "cat", "printf"):
            found = shutil.which(tool)
            if found:
                (empty / tool).symlink_to(found)
        result = self.run_script(os_name="Darwin", path=str(empty))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("brew tap dwagwd/quotapilot https://github.com/dwagwd/quotapilot && brew install dwagwd/quotapilot/quotapilot", result.stdout)
        self.assertIn("https://brew.sh", result.stdout)
        self.assertFalse(self.bin.exists())

    def test_macos_with_homebrew_runs_the_documented_commands(self):
        fake = self.tmp / "fakebin"
        fake.mkdir()
        log = self.tmp / "brew.log"
        brew = fake / "brew"
        for tapped, expected in (("homebrew/core", ["tap", "tap dwagwd/quotapilot https://github.com/dwagwd/quotapilot", "install dwagwd/quotapilot/quotapilot"]),
                                 ("dwagwd/quotapilot", ["tap", "install dwagwd/quotapilot/quotapilot"])):   # an existing tap keeps its address
            log.unlink(missing_ok=True)
            brew.write_text(f"#!/bin/sh\necho \"$@\" >> '{log}'\n[ \"$*\" != tap ] || echo {tapped}\n")
            brew.chmod(0o755)
            result = self.run_script(os_name="Darwin", path=f"{fake}:{os.environ['PATH']}")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(log.read_text().splitlines(), expected)


class ScriptHygieneTests(unittest.TestCase):
    def test_install_sh_parses_in_posix_sh(self):
        self.assertEqual(subprocess.run(["sh", "-n", str(SCRIPT)], capture_output=True, text=True).returncode, 0)
        dash = shutil.which("dash")
        if dash:
            self.assertEqual(subprocess.run([dash, "-n", str(SCRIPT)], capture_output=True, text=True).returncode, 0)

    @unittest.skipUnless(shutil.which("shellcheck"), "shellcheck is not installed")
    def test_shellcheck(self):
        result = subprocess.run(["shellcheck", "-s", "sh", str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)

    def test_downloads_only_come_from_the_release_downloads_of_this_repository(self):
        text = SCRIPT.read_text()
        self.assertIn('https://github.com/$REPO/releases/download', text)
        self.assertIn('https://api.github.com/repos/$REPO/releases/latest', text)
        self.assertIn('https://github.com/$REPO/releases/latest', text)
        self.assertIn('REPO="dwagwd/quotapilot"', text)
        code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))
        hosts = set(re.findall(r"https?://([^/\s\"',$]+)", code))
        self.assertEqual(hosts - {"api.github.com", "github.com", "brew.sh", "raw.githubusercontent.com"}, set(), "only GitHub hosts appear (raw is just a printed hint)")
        self.assertNotIn("http://", code)

    def test_install_ps1_checks_the_checksum_before_running_the_installer(self):
        text = (ROOT / "install.ps1").read_text()
        self.assertLess(text.index("ComputeHash"), text.index("Start-Process -FilePath $setup"))
        self.assertIn("checksum mismatch", text)
        self.assertIn("SHA256SUMS.txt", text)
        self.assertIn("QuotaPilot-Setup-x64.exe", text)
        self.assertIn("https://github.com/$repo/releases/download", text)
        self.assertEqual(text.count("$null = $p.Handle"), 2, "both Start-Process calls read the handle (reliable ExitCode in PowerShell 5.1)")
        self.assertIsNone(re.search(r"^\s*exit\b", text, re.M), "exit would close the user's PowerShell when run through iex")
        for flag in ("/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART"):
            self.assertIn(flag, text)

    def test_install_ps1_uses_the_installers_registry_entry(self):
        iss = (ROOT / "packaging/windows/quotapilot.iss").read_text()
        guid = iss.split("AppId={{")[1].split("}")[0]
        self.assertIn("{" + guid + "}_is1", (ROOT / "install.ps1").read_text())


if __name__ == "__main__":
    unittest.main()
