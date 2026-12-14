import XCTest
@testable import UsageCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pilot's drawing, the companion window's placement and settings (0.10.0 C2).
final class CompanionArtTests: XCTestCase {
    // MARK: Drawing data (portable)

    func testEveryMoodStaysOnTheCanvas() {
        for mood in CompanionMood.allCases {
            let drawing = CompanionDrawing.make(mood)
            XCTAssertGreaterThanOrEqual(drawing.shapes.count, 4, "\(mood)")
            for shape in drawing.shapes {
                XCTAssertTrue(shape.fill != nil || shape.stroke != nil, "\(mood): a shape that draws nothing")
                if shape.stroke != nil { XCTAssertGreaterThan(shape.lineWidth, 0, "\(mood)") }
                for p in shape.ops.flatMap(\.points) {
                    XCTAssertTrue((-0.5...100.5).contains(p.x) && (-0.5...100.5).contains(p.y), "\(mood): \(p) is off the canvas")
                }
            }
        }
    }

    /// The halo is the inverse luminance of the mark under it, in both appearances: yellow and orange marks get a dark rim, red and
    /// indigo marks a light one, whatever the appearance.
    func testHaloIsTheInverseLuminanceOfItsMark() throws {
        let coloured: Set<CompanionInk> = [.accent, .ground, .sweat, .sparkleA, .sparkleB, .sparkleC]
        for mood in CompanionMood.allCases {
            let shapes = CompanionDrawing.make(mood).shapes
            for (index, shape) in shapes.enumerated() {
                guard let halo = shape.stroke, halo == .haloLight || halo == .haloDark else { continue }
                let mark = shapes[index + 1]
                let ink = try XCTUnwrap([mark.fill, mark.stroke].compactMap { $0 }.first(where: coloured.contains))
                for appearance in CompanionAppearance.allCases {
                    let markLuma = CompanionPalette.color(ink, mood: mood, appearance: appearance).luminance
                    XCTAssertEqual(markLuma > CompanionDrawing.haloThreshold, halo == .haloDark, "\(mood) \(ink) \(appearance): rim must be the opposite tone of the mark")
                }
            }
        }
        XCTAssertEqual(CompanionDrawing.haloInk(for: .sparkleA, mood: .celebrating), .haloDark, "yellow gets a dark rim")
        XCTAssertEqual(CompanionDrawing.haloInk(for: .accent, mood: .alert), .haloDark, "orange gets a dark rim in light mode too")
        XCTAssertEqual(CompanionDrawing.haloInk(for: .accent, mood: .worried), .haloLight, "red gets a light rim")
        XCTAssertEqual(CompanionDrawing.haloInk(for: .sweat, mood: .worried), .haloLight)
    }

    func testEveryMoodHasItsOwnPose() {
        let drawings = CompanionMood.allCases.map(CompanionDrawing.make)
        for (i, a) in drawings.enumerated() {
            for b in drawings[(i + 1)...] { XCTAssertNotEqual(a.shapes, b.shapes, "\(a.mood) and \(b.mood) draw the same") }
        }
        XCTAssertEqual(CompanionDrawing.pose(.cruising).degrees, 0)
        XCTAssertLessThan(CompanionDrawing.pose(.alert).degrees, 0)       // nose up
        XCTAssertGreaterThan(CompanionDrawing.pose(.worried).degrees, 0)  // nose down
        XCTAssertGreaterThan(CompanionDrawing.pose(.grounded).dy, 0)      // resting low, on the ground line
    }

    /// Unknown is grey everywhere, so it is never read as grounded (which keeps colour and sleeps).
    func testUnknownIsGreyAndGroundedIsNot() {
        for appearance in CompanionAppearance.allCases {
            let accent = CompanionPalette.color(.accent, mood: .unknown, appearance: appearance)
            XCTAssertEqual(accent.red, accent.green)   // systemGray
            for ink in [CompanionInk.outline, .eye, .ground] { XCTAssertEqual(CompanionPalette.color(ink, mood: .unknown, appearance: appearance), accent) }
            XCTAssertNotEqual(CompanionPalette.color(.accent, mood: .grounded, appearance: appearance), accent)
        }
        XCTAssertNotEqual(CompanionPalette.color(.outline, mood: .cruising, appearance: .light), CompanionPalette.color(.outline, mood: .cruising, appearance: .dark))
    }

    // MARK: Placement

