import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class VectorGradientSpreadTests: XCTestCase {
    private let red: UInt32 = 0xff00_00ff, blue: UInt32 = 0x0000_ffff
    private let strip = CGRect(x: 0, y: 0, width: 60, height: 10)

    private func gradient(_ coords: [Float], radial: Bool = false, spread: UInt8, offsets: [Float] = [0, 1]) -> VectorGradient {
        var g = VectorGradient()
        g.radial = radial
        g.spread = spread
        g.coords = coords
        g.offsets = offsets
        g.colors = [red, blue]
        return g
    }

    private func check(_ found: [Float], _ expected: [Float], _ message: String = "", line: UInt = #line) {
        XCTAssertEqual(found.count, expected.count, message, line: line)
        for (a, b) in zip(found, expected) { XCTAssertEqual(a, b, accuracy: 1e-6, message, line: line) }
    }

    func testARepeatedGradientStartsAgainInEveryPeriodAndHoldsItsEdgeStops() throws {
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, 20, 0], spread: 2, offsets: [0.25, 0.5]), covering: strip))
        check(spread.offsets, [0, 0.25, 0.5, 1, 1, 1.25, 1.5, 2, 2, 2.25, 2.5, 3].map { $0 / 3 })
        XCTAssertEqual(spread.colors, [red, red, blue, blue, red, red, blue, blue, red, red, blue, blue])
        XCTAssertEqual(spread.start, CGPoint(x: 0, y: 0))
        XCTAssertEqual(spread.end, CGPoint(x: 60, y: 0))
    }

    func testAReflectedGradientTurnsAroundInEveryOddPeriod() throws {
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([20, 0, 40, 0], spread: 1, offsets: [0, 0.25]), covering: strip))
        check(spread.offsets, [0, 0.75, 1, 1, 1.25, 2, 2, 2.75, 3].map { $0 / 3 })
        XCTAssertEqual(spread.colors, [blue, blue, red, red, blue, blue, blue, blue, red])
        XCTAssertEqual(spread.start, CGPoint(x: 0, y: 0))
        XCTAssertEqual(spread.end, CGPoint(x: 60, y: 0))
        let repeated = try XCTUnwrap(VectorGradientSpread(gradient([20, 0, 40, 0], spread: 2, offsets: [0, 0.25]), covering: strip))
        XCTAssertEqual(repeated.colors, [red, blue, blue, red, blue, blue, red, blue, blue])
    }

    func testTheLineReachesEveryCornerOfTheArea() throws {
        let square = CGRect(x: -5, y: 10, width: 20, height: 20)
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, 10, 10], spread: 2), covering: square))
        XCTAssertEqual(spread.offsets.count, 6)
        XCTAssertEqual(spread.start, CGPoint(x: 0, y: 0))
        XCTAssertEqual(spread.end, CGPoint(x: 30, y: 30))
        let mirrored = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, -10, 10], spread: 2), covering: square))
        XCTAssertEqual(mirrored.start, CGPoint(x: 10, y: -10))
        XCTAssertEqual(mirrored.end, CGPoint(x: -20, y: 20))
    }

    func testRingsStartAtTheCenterAndReachTheFarthestCorner() throws {
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([0, 5, 20, 0, 5, 0], radial: true, spread: 1), covering: strip))
        XCTAssertEqual(spread.start, CGPoint(x: 0, y: 5))
        XCTAssertEqual(spread.end, CGPoint(x: 0, y: 5))
        XCTAssertEqual(spread.radius, 80)
        check(spread.offsets, [0, 0.25, 0.25, 0.5, 0.5, 0.75, 0.75, 1])
        XCTAssertEqual(spread.colors, [red, blue, blue, red, red, blue, blue, red])
        let far = try XCTUnwrap(VectorGradientSpread(gradient([-100, 5, 50, -100, 5, 0], radial: true, spread: 2), covering: strip))
        XCTAssertEqual(far.radius, 200, "rings outside the area still count from the center")
        XCTAssertEqual(far.offsets.count, 8)
        let column = CGRect(x: 0, y: 0, width: 10, height: 60)
        let below = try XCTUnwrap(VectorGradientSpread(gradient([5, 60, 20, 5, 60, 0], radial: true, spread: 2), covering: column))
        XCTAssertEqual(below.radius, 80)
    }

    func testAGradientWithoutLengthDrawsNothing() {
        XCTAssertNil(VectorGradientSpread(gradient([4, 4, 4, 4], spread: 2), covering: strip))
        XCTAssertNil(VectorGradientSpread(gradient([4, 4, 0, 4, 4, 0], radial: true, spread: 2), covering: strip))
        XCTAssertNotNil(VectorGradientSpread(gradient([4, 4, 4, 5], spread: 2), covering: strip))
    }

    func testVeryShortGradientsStopAfter256PeriodsOnEachSide() throws {
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([30, 0, 30.0625, 0], spread: 2), covering: strip))
        XCTAssertEqual(spread.offsets.count, 1024)
        XCTAssertEqual(spread.start, CGPoint(x: 14, y: 0))
        XCTAssertEqual(spread.end, CGPoint(x: 46, y: 0))
        let ring = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, 0.0625, 0, 0, 0], radial: true, spread: 2), covering: strip))
        XCTAssertEqual(ring.radius, 16)
    }

    func testAnAreaPastTheLastPeriodStillGetsOne() throws {
        let away = CGRect(x: 300, y: 0, width: 5, height: 5)
        let spread = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, 1, 0], spread: 2), covering: away))
        check(spread.offsets, [0, 1])
        XCTAssertEqual(spread.start, CGPoint(x: 300, y: 0))
        XCTAssertEqual(spread.end, CGPoint(x: 301, y: 0))
    }

    func testAGradientTooShortToCountItsPeriodsStillGetsOne() throws {
        let away = CGRect(x: 600, y: 0, width: 100, height: 100)
        for end: Float in [1e-18, -1e-18] {
            let spread = try XCTUnwrap(VectorGradientSpread(gradient([0, 0, end, 0], spread: 2), covering: away))
            check(spread.offsets, [0, 1])
            XCTAssertEqual(spread.colors, [red, blue])
        }
    }
}
