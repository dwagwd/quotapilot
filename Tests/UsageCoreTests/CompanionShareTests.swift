import XCTest
@testable import UsageCore
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

/// The companion's share image (0.10.0 C3): the text model (portable), the privacy boundary, the picture (macOS) and the command line.
final class CompanionShareTests: XCTestCase {
    override func setUp() { super.setUp(); IsolatedInstallSalt.begin() }
    override func tearDown() { IsolatedInstallSalt.end(); super.tearDown() }
    private let now = 1_000_000.0
    /// A machine-specific path for the privacy fixtures, built in pieces so the source holds no literal home path.
    private let homePath = "/" + "Users" + "/someone/"
    private func item(_ id: String, used: Double, mins: Int? = 300, name: String? = nil, plan: String? = nil, reached: Bool = false) -> WindowItem {
        var w = WindowItem(id: id, name: name ?? (id.hasPrefix("claude") ? "Claude" : "Codex"),
                           window: QuotaWindow(usedPercent: used, windowDurationMins: mins, resetsAt: now + 3600))
        w.planType = plan; w.limitReached = reached
        return w
    }
    private func state(_ items: [WindowItem], resets: [CompanionReset] = []) -> CompanionState { Companion.state(items: items, resets: resets, now: now) }
    private func english() -> L10n { L10n(.english) }

    // MARK: The text model

