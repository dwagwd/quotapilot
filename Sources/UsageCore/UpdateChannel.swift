import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Which GitHub releases count as an update. Stable (the default) takes `prerelease=false`; Latest also takes pre-releases.
public enum UpdateChannel: String, CaseIterable, Codable, Equatable {
    case stable, latest

    /// `stable` / `latest` (any case); nil for anything else.
    public static func parse(_ text: String?) -> UpdateChannel? {
        guard let text else { return nil }
        return UpdateChannel(rawValue: text.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// Version order shared with the Windows/Linux tray (`UpdateCheck.Compare` in C#): SemVer 2 without build metadata.
public enum UpdateVersion {
    /// -1, 0 or 1. `0.9.15-rc.1` is older than `0.9.15`; numeric dotted parts compare as numbers (`0.10.0` > `0.9.2`);
    /// pre-release identifiers compare as numbers when both are numeric, else as text; a shorter list is older; `+build` is ignored.
    public static func compare(_ a: String, _ b: String) -> Int {
        let (coreA, preA) = split(a), (coreB, preB) = split(b)
        for i in 0..<max(coreA.count, coreB.count) {
            let x = i < coreA.count ? coreA[i] : 0, y = i < coreB.count ? coreB[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        switch (preA, preB) {
        case (nil, nil): return 0
        case (nil, _): return 1
        case (_, nil): return -1
        case let (x?, y?):
            for i in 0..<max(x.count, y.count) {
                if i >= x.count { return -1 }
                if i >= y.count { return 1 }
                let p = x[i], q = y[i]
                if let m = Int(p), let n = Int(q) { if m != n { return m < n ? -1 : 1 }; continue }
                if Int(p) != nil { return -1 }
                if Int(q) != nil { return 1 }
                if p != q { return p < q ? -1 : 1 }
            }
            return 0
        }
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool { compare(candidate, current) > 0 }

    /// A development build (`0.0.0` or no readable version) never claims that a release is newer.
    public static func canCompare(_ current: String) -> Bool {
        AppUpdate.isSafeVersion(current) && split(current).core.contains { $0 != 0 }
    }

    private static func split(_ version: String) -> (core: [Int], pre: [String]?) {
        let noBuild = version.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? version
        let parts = noBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = (parts.first.map(String.init) ?? "").split(separator: ".").map { Int($0) ?? 0 }
        let pre = parts.count > 1 ? parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init) : nil
        return (core, pre)
    }
}

/// Where release files may come from: https only, on GitHub's own hosts. Applied to the first request and to every redirect hop.
public enum DownloadPolicy {
    /// The repository before and after its rename. GitHub redirects requests for the old name but answers with links under the new one,
    /// so an app that knows only one name stops seeing releases on the day of the rename.
    public static let repositoryPaths = ["/dwagwd/quotapilot/", "/dwagwd/coderation/"]

    public static func isRepositoryPath(_ path: String, below suffix: String = "") -> Bool {
        repositoryPaths.contains { path.hasPrefix($0 + suffix) }
    }

    /// `github.com` and GitHub's asset hosts (`objects.githubusercontent.com`, `release-assets.githubusercontent.com`).
    public static func isGitHubHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return host == "github.com" || (host.hasSuffix(".githubusercontent.com") && host.count > ".githubusercontent.com".count)
    }

    /// https, a GitHub host, no user name or password, default port.
    public static func isAllowed(_ url: URL) -> Bool {
        url.scheme == "https" && isGitHubHost(url.host) && url.user == nil && url.password == nil && (url.port == nil || url.port == 443)
    }

    /// The first URL of a download is a `github.com` release link; only redirects may go to the asset hosts.
    public static func isReleaseLink(_ url: URL, tag: String) -> Bool {
        isAllowed(url) && url.host?.lowercased() == "github.com"
            && isRepositoryPath(url.path, below: "releases/download/\(tag)/")
    }
}

public struct ReleaseAsset: Equatable, Codable {
    public let name: String
    public let url: URL
    public let size: Int
    /// GitHub's `sha256:<hex>` digest, lowercased hex only, when it reports one.
    public let sha256: String?
}

public struct ReleaseInfo: Equatable, Codable {
    public let tag: String
    public let version: String
    public let prerelease: Bool
    public let pageURL: URL
    public let assets: [ReleaseAsset]
    public let publishedAt: String?
    /// A plain-text summary of the release notes (`ReleaseNotes.summary`), at most 600 characters.
    public var notes: String? = nil

    public func asset(named name: String) -> ReleaseAsset? { assets.first { $0.name == name } }
}

/// The releases list of the repository, parsed. One request (`releases?per_page=30`) answers every channel.
public enum ReleaseFeed {
    public static let url = URL(string: "https://api.github.com/repos/dwagwd/quotapilot/releases?per_page=30")!
    public static let maxBytes = 2_000_000

    /// Every published (non-draft) release with a safe tag and a page in the repository, under its old or new name.
    /// Unsafe assets are dropped, not the release. Accepts a list, or a single release object.
    public static func parse(_ data: Data) -> [ReleaseInfo] {
        guard data.count <= maxBytes, let object = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let list = (object as? [[String: Any]]) ?? (object as? [String: Any]).map { [$0] } ?? []
        return list.compactMap(release)
    }

    private static func release(_ o: [String: Any]) -> ReleaseInfo? {
        guard o["draft"] as? Bool != true, let tag = o["tag_name"] as? String, let page = (o["html_url"] as? String).flatMap(URL.init(string:)),
              page.scheme == "https", page.host == "github.com", DownloadPolicy.isRepositoryPath(page.path) else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard AppUpdate.isSafeVersion(version) else { return nil }
        let assets: [ReleaseAsset] = (o["assets"] as? [[String: Any]] ?? []).compactMap { a in
            guard let name = a["name"] as? String, isSafeName(name), let link = (a["browser_download_url"] as? String).flatMap(URL.init(string:)),
                  DownloadPolicy.isReleaseLink(link, tag: tag), link.lastPathComponent == name else { return nil }
            let digest = (a["digest"] as? String).flatMap { $0.hasPrefix("sha256:") ? String($0.dropFirst(7)).lowercased() : nil }
            return ReleaseAsset(name: name, url: link, size: a["size"] as? Int ?? 0, sha256: digest.flatMap { isHex64($0) ? $0 : nil })
        }
        return ReleaseInfo(tag: tag, version: version, prerelease: o["prerelease"] as? Bool == true, pageURL: page, assets: assets,
                           publishedAt: o["published_at"] as? String, notes: ReleaseNotes.summary(o["body"] as? String))
    }

    static func isSafeName(_ name: String) -> Bool {
        name.count <= 128 && !name.contains("..") && name.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
    }

    static func isHex64(_ text: String) -> Bool { text.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil }

    /// The highest version the channel allows. Order in the list does not matter; ties keep the first.
    public static func newest(in releases: [ReleaseInfo], channel: UpdateChannel) -> ReleaseInfo? {
        releases.filter { channel == .latest || !$0.prerelease }
            .reduce(nil as ReleaseInfo?) { best, next in best.map { UpdateVersion.isNewer(next.version, than: $0.version) ? next : $0 } ?? next }
    }

    public static func newest(_ data: Data, channel: UpdateChannel) -> ReleaseInfo? { newest(in: parse(data), channel: channel) }
}

/// `SHA256SUMS.txt` as the release workflow writes it (`<64 hex>  <file name>`, `shasum` and `sha256sum` style, optional `*` before the name).
public enum Checksums {
    public enum Verdict: Equatable { case ok, mismatch, missing }

    public static func parse(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for raw in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let hash = String(line[..<space]).lowercased()
            var name = line[space...].trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            if ReleaseFeed.isHex64(hash), !name.isEmpty, result[name] == nil { result[name] = hash }
        }
        return result
    }

    /// `.missing` when there is no sums file or it has no line for the file: nothing may be installed then.
    public static func verify(sums: String?, name: String, actualHex: String) -> Verdict {
        guard let sums, let expected = parse(sums)[name] else { return .missing }
        return expected == actualHex.lowercased() ? .ok : .mismatch
    }
}

public enum InstallKind: String, Equatable {
    case windowsInstaller, windowsZip, homebrew, macApp, linux, unknown
}

public enum UpdateOS: Equatable { case macOS, windows, linux }

/// What "Update now" does for one install and one release. The Windows installer is run by the tray (C#); the CLI and the macOS app
/// only describe or open things.
public enum UpdateAction: Equatable {
    case upToDate
    /// Download `QuotaPilot-Setup-x64.exe`, verify it against `SHA256SUMS.txt` of the same release, run it with `/SILENT`.
    case windowsInstaller(installer: URL, sums: URL)
    /// Windows zip install: no self-update.
    case windowsZip(page: URL)
    case brew(command: String, page: URL)
    /// A pre-release (Homebrew only carries stable) or an app that is not a Homebrew install and has no macOS app in the release.
    case releasePage(page: URL, brewNote: Bool)
    case linuxDownload(url: URL?, command: String, page: URL)
}

public enum UpdatePlan {
    public static let brewCommand = "brew upgrade dwagwd/quotapilot/quotapilot"
    public static let installerName = "QuotaPilot-Setup-x64.exe"
    public static let sumsName = "SHA256SUMS.txt"

    public static func linuxAssetName(arch: String) -> String { "quotapilot-linux-\(arch == "arm64" || arch == "aarch64" ? "arm64" : "x64").tar.gz" }

    /// Where the install lives: from the path of the running program (tray `QuotaPilot.exe`, `quotapilot`, or the app's executable).
    public static func detect(os: UpdateOS, executablePath: String, fileExists: (String) -> Bool) -> InstallKind {
        switch os {
        case .windows:
            let path = executablePath.replacingOccurrences(of: "/", with: "\\")
            var folders: [String] = []
            if let cut = path.lastIndex(of: "\\") {
                let dir = String(path[..<cut]); folders.append(dir)
                // The command-line tool sits in <app>\cli\ next to nothing else; the uninstaller is in <app>.
                if dir.lowercased().hasSuffix("\\cli"), let up = dir.lastIndex(of: "\\") { folders.append(String(dir[..<up])) }
            }
            return folders.contains { fileExists($0 + "\\unins000.exe") } ? .windowsInstaller : .windowsZip
        case .macOS:
            // Only a copy inside the Cellar of the quotapilot formula (or behind its `opt` link) is Homebrew's; any other file under
            // /opt/homebrew or /usr/local is somebody else's, and `brew upgrade` would update a different copy or fail.
            let lower = executablePath
            if Uninstaller.homebrewInstall(executable: lower, fileExists: fileExists) { return .homebrew }
            return lower.contains(".app/Contents/") ? .macApp : .unknown
        case .linux:
            return .linux
        }
    }

    public static func plan(for release: ReleaseInfo, current: String, kind: InstallKind, arch: String = "x64") -> UpdateAction {
        guard UpdateVersion.isNewer(release.version, than: current) else { return .upToDate }
        switch kind {
        case .windowsInstaller:
            if let installer = release.asset(named: installerName), let sums = release.asset(named: sumsName) {
                return .windowsInstaller(installer: installer.url, sums: sums.url)
            }
            return .releasePage(page: release.pageURL, brewNote: false)
        case .windowsZip:
            return .windowsZip(page: release.pageURL)
        case .homebrew:
            // Homebrew's formula only follows stable releases.
            return release.prerelease ? .releasePage(page: release.pageURL, brewNote: false) : .brew(command: brewCommand, page: release.pageURL)
        case .macApp, .unknown:
            return .releasePage(page: release.pageURL, brewNote: !release.prerelease)
        case .linux:
            let asset = release.asset(named: linuxAssetName(arch: arch))
            let name = asset?.name ?? linuxAssetName(arch: arch)
            let command = asset.map { "curl -fLO \($0.url.absoluteString) && tar -xzf \(name)" } ?? "tar -xzf \(name)"
            return .linuxDownload(url: asset?.url, command: command, page: release.pageURL)
        }
    }
}

/// The outcome of one check, as `quotapilot update check` prints it.
public struct UpdateCheckResult: Equatable {
    public let current: String
    public let channel: UpdateChannel
    public let latest: ReleaseInfo?
    public let kind: InstallKind
    public let action: UpdateAction

    public var isNewer: Bool { latest.map { UpdateVersion.canCompare(current) && UpdateVersion.isNewer($0.version, than: current) } ?? false }

    public init(current: String, channel: UpdateChannel, latest: ReleaseInfo?, kind: InstallKind, arch: String = "x64") {
        self.current = current; self.channel = channel; self.latest = latest; self.kind = kind
        if let latest, UpdateVersion.canCompare(current) { action = UpdatePlan.plan(for: latest, current: current, kind: kind, arch: arch) } else { action = .upToDate }
    }

    /// Plain-English lines for the terminal (the CLI is English only, like its other output).
    public func text() -> String {
        var lines = ["quotapilot \(current)", "channel: \(channel.rawValue)"]
        guard let latest else { return (lines + ["latest: none found on this channel"]).joined(separator: "\n") }
        lines.append("latest: \(latest.version)" + (latest.prerelease ? " (pre-release)" : ""))
        switch action {
        case .upToDate:
            lines.append(UpdateVersion.canCompare(current) ? "You are up to date." : "This is a development build; it does not compare versions.")
        case .windowsInstaller(let installer, _):
            lines.append("A newer version is available. In the Coderation tray: Settings > General > Update now.")
            lines.append("Or run \(UpdatePlan.installerName) from \(installer.absoluteString) (check it against \(UpdatePlan.sumsName) on the release page).")
        case .windowsZip(let page):
            lines.append("A newer version is available. This copy was not installed with the installer, so it cannot update itself.")
            lines.append("Download it from \(page.absoluteString)")
        case .brew(let command, let page):
            lines.append("A newer version is available. Update with:\n  \(command)")
            lines.append(page.absoluteString)
        case .releasePage(let page, let brewNote):
            lines.append("A newer version is available: \(page.absoluteString)")
            lines.append(brewNote ? "This release has no macOS app download. With Homebrew, run: \(UpdatePlan.brewCommand)"
                                  : "Pre-releases are not in Homebrew; download from the page above.")
        case .linuxDownload(let url, let command, let page):
            lines.append("A newer version is available: \(page.absoluteString)")
            lines.append("Download: \(url?.absoluteString ?? "(no file for this CPU on the release page)")")
            lines.append("  \(command)")
        }
        return lines.joined(separator: "\n")
    }

    public func json(now: Date = Date()) -> [String: Any] {
        var object: [String: Any] = ["current": current, "channel": channel.rawValue, "installKind": kind.rawValue, "updateAvailable": isNewer,
                                     "latest": latest?.version ?? NSNull(), "prerelease": latest?.prerelease ?? NSNull(),
                                     "url": latest?.pageURL.absoluteString ?? NSNull(), "notes": latest?.notes ?? NSNull()]
        switch action {
        case .upToDate: object["action"] = "none"
        case .windowsInstaller(let installer, let sums): object["action"] = "windowsInstaller"; object["installerURL"] = installer.absoluteString; object["sumsURL"] = sums.absoluteString
        case .windowsZip: object["action"] = "downloadPage"
        case .brew(let command, _): object["action"] = "brew"; object["command"] = command
        case .releasePage(_, let brewNote): object["action"] = "releasePage"; if brewNote { object["command"] = UpdatePlan.brewCommand }
        case .linuxDownload(let url, let command, _): object["action"] = "download"; object["command"] = command; object["downloadURL"] = url?.absoluteString ?? NSNull()
        }
        return object
    }
}

/// The one request of an update check (blocking; used by the command-line tool and the macOS app's background queue).
public enum UpdateFetcher {
    public enum Failure: Error, Equatable { case network(String), status(Int), unreadable }

    /// Kept for the life of the process and never invalidated: on Linux x64, Foundation often aborts the program while it tears a session down
    /// ("_MultiHandle deallocated with non-zero retain count"), which ended about half of all `quotapilot update check` runs without an answer.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil; config.urlCache = nil
        return URLSession(configuration: config)
    }()

    public static func fetch(timeout: Double = 20, url: URL = ReleaseFeed.url) -> Result<[ReleaseInfo], Failure> {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("QuotaPilot", forHTTPHeaderField: "User-Agent")
        let done = DispatchSemaphore(value: 0)
        var result: Result<[ReleaseInfo], Failure> = .failure(.network("no answer"))
        let task = session.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error { result = .failure(.network(error.localizedDescription)) }
            else if status != 200 { result = .failure(.status(status)) }
            else if let data, data.count <= ReleaseFeed.maxBytes, (try? JSONSerialization.jsonObject(with: data)) != nil { result = .success(ReleaseFeed.parse(data)) }
            else { result = .failure(.unreadable) }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + timeout + 5) == .timedOut { task.cancel(); return .failure(.network("no answer")) }
        return result
    }
}

/// What the Settings page shows for one check result, in the person's language. The macOS app uses it directly; the tray has the same rules
/// in C# (`UpdateSummary`) and the same keys.
public struct UpdateSummary: Equatable {
    public let current: String
    public let channel: UpdateChannel
    public let latest: ReleaseInfo?
    public let lastChecked: Date?
    public let failed: Bool
    public let kind: InstallKind
    public let action: UpdateAction

