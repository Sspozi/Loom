@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class WallpaperTests: XCTestCase {
    private let four = "[\"#7FA381\", \"#FFF5C5\", \"#336F55\", \"#FBE37D\"]"

    private final class Stage {
        private let session: LoomLayoutSession
        let painter: Painter

        init(_ source: String) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
        }

        func set(_ slot: String, _ value: Value) { session.runtime.set(slot, value) }

        @discardableResult
        func nextFrame(at time: Double) -> Double? {
            let size = CGSize(width: 200, height: 200)
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: .clear)
        }
    }

    private func shot(_ body: String) throws -> Data {
        let screen = try Screen(document: LoomCompiler.compile("ZStack { \(body) }.fillWidth().fillHeight()"), title: "", size: CGSize(width: 100, height: 100), state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["wallpaper.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    private func wallpaper(_ fields: [String: Value]) throws -> Wallpaper? {
        Wallpaper(.record(LoomRecord(fields.merging(["type": "wallpaper"]) { $1 })), try Palette(file: nil, name: "Day"))
    }

    private func swirl(_ phase: Int, duration: Double = 0.5) throws -> Wallpaper {
        try XCTUnwrap(try wallpaper(["colors": .list(["#7FA381", "#FFF5C5", "#336F55", "#FBE37D"]), "phase": .int(phase), "duration": .double(duration)]))
    }

    func testThePictureIsTheSharedPixelsInsideACopiedEdge() throws {
        let wallpaper = try swirl(3), motion = WallpaperMotion()
        let (picture, moving) = try XCTUnwrap(motion.picture(wallpaper, in: CGSize(width: 240, height: 120), at: 0))
        XCTAssertFalse(moving)
        XCTAssertEqual([picture.width, picture.height, picture.bgra.count], [18, 10, 18 * 10 * 4])
        let inner = LoomWallpaperGradient.pixels(width: 16, height: 8, rowBytes: 64, colors: wallpaper.colors, positions: LoomWallpaperGradient.positions(3))
        func pixel(_ bytes: [UInt8], _ width: Int, _ x: Int, _ y: Int) -> [UInt8] { Array(bytes[(y * width + x) * 4..<(y * width + x) * 4 + 4]) }
        for y in 0..<10 {
            for x in 0..<18 {
                XCTAssertEqual(pixel(picture.bgra, 18, x, y), pixel(inner, 16, min(15, max(0, x - 1)), min(7, max(0, y - 1))))
            }
        }
        XCTAssertEqual(picture.frame(over: CGRect(x: 0, y: 0, width: 240, height: 120)), CGRect(x: -15, y: -15, width: 270, height: 150))
    }

    func testAPhaseMorphsAndEndsOnItsOwnPicture() throws {
        let motion = WallpaperMotion(), size = CGSize(width: 200, height: 200)
        func bytes(_ phase: Int, _ time: Double) throws -> (bytes: [UInt8], moving: Bool) {
            let shown = try XCTUnwrap(motion.picture(try swirl(phase), in: size, at: time))
            return (shown.picture.bgra, shown.moving)
        }
        let first = try bytes(0, 10), start = try bytes(1, 11), middle = try bytes(1, 11.1), end = try bytes(1, 11.5)
        let still = try XCTUnwrap(WallpaperMotion().picture(try swirl(1), in: size, at: 0)).picture.bgra
        XCTAssertEqual([first.moving, start.moving, middle.moving, end.moving], [false, true, true, false])
        XCTAssertEqual(start.bytes, first.bytes)
        XCTAssertNotEqual(middle.bytes, first.bytes)
        XCTAssertNotEqual(middle.bytes, still)
        XCTAssertEqual(end.bytes, still)
        XCTAssertFalse(try XCTUnwrap(motion.picture(try swirl(2, duration: 0), in: size, at: 12)).moving)
        XCTAssertFalse(try XCTUnwrap(motion.picture(try swirl(3), in: CGSize(width: 200, height: 100), at: 13)).moving)
    }

    func testRetargetingStartsAtTheCurrentSwirlAndResizingKeepsItsClock() throws {
        let motion = WallpaperMotion(), square = CGSize(width: 200, height: 200), wide = CGSize(width: 300, height: 100)
        func frame(_ phase: Int, _ time: Double, _ size: CGSize) throws -> WallpaperMotion.Picture {
            try XCTUnwrap(motion.picture(try swirl(phase), in: size, at: time)).picture
        }
        _ = try frame(0, 0, square)
        _ = try frame(1, 1, square)
        let middle = try frame(1, 1.1, square)
        XCTAssertEqual(try frame(2, 1.1, square).bgra, middle.bgra)
        let resized = try frame(2, 1.2, wide)
        XCTAssertNotEqual(resized.height, middle.height)
        let end = try frame(2, 1.6, wide)
        XCTAssertNotEqual(resized.bgra, end.bgra)
        XCTAssertEqual(end.bgra, try XCTUnwrap(WallpaperMotion().picture(try swirl(2), in: wide, at: 0)).picture.bgra)
    }

    private func wallpaperStage() throws -> Stage {
        try Stage("""
        state phase = 0
        state shown = true
        ZStack { if shown { Rect().gradient(colors: \(four), type: "wallpaper", phase: phase).frame(width: 60, height: 60) } }
        """)
    }

    func testReduceMotionStopsTheSwirlAndDoesNotReplayIt() throws {
        let stage = try wallpaperStage()
        stage.nextFrame(at: 0)
        stage.set("phase", .int(1))
        XCTAssertNotNil(stage.nextFrame(at: 1))
        stage.painter.reducesMotion = true
        XCTAssertNil(stage.nextFrame(at: 1.1))
        stage.set("phase", .int(2))
        XCTAssertNil(stage.nextFrame(at: 1.2))
        stage.painter.reducesMotion = false
        XCTAssertNil(stage.nextFrame(at: 1.3))
        stage.set("phase", .int(3))
        XCTAssertNotNil(stage.nextFrame(at: 1.4))
    }

    func testOnlyAMorphAsksForFramesAndAHiddenWallpaperIsForgotten() throws {
        let stage = try wallpaperStage()
        XCTAssertNil(stage.nextFrame(at: 0))
        XCTAssertEqual(stage.painter.wallpapers.count, 1)
        stage.set("phase", .int(1))
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertNotNil(stage.nextFrame(at: 1.4))
        XCTAssertNil(stage.nextFrame(at: 1.5))
        stage.set("shown", .bool(false))
        XCTAssertNil(stage.nextFrame(at: 2))
        XCTAssertTrue(stage.painter.wallpapers.isEmpty)
    }

    func testOtherGradientsAndEmptyColorsAreNotWallpapers() throws {
        XCTAssertNil(try wallpaper(["colors": .list([])]))
        XCTAssertEqual(try wallpaper(["colors": .list([]), "pattern": "stars"])?.inks.count, 0)
        XCTAssertEqual(try wallpaper([:])?.inks.count, 1)
        XCTAssertNil(Wallpaper(.record(LoomRecord(["type": "radial", "colors": .list(["red", "blue"])])), try Palette(file: nil, name: "Day")))
    }

    func testOneAndTwoColorsAreAFillAndALinearGradient() throws {
        func rect(_ gradient: String) -> String { "Rect().\(gradient).frame(width: 80, height: 60)" }
        XCTAssertEqual(try shot(rect("gradient(colors: [\"#336F55\"], type: \"wallpaper\")")), try shot(rect("fill(\"#336F55\")")))
        let two = try shot(rect("gradient(colors: [\"#ff0000\", \"#0000ff\"], type: \"wallpaper\")"))
        XCTAssertEqual(two, try shot(rect("gradient(colors: [\"#0000ff\", \"#ff0000\"], start: [0.5, 1], end: [0.5, 0])")))
        XCTAssertNotEqual(two, try shot(rect("gradient(colors: [\"#ff0000\", \"#0000ff\"], type: \"wallpaper\", rotation: 90)")))
    }

    func testTheSwirlFollowsThePhaseTheCanvasAndTheCorners() throws {
        func swirl(_ options: String = "", _ modifiers: String = "") throws -> Data {
            try shot("Rect().gradient(colors: \(four), type: \"wallpaper\"\(options)).frame(width: 80, height: 60)\(modifiers)")
        }
        let plain = try swirl()
        XCTAssertNotEqual(plain, try shot("Rect().gradient(colors: \(four)).frame(width: 80, height: 60)"))
        XCTAssertEqual(plain, try swirl(", phase: 8"))
        XCTAssertEqual(plain, try swirl(", canvas: [80, 60]"))
        for other in [try swirl(", phase: 1"), try swirl(", canvas: \"screen\""), try swirl("", ".cornerRadius(20)"), try swirl("", ".opacity(0.5)")] { XCTAssertNotEqual(plain, other) }
        XCTAssertEqual(try swirl(", canvas: \"screen\""), try swirl(", canvas: [100, 100]"))
    }

    private func pattern(_ fields: [String: Value], colors: Int = 4, dark: Bool = false) -> WallpaperPattern {
        WallpaperPattern("stars", LoomRecord(fields), colors: colors, dark: dark)
    }

    func testAPatternIsMixedOnlyOverSeveralLightColors() {
        XCTAssertTrue(pattern([:]).blends)
        XCTAssertEqual(pattern([:]).opacity, 0.5)
        XCTAssertEqual(pattern(["intensity": .int(-30)]).opacity, 0.3)
        for plain in [pattern([:], colors: 1), pattern([:], colors: 0), pattern([:], dark: true), pattern(["invert": .bool(true)])] {
            XCTAssertFalse(plain.blends)
            XCTAssertEqual(plain.opacity, 1)
        }
        XCTAssertTrue(pattern(["invert": .bool(false)], dark: true).blends)
        XCTAssertTrue(pattern(["invert": .null]).blends)
    }

    func testTilesStartAtTheBottomOfTheWallpaper() {
        let picture = CGSize(width: 100, height: 200), frame = CGRect(x: 0, y: 0, width: 600, height: 300)
        XCTAssertEqual(pattern([:]).tiles(picture, in: frame), [0, 250, 500].map { CGRect(x: $0, y: -200, width: 250, height: 500) })
        XCTAssertEqual(pattern(["patternSize": .list([.int(200), .int(200)])]).tiles(picture, in: frame), [CGRect(x: 0, y: -200, width: 500, height: 500), CGRect(x: 500, y: -200, width: 500, height: 500)])
        XCTAssertEqual(pattern([:], colors: 0).tiles(picture, in: frame), [CGRect(x: 0, y: -350, width: 600, height: 1200)])
    }

    private func patterned(_ options: String, _ modifiers: String = "", colors: String = "[\"#6080a0\", \"#6080a0\"]") throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../media/fixtures/sample.jpg").standardizedFileURL
        try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent("stars.jpg"))
        try Data(#"{"stars": "stars.jpg"}"#.utf8).write(to: folder.appendingPathComponent("media.json"))
        let source = "ZStack { Rect().gradient(colors: \(colors), type: \"wallpaper\"\(options)).frame(width: 120, height: 100)\(modifiers) }.fillWidth().fillHeight()"
        try Data(source.utf8).write(to: folder.appendingPathComponent("wall.loom"))
        let picture = folder.appendingPathComponent("out.png")
        let options = try Options([folder.appendingPathComponent("wall.loom").path, "--media", folder.appendingPathComponent("media.json").path, "--size", "160x120", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try Data(contentsOf: picture)
    }

    func testThePatternFollowsItsOptions() throws {
        let plain = try patterned(""), mixed = try patterned(", pattern: \"stars\"")
        XCTAssertNotEqual(plain, mixed)
        XCTAssertEqual(plain, try patterned(", pattern: \"stars\", intensity: 0"))
        XCTAssertEqual(plain, try patterned(", pattern: \"missing\""))
        for options in [", intensity: 100", ", invert: true", ", patternSize: [300, 100]", ", canvas: [300, 300]"] {
            XCTAssertNotEqual(mixed, try patterned(", pattern: \"stars\"" + options), options)
        }
        XCTAssertNotEqual(mixed, try patterned(", pattern: \"stars\"", ".cornerRadius(30)"))
        XCTAssertNotEqual(mixed, try patterned(", pattern: \"stars\"", ".opacity(0.5)"))
        XCTAssertNotEqual(try patterned(", pattern: \"stars\"", colors: "[]"), try patterned("", ".hidden(true)"))
    }
}
