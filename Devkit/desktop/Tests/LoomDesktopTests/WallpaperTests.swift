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

    func testOnlyAMorphAsksForFramesAndAHiddenWallpaperIsForgotten() throws {
        let stage = try Stage("""
        state phase = 0
        state shown = true
        ZStack { if shown { Rect().gradient(colors: \(four), type: "wallpaper", phase: phase).frame(width: 60, height: 60) } }
        """)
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
}
