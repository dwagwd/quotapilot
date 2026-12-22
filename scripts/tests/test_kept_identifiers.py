"""From 0.11.0 on QuotaPilot is shown as Coderation, but only shown: installed copies find their settings, saved keys, updates and uninstall
entry by the old identifiers and there is no migration code. This fails when one of them changes (docs/rename-reduced-scope.md)."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
KEPT = {
    "Sources/UsageWidget/main.swift": ['let appID = "io.github.dwagwd.quotapilot"', 'appID+".quit"', 'appID+".show"', '"instance.lock"'],
    "Sources/UsageWidget/AgentConnections.swift": ['service = "io.github.dwagwd.quotapilot"', 'marker = "<!-- installed by QuotaPilot -->"', '"QuotaPilot/bridges/"',
                                                  'KeychainSecret.read("deepseek")'],
    "Sources/UsageCore/ApiUsage.swift": ['keychainService = "io.github.dwagwd.quotapilot.api-usage"', 'appService = "io.github.dwagwd.quotapilot"',
                                         '"--label=QuotaPilot API usage", "service", "quotapilot"', 'String { "QuotaPilot/" + account }', '"api-usage-" + rawValue'],
    "Sources/UsageCore/Portable.swift": ['appendingPathComponent("QuotaPilot", isDirectory: true)', '"Library/Application Support/QuotaPilot"',
                                         'appendingPathComponent("quotapilot", isDirectory: true)'],
    "Sources/UsageCore/UsageHistory.swift": ['appendingPathComponent("usage-history.jsonl")'],
    "Sources/UsageCore/ProjectLinks.swift": ['"/opt/quotapilot/"', 'path.range(of: "/Cellar/quotapilot/")'],
    "Sources/UsageCore/UpdateChannel.swift": ['brewCommand = "brew upgrade dwagwd/quotapilot/quotapilot"'],
    "Sources/UsageWidget/AppUninstall.swift": ['brewCommand = "brew uninstall dwagwd/quotapilot/quotapilot"'],
    "Sources/UsageCore/Uninstall.swift": ['appDomain = "io.github.dwagwd.quotapilot"', 'runValueName = "QuotaPilot"',
                                          '"autostart/quotapilot-tray.desktop"', "6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8",
                                          'skillMarker = "<!-- installed by QuotaPilot -->"', 'bridgeMarkers = ["QuotaPilot/bridges/"',
                                          '["/Cellar/quotapilot/", "/opt/quotapilot/"]', "`brew uninstall dwagwd/quotapilot/quotapilot`"],
    "Sources/UsageCore/AppUpdate.swift": ['"User-Agent": "QuotaPilot"'],
    "Sources/UsageCore/ContributionReport.swift": ['"via": "quotapilot"'],
    "Sources/UsageCore/LocalRuns.swift": ['"via": "quotapilot"'],
    "Sources/QuotaPilotCLI/main.swift": ['UserDefaults(suiteName: "io.github.dwagwd.quotapilot")', 'print("quotapilot " + version)',
                                         'folder.appendingPathComponent("QuotaPilot.app")', 'appendingPathComponent("cli-config.json")'],
    "scripts/build.sh": ["<string>io.github.dwagwd.quotapilot</string>", "<key>CFBundleExecutable</key><string>QuotaPilot</string>",
                         'APP="$DIST_DIR/QuotaPilot.app"'],
    ".github/workflows/release.yml": ["ASSET: quotapilot-${{ matrix.name }}.${{ matrix.ext }}", "QuotaPilot-$VERSION-source.zip", "QuotaPilot-Setup-x64.exe"],
    "desktop/QuotaPilotTray/Core/UpdateCheck.cs": ['UserAgent.ParseAdd("QuotaPilot-tray")'],
    "desktop/QuotaPilotTray/Core/UpdateInstall.cs": ['UserAgent.ParseAdd("QuotaPilot-tray")', 'BrewCommand = "brew upgrade dwagwd/quotapilot/quotapilot"',
                                                      '{ "/Cellar/quotapilot/", "/opt/quotapilot/" }'],
    "install.sh": ["brew tap dwagwd/quotapilot $BREW_TAP_URL && brew install dwagwd/quotapilot/quotapilot", "  brew uninstall dwagwd/quotapilot/quotapilot"],
    "desktop/QuotaPilotTray/Core/Autostart.cs": ['ValueName = "QuotaPilot"', '"quotapilot-tray.desktop"'],
    "desktop/QuotaPilotTray/QuotaPilotTray.csproj": ["<AssemblyName>QuotaPilotTray</AssemblyName>"],
    "desktop/QuotaPilotTray/Core/TrayLog.cs": ['"QuotaPilot", "logs"'],
    "desktop/QuotaPilotTray/Core/TraySettings.cs": ['"QuotaPilot", "tray-settings.json"'],
    "packaging/windows/quotapilot.iss": ["AppId={{6F1D2C7A-3B9E-4C58-A5D1-7E4B2F90C3A8}", r"DefaultDirName={localappdata}\Programs\QuotaPilot",
                                         "OutputBaseFilename=QuotaPilot-Setup-x64", 'ValueName: "QuotaPilot"'],
    "Formula/quotapilot.rb": ["class Quotapilot < Formula", 'prefix.install "dist/QuotaPilot.app"', "Contents/Helpers/quotapilot"],
}

# Environment variables people and scripts set (the ones only tests use are not listed).
KEPT_VARIABLES = {"QUOTAPILOT_" + name for name in (
    "CODEX_PATH", "COLLECTOR_URL", "COMMUNITY_URL", "DEBUG", "HISTORY", "HOME", "INSTALL_DIR", "OMLX_API_KEY", "SCRIPTS_DIR", "TASK",
    "TRAY_CLI", "TRAY_LANG", "TRAY_MATERIAL")}


class KeptIdentifiers(unittest.TestCase):
    def test_environment_variables_are_unchanged(self):
        files = [ROOT / "install.sh", *(ROOT / "Sources").rglob("*.swift"), *(ROOT / "desktop/QuotaPilotTray").rglob("*.cs")]
        code = [line for file in files for line in file.read_text(encoding="utf-8").splitlines() if not line.lstrip().startswith(("//", "#"))]
        used = {name for line in code for name in re.findall(r"QUOTAPILOT_[A-Z_]+", line)}
        self.assertEqual(KEPT_VARIABLES - used, set())
        self.assertEqual({name for line in code for name in re.findall(r"CODERATION_[A-Z_]+", line)}, set())

    def test_identifiers_of_installed_copies_are_unchanged(self):
        for path, texts in KEPT.items():
            content = (ROOT / path).read_text(encoding="utf-8")
            for text in texts:
                with self.subTest(file=path, text=text):
                    self.assertIn(text, content)


if __name__ == "__main__":
    unittest.main()