    private let left = CompanionPlacement.Screen(key: "A", frame: CGRect(x: 0, y: 0, width: 1440, height: 875))
    private let right = CompanionPlacement.Screen(key: "B", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
    private let size = CGSize(width: 64, height: 64)

    func testFirstPlacementIsTheLowerRightCornerOfTheFirstScreen() {
        let frame = CompanionPlacement.frame(size: size, saved: [:], lastScreen: nil, screens: [left, right])
        XCTAssertEqual(frame, CGRect(x: 1440 - 64 - 24, y: 24, width: 64, height: 64))
    }

    func testRemembersOneSpotPerScreenAndPrefersTheLastScreen() {
        let onRight = CGRect(x: 1600, y: 500, width: 64, height: 64)
        let record = CompanionPlacement.record(frame: onRight, screens: [left, right])
        XCTAssertEqual(record?.key, "B")
        XCTAssertEqual(record?.offset, CGPoint(x: 160, y: 500))
        let saved = ["A": CGPoint(x: 100, y: 100), "B": CGPoint(x: 160, y: 500)]
        XCTAssertEqual(CompanionPlacement.frame(size: size, saved: saved, lastScreen: "B", screens: [left, right]).origin, CGPoint(x: 1600, y: 500))
        // The last screen is gone: the spot remembered for a connected screen is used.
        XCTAssertEqual(CompanionPlacement.frame(size: size, saved: saved, lastScreen: "B", screens: [left]).origin, CGPoint(x: 100, y: 100))
        // Only the unplugged screen had a spot: the default corner.
        XCTAssertEqual(CompanionPlacement.frame(size: size, saved: ["B": CGPoint(x: 160, y: 500)], lastScreen: "B", screens: [left]).origin,
                       CGPoint(x: 1440 - 64 - 24, y: 24))
    }

    func testAlwaysEndsFullyOnAVisibleScreen() {
        // A spot saved on a bigger resolution of the same screen.
        let frame = CompanionPlacement.frame(size: size, saved: ["A": CGPoint(x: 2000, y: 1200)], lastScreen: "A", screens: [left])
        XCTAssertTrue(left.frame.contains(frame), "\(frame)")
        // A larger size near the edge keeps its centre but stays on screen.
        let grown = CompanionPlacement.resized(CGRect(x: 1440 - 40, y: 0, width: 40, height: 40), to: CGSize(width: 96, height: 96), screens: [left])
        XCTAssertTrue(left.frame.contains(grown), "\(grown)")
        let middle = CompanionPlacement.resized(CGRect(x: 500, y: 500, width: 40, height: 40), to: CGSize(width: 96, height: 96), screens: [left])
        XCTAssertEqual(middle.midX, 520); XCTAssertEqual(middle.midY, 520)
    }

    func testADroppedWindowSettlesFullyOnAVisibleScreen() {
        // Left screen's visible frame stops below the menu bar (y 0...875 here); a drop over it moves down.
        let overMenuBar = CompanionPlacement.dropped(CGRect(x: 300, y: 850, width: 64, height: 64), screens: [left, right])
        XCTAssertEqual(overMenuBar, CGRect(x: 300, y: 875 - 64, width: 64, height: 64))
        // Straddling two displays: it settles on the one holding most of it.
        let straddling = CompanionPlacement.dropped(CGRect(x: 1420, y: 100, width: 64, height: 64), screens: [left, right])
        XCTAssertTrue(right.frame.contains(straddling), "\(straddling)")
        let inside = CGRect(x: 500, y: 500, width: 64, height: 64)
        XCTAssertEqual(CompanionPlacement.dropped(inside, screens: [left, right]), inside)
    }

    func testSpotsForgetTheLeastRecentlyUsedScreen() {
        var stored: [String: [Double]] = ["old": [1, 2]]   // written before the last-used time existed
        XCTAssertEqual(CompanionPlacement.spots(stored), ["old": CGPoint(x: 1, y: 2)])
        for i in 0..<8 { stored = CompanionPlacement.remember(stored, key: "s\(i)", offset: CGPoint(x: i, y: i), now: 100 + Double(i), limit: 8) }
        XCTAssertNil(stored["old"], "the never-used legacy entry goes first")
        XCTAssertEqual(stored.count, 8)
        stored = CompanionPlacement.remember(stored, key: "s0", offset: CGPoint(x: 9, y: 9), now: 200, limit: 8)   // s0 used again
        stored = CompanionPlacement.remember(stored, key: "new", offset: .zero, now: 201, limit: 8)
        XCTAssertNil(stored["s1"], "s1 is now the least recently used")
        XCTAssertEqual(stored["s0"], [9, 9, 200])
        XCTAssertNotNil(stored["new"])
        XCTAssertEqual(CompanionPlacement.spots(["bad": [.nan, 1], "short": [1]]), [:])
    }

    // MARK: Time-based changes and the reset log

    func testNextChangeIsTheEarliestTimeBasedEvent() {
        let now = 1_000.0
        var bridge = WindowItem(id: "claude:five_hour", name: "Claude", window: QuotaWindow(usedPercent: 30, windowDurationMins: 300, resetsAt: 9_000))
        bridge.observedAt = 900   // turns stale at 900 + 300 = 1200
        let codex = WindowItem(id: "codex:primary", name: "Codex", window: QuotaWindow(usedPercent: 100, windowDurationMins: 300, resetsAt: 1_100))
        XCTAssertEqual(Companion.nextChange(items: [bridge, codex], resets: [], now: now), 1_100)                   // the grounded window resets first
        XCTAssertEqual(Companion.nextChange(items: [bridge], resets: [], now: now), 1_200)                          // the reading ages out
        XCTAssertEqual(Companion.nextChange(items: [bridge], resets: [CompanionReset(windowID: "x", at: 850)], now: now), 1_150)   // celebration ends
        XCTAssertEqual(Companion.nextChange(items: [bridge], resets: [], now: now, deadlines: [1_050]), 1_050)       // the Codex poll deadline
        XCTAssertNil(Companion.nextChange(items: [], resets: [CompanionReset(windowID: "x", at: 500)], now: now))   // nothing left to wait for
        // A boundary that equals now has not passed yet (the celebration lasts through its fifth minute): the caller must still wake after it.
        XCTAssertEqual(Companion.nextChange(items: [], resets: [CompanionReset(windowID: "x", at: 700)], now: now), 1_000)
        XCTAssertNil(Companion.nextChange(items: [], resets: [CompanionReset(windowID: "x", at: 699.9)], now: now))
    }

    /// The companion celebrates a reset whether or not reset notifications are on; only `toNotify` depends on the setting.
    func testResetLogKeepsResetsWithNotificationsOff() {
        for notify in [false, true] {
            var tracker = QuotaResetTracker(), log = CompanionResetLog()
            let start = 1_000_000.0
            XCTAssertEqual(log.observe([QuotaResetReading(id: "codex:primary", account: "A", used: 80, resetsAt: start + 100, observedAt: start)],
                                       tracker: &tracker, now: start, notify: notify), [])
            let after = start + 200
            let posted = log.observe([QuotaResetReading(id: "codex:primary", account: "A", used: 2, resetsAt: after + 18_000, observedAt: after)],
                                     tracker: &tracker, now: after, notify: notify)
            XCTAssertEqual(log.resets, [CompanionReset(windowID: "codex:primary", at: after, account: "A")], "notify \(notify)")
            XCTAssertEqual(posted.count, notify ? 1 : 0)
            _ = log.observe([], tracker: &tracker, now: after + CompanionMood.celebrationWindow + 1, notify: notify)
            XCTAssertEqual(log.resets, [], "a reset is kept only for the celebration window")
        }
    }

    // MARK: Golden drawing data (C4 ports these numbers)

    func testDrawingMatchesTheGoldenFixture() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/companion-drawing.txt")
        let current = CompanionDrawing.goldenText()
        if ProcessInfo.processInfo.environment["QUOTAPILOT_UPDATE_FIXTURES"] == "1" { try current.write(to: url, atomically: true, encoding: .utf8) }
        let golden = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\r\n", with: "\n")
        XCTAssertEqual(current, golden, "Pilot's drawing changed. If on purpose, regenerate with QUOTAPILOT_UPDATE_FIXTURES=1 and update the C# port.")
        for mood in CompanionMood.allCases { XCTAssertTrue(golden.contains("mood \(mood.rawValue) pose"), "\(mood)") }
    }

