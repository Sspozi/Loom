@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class MovingMaskTests: XCTestCase {
    private final class Stage {
        let session: LoomLayoutSession
        let painter: Painter
        let size: CGSize

        init(_ source: String, _ size: CGSize = CGSize(width: 200, height: 100)) throws {
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
            painter = Painter(type: type, images: images, document: session.runtime.document)
            self.size = size
        }

        func frame(at time: Double) -> Double? {
            painter.time = time
            return painter.paint(session.layout(in: size), size: size, background: Ink(1, 1, 1))
        }
    }

    private static var stage: Stage?
    private static var time = 0.0

    private func shot(_ source: String, at time: Double) throws -> Data {
        Self.stage = try Stage(source)
        Self.time = time
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            Self.stage = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, 200, 100, 1, { _, _, _, _ in _ = MovingMaskTests.stage?.frame(at: MovingMaskTests.time) },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testStripsCoverTheViewOnWholePixels() throws {
        let area = Area(left: 10.3, top: 5, right: 110.3, bottom: 25)
        let mask = try XCTUnwrap(LoomMovingMask("shimmer", width: 100, at: 0.8))
        let strips = MaskStrip.cut(mask, area, scale: 2, x: { $0 - 10.3 }, place: { $0 + 10.3 })
        XCTAssertEqual(strips.first?.area.left, 10.3)
        XCTAssertEqual(strips.last?.area.right, 110.3)
        XCTAssertEqual(strips.first?.area.right, 30.5)
        XCTAssertEqual(strips.last?.area.left, 90.5)
        XCTAssertEqual(strips.count, 2 * MaskStrip.steps + 2)
        for (a, b) in zip(strips, strips.dropFirst()) {
            XCTAssertEqual(a.area.right, b.area.left)
            XCTAssertEqual(a.area.right * 2, (a.area.right * 2).rounded())
        }
        XCTAssertEqual(try XCTUnwrap(strips.first).alpha, 0.35, accuracy: 1e-6)
        XCTAssertGreaterThan(try XCTUnwrap(strips.map(\.alpha).max()), 0.95)
        XCTAssertTrue(MaskStrip.cut(mask, Area(left: 5, top: 5, right: 5, bottom: 25), scale: 1, x: { $0 }, place: { $0 }).isEmpty)
        let narrow = MaskStrip.cut(try XCTUnwrap(LoomMovingMask("shimmer", width: 6, at: 0.8)), Area(left: 0, top: 0, right: 6, bottom: 6), scale: 1, x: { $0 }, place: { $0 })
        XCTAssertLessThanOrEqual(narrow.count, 6)
    }

    func testOnlyAMovingMaskOnScreenAsksForFrames() throws {
        func next(_ modifiers: String) throws -> Double? { try Stage("ZStack { Text(\"Thinking\")\(modifiers) }.frame(width: 200, height: 100)").frame(at: 0.4) }
        for mask in ["shimmer", "pending", "thinking"] { XCTAssertNotNil(try next(".mask(\"\(mask)\")"), mask) }
        XCTAssertNil(try next(""))
        XCTAssertNil(try next(".mask(\"circle\")"))
        XCTAssertEqual(try next(".mask(\"shimmer\").rotation(20)") != nil, loom_glass_supported())
        XCTAssertNil(try next(".mask(\"shimmer\").offset(x: 400)"))
    }

    func testAMaskFadesTheViewAndItsChildren() throws {
        func text(_ modifiers: String) -> String { "ZStack { Text(\"Thinking\").font(24)\(modifiers) }.frame(width: 200, height: 100)" }
        let plain = try shot(text(""), at: 0.8)
        for mask in ["shimmer", "pending", "thinking"] {
            XCTAssertNotEqual(plain, try shot(text(".mask(\"\(mask)\")"), at: 0.8), mask)
            XCTAssertNotEqual(try shot(text(".mask(\"\(mask)\")"), at: 0.3), try shot(text(".mask(\"\(mask)\")"), at: 0.6), mask)
        }
        XCTAssertEqual(plain, try shot(text(".mask([\"value\": \"pending\", \"alpha\": 1])"), at: 0.8))
        let row = "HStack { Rect().fill(\"red\").frame(width: 40, height: 40) Text(\"abc\") }"
        XCTAssertNotEqual(try shot(row, at: 0.8), try shot(row + ".mask(\"shimmer\")", at: 0.8))
        XCTAssertEqual(try shot(row + ".mask(\"shimmer\")", at: 0), try shot(row + ".opacity(0.35)", at: 0))
    }
}
