import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LANGS = ["en", "zh-Hant", "zh-Hans", "ja", "ko", "es", "fr", "de", "pt-BR", "it"]
KEYS = ["upd.auto", "upd.autoHelp", "upd.autoNotify", "upd.notes", "upd.progress", "upd.cancel", "upd.cancelled", "upd.restarting",
        "upd.retry", "upd.autoHelpNotifyOnly", "upd.autoLabelNotify", "upd.autoFailedNotify", "report.button", "report.help", "report.copied", "report.failed", "upd.updatedTo", "upd.updatedBody"]
ISSUE_URL = "https://github.com/dwagwd/quotapilot/issues/new?template=bug_report.yml"


class UpdateExperienceTests(unittest.TestCase):
    def test_new_tray_strings_are_mapped_and_exported_in_all_ten_languages(self):
        mapping = json.loads((ROOT / "desktop" / "tray-strings.map.json").read_text(encoding="utf-8"))
        generated = (ROOT / "desktop" / "QuotaPilotTray" / "Core" / "Strings.generated.cs").read_text(encoding="utf-8")
        for key in KEYS:
            self.assertIn(key, mapping, key)
            self.assertEqual(len(re.findall(r'\["%s"\] = ' % re.escape(key), generated)), len(LANGS), key)

    def test_progress_and_updated_strings_keep_their_placeholder_for_the_tray(self):
        generated = (ROOT / "desktop" / "QuotaPilotTray" / "Core" / "Strings.generated.cs").read_text(encoding="utf-8")
        for key in ("upd.progress", "upd.updatedTo"):
            lines = [l for l in generated.splitlines() if '["%s"] = ' % key in l]
            self.assertEqual(len(lines), 10)
            self.assertTrue(all("{0}" in l and "%@" not in l for l in lines), key)

    def test_report_address_is_the_same_in_swift_and_csharp_and_the_form_exists(self):
        swift = (ROOT / "Sources" / "UsageCore" / "UpdateExperience.swift").read_text(encoding="utf-8")
        csharp = (ROOT / "desktop" / "QuotaPilotTray" / "Core" / "UpdateExperience.cs").read_text(encoding="utf-8")
        self.assertIn(ISSUE_URL, swift)
        self.assertIn(ISSUE_URL, csharp)
        self.assertTrue((ROOT / ".github" / "ISSUE_TEMPLATE" / "bug_report.yml").is_file())
        # Nothing but the template name in the query: no user name, host name or path.
        self.assertEqual(ISSUE_URL.split("?", 1)[1], "template=bug_report.yml")

    def test_privacy_and_tray_docs_say_the_report_button_sends_nothing(self):
        privacy = (ROOT / "PRIVACY.md").read_text(encoding="utf-8")
        tray = (ROOT / "docs" / "desktop-tray.md").read_text(encoding="utf-8")
        self.assertIn("Report a problem", privacy)
        self.assertIn("QuotaPilot sends nothing", privacy)
        self.assertIn("Nothing is sent by QuotaPilot", tray)
        self.assertIn("Install updates automatically", privacy)
        self.assertIn("without a click", privacy)
        self.assertIn("needs **Check for updates automatically** on", privacy)
        self.assertIn("off by default", tray)

    def test_changelog_unreleased_mentions_the_feature(self):
        changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
        sections = changelog.split("\n## ")[1:]
        # The newest section is "Unreleased" before a release is prepared and the version number after. The feature shipped in
        # 0.9.19; look its section up by heading, so later releases on top of it do not break this test.
        self.assertRegex(sections[0], r"^(Unreleased|\d+\.\d+\.\d+)")
        unreleased = next(sec for sec in sections if sec.startswith("0.9.19\n"))
        self.assertIn("Report a problem", unreleased)
        self.assertIn("Install updates automatically", unreleased)

    def test_only_the_windows_installer_branch_installs_by_itself(self):
        # The one place that starts an installer automatically is the policy's Install result, reached for the Windows installer only.
        swift = (ROOT / "Sources" / "UsageCore" / "UpdateExperience.swift").read_text(encoding="utf-8")
        csharp = (ROOT / "desktop" / "QuotaPilotTray" / "Core" / "UpdateExperience.cs").read_text(encoding="utf-8")
        self.assertIn("guard kind == .windowsInstaller", swift)
        self.assertIn("kind != InstallKind.WindowsInstaller", csharp)
        mac = (ROOT / "Sources" / "UsageWidget" / "main.swift").read_text(encoding="utf-8")
        self.assertNotIn("UpdateNowAsync", mac)
        # An unattended run never closes other programs and never runs from a cancel or a pre-release.
        service = (ROOT / "desktop" / "QuotaPilotTray" / "Core" / "UpdateService.cs").read_text(encoding="utf-8")
        self.assertIn('"/NOCLOSEAPPLICATIONS"', service)
        self.assertIn("prerelease || failedBefore", csharp)
        self.assertIn("prerelease || failedBefore", swift)


if __name__ == "__main__":
    unittest.main()
