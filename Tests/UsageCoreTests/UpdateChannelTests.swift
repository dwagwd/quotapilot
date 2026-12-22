import XCTest
#if canImport(CryptoKit)
import CryptoKit
#endif
@testable import UsageCore

final class UpdateChannelTests: XCTestCase {
    // MARK: Fixtures

    private func asset(_ tag: String, _ name: String, host: String = "github.com") -> [String: Any] {
        ["name": name, "size": 1234, "digest": "sha256:" + String(repeating: "ab", count: 32),
         "browser_download_url": "https://\(host)/dwagwd/quotapilot/releases/download/\(tag)/\(name)"]
    }

    private func release(_ tag: String, prerelease: Bool = false, draft: Bool = false, assets: [String]? = nil, page: String? = nil) -> [String: Any] {
        let names = assets ?? ["QuotaPilot-Setup-x64.exe", "SHA256SUMS.txt", "quotapilot-linux-x64.tar.gz", "quotapilot-linux-arm64.tar.gz", "quotapilot-windows-x64.zip"]
        return ["tag_name": tag, "prerelease": prerelease, "draft": draft, "published_at": "2026-12-01T00:00:00Z",
                "html_url": page ?? "https://github.com/dwagwd/quotapilot/releases/tag/\(tag)", "assets": names.map { asset(tag, $0) }]
    }