    // MARK: Settings and the first-run offer

    func testSettingsDefaultsAndEncoding() throws {
        var settings = WidgetSettings()
        XCTAssertFalse(settings.companionEnabled)                 // existing users: off
        XCTAssertEqual(settings.companionSizeValue, .medium)
        XCTAssertTrue(settings.companionOnTopEnabled)
        let plain = String(data: try JSONEncoder().encode(settings), encoding: .utf8) ?? ""
        XCTAssertFalse(plain.contains("companion"), "defaults are not written")
        settings.companionEnabled = true; settings.companionSizeValue = .large; settings.companionOnTopEnabled = false
        let back = try JSONDecoder().decode(WidgetSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(back.companionEnabled); XCTAssertEqual(back.companionSizeValue, .large); XCTAssertFalse(back.companionOnTopEnabled)
        XCTAssertEqual(settings.changedNames(from: WidgetSettings()), ["companion", "companionOnTop", "companionSize"])
        // Settings written by an older version (no companion keys) and an unknown size read as the defaults.
        let old = try JSONDecoder().decode(WidgetSettings.self, from: Data(#"{"language":"en","intervalValue":1,"intervalUnit":"hour","rateUnit":"hour","companionSize":"huge"}"#.utf8))
        XCTAssertFalse(old.companionEnabled); XCTAssertEqual(old.companionSizeValue, .medium)
        XCTAssertEqual(CompanionSize.parse(" L "), .large); XCTAssertEqual(CompanionSize.parse("s"), .small); XCTAssertNil(CompanionSize.parse("xl"))
        XCTAssertEqual(CompanionSize.allCases.map(\.points), [40, 64, 96])
    }

    /// `quotapilot config companion…` writes the shared settings the app reads (here an isolated home, so nothing real is touched).
    func testConfigCommandStoresTheCompanionSettings() throws {
        let cli = Bundle(for: CompanionArtTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent("quotapilot")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: cli.path), "the CLI is not built next to the tests")
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("qp-companion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func run(_ args: [String]) throws -> (Int32, String) {
            let process = Process(); process.executableURL = cli; process.arguments = args
            var env = ProcessInfo.processInfo.environment; env["QUOTAPILOT_HOME"] = home.path; process.environment = env
            let out = Pipe(); process.standardOutput = out; process.standardError = Pipe()
            try process.run(); process.waitUntilExit()
            return (process.terminationStatus, String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
        XCTAssertTrue(try run(["config"]).1.contains("companion: off (size medium, on top on, share image on reset on)"))
        XCTAssertEqual(try run(["config", "companion", "on"]).0, 0)
        XCTAssertEqual(try run(["config", "companion-size", "large"]).0, 0)
        XCTAssertEqual(try run(["config", "companion-on-top", "off"]).0, 0)
        XCTAssertEqual(try run(["config", "companion-share", "off"]).0, 0)
        XCTAssertTrue(try run(["config"]).1.contains("companion: on (size large, on top off, share image on reset off)"))
        XCTAssertEqual(try run(["config", "companion-share", "sometimes"]).0, 2)
        XCTAssertEqual(try run(["config", "companion-size", "huge"]).0, 2)
        XCTAssertEqual(try run(["config", "companion", "maybe"]).0, 2)
    }

    /// The launch check reads the preferences before launch writes `settings` and `lastRunVersion`; once they exist it never offers.
    func testOfferIsReadFromThePreferencesBeforeLaunchWritesThem() throws {
        let name = "qp-companion-offer-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(CompanionOffer.pending(in: defaults), "a fresh install")
        defaults.set("0.10.0", forKey: "lastRunVersion")   // what launch writes right after the check
        XCTAssertFalse(CompanionOffer.pending(in: defaults), "checked after launch wrote the version, it would never offer")
        defaults.removeObject(forKey: "lastRunVersion")
        defaults.set(true, forKey: "companionOffered")
        XCTAssertFalse(CompanionOffer.pending(in: defaults), "offered once")
        defaults.removeObject(forKey: "companionOffered")
        defaults.set(Data("{}".utf8), forKey: "settings")
        XCTAssertFalse(CompanionOffer.pending(in: defaults), "an existing install")
    }

    func testOnlyANewInstallIsOfferedTheCompanionOnce() {
        XCTAssertTrue(CompanionOffer.isNewInstall(hasSavedSettings: false, consentAsked: false, lastRunVersion: nil))
        XCTAssertFalse(CompanionOffer.isNewInstall(hasSavedSettings: true, consentAsked: false, lastRunVersion: nil))
        XCTAssertFalse(CompanionOffer.isNewInstall(hasSavedSettings: false, consentAsked: true, lastRunVersion: nil))
        XCTAssertFalse(CompanionOffer.isNewInstall(hasSavedSettings: false, consentAsked: false, lastRunVersion: "0.9.22"))
        XCTAssertTrue(CompanionOffer.shouldOffer(isNewInstall: true, alreadyOffered: false))
        XCTAssertFalse(CompanionOffer.shouldOffer(isNewInstall: true, alreadyOffered: true))
        XCTAssertFalse(CompanionOffer.shouldOffer(isNewInstall: false, alreadyOffered: false))
    }

    func testWindowStringsHaveEveryLanguage() {
        let codes = WidgetLanguage.allCases.filter { $0 != .system }.map(\.rawValue)
        XCTAssertEqual(codes.count, 10)
        for key in companionWindowTranslations.keys {
            for code in codes { XCTAssertFalse(L10n.table[key]?[code, default: ""].isEmpty ?? true, "\(key) \(code)") }
        }
        for code in codes {
            let l = L10n(WidgetLanguage(rawValue: code)!)
            XCTAssertTrue(l.text("companion.show").contains("Pilot"), code)
            XCTAssertTrue(l.text("companion.offerNote").contains(l.text("settings")), "offerNote names the Settings window in \(code)")
        }
    }

    // MARK: Snapshots (macOS): every mood, at each size, light and dark

    #if canImport(CoreGraphics) && canImport(ImageIO)
    /// RGBA bytes of an image, drawn into a known format.
    private func pixels(_ image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        data.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return data
    }

    func testSnapshotsOfEveryMoodSizeAndAppearance() throws {
        // QUOTAPILOT_COMPANION_SNAPSHOTS=<folder> also writes the PNGs (docs/screenshots/companion/ holds the committed set).
        let out = ProcessInfo.processInfo.environment["QUOTAPILOT_COMPANION_SNAPSHOTS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let out { try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true) }
        let scale = 2.0
        for size in CompanionSize.allCases {
            for appearance in CompanionAppearance.allCases {
                var seen: [CompanionMood: [UInt8]] = [:]
                for mood in CompanionMood.allCases {
                    let image = try XCTUnwrap(CompanionRenderer.image(mood: mood, points: size.points, appearance: appearance, scale: scale))
                    let side = Int(size.points * scale)
                    XCTAssertEqual(image.width, side); XCTAssertEqual(image.height, side)
                    let rgba = pixels(image)
                    let opaque = stride(from: 3, to: rgba.count, by: 4).filter { rgba[$0] > 0 }.count
                    let share = Double(opaque) / Double(side * side)
                    XCTAssertGreaterThan(share, 0.12, "\(mood) \(size) \(appearance): too little is drawn")
                    XCTAssertLessThan(share, 0.6, "\(mood) \(size) \(appearance): the background is not transparent")
                    for corner in [0, (side - 1) * 4, (side * (side - 1)) * 4, (side * side - 1) * 4] {
                        XCTAssertEqual(rgba[corner + 3], 0, "\(mood) \(size) \(appearance): a corner is painted")
                    }
                    for (other, bytes) in seen { XCTAssertNotEqual(bytes, rgba, "\(mood) and \(other) look the same at \(size) \(appearance)") }
                    seen[mood] = rgba
                    let png = try XCTUnwrap(CompanionRenderer.png(image))
                    XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
                    if let out { try png.write(to: out.appendingPathComponent("pilot-\(mood.rawValue)-\(size.rawValue)-\(appearance.rawValue).png")) }
                }
            }
            // Light and dark differ for every mood.
            for mood in CompanionMood.allCases {
                let light = pixels(try XCTUnwrap(CompanionRenderer.image(mood: mood, points: size.points, appearance: .light)))
                let dark = pixels(try XCTUnwrap(CompanionRenderer.image(mood: mood, points: size.points, appearance: .dark)))
                XCTAssertNotEqual(light, dark, "\(mood) \(size)")
            }
        }
        if let out { try XCTUnwrap(contactSheet()).write(to: out.appendingPathComponent("pilot-all-moods.png")) }
    }

    /// One picture of every mood at the large size: light appearance over white, dark appearance over near-black, and light appearance over
    /// a mid-grey (the case where the halo, not the appearance, keeps the marks readable), for the review.
    private func contactSheet() -> Data? {
        let cell = 112.0, scale = 2.0, moods = CompanionMood.allCases
        let width = Int(cell * Double(moods.count) * scale), height = Int(cell * 3 * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let rowWidth = cell * Double(moods.count)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: cell * 2, width: rowWidth, height: cell))
        context.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)); context.fill(CGRect(x: 0, y: cell, width: rowWidth, height: cell))
        context.setFillColor(CGColor(srgbRed: 0.56, green: 0.56, blue: 0.58, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: rowWidth, height: cell))
        for (i, mood) in moods.enumerated() {
            let x = Double(i) * cell + (cell - 96) / 2
            CompanionRenderer.draw(mood: mood, appearance: .light, in: context, rect: CGRect(x: x, y: cell * 2 + 8, width: 96, height: 96))
            CompanionRenderer.draw(mood: mood, appearance: .dark, in: context, rect: CGRect(x: x, y: cell + 8, width: 96, height: 96))
            CompanionRenderer.draw(mood: mood, appearance: .light, in: context, rect: CGRect(x: x, y: 8, width: 96, height: 96))
        }
        return context.makeImage().flatMap(CompanionRenderer.png)
    }
    #endif
}
