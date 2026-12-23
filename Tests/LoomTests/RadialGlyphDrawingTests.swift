import LoomGeometry
import LoomCore
import XCTest

final class RadialGlyphDrawingTests: XCTestCase {
    private func drawing(_ glyph: RadialGlyph, _ diameter: CGFloat = 50, inner: CGFloat = 20, cancelIcon: Bool = false) -> RadialGlyphDrawing {
        RadialGlyphDrawing(glyph, diameter: diameter, ringInnerRadius: inner, hasCancelIcon: cancelIcon)
    }

    func testACrossIsTwoStrokesThatFitInsideTheRing() {
        XCTAssertEqual(drawing(.fetching), .strokes([[LoomPoint(x: 18, y: 18), LoomPoint(x: 32, y: 32)], [LoomPoint(x: 32, y: 18), LoomPoint(x: 18, y: 32)]], width: 2))
        XCTAssertEqual(drawing(.fetching, 30), .strokes([[LoomPoint(x: 10.5, y: 10.5), LoomPoint(x: 19.5, y: 19.5)], [LoomPoint(x: 19.5, y: 10.5), LoomPoint(x: 10.5, y: 19.5)]], width: 2))
        XCTAssertEqual(drawing(.fetching, 10, inner: 1), .strokes([[LoomPoint(x: 5, y: 5), LoomPoint(x: 5, y: 5)], [LoomPoint(x: 5, y: 5), LoomPoint(x: 5, y: 5)]], width: 2))
    }

    func testACancelIconReplacesOnlyTheCross() {
        XCTAssertEqual(drawing(.fetching, cancelIcon: true), .cancelIcon)
        XCTAssertEqual(drawing(.impossible, cancelIcon: true), .none)
        XCTAssertEqual(drawing(.remote, cancelIcon: true), drawing(.remote))
        XCTAssertEqual(drawing(.icon("pause"), cancelIcon: true), .icon("pause"))
        XCTAssertEqual(drawing(.none), .none)
    }

    func testAnArrowIsAStemAndOneBentHead() {
        XCTAssertEqual(drawing(.remote), .strokes([[LoomPoint(x: 25, y: 17), LoomPoint(x: 25, y: 34)],
                                                   [LoomPoint(x: 17.5, y: 27.5), LoomPoint(x: 25, y: 35), LoomPoint(x: 32.5, y: 27.5)]], width: 2))
        guard case let .strokes(_, width) = drawing(.remote, 20) else { return XCTFail("an arrow is stroked") }
        XCTAssertEqual(width, 1.3)
    }

    func testACheckmarkIsOneLineAndGetsThickerWithItsSize() {
        for (diameter, width) in [(CGFloat(32), CGFloat(2)), (50, 2.5)] {
            let check = RadialProgressCheckmark(diameter: diameter)
            XCTAssertEqual(drawing(.success, diameter), .strokes([[check.tip, check.corner, check.start]], width: width))
        }
    }

    func testASmallPlayMarkShrinks() {
        XCTAssertEqual(drawing(.play), .play(origin: LoomPoint(x: 19, y: 16), scale: 1))
        XCTAssertEqual(drawing(.play, 25), .play(origin: LoomPoint(x: 6.5, y: 3.5), scale: 0.5))
    }
}