    func testResetHeadlinesNameTheAgentAndTheWindow() throws {
        let reset = [CompanionReset(windowID: "codex:primary", at: now - 10)]
        let weekly = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 1, mins: 10080)], resets: reset), language: english()))
        XCTAssertEqual(weekly.kind, .reset); XCTAssertEqual(weekly.mood, .celebrating)
        XCTAssertEqual(weekly.headline, "Codex weekly quota reset"); XCTAssertEqual(weekly.windowTag, "wk")
        let hours = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 1)], resets: reset), language: english()))
        XCTAssertEqual(hours.headline, "Codex 5-hour quota reset"); XCTAssertEqual(hours.windowTag, "5h")
        let generic = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 1, mins: nil)], resets: reset), language: english()))
        XCTAssertEqual(generic.headline, "Codex quota reset"); XCTAssertEqual(generic.windowTag, "")
        XCTAssertEqual(weekly.wordmark, "Coderation")
        XCTAssertEqual(weekly.address, "github.com/dwagwd/coderation", "the repository address the app already uses (ProjectLinks.repository)")
        XCTAssertEqual(weekly.address, (ProjectLinks.repository.host ?? "") + ProjectLinks.repository.path)
    }

    func testModelOnlyBucketsAreNotShared() {
        let reset = [CompanionReset(windowID: "codex_spark:primary", at: now - 10)]
        XCTAssertNil(CompanionShareContent.make(state([item("codex_spark:primary", used: 28)]), language: english()), "a model bucket (Spark) is not 'Codex 5h'")
        XCTAssertNil(CompanionShareContent.make(state([item("codex_spark:primary", used: 1)], resets: reset), language: english()))
        XCTAssertNil(CompanionShareContent.make(state([item("grok:session", used: 28)]), language: english()), "Grok's session usage is display-only")
        XCTAssertNotNil(CompanionShareContent.make(state([item("codex:primary", used: 28)]), language: english()))
        XCTAssertEqual(try? XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 1)], resets: [CompanionReset(windowID: "codex:primary", at: now - 10)]), language: english())).pill, "Reset")
        XCTAssertEqual(CompanionShareContent.make(state([item("codex:primary", used: 28)]), language: english())?.pill, "", "no pill on the status card: the headline has the window")
    }

    func testAModelBucketFallsBackToTheMainWindow() throws {
        func share(_ items: [WindowItem], resets: [CompanionReset] = []) -> CompanionState? {
            Companion.shareState(items: items, resets: resets, now: now)
        }
        // A Spark bucket is the tightest, the main Codex window is cruising: the card is made from the main window.
        let both = [item("codex_spark:primary", used: 95), item("codex:primary", used: 30, mins: 10080)]
        XCTAssertEqual(state(both).windowID, "codex_spark:primary")
        let fallback = try XCTUnwrap(share(both))
        XCTAssertEqual(fallback.windowID, "codex:primary"); XCTAssertEqual(fallback.mood, .cruising)
        XCTAssertEqual(CompanionShareContent.make(fallback, language: english())?.headline, "Codex wk: 70% left")
        // A reset of the bucket is not a reset of the main limit.
        let reset = share(both, resets: [CompanionReset(windowID: "codex_spark:primary", at: now - 10)])
        XCTAssertEqual(reset?.mood, .cruising)
        // Nothing but model buckets (or no reading): nothing to share.
        XCTAssertNil(share([item("codex_spark:primary", used: 50)]))
        XCTAssertNil(share([]))
        // The main window decides when it is the tightest.
        XCTAssertEqual(share([item("codex:primary", used: 90), item("codex_spark:primary", used: 10)])?.windowID, "codex:primary")
    }

    func testChineseHourTagIsTheFullWord() {
        XCTAssertEqual(L10n(.zhHant).companionWindowTag(300), "5小時")
        XCTAssertEqual(L10n(.zhHans).companionWindowTag(300), "5小时")
        XCTAssertEqual(L10n(.english).companionWindowTag(300), "5h")
        XCTAssertEqual(L10n(.japanese).companionWindowTag(300), "5" + L10n(.japanese).text("hourShort"))
    }

    func testTheOfferRule() throws {
        let celebrating = state([item("codex:primary", used: 1)], resets: [CompanionReset(windowID: "codex:primary", at: now - 10)])
        let cruising = state([item("codex:primary", used: 28)])
        let spark = state([item("codex_spark:primary", used: 1)], resets: [CompanionReset(windowID: "codex_spark:primary", at: now - 10)])
        func show(_ s: CompanionState, pending: Bool = true, enabled: Bool = true, shown: Bool = true, sleeping: Bool = false) -> Bool {
            CompanionShareOffer.shouldShow(pending: pending, enabled: enabled, pilotShown: shown, sleeping: sleeping, state: s, language: english())
        }
        XCTAssertTrue(show(celebrating))
        XCTAssertFalse(show(celebrating, pending: false), "once per reset: nothing pending")
        XCTAssertFalse(show(celebrating, enabled: false), "the setting is off")
        XCTAssertFalse(show(celebrating, shown: false), "Pilot is hidden")
        XCTAssertFalse(show(celebrating, sleeping: true))
        XCTAssertFalse(show(cruising), "only while celebrating")
        XCTAssertFalse(show(spark), "nothing to share for a model bucket")
        XCTAssertFalse(CompanionShareOffer.shouldHide(state: celebrating)); XCTAssertTrue(CompanionShareOffer.shouldHide(state: cruising))
    }

    func testOnDemandHeadlineIsTheShareLeft() throws {
        let cruising = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 28)]), language: english()))
        XCTAssertEqual(cruising.kind, .status); XCTAssertEqual(cruising.headline, "Codex 5h: 72% left")
        let worried = try XCTUnwrap(CompanionShareContent.make(state([item("claude:five_hour:primary", used: 93)]), language: english()))
        XCTAssertEqual(worried.headline, "Claude 5h: 7% left")
        let grounded = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 40, reached: true)]), language: english()))
        XCTAssertEqual(grounded.headline, "Codex 5h: limit reached")
        XCTAssertNil(CompanionShareContent.make(state([]), language: english()), "no fresh reading: nothing to share")
        XCTAssertEqual(cruising.accessibilityLabel, "Share image: Codex 5h: 72% left")
    }

    func testEveryLanguageHasEveryShareString() throws {
        let codes = WidgetLanguage.allCases.filter { $0 != .system }.map(\.rawValue)
        XCTAssertEqual(codes.count, 10)
        for key in companionShareTranslations.keys {
            for code in codes { XCTAssertFalse(L10n.table[key]?[code, default: ""].isEmpty ?? true, "\(key) \(code)") }
        }
        for code in codes {
            let l = L10n(WidgetLanguage(rawValue: code)!)
            let reset = [CompanionReset(windowID: "codex:primary", at: now - 10)]
            for content in [CompanionShareContent.make(state([item("codex:primary", used: 1, mins: 10080)], resets: reset), language: l),
                            CompanionShareContent.make(state([item("codex:primary", used: 1)], resets: reset), language: l),
                            CompanionShareContent.make(state([item("codex:primary", used: 1, mins: nil)], resets: reset), language: l),
                            CompanionShareContent.make(state([item("codex:primary", used: 28)]), language: l),
                            CompanionShareContent.make(state([item("codex:primary", used: 40, reached: true)]), language: l)] {
                let content = try XCTUnwrap(content, code)
                XCTAssertTrue(content.headline.contains("Codex"), "\(code): \(content.headline)")
                XCTAssertFalse(content.headline.contains("{"), "\(code): an unfilled placeholder in \(content.headline)")
                XCTAssertFalse(content.headline.contains("  "), "\(code): \(content.headline)")
            }
            let status = try XCTUnwrap(CompanionShareContent.make(state([item("codex:primary", used: 28)]), language: l))
            XCTAssertTrue(status.headline.contains("72"), "\(code): the share left is in \(status.headline)")
            XCTAssertTrue(status.accessibilityLabel.contains(status.headline), code)
            for key in ["share.menu", "share.copy", "share.save", "share.close", "share.offer", "share.offerSetting"] {
                XCTAssertFalse(l.text(key).isEmpty, "\(key) \(code)")
            }
        }
    }

    // MARK: Privacy

    /// The strings the picture is drawn from, for fixtures that carry an account e-mail, plan ids, paths, model names, token counts and a
    /// project name in every field a window has. None of it may appear, in any language and for any mood.
    func testTheImageTextHoldsNoAccountPlanPathTokenModelOrProject() throws {
        let secrets = ["person@example.com", "acct_9f3a77c1", "plus_secret_plan", homePath + "Projects/ledger", "gpt-5.3-codex-spark",
                       "Project Ledger", "1234567 tokens", "ledger"]
        let dirty = secrets.joined(separator: " ")
        var fixtures: [(String, [WindowItem], [CompanionReset])] = []
        for (id, mins, used, reached) in [("codex:primary", 300, 28.0, false), ("codex:gpt-5.3-codex-spark-person@example.com" + homePath + "ledger", 10080, 92.0, false),
                                          ("claude:seven_day:primary:Project Ledger", 10080, 60.0, true), ("antigravity:main:acct_9f3a77c1", 300, 10.0, false),
                                          ("cursor:monthly:plus_secret_plan", 43200, 55.0, false)] as [(String, Int, Double, Bool)] {
            fixtures.append((id, [item(id, used: used, mins: mins, name: dirty, plan: "plus_secret_plan", reached: reached)], []))
            fixtures.append((id + " reset", [item(id, used: 1, mins: mins, name: dirty, plan: "plus_secret_plan")],
                             [CompanionReset(windowID: id + "|acct_9f3a77c1", at: now - 10)]))
        }
        var checked = 0
        for code in WidgetLanguage.allCases.filter({ $0 != .system }).map(\.rawValue) {
            let l = L10n(WidgetLanguage(rawValue: code)!)
            for (label, items, resets) in fixtures {
                let content = try XCTUnwrap(CompanionShareContent.make(state(items, resets: resets), language: l), "\(code) \(label)")
                let text = (content.strings + [content.accessibilityLabel]).joined(separator: "\n")
                for secret in secrets { XCTAssertFalse(text.localizedCaseInsensitiveContains(secret), "\(code) \(label): \"\(secret)\" in the image text") }
                for fragment in ["@", "token", "spark", "gpt", "plan", "~", "acct", homePath] {
                    XCTAssertFalse(text.localizedCaseInsensitiveContains(fragment), "\(code) \(label): \"\(fragment)\" in \(text)")
                }
                // Only a fixed agent name, a short tag, a whole percent, the wordmark and the address are ever drawn.
                XCTAssertTrue(["Codex", "Claude", "Antigravity", "Grok Build"].contains { content.headline.contains($0) }, "\(code) \(label): \(content.headline)")
                XCTAssertEqual(content.strings.last, content.address); XCTAssertEqual(content.wordmark, "Coderation")
                checked += 1
            }
        }
        XCTAssertEqual(checked, 10 * 10)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    // MARK: The picture (macOS)

    private func rgba(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return data
    }
    private func content(_ items: [WindowItem], resets: [CompanionReset] = [], language: WidgetLanguage = .english) throws -> CompanionShareContent {
        try XCTUnwrap(CompanionShareContent.make(state(items, resets: resets), language: L10n(language)))
    }
    private var resetContent: CompanionShareContent {
        get throws { try content([item("codex:primary", used: 1, mins: 10080)], resets: [CompanionReset(windowID: "codex:primary", at: now - 10)]) }
    }
    private var statusContent: CompanionShareContent { get throws { try content([item("codex:primary", used: 28)]) } }

    func testSizesAreTheSocialCardAndTheSquare() throws {
        let wide = try XCTUnwrap(CompanionShareRenderer.image(try resetContent, appearance: .light))
        XCTAssertEqual(wide.width, 1200); XCTAssertEqual(wide.height, 630)
        let square = try XCTUnwrap(CompanionShareRenderer.image(try resetContent, appearance: .light, format: .square))
        XCTAssertEqual(square.width, 1080); XCTAssertEqual(square.height, 1080)
        let big = try XCTUnwrap(CompanionShareRenderer.image(try resetContent, appearance: .dark, scale: 2))
        XCTAssertEqual(big.width, 2400)
        let png = try XCTUnwrap(CompanionShareRenderer.pngData(try resetContent, appearance: .light))
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertLessThan(png.count, 250_000, "a share image stays small")
    }

    func testTheImageIsOpaqueAndHasContent() throws {
        for appearance in CompanionAppearance.allCases {
            for format in CompanionShareFormat.allCases {
                let image = try XCTUnwrap(CompanionShareRenderer.image(try resetContent, appearance: appearance, format: format))
                let bytes = rgba(image)
                XCTAssertTrue(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 }, "\(appearance) \(format): not fully opaque")
                // The background colour is in all four corners; the middle of the picture has something else (Pilot, the plate, text).
                let corner = Array(bytes[0..<4])
                let different = stride(from: 0, to: bytes.count, by: 4).filter { Array(bytes[$0..<$0 + 4]) != corner }.count
                XCTAssertGreaterThan(Double(different) / Double(image.width * image.height), 0.12, "\(appearance) \(format): too little is drawn")
                for point in [(0, 0), (image.width - 1, 0), (0, image.height - 1), (image.width - 1, image.height - 1)] {
                    let o = (point.1 * image.width + point.0) * 4
                    XCTAssertEqual(Array(bytes[o..<o + 4]), corner, "\(appearance) \(format): a corner is not background")
                }
            }
        }
    }

    func testLightDarkResetAndOnDemandAllDiffer() throws {
        func picture(_ c: CompanionShareContent, _ a: CompanionAppearance, _ f: CompanionShareFormat = .wide) throws -> [UInt8] {
            rgba(try XCTUnwrap(CompanionShareRenderer.image(c, appearance: a, format: f)))
        }
        let reset = try resetContent, status = try statusContent
        XCTAssertNotEqual(try picture(reset, .light), try picture(reset, .dark))
        XCTAssertNotEqual(try picture(status, .light), try picture(status, .dark))
        XCTAssertNotEqual(try picture(reset, .light), try picture(status, .light), "celebrating and on-demand look the same")
        XCTAssertNotEqual(try picture(reset, .dark), try picture(status, .dark))
        XCTAssertNotEqual(try picture(reset, .light, .wide).count, try picture(reset, .light, .square).count)
        // The same content draws the same picture twice (no clock, no randomness).
        XCTAssertEqual(try picture(reset, .light), try picture(reset, .light))
        // Moods differ from each other on the same text.
        var worried = status; worried.mood = .worried
        XCTAssertNotEqual(try picture(status, .light), try picture(worried, .light))
    }

    /// Every headline of every language, agent and format breaks only at word boundaries: no Latin word is split, and none of the CJK or
    /// Korean words below is cut in two. (CoreText's own breaking is used; only a one-word last line is moved, at a space.)
    func testHeadlinesBreakOnlyAtWordBoundaries() throws {
        let agents = ["codex:primary", "claude:five_hour:primary", "antigravity:main", "cursor:monthly"]
        let cjkWords = ["時間", "小時", "小时", "시간", "使用", "週間", "使用枠", "한도", "上限"]
        var checked = 0
        for language in WidgetLanguage.allCases where language != .system {
            let l = L10n(language)
            let spaced = ![WidgetLanguage.japanese, .zhHant, .zhHans].contains(language)
            for id in agents {
                for (mins, used, reached, resetNow) in [(10080, 1.0, false, true), (300, 1.0, false, true), (nil as Int?, 1.0, false, true), (300, 0.0, false, true), (300, 0.0, false, false), (300, 28.0, false, false), (300, 40.0, true, false)] {
                    let resets = resetNow ? [CompanionReset(windowID: id, at: now - 10)] : []
                    let headline = try XCTUnwrap(CompanionShareContent.make(state([item(id, used: used, mins: mins, reached: reached)], resets: resets), language: l)).headline
                    for format in CompanionShareFormat.allCases {
                        let block = CompanionShareRenderer.headlineBlock(headline, format: format)
                        let lines = block.lineStrings
                        if !spaced, lines.count > 1 {
                            // Chinese and Japanese: more than one line only when even the smallest size is too wide for one.
                            XCTAssertGreaterThan(CompanionShareRenderer.lineWidth(headline, size: format == .wide ? 34 : 40), block.width, "\(language) \(format): wrapped although one line fits: \(lines)")
                        }
                        XCTAssertEqual(lines.joined().replacingOccurrences(of: " ", with: ""), headline.replacingOccurrences(of: " ", with: ""), "\(language) \(format) \(headline): the lines are the headline")
                        XCTAssertLessThanOrEqual(lines.count, 3, "\(language) \(format) \(headline)")
                        let ns = headline as NSString
                        var boundary = 0
                        for line in lines.dropLast() {
                            boundary += (line as NSString).length
                            guard boundary > 0, boundary < ns.length else { continue }
                            let before = ns.substring(with: NSRange(location: boundary - 1, length: 1)), after = ns.substring(with: NSRange(location: boundary, length: 1))
                            if spaced {
                                let atBoundary = before == " " || before == "-" || after == " "
                                XCTAssertTrue(atBoundary, "\(language) \(format): a word is split in \(lines)")
                            }
                            for word in cjkWords {
                                var from = 0
                                while from < ns.length {
                                    let r = ns.range(of: word, options: .literal, range: NSRange(location: from, length: ns.length - from))
                                    if r.location == NSNotFound { break }
                                    XCTAssertFalse(boundary > r.location && boundary < r.location + r.length, "\(language) \(format): \(word) is split in \(lines)")
                                    from = r.location + 1
                                }
                            }
                        }
                        // An orphan: a last line of one word under a headline of three or more words, when the line above could give one up.
                        if spaced, lines.count > 1, headline.split(separator: " ").count >= 3, let last = lines.last, let above = lines.dropLast().last,
                           !last.trimmingCharacters(in: .whitespaces).contains(" "), above.trimmingCharacters(in: .whitespaces).contains(" ") {
                            let tail = (above.trimmingCharacters(in: .whitespaces).split(separator: " ").last.map(String.init) ?? "") + " " + last.trimmingCharacters(in: .whitespaces)
                            let fits = CompanionShareRenderer.lineWidth(tail, size: block.fontSize) <= block.width
                            XCTAssertFalse(fits, "\(language) \(format): an orphan last word in \(lines)")
                        }
                        checked += 1
                    }
                }
            }
        }
        XCTAssertEqual(checked, 10 * 4 * 7 * 2)
    }

    func testLongAndCJKHeadlinesStayInsideTheCard() throws {
        // A headline far longer than any real one still draws (smaller, then an ellipsis) without leaving the picture.
        var long = try resetContent
        long.headline = String(repeating: "Codex weekly quota reset ", count: 8)
        let image = try XCTUnwrap(CompanionShareRenderer.image(long, appearance: .light))
        XCTAssertEqual(image.width, 1200)
        for language in [WidgetLanguage.japanese, .zhHant, .korean, .german] {
            let c = try content([item("claude:seven_day:primary", used: 1, mins: 10080)], resets: [CompanionReset(windowID: "claude:seven_day:primary", at: now - 10)], language: language)
            XCTAssertNotNil(CompanionShareRenderer.image(c, appearance: .dark, format: .square), "\(language)")
        }
    }

    /// QUOTAPILOT_SHARE_SNAPSHOTS=<folder> also writes the example pictures (docs/screenshots/companion/share-*.png holds the committed set).
    func testWriteTheExamplePicturesWhenAsked() throws {
        guard let folder = ProcessInfo.processInfo.environment["QUOTAPILOT_SHARE_SNAPSHOTS"] else { throw XCTSkip("QUOTAPILOT_SHARE_SNAPSHOTS is not set") }
        let out = URL(fileURLWithPath: folder, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let japanese = try content([item("claude:seven_day:primary", used: 1, mins: 10080)], resets: [CompanionReset(windowID: "claude:seven_day:primary", at: now - 10)], language: .japanese)
        let examples: [(String, CompanionShareContent, CompanionAppearance, CompanionShareFormat)] = [
            ("share-reset-light", try resetContent, .light, .wide), ("share-reset-dark", try resetContent, .dark, .wide),
            ("share-status-light", try statusContent, .light, .wide), ("share-status-dark", try statusContent, .dark, .wide),
            ("share-reset-ja-light", japanese, .light, .wide), ("share-square-reset-dark", try resetContent, .dark, .square)]
        for (name, content, appearance, format) in examples {
            try XCTUnwrap(CompanionShareRenderer.pngData(content, appearance: appearance, format: format)).write(to: out.appendingPathComponent(name + ".png"))
        }
    }
    #endif

    // MARK: Command line

    /// `quotapilot companion --share` in a closed environment: a temporary state folder holding a fresh Claude status-line reading that
    /// carries an account e-mail, no Codex (an explicit dead path, so there is no fallback to the apps), a minimal PATH and a deadline.
    private func runCLI(_ arguments: [String], withClaudeReading: Bool, timeout: TimeInterval = 40, emptyHome: Bool = false, bridges: Bool = false, in home: URL) throws -> (out: String, err: String, status: Int32) {
        let cli = Bundle(for: CompanionShareTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("quotapilot binary not built next to the tests") }
        let state = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": home.path])
        try FileManager.default.createDirectory(at: state.appendingPathComponent("providers", isDirectory: true), withIntermediateDirectories: true)
        // emptyHome: nothing at all is written, not even settings, so the run is the first start on a new machine.
        if !emptyHome {
            var settings = WidgetSettings(); settings.agentLogs = false; settings.claudeDesktop = false
            if bridges { settings.options.bridges = true }
            try JSONEncoder().encode(settings).write(to: state.appendingPathComponent("cli-config.json"))
        }
        let claude = state.appendingPathComponent("providers/claude.json")
        if withClaudeReading {
            let t = Date().timeIntervalSince1970
            let json = """
            {"provider":"claude","account":"person@example.com","updatedAt":\(t),"limits":{"rateLimitsByLimitId":{
              "claude:five_hour":{"limitName":"Claude Code (person@example.com)","planType":"max_secret_plan","primary":{"usedPercent":28,"resetsAt":\(t + 3600),"windowDurationMins":300}}}}}
            """
            try Data(json.utf8).write(to: claude)
        } else { try? FileManager.default.removeItem(at: claude) }
        if emptyHome { try? FileManager.default.removeItem(at: state) }
        let process = Process(); process.executableURL = cli; process.arguments = arguments
        process.environment = ["QUOTAPILOT_HOME": home.path, "HOME": home.path, "CODEX_HOME": home.path + "/.codex", "CLAUDE_CONFIG_DIR": home.path + "/.claude",
                               "QUOTAPILOT_CODEX_PATH": home.path + "/no-such-codex", "PATH": "/usr/bin:/bin"]
        let out = Pipe(), err = Pipe(); process.standardOutput = out; process.standardError = err
        try process.run()
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        for (pipe, assign) in [(out, { outData = $0 }), (err, { errData = $0 })] as [(Pipe, (Data) -> Void)] {
            group.enter(); DispatchQueue.global().async { assign(pipe.fileHandleForReading.readDataToEndOfFile()); group.leave() }
        }
        if group.wait(timeout: .now() + timeout) == .timedOut { process.terminate(); XCTFail("quotapilot \(arguments.joined(separator: " ")) did not finish in \(timeout) s") }
        process.waitUntilExit()
        return (String(decoding: outData, as: UTF8.self), String(decoding: errData, as: UTF8.self), process.terminationStatus)
    }

    #if canImport(CoreGraphics) && canImport(ImageIO)
    func testChineseAndJapaneseHeadlinesAreNeverTreatedAsSpaced() {
        for text in ["Grok Build : 残り 100%", "Grok Build 每週 : 剩下 100%", "Grok Build 每周 : 剩余 100%"] { XCTAssertFalse(CompanionShareRenderer.isSpaced(text), text) }
        for text in ["Grok Build TUI weekly quota reset", "Grok Build 주간 한도 초기화"] { XCTAssertTrue(CompanionShareRenderer.isSpaced(text), text) }
    }
    #endif

    func testStatusTextShowsWholeAgentNames() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("status-names-\(UUID().uuidString)")
        let providers = Portable.stateDirectory(environment: ["QUOTAPILOT_HOME": home.path]).appendingPathComponent("providers", isDirectory: true)
        try FileManager.default.createDirectory(at: providers, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        // A reading written by an earlier release, under the old name.
        let t = Date().timeIntervalSince1970
        try Data("""
        {"provider":"cursor","account":"a","updatedAt":\(t),"limits":{"rateLimitsByLimitId":{"cursor:spend":{"limitId":"cursor:spend","limitName":"Cursor","primary":{"usedPercent":25}}}}}
        """.utf8).write(to: providers.appendingPathComponent("cursor.json"))
        let out = try runCLI(["status"], withClaudeReading: true, bridges: true, in: home).out
        XCTAssertTrue(out.contains("Grok Build "), out)
        XCTAssertFalse(out.contains("Cursor"), out)
        XCTAssertEqual(out.split(separator: "\n").filter { $0.hasPrefix("Grok Build ") }.count, 1, out)
    }

    func testStatusJSONEmitsNoUnrecognisedPlanText() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("plan-privacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let result = try runCLI(["status", "--json"], withClaudeReading: true, in: home)
        XCTAssertEqual(result.status, 0, result.err)
        for secret in ["max_secret_plan", "Max Secret Plan", "secret"] { XCTAssertFalse(result.out.contains(secret), "no private plan text in status --json") }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any])
        let claude = try XCTUnwrap((object["windows"] as? [[String: Any]])?.first { ($0["id"] as? String)?.hasPrefix("claude:") == true })
        XCTAssertTrue(claude["planType"] is NSNull); XCTAssertTrue(claude["planName"] is NSNull)
    }

    /// An empty QUOTAPILOT_HOME is the whole world of the run: the agent logs, the Claude desktop file and the app log of the real account
    /// are never read (on macOS the account's own folder is not `$HOME`), so `status`, `budget` and `doctor` end in seconds, not minutes.
    func testStatusBudgetAndDoctorInAnEmptyHomeFinishQuicklyWithoutReadingTheRealHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("empty-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertEqual(Portable.userHome(environment: ["QUOTAPILOT_HOME": home.path]).path, home.path)
        XCTAssertEqual(Portable.userHome(environment: [:]).path, FileManager.default.homeDirectoryForCurrentUser.path)
        XCTAssertEqual(Portable.userHome(environment: ["QUOTAPILOT_HOME": ""]).path, FileManager.default.homeDirectoryForCurrentUser.path)
        for command in [["status", "--json"], ["budget"], ["doctor"]] {
            let started = Date()
            let result = try runCLI(command, withClaudeReading: false, timeout: 20, emptyHome: true, in: home)
            let elapsed = Date().timeIntervalSince(started)
            XCTAssertLessThan(elapsed, 8, "quotapilot \(command.joined(separator: " ")) in an empty home took \(elapsed) s")
            XCTAssertTrue([0, 1].contains(result.status), "\(command): \(result.err)")
        }
    }

    func testCLIShareWritesTheImageOnMacAndFailsCleanlyOtherwise() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("companion-share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = home.appendingPathComponent("share.png")
        #if canImport(CoreGraphics) && canImport(ImageIO)
        let ok = try runCLI(["companion", "--share", file.path, "--light"], withClaudeReading: true, in: home)
        XCTAssertEqual(ok.status, 0, ok.err)
        XCTAssertTrue(ok.out.contains("Claude 5h: 72% left"), ok.out)
        for secret in ["person@example.com", "secret_plan", "max_secret"] {
            XCTAssertFalse(ok.out.contains(secret), "the command prints no account or plan"); XCTAssertFalse(ok.err.contains(secret))
        }
        let png = try Data(contentsOf: file)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 1200); XCTAssertEqual(image.height, 630)
        // Square and dark are options; a missing file name is a usage error; no reading means nothing to share (exit 3, no file).
        let square = home.appendingPathComponent("square.png")
        XCTAssertEqual(try runCLI(["companion", "--share", square.path, "--square", "--dark"], withClaudeReading: true, in: home).status, 0)
        let squareImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(try XCTUnwrap(CGImageSourceCreateWithData(try Data(contentsOf: square) as CFData, nil)), 0, nil))
        XCTAssertEqual(squareImage.width, 1080); XCTAssertEqual(squareImage.height, 1080)
        XCTAssertEqual(try runCLI(["companion", "--share"], withClaudeReading: true, in: home).status, 2)
        let none = home.appendingPathComponent("none.png")
        let empty = try runCLI(["companion", "--share", none.path], withClaudeReading: false, in: home)
        XCTAssertEqual(empty.status, 3); XCTAssertFalse(FileManager.default.fileExists(atPath: none.path))
        XCTAssertEqual(try runCLI(["companion", "--share", home.appendingPathComponent("no/such/folder/x.png").path], withClaudeReading: true, in: home).status, 1)
        // Existing files are never replaced without --force; only a regular .png; a symlink never, even with --force; mode 0644.
        let before = try Data(contentsOf: file)
        XCTAssertEqual(try runCLI(["companion", "--share", file.path], withClaudeReading: true, in: home).status, 2, "an existing file needs --force")
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try runCLI(["companion", "--share", file.path, "--force", "--dark"], withClaudeReading: true, in: home).status, 0)
        XCTAssertNotEqual(try Data(contentsOf: file), before, "--force replaced it")
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        let notes = home.appendingPathComponent("notes.txt"); try Data("keep me".utf8).write(to: notes)
        XCTAssertEqual(try runCLI(["companion", "--share", notes.path, "--force"], withClaudeReading: true, in: home).status, 2, "not a .png")
        XCTAssertEqual(try String(contentsOf: notes, encoding: .utf8), "keep me")
        let link = home.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: notes)
        XCTAssertEqual(try runCLI(["companion", "--share", link.path, "--force"], withClaudeReading: true, in: home).status, 2, "never through a symlink")
        XCTAssertEqual(try String(contentsOf: notes, encoding: .utf8), "keep me")
        XCTAssertEqual((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)), notes.path)
        // Conflicting flags are usage errors.
        XCTAssertEqual(try runCLI(["companion", "--share", home.appendingPathComponent("c.png").path, "--json"], withClaudeReading: true, in: home).status, 2)
        XCTAssertEqual(try runCLI(["companion", "--share", home.appendingPathComponent("c.png").path, "--light", "--dark"], withClaudeReading: true, in: home).status, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("c.png").path))
        #else
        let result = try runCLI(["companion", "--share", file.path], withClaudeReading: true, in: home)
        XCTAssertEqual(result.status, 2); XCTAssertTrue(result.err.contains("macOS"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        #endif
    }

    func testTheOfferSitsAbovePilotBelowItAtTheTopAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875), bubble = CGSize(width: 180, height: 30)
        let normal = CompanionPlacement.offerFrame(size: bubble, beside: CGRect(x: 1300, y: 24, width: 64, height: 64), in: screen)
        XCTAssertEqual(normal.minY, 94); XCTAssertEqual(normal.maxX, 1364, "right edges line up")
        let top = CompanionPlacement.offerFrame(size: bubble, beside: CGRect(x: 600, y: 840, width: 64, height: 64 - 30), in: screen)
        XCTAssertLessThan(top.maxY, 840, "no room above: below Pilot")
        let left = CompanionPlacement.offerFrame(size: bubble, beside: CGRect(x: 0, y: 400, width: 40, height: 40), in: screen)
        XCTAssertGreaterThanOrEqual(left.minX, 4, "never off the left edge")
        for frame in [normal, top, left] { XCTAssertTrue(screen.contains(frame)) }
    }

    #if !os(Windows)
    func testTheShareFileIsWrittenSafely() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-file-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("a.png").path
        let image = Data([0x89, 0x50, 0x4E, 0x47])
        try CompanionShareFile.write(image, to: target, force: false)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target)), image)
        let mode = (try FileManager.default.attributesOfItem(atPath: target)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(mode, 0o600, "owner-only, whatever the umask")
        XCTAssertThrowsError(try CompanionShareFile.write(Data("new".utf8), to: target, force: false)) { XCTAssertEqual($0 as? CompanionShareFile.Failure, .exists) }
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: target)), image)
        try CompanionShareFile.write(Data("forced".utf8), to: target, force: true)
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "forced")
        // A file that appears after the check was planned (here: after the bytes are written) is not replaced without force.
        let late = dir.appendingPathComponent("late.png").path
        XCTAssertThrowsError(try CompanionShareFile.write(image, to: late, force: false, beforePlacing: { try? Data("planted".utf8).write(to: URL(fileURLWithPath: late)) })) {
            XCTAssertEqual($0 as? CompanionShareFile.Failure, .exists)
        }
        XCTAssertEqual(try String(contentsOfFile: late, encoding: .utf8), "planted")
        // A symlink planted at the last moment is neither followed nor replaced, with or without force.
        let secret = dir.appendingPathComponent("secret.txt"); try Data("secret".utf8).write(to: secret)
        let link = dir.appendingPathComponent("link.png").path
        for force in [false, true] {
            XCTAssertThrowsError(try CompanionShareFile.write(image, to: link, force: force, beforePlacing: {
                try? FileManager.default.removeItem(atPath: link); try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: secret.path)
            })) { XCTAssertEqual($0 as? CompanionShareFile.Failure, .isSymlink, "force \(force)") }
            XCTAssertEqual(try String(contentsOf: secret, encoding: .utf8), "secret")
        }
        XCTAssertThrowsError(try CompanionShareFile.write(image, to: dir.path, force: true)) { _ in }
        XCTAssertThrowsError(try CompanionShareFile.write(image, to: dir.appendingPathComponent("no/such/x.png").path, force: false)) {
            if case .io = $0 as? CompanionShareFile.Failure ?? .exists {} else { XCTFail("a missing folder is an I/O error") }
        }
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix(".quotapilot-share-") }
        XCTAssertEqual(leftovers, [], "no temporary file is left behind")
    }
    /// QP-A-9: the image is owner-only under umask 000 and 022, an existing private image stays private when it is overwritten, and a link at the target is refused.
    func testShareFileIsPrivateUnderEveryUmask() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-private-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func mode(_ path: String) throws -> Int { (try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
        let old = umask(0o000); defer { umask(old) }
        for (index, mask) in [mode_t(0o000), mode_t(0o022)].enumerated() {
            umask(mask)
            let target = dir.appendingPathComponent("p\(index).png").path
            try CompanionShareFile.write(Data("a".utf8), to: target, force: false)
            XCTAssertEqual(try mode(target), 0o600, "umask \(String(mask, radix: 8))")
            try CompanionShareFile.write(Data("b".utf8), to: target, force: true)
            XCTAssertEqual(try mode(target), 0o600, "a forced overwrite stays private")
            XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "b")
        }
        let link = dir.appendingPathComponent("link.png").path, other = dir.appendingPathComponent("other.png").path
        try Data("x".utf8).write(to: URL(fileURLWithPath: other))
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: other)
        XCTAssertThrowsError(try CompanionShareFile.write(Data("y".utf8), to: link, force: true)) { XCTAssertEqual($0 as? CompanionShareFile.Failure, .isSymlink) }
        XCTAssertEqual(try String(contentsOfFile: other, encoding: .utf8), "x")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".tmp") }, [], "no temporary file is left behind")
    }

    private func currentUmask() -> mode_t { let old = umask(0o022); umask(old); return old }
    #endif

    func testShareSettingDefaultsAndConfig() throws {
        var settings = WidgetSettings()
        XCTAssertTrue(settings.companionShareOnResetEnabled, "on by default")
        XCTAssertFalse((String(data: try JSONEncoder().encode(settings), encoding: .utf8) ?? "").contains("companionShare"), "the default is not written")
        settings.companionShareOnResetEnabled = false
        XCTAssertFalse(try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings)).companionShareOnResetEnabled)
        XCTAssertEqual(settings.changedNames(from: WidgetSettings()), ["companionShare"])
    }
}