    public init(current: String, channel: UpdateChannel, latest: ReleaseInfo?, lastChecked: Date?, failed: Bool, kind: InstallKind, arch: String = "x64") {
        self.current = current; self.channel = channel; self.latest = latest; self.lastChecked = lastChecked; self.failed = failed; self.kind = kind
        action = UpdateCheckResult(current: current, channel: channel, latest: latest, kind: kind, arch: arch).action
    }

    public var isNewer: Bool { action != .upToDate }
    public var canUpdateNow: Bool { isNewer }

    /// The "Latest version" value: the number, or a dash before the first check.
    public var latestText: String { latest?.version ?? "—" }

    /// The line under the buttons.
    public func status(_ l: L10n) -> String {
        if failed { return l.text("upd.failed") }
        if lastChecked == nil && latest == nil { return l.text("upd.never") }
        guard let latest else { return l.text("upd.noRelease") }
        if !UpdateVersion.canCompare(current) { return l.text("upd.devBuild") }
        return isNewer ? String(format: l.text("upd.newer"), latest.version) : l.text("upd.upToDate")
    }

    /// What "Update now" will do on this install (nil when there is nothing to update).
    public func how(_ l: L10n) -> String? {
        switch action {
        case .upToDate: return nil
        case .windowsInstaller: return l.text("upd.how.installer")
        case .windowsZip: return l.text("upd.how.zip")
        case .brew: return l.text("upd.how.brew")
        case .releasePage(_, let brewNote): return l.text(brewNote ? "upd.how.macApp" : "upd.how.prerelease")
        case .linuxDownload: return l.text("upd.how.linux")
        }
    }

    /// A command to show under the explanation, with a Copy button.
    public var command: String? {
        switch action {
        case .brew(let command, _): return command
        case .releasePage(_, true): return UpdatePlan.brewCommand
        case .linuxDownload(_, let command, _): return command
        default: return nil
        }
    }

    /// The page "Update now" opens when nothing is installed by the app.
    public var page: URL? {
        switch action {
        case .windowsZip(let page), .brew(_, let page), .releasePage(let page, _), .linuxDownload(_, _, let page): return page
        default: return latest?.pageURL
        }
    }
}
