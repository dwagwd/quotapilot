"""From 0.11.0 on QuotaPilot is shown as Coderation, but only shown: installed copies find their settings, saved keys, updates and uninstall
entry by the old identifiers and there is no migration code. This fails when one of them changes (docs/rename-reduced-scope.md)."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
KEPT = {
    "Sources/UsageWidget/main.swift": ['let appID = "io.github.dwagwd.quotapilot"'],
    "Sources/UsageWidget/AgentConnections.swift": ['service = "io.github.dwagwd.quotapilot"'],
    "Sources/UsageCore/ApiUsage.swift": ['keychainService = "io.github.dwagwd.quotapilot.api-usage"', 'appService = "io.github.dwagwd.quotapilot"',
                                         '"--label=QuotaPilot API usage", "service", "quotapilot"'],
    "Sources/UsageCore/Portable.swift": ['appendingPathComponent("QuotaPilot", isDirectory: true)'],
    "Sources/UsageCore/Uninstall.swift": ['appDomain = "io.github.dwagwd.quotapilot"', 'runValueName = "QuotaPilot"',
                                          '"autostart/quotapilot-tray.desktop"', "6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8"],
    "Sources/QuotaPilotCLI/main.swift": ['UserDefaults(suiteName: "io.github.dwagwd.quotapilot")'],
    "scripts/build.sh": ["<string>io.github.dwagwd.quotapilot</string>", "<key>CFBundleExecutable</key><string>QuotaPilot</string>"],
    "desktop/QuotaPilotTray/Core/Autostart.cs": ['ValueName = "QuotaPilot"', '"quotapilot-tray.desktop"'],
    "desktop/QuotaPilotTray/Core/TraySettings.cs": ['"QuotaPilot", "tray-settings.json"'],
    "packaging/windows/quotapilot.iss": ["AppId={{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}", r"DefaultDirName={localappdata}\Programs\QuotaPilot",
                                         "OutputBaseFilename=QuotaPilot-Setup-x64", 'ValueName: "QuotaPilot"'],
    "Formula/quotapilot.rb": ["class Quotapilot < Formula", 'prefix.install "dist/QuotaPilot.app"', "Contents/Helpers/quotapilot"],
}


class KeptIdentifiers(unittest.TestCase):
    def test_identifiers_of_installed_copies_are_unchanged(self):
        for path, texts in KEPT.items():
            content = (ROOT / path).read_text(encoding="utf-8")
            for text in texts:
                with self.subTest(file=path, text=text):
                    self.assertIn(text, content)


if __name__ == "__main__":
    unittest.main()