    private func feed(_ releases: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: releases) }

    // MARK: Version order

    func testVersionOrderIncludingPrereleaseTags() {
        XCTAssertTrue(UpdateVersion.isNewer("0.10.0", than: "0.9.2"))
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15", than: "0.9.14"))
        XCTAssertFalse(UpdateVersion.isNewer("0.9.14", than: "0.9.14"))
        XCTAssertFalse(UpdateVersion.isNewer("0.5.0", than: "0.5.0+12"), "build metadata is ignored")
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-rc.1", than: "0.9.14"), "a pre-release of the next version is newer than the current stable")
        XCTAssertFalse(UpdateVersion.isNewer("0.9.15-rc.1", than: "0.9.15"), "a pre-release is older than its release")
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15", than: "0.9.15-rc.1"))
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-rc.2", than: "0.9.15-rc.1"))
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-rc.10", than: "0.9.15-rc.9"), "numeric identifiers compare as numbers")
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-rc.1", than: "0.9.15-beta.7"), "text identifiers compare as text")
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-rc.1.1", than: "0.9.15-rc.1"), "a longer list is newer")
        XCTAssertTrue(UpdateVersion.isNewer("0.9.15-beta", than: "0.9.15-1"), "numeric identifiers are older than text ones")
        XCTAssertFalse(UpdateVersion.isNewer("0.4.9", than: "0.5"))
        XCTAssertEqual(UpdateVersion.compare("1.0", "1.0.0"), 0)
        XCTAssertEqual(UpdateVersion.compare("1.0.0-alpha", "1.0.0-alpha"), 0)
    }

    func testDevelopmentBuildsNeverClaimAnUpdate() {
        XCTAssertFalse(UpdateVersion.canCompare("0.0.0"))
        XCTAssertFalse(UpdateVersion.canCompare("dev"))
        XCTAssertTrue(UpdateVersion.canCompare("0.9.14"))
        XCTAssertTrue(UpdateVersion.canCompare("0.0.1"))
        let r = UpdateCheckResult(current: "0.0.0", channel: .stable, latest: ReleaseFeed.parse(feed([release("v0.9.14")])).first, kind: .linux)
        XCTAssertFalse(r.isNewer)
    }

    func testChannelParsing() {
        XCTAssertEqual(UpdateChannel.parse("stable"), .stable)
        XCTAssertEqual(UpdateChannel.parse(" Latest "), .latest)
        XCTAssertNil(UpdateChannel.parse("beta"))
        XCTAssertNil(UpdateChannel.parse(nil))
        var settings = WidgetSettings()
        XCTAssertEqual(settings.updateChannelValue, .stable, "stable is the default")
        settings.updateChannelValue = .latest
        let back = try! JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(back.updateChannelValue, .latest)
        settings.updateChannel = "nonsense"
        XCTAssertEqual(settings.updateChannelValue, .stable, "an unknown stored value falls back to stable")
        XCTAssertFalse(CLIArguments.positional(["update", "check", "--channel", "latest"]).contains("latest"), "--channel takes a value")
    }

    // MARK: Channel filtering

    func testStableSkipsPrereleasesAndDrafts() throws {
        let data = feed([release("v0.9.16-rc.1", prerelease: true), release("v0.9.15", draft: true), release("v0.9.14"), release("v0.9.13")])
        XCTAssertEqual(ReleaseFeed.newest(data, channel: .stable)?.version, "0.9.14")
        XCTAssertEqual(ReleaseFeed.newest(data, channel: .latest)?.version, "0.9.16-rc.1")
        XCTAssertEqual(ReleaseFeed.newest(data, channel: .latest)?.prerelease, true)
    }

    func testNewestByVersionNotByListOrder() {
        let data = feed([release("v0.9.2"), release("v0.10.0"), release("v0.9.9")])
        XCTAssertEqual(ReleaseFeed.newest(data, channel: .stable)?.version, "0.10.0")
        // A final release beats its own release candidate on Latest.
        let both = feed([release("v1.0.0-rc.1", prerelease: true), release("v1.0.0")])
        XCTAssertEqual(ReleaseFeed.newest(both, channel: .latest)?.version, "1.0.0")
    }

    func testNothingOnTheChannelIsNil() {
        XCTAssertNil(ReleaseFeed.newest(feed([release("v1.0.0-rc.1", prerelease: true)]), channel: .stable))
        XCTAssertNil(ReleaseFeed.newest(Data("[]".utf8), channel: .latest))
        XCTAssertNil(ReleaseFeed.newest(Data("not json".utf8), channel: .latest))
        XCTAssertNil(ReleaseFeed.newest(Data("{\"message\":\"rate limited\"}".utf8), channel: .latest))
    }

    func testUnsafeTagsPagesAndAssetsAreDropped() {
        XCTAssertTrue(ReleaseFeed.parse(feed([release("v99.0.0/../../x")])).isEmpty)
        XCTAssertTrue(ReleaseFeed.parse(feed([release("nightly")])).isEmpty)
        XCTAssertTrue(ReleaseFeed.parse(feed([release("v0.9.15", page: "https://evil.example/dwagwd/quotapilot/releases/tag/v0.9.15")])).isEmpty)
        XCTAssertTrue(ReleaseFeed.parse(feed([release("v0.9.15", page: "http://github.com/dwagwd/quotapilot/releases/tag/v0.9.15")])).isEmpty)
        XCTAssertTrue(ReleaseFeed.parse(feed([release("v0.9.15", page: "https://github.com/someone-else/quotapilot/releases/tag/v0.9.15")])).isEmpty)
        var r = release("v0.9.15")
        r["assets"] = [asset("v0.9.15", "QuotaPilot-Setup-x64.exe", host: "evil.example"), asset("v0.9.15", "../x.exe"),
                       asset("v0.9.15", "SHA256SUMS.txt"),
                       ["name": "other.zip", "browser_download_url": "https://github.com/dwagwd/quotapilot/releases/download/v0.9.14/other.zip"]]
        let parsed = ReleaseFeed.parse(feed([r]))
        XCTAssertEqual(parsed.first?.assets.map(\.name), ["SHA256SUMS.txt"], "assets from other hosts, tags or with path names are dropped")
    }

    func testReleasesAreStillFoundAfterTheRepositoryIsRenamed() {
        for repo in ["dwagwd/quotapilot", "dwagwd/coderation"] {
            var r = release("v0.12.0", page: "https://github.com/\(repo)/releases/tag/v0.12.0")
            r["assets"] = [["name": "QuotaPilot-Setup-x64.exe", "size": 1, "browser_download_url": "https://github.com/\(repo)/releases/download/v0.12.0/QuotaPilot-Setup-x64.exe"],
                           ["name": "SHA256SUMS.txt", "size": 1, "browser_download_url": "https://github.com/\(repo)/releases/download/v0.11.9/SHA256SUMS.txt"]]
            let newest = ReleaseFeed.newest(feed([r]), channel: .stable)
            XCTAssertEqual(newest?.version, "0.12.0", repo)
            XCTAssertEqual(newest?.assets.map(\.name), ["QuotaPilot-Setup-x64.exe"], "\(repo): an asset of another tag is dropped")
        }
        for page in ["https://github.com/dwagwd/coderation-fake/releases/tag/v0.12.0", "https://github.com/dwagwd/quotapilot2/releases/tag/v0.12.0",
                     "https://github.com/dwagwd/other/releases/tag/v0.12.0", "https://github.com/x/dwagwd/coderation/releases/tag/v0.12.0",
                     "https://evil.example/dwagwd/coderation/releases/tag/v0.12.0", "http://github.com/dwagwd/coderation/releases/tag/v0.12.0"] {
            XCTAssertTrue(ReleaseFeed.parse(feed([release("v0.12.0", page: page)])).isEmpty, page)
        }
        XCTAssertTrue(DownloadPolicy.isReleaseLink(URL(string: "https://github.com/dwagwd/coderation/releases/download/v1.0.0/a.exe")!, tag: "v1.0.0"))
        for link in ["https://github.com/dwagwd/coderation-fake/releases/download/v1.0.0/a.exe", "https://github.com/dwagwd/coderation/releases/download/v1.0.1/a.exe",
                     "https://objects.githubusercontent.com/dwagwd/coderation/releases/download/v1.0.0/a.exe"] {
            XCTAssertFalse(DownloadPolicy.isReleaseLink(URL(string: link)!, tag: "v1.0.0"), link)
        }
    }

    func testOnlyOneRequestUrlAndSizeCap() {
        XCTAssertEqual(ReleaseFeed.url.absoluteString, "https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30")
        XCTAssertTrue(ReleaseFeed.parse(Data(repeating: 0x20, count: ReleaseFeed.maxBytes + 1)).isEmpty)
    }

    // MARK: Download policy

    func testRedirectHostPolicy() {
        func allowed(_ s: String) -> Bool { DownloadPolicy.isAllowed(URL(string: s)!) }
        XCTAssertTrue(allowed("https://github.com/dwagwd/quotapilot/releases/download/v1/x.exe"))
        XCTAssertTrue(allowed("https://objects.githubusercontent.com/github-production-release-asset/1"))
        XCTAssertTrue(allowed("https://release-assets.githubusercontent.com/github-production-release-asset/1"))
        XCTAssertFalse(allowed("http://github.com/x"), "https only")
        XCTAssertFalse(allowed("https://githubusercontent.com/x"), "a bare domain without a host label is not an asset host")
        XCTAssertFalse(allowed("https://evilgithubusercontent.com/x"))
        XCTAssertFalse(allowed("https://github.com.evil.example/x"))
        XCTAssertFalse(allowed("https://objects.githubusercontent.com.evil.example/x"))
        XCTAssertFalse(allowed("https://user:pw@github.com/x"))
        XCTAssertFalse(allowed("https://github.com:8443/x"))
        XCTAssertFalse(allowed("https://example.com/x"))
        XCTAssertTrue(DownloadPolicy.isReleaseLink(URL(string: "https://github.com/dwagwd/quotapilot/releases/download/v1.0.0/a.exe")!, tag: "v1.0.0"))
        XCTAssertFalse(DownloadPolicy.isReleaseLink(URL(string: "https://github.com/dwagwd/quotapilot/releases/download/v1.0.1/a.exe")!, tag: "v1.0.0"))
        XCTAssertFalse(DownloadPolicy.isReleaseLink(URL(string: "https://objects.githubusercontent.com/dwagwd/quotapilot/releases/download/v1.0.0/a.exe")!, tag: "v1.0.0"),
                       "the first link of a download must be github.com; asset hosts are for redirects only")
    }

    // MARK: SHA-256 sums

    func testChecksumFileParsingAndVerification() {
        let good = String(repeating: "a1", count: 32), other = String(repeating: "b2", count: 32)
        let sums = "\(good)  QuotaPilot-0.9.15-source.zip\r\n\(other.uppercased()) *QuotaPilot-Setup-x64.exe\n\nnot a line\n\(String(repeating: "c", count: 10))  short.bin\n"
        let parsed = Checksums.parse(sums)
        XCTAssertEqual(parsed["QuotaPilot-0.9.15-source.zip"], good)
        XCTAssertEqual(parsed["QuotaPilot-Setup-x64.exe"], other, "binary marker and upper case are accepted")
        XCTAssertNil(parsed["short.bin"], "a hash that is not 64 hex digits is ignored")
        XCTAssertEqual(Checksums.verify(sums: sums, name: "QuotaPilot-Setup-x64.exe", actualHex: other), .ok)
        XCTAssertEqual(Checksums.verify(sums: sums, name: "QuotaPilot-Setup-x64.exe", actualHex: good), .mismatch)
        XCTAssertEqual(Checksums.verify(sums: sums, name: "quotapilot-windows-x64.zip", actualHex: good), .missing, "no line for the file")
        XCTAssertEqual(Checksums.verify(sums: nil, name: "QuotaPilot-Setup-x64.exe", actualHex: good), .missing, "no sums file")
        XCTAssertEqual(Checksums.verify(sums: "", name: "QuotaPilot-Setup-x64.exe", actualHex: good), .missing)
    }

    #if canImport(CryptoKit)
    func testVerificationAgainstARealHash() {
        let bytes = Data("installer bytes".utf8)
        let hex = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let sums = "\(hex)  QuotaPilot-Setup-x64.exe\n"
        XCTAssertEqual(Checksums.verify(sums: sums, name: "QuotaPilot-Setup-x64.exe", actualHex: hex), .ok)
        let tampered = SHA256.hash(data: Data("installer bytes!".utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(Checksums.verify(sums: sums, name: "QuotaPilot-Setup-x64.exe", actualHex: tampered), .mismatch)
    }
    #endif

    // MARK: Install kinds and plans

    func testInstallKindDetection() {
        let installer: Set<String> = ["C:\\Users\\me\\AppData\\Local\\Programs\\QuotaPilot\\unins000.exe"]
        func win(_ path: String, _ files: Set<String>) -> InstallKind { UpdatePlan.detect(os: .windows, executablePath: path, fileExists: { files.contains($0) }) }
        XCTAssertEqual(win("C:\\Users\\me\\AppData\\Local\\Programs\\QuotaPilot\\QuotaPilot.exe", installer), .windowsInstaller)
        XCTAssertEqual(win("C:\\Users\\me\\AppData\\Local\\Programs\\QuotaPilot\\cli\\quotapilot.exe", installer), .windowsInstaller, "the CLI sits in cli\\")
        XCTAssertEqual(win("C:/Apps/QuotaPilot/QuotaPilot.exe", ["C:\\Apps\\QuotaPilot\\unins000.exe"]), .windowsInstaller, "forward slashes are accepted")
        XCTAssertEqual(win("C:\\Tools\\qp\\QuotaPilot.exe", installer), .windowsZip)
        XCTAssertEqual(win("C:\\Tools\\qp\\cli\\quotapilot.exe", []), .windowsZip)
        func mac(_ path: String) -> InstallKind { UpdatePlan.detect(os: .macOS, executablePath: path, fileExists: { $0 == "/Volumes/tools/brew/bin/brew" }) }
        XCTAssertEqual(mac("/opt/homebrew/Cellar/quotapilot/0.9.14/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .homebrew)
        XCTAssertEqual(mac("/usr/local/Cellar/quotapilot/0.9.14/bin/quotapilot"), .homebrew)
        XCTAssertEqual(mac("/opt/homebrew/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .homebrew)
        XCTAssertEqual(mac("/Applications/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .macApp)
        XCTAssertEqual(mac("/tmp/build/.build/debug/quotapilot"), .unknown)
        // UPD-10: only the quotapilot formula's own copy is Homebrew's.
        XCTAssertEqual(mac("/opt/homebrew/Cellar/quotapilot/0.9.15/bin/quotapilot"), .homebrew, "Apple Silicon")
        XCTAssertEqual(mac("/usr/local/Cellar/quotapilot/0.9.15/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .homebrew, "Intel")
        XCTAssertEqual(mac("/Volumes/tools/brew/Cellar/quotapilot/0.9.15/bin/quotapilot"), .homebrew, "custom prefix")
        XCTAssertEqual(mac("/usr/local/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .homebrew, "Intel opt link")
        XCTAssertEqual(mac("/opt/homebrew/Cellar/wget/1.24/bin/wget"), .unknown, "another formula")
        XCTAssertEqual(mac("/opt/homebrew/bin/quotapilot-copy"), .unknown, "a standalone copy under the prefix")
        XCTAssertEqual(mac("/opt/homebrew/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .macApp, "a standalone app under the prefix")
        XCTAssertEqual(mac("/usr/local/Homebrew/Library/quotapilot"), .unknown, "Homebrew's own folder")
        XCTAssertEqual(mac("/usr/local/Cellar/other/1/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .macApp)
        // Recheck: a standalone copy whose path merely contains the Cellar names is not Homebrew's.
        XCTAssertEqual(mac("/srv/me/Downloads/Cellar/quotapilot/0.9.15/bin/quotapilot"), .unknown)
        XCTAssertEqual(mac("/srv/me/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .macApp)
        XCTAssertEqual(mac("/srv/me/homebrew/opt/quotapilot/QuotaPilot.app/Contents/MacOS/QuotaPilot"), .macApp, "a prefix without bin/brew")
        XCTAssertEqual(UpdatePlan.detect(os: .linux, executablePath: "/usr/local/bin/quotapilot", fileExists: { _ in false }), .linux)
    }

    func testPlansPerInstallKind() throws {
        let stable = try XCTUnwrap(ReleaseFeed.parse(feed([release("v0.9.15")])).first)
        let pre = try XCTUnwrap(ReleaseFeed.parse(feed([release("v0.9.15-rc.1", prerelease: true)])).first)
        let noInstaller = try XCTUnwrap(ReleaseFeed.parse(feed([release("v0.9.15", assets: ["quotapilot-windows-x64.zip"])])).first)

        if case .windowsInstaller(let installer, let sums) = UpdatePlan.plan(for: stable, current: "0.9.14", kind: .windowsInstaller) {
            XCTAssertEqual(installer.lastPathComponent, "QuotaPilot-Setup-x64.exe"); XCTAssertEqual(sums.lastPathComponent, "SHA256SUMS.txt")
        } else { XCTFail("installer install gets the silent installer") }
        if case .releasePage = UpdatePlan.plan(for: noInstaller, current: "0.9.14", kind: .windowsInstaller) {} else { XCTFail("no installer asset: release page, never a guess") }
        if case .windowsZip = UpdatePlan.plan(for: stable, current: "0.9.14", kind: .windowsZip) {} else { XCTFail("zip installs do not self-update") }
        XCTAssertEqual(UpdatePlan.plan(for: stable, current: "0.9.14", kind: .homebrew), .brew(command: "brew upgrade dwagwd/quotapilot/quotapilot", page: stable.pageURL))
        XCTAssertEqual(UpdatePlan.plan(for: pre, current: "0.9.14", kind: .homebrew), .releasePage(page: pre.pageURL, brewNote: false), "Homebrew has no pre-releases")
        XCTAssertEqual(UpdatePlan.plan(for: stable, current: "0.9.14", kind: .macApp), .releasePage(page: stable.pageURL, brewNote: true), "no macOS app asset exists")
        if case .linuxDownload(let url, let command, _) = UpdatePlan.plan(for: stable, current: "0.9.14", kind: .linux, arch: "arm64") {
            XCTAssertEqual(url?.lastPathComponent, "quotapilot-linux-arm64.tar.gz"); XCTAssertTrue(command.contains("tar -xzf quotapilot-linux-arm64.tar.gz"))
        } else { XCTFail("linux gets a download") }
        XCTAssertEqual(UpdatePlan.plan(for: stable, current: "0.9.15", kind: .linux), .upToDate)
        XCTAssertEqual(UpdatePlan.plan(for: stable, current: "0.9.16", kind: .homebrew), .upToDate)
        // From a release candidate to its release.
        XCTAssertNotEqual(UpdatePlan.plan(for: stable, current: "0.9.15-rc.1", kind: .linux), .upToDate)
    }

    func testCLIOutputNamesTheInstructions() throws {
        let stable = try XCTUnwrap(ReleaseFeed.parse(feed([release("v0.9.15")])).first)
        let brew = UpdateCheckResult(current: "0.9.14", channel: .stable, latest: stable, kind: .homebrew)
        XCTAssertTrue(brew.text().contains("brew upgrade dwagwd/quotapilot/quotapilot"))
        XCTAssertEqual(brew.json()["action"] as? String, "brew"); XCTAssertEqual(brew.json()["updateAvailable"] as? Bool, true)
        let zip = UpdateCheckResult(current: "0.9.14", channel: .latest, latest: stable, kind: .windowsZip)
        XCTAssertTrue(zip.text().contains("cannot update itself"))
        let same = UpdateCheckResult(current: "0.9.15", channel: .stable, latest: stable, kind: .linux)
        XCTAssertTrue(same.text().contains("up to date")); XCTAssertEqual(same.json()["updateAvailable"] as? Bool, false)
        let none = UpdateCheckResult(current: "0.9.15", channel: .stable, latest: nil, kind: .linux)
        XCTAssertTrue(none.text().contains("none found"))
    }

    // MARK: Strings

    func testUpdateStringsExistInEveryLanguageAndKeepPlaceholders() {
        let keys = ["upd.section", "upd.version", "upd.latest", "upd.lastChecked", "upd.channel", "upd.channel.stable", "upd.channel.latest", "upd.channelHelp",
                    "upd.never", "upd.check", "upd.checking", "upd.now", "upd.upToDate", "upd.newer", "upd.noRelease", "upd.failed", "upd.devBuild",
                    "upd.how.installer", "upd.how.zip", "upd.how.brew", "upd.how.macApp", "upd.how.prerelease", "upd.how.linux", "upd.copy", "upd.copied",
                    "upd.downloading", "upd.verifying", "upd.installing", "upd.err.download", "upd.err.verify", "upd.err.nosums", "upd.err.start", "upd.err.interrupted",
                    "upd.err.host", "upd.notifyBody", "upd.openPage"]
        for key in keys {
            for language in WidgetLanguage.allCases where language != .system {
                let text = L10n.table[key]?[language.rawValue] ?? ""
                XCTAssertFalse(text.isEmpty, "\(key) \(language.rawValue)")
            }
        }
        for key in ["upd.newer", "upd.downloading", "upd.installing"] {
            for language in WidgetLanguage.allCases where language != .system { XCTAssertTrue(L10n.table[key]?[language.rawValue]?.contains("%@") == true, "\(key) \(language.rawValue)") }
        }
    }

    func testSummaryWordingFollowsTheState() throws {
        let l = L10n(.english)
        let stable = try XCTUnwrap(ReleaseFeed.parse(feed([release("v0.9.15")])).first)
        func summary(current: String = "0.9.14", latest: ReleaseInfo?, checked: Bool = true, failed: Bool = false, kind: InstallKind = .windowsInstaller) -> UpdateSummary {
            UpdateSummary(current: current, channel: .stable, latest: latest, lastChecked: checked ? Date() : nil, failed: failed, kind: kind)
        }
        XCTAssertEqual(summary(latest: nil, checked: false).status(l), l.text("upd.never"))
        XCTAssertEqual(summary(latest: nil, failed: true).status(l), l.text("upd.failed"))
        XCTAssertEqual(summary(latest: nil).status(l), l.text("upd.noRelease"))
        XCTAssertEqual(summary(latest: stable).status(l), String(format: l.text("upd.newer"), "0.9.15"))
        XCTAssertTrue(summary(latest: stable).canUpdateNow)
        XCTAssertEqual(summary(current: "0.9.15", latest: stable).status(l), l.text("upd.upToDate"))
        XCTAssertFalse(summary(current: "0.9.15", latest: stable).canUpdateNow)
        XCTAssertEqual(summary(current: "0.0.0", latest: stable).status(l), l.text("upd.devBuild"))
        XCTAssertEqual(summary(latest: stable, kind: .homebrew).command, "brew upgrade dwagwd/quotapilot/quotapilot")
        XCTAssertEqual(summary(latest: stable, kind: .macApp).how(l), l.text("upd.how.macApp"))
        XCTAssertNil(summary(latest: stable, kind: .windowsInstaller).command)
        XCTAssertEqual(summary(latest: stable, kind: .windowsZip).how(l), l.text("upd.how.zip"))
    }
}
