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
        XCTAssertTrue(try run(["config"]).1.contains("companion: off (size medium, on top on)"))
        XCTAssertEqual(try run(["config", "companion", "on"]).0, 0)
        XCTAssertEqual(try run(["config", "companion-size", "large"]).0, 0)
        XCTAssertEqual(try run(["config", "companion-on-top", "off"]).0, 0)
        XCTAssertTrue(try run(["config"]).1.contains("companion: on (size large, on top off)"))
        XCTAssertEqual(try run(["config", "companion-size", "huge"]).0, 2)
        XCTAssertEqual(try run(["config", "companion", "maybe"]).0, 2)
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

    /// One picture of every mood at the large size, light row over a white strip and dark row over a dark strip, for the review.
    private func contactSheet() -> Data? {
        let cell = 112.0, scale = 2.0, moods = CompanionMood.allCases
        let width = Int(cell * Double(moods.count) * scale), height = Int(cell * 2 * scale)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)); context.fill(CGRect(x: 0, y: cell, width: cell * Double(moods.count), height: cell))
        context.setFillColor(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: cell * Double(moods.count), height: cell))
        for (i, mood) in moods.enumerated() {
            let x = Double(i) * cell + (cell - 96) / 2
            CompanionRenderer.draw(mood: mood, appearance: .light, in: context, rect: CGRect(x: x, y: cell + 8, width: 96, height: 96))
            CompanionRenderer.draw(mood: mood, appearance: .dark, in: context, rect: CGRect(x: x, y: 8, width: 96, height: 96))
        }
        return context.makeImage().flatMap(CompanionRenderer.png)
    }
    #endif
}
