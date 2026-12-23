@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class ShimmerTests: XCTestCase {
    private func palette() throws -> Palette { try Palette(file: nil, name: "Day") }

    private func shimmer(_ fields: [String: Value], _ size: CGSize = CGSize(width: 100, height: 40)) throws -> Shimmer? {
        Shimmer(.record(LoomRecord(["type": "shimmer", "colors": .list(["#dddddd", "#ffffff"])].merging(fields) { $1 })), try palette(), size)
    }

    private func frame(_ source: String, at time: Double) throws -> Double? {
        let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try palette(), images: images), size = CGSize(width: 200, height: 200)
        let session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
        let painter = Painter(type: type, images: images, document: session.runtime.document)
        painter.time = time
        return painter.paint(session.layout(in: size), size: size, background: .clear)
    }

    func testColorsAndOptionsAreRead() throws {
        let day = try palette(), two = try XCTUnwrap(try shimmer([:])), three = try XCTUnwrap(try shimmer(["colors": .list(["#dddddd", "#ffffff", "#ff0000"]), "outside": "#0000ff"]))
        XCTAssertEqual([two.base, two.shine, two.fill], [Ink(rgb: 0xdddddd), Ink(rgb: 0xffffff), Ink(rgb: 0xdddddd)])
        XCTAssertFalse(two.cutout)
        XCTAssertEqual(three.fill, Ink(rgb: 0xff0000))
        XCTAssertEqual(three.outside, Ink(rgb: 0x0000ff))
        XCTAssertNil(try shimmer(["colors": .list(["#dddddd"])]))
        XCTAssertNil(try shimmer(["type": "radial"]))
        XCTAssertNil(Shimmer(.null, day, .zero))
    }

    func testBlocksWithinOneAreaSeeTheSameBand() throws {
        let area = Value.list([.int(300), .int(100)])
        let left = try XCTUnwrap(try shimmer(["band": .int(50), "within": area])), right = try XCTUnwrap(try shimmer(["band": .int(50), "within": area, "at": .list([.int(180), .int(20)])]))
        let a = try XCTUnwrap(left.band(at: 1.4)), b = try XCTUnwrap(right.band(at: 1.4))
        XCTAssertEqual(a.minX - 180, b.minX, accuracy: 1e-9)
        XCTAssertEqual(b.minY, -20)
        XCTAssertEqual(a.size, CGSize(width: 50, height: 100))
        XCTAssertEqual(try XCTUnwrap(left.band(at: 1)).maxX, 0)
    }

    func testFramesAreAskedForWhileABandMovesOnScreen() throws {
        func rect(_ options: String = "", _ modifiers: String = "") -> String {
            "ZStack { Rect().gradient(type: \"shimmer\", colors: [\"#dddddd\", \"#ffffff\"]\(options)).frame(width: 60, height: 60)\(modifiers) }.frame(width: 200, height: 200)"
        }
        XCTAssertEqual(try XCTUnwrap(try frame(rect(), at: 1.2)), 1.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try frame(rect(", static: true"), at: 1.2)), 1.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(try frame(rect(", static: true"), at: 2)), 1, accuracy: 1e-9)
        XCTAssertNil(try frame(rect("", ".offset(x: 135)"), at: 1.2))
    }

    private static var draw: () -> Void = {}

    private func shot(_ options: [String: Value] = [:], radius: Double = 0, at time: Double) throws -> Data {
        let size = CGSize(width: 100, height: 40)
        let shimmer = try XCTUnwrap(try shimmer(["colors": .list(["#dddddd", "#ff0000"]), "band": .int(40)].merging(options) { $1 }, size))
        Self.draw = {
            let canvas = Canvas(), bounds = CGRect(origin: .zero, size: size)
            canvas.fill(bounds, Ink(1, 1, 1))
            shimmer.paint(canvas, bounds, Radii(radius), at: time)
        }
        defer { Self.draw = {} }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, _, _ in ShimmerTests.draw() }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testTheBandCrossesTheBaseAndOutsideCoversTheCorners() throws {
        let bare = try shot(at: 1), middle = try shot(at: 1.5)
        XCTAssertNotEqual(bare, middle)
        XCTAssertEqual(middle, try shot(at: 3))
        XCTAssertEqual(bare, try shot(["static": .bool(true)], at: 2))
        XCTAssertNotEqual(middle, try shot(["vertical": .bool(true)], at: 1.5))
        XCTAssertNotEqual(middle, try shot(["colors": .list(["#dddddd", "#ff0000", "#0000ff"])], at: 1.5))
        XCTAssertNotEqual(middle, try shot(["within": .list([.int(100), .int(20)])], at: 1.5))
        XCTAssertNotEqual(middle, try shot(radius: 12, at: 1.5))
        XCTAssertNotEqual(middle, try shot(["outside": "#ffffff"], radius: 12, at: 1.5))
        XCTAssertEqual(middle, try shot(["outside": "clear"], radius: 12, at: 1.5))
    }
}
