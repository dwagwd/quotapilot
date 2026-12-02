"""Static checks on the Windows installer script and the workflows that exercise it (UPD-01, UPD-05, UPD-08).

The behaviour itself is checked on a real Windows runner (desktop.yml: Installer upgrade over a running tray); these tests keep the
structure that makes it work from being edited away."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ISS = (ROOT / "packaging/windows/quotapilot.iss").read_text()
DESKTOP = (ROOT / ".github/workflows/desktop.yml").read_text()
CLEAN = (ROOT / ".github/workflows/windows-clean-test.yml").read_text()


def pascal_body(name):
    match = re.search(rf"^(?:function|procedure) {name}\b.*?^end;", ISS, re.M | re.S)
    assert match, name
    return match.group(0)


class InstallerScriptTests(unittest.TestCase):
    def test_the_tray_is_not_stopped_before_setup_knows_it_can_write(self):
        initialize = pascal_body("InitializeSetup")
        self.assertNotIn("Stop-Process", initialize)
        self.assertIn("InstallFolderWritable", initialize)
        self.assertIn("Result := False", initialize, "an unwritable folder ends setup while the tray still runs")

    def test_files_are_probed_after_the_stop_and_before_anything_is_replaced(self):
        prepare = pascal_body("PrepareToInstall")
        self.assertLess(prepare.index("Stop-Process"), prepare.index("FilesReplaceable"))
        self.assertIn("Result := '", prepare, "a file in use aborts setup with a message")
        self.assertIn("[System.IO.File]::Open", pascal_body("FilesReplaceable"))

    def test_the_probe_never_renames_or_moves_an_installed_file(self):
        # A probe that renamed QuotaPilot.exe away and back could leave no program at all if setup stopped in between.
        self.assertNotIn("RenameFile", ISS)
        self.assertNotIn(".qp-probe", ISS)

    def test_a_stopped_tray_is_started_again_and_the_failure_is_left_for_it(self):
        deinit = pascal_body("DeinitializeSetup")
        self.assertIn("TrayStopped", deinit)
        self.assertIn("WriteResult('failed:'", deinit)
        self.assertIn("StartTray", deinit)
        self.assertIn("InstallDone", deinit)
        self.assertIn("update-result.txt", ISS)
        self.assertIn("update-result.txt", (ROOT / "desktop/QuotaPilotTray/Core/UpdateService.cs").read_text(), "the tray reads the file the installer writes")

    def test_the_probe_reports_the_file_not_the_error_object(self):
        # Inside `catch`, $_ is the error record, which has no FullName: the path must be taken before the try, or a file in use passes.
        body = pascal_body("FilesReplaceable")
        self.assertRegex(body, r"\$f = \$_\.FullName; try \{")
        self.assertRegex(body, r"catch \{ \$f \}")
        self.assertNotRegex(body, r"catch \{ \$_\.FullName \}")
        self.assertIn("failed:files-in-use", DESKTOP, "the CI case asserts the exact reason")
        self.assertIn("FailureReason := 'files-in-use'", ISS)

    def test_the_upgrade_check_injects_the_failures(self):
        self.assertIn("icacls $app /deny", DESKTOP)
        self.assertIn("[System.IO.File]::Open", DESKTOP)
        self.assertIn("update-result.txt", DESKTOP)

    def test_upgrade_checks_compare_versions_exactly_and_run_the_tool(self):
        self.assertNotRegex(CLEAN, r"-notlike \"\$newVersion\*\"")
        self.assertIn("-cne $newVersion", CLEAN)
        self.assertIn("quotapilot $newVersion", CLEAN, "the command-line tool must report the new version, not just exit 0")
        self.assertIn("quotapilot 0.0.2", DESKTOP)

    def test_the_uninstall_check_uses_the_command_windows_writes(self):
        self.assertIn("list2cmdline", CLEAN)
        self.assertNotIn("""command = "python '$state""", CLEAN)


if __name__ == "__main__":
    unittest.main()
