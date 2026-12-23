@testable import LoomCore
import XCTest

final class OverlayOptionsTests: XCTestCase {
    private let row = CGRect(x: 10, y: 100, width: 200, height: 30)

    func testMissingOptionsUseTheDefaults() {
        for value in [Value.null, .string("x"), .record([:]), .record(["then": .string("")])] {
            let options = LoomOverlayOptions(value)
            XCTAssertNil(options.then)
            XCTAssertEqual(options.elevation, 50)
            XCTAssertEqual(options.scale, 2)
            XCTAssertEqual(options.duration(fallback: 3), 3)
            XCTAssertEqual(options.size(fallback: row.size), row.size)
            XCTAssertEqual(options.center(in: row, rightToLeft: false), CGPoint(x: 110, y: 115))
        }
        let options = LoomOverlayOptions(.record(["then": .string("land"), "elevation": .int(20), "scale": .double(1.5), "duration": .int(-1)]))
        XCTAssertEqual(options.then, "land")
        XCTAssertEqual(options.elevation, 20)
        XCTAssertEqual(options.scale, 1.5)
        XCTAssertEqual(options.duration(fallback: 3), 0)
    }

    func testASizeIsOneNumberOrTwoSides() {
        func size(_ value: Value) -> CGSize { LoomOverlayOptions(.record(["size": value])).size(fallback: CGSize(width: 30, height: 20)) }
        XCTAssertEqual(size(.int(80)), CGSize(width: 80, height: 80))
        XCTAssertEqual(size(.int(-8)), .zero)
        XCTAssertEqual(size(.list([.int(40), .int(10)])), CGSize(width: 40, height: 10))
        XCTAssertEqual(size(.list([.int(40)])), CGSize(width: 40, height: 40))
        XCTAssertEqual(size(.list([.string("wide"), .int(10)])), CGSize(width: 30, height: 10))
        XCTAssertEqual(size(.list([])), CGSize(width: 30, height: 30))
        XCTAssertEqual(size(.string("big")), CGSize(width: 30, height: 20))
        XCTAssertEqual(size(.null), CGSize(width: 30, height: 20))
    }

    func testNumbersThatAreNotFiniteFallBackToTheDefaults() {
        for bad in [Value.double(.nan), .double(.infinity), .double(-.infinity), .string("inf")] {
            let options = LoomOverlayOptions(.record(["size": bad, "inset": bad, "anchor": .string("leading"), "elevation": bad, "scale": bad]))
            XCTAssertEqual(options.size(fallback: row.size), row.size)
            XCTAssertEqual(options.center(in: row, rightToLeft: false), CGPoint(x: 10, y: 115))
            XCTAssertEqual(options.elevation, 50)
            XCTAssertEqual(options.scale, 2)
            XCTAssertEqual(LoomOverlayOptions(.record(["size": .list([bad, .int(12)])])).size(fallback: row.size), CGSize(width: 200, height: 12))
            XCTAssertEqual(LoomOverlayOptions(.record(["size": .list([.int(12), bad])])).size(fallback: row.size), CGSize(width: 12, height: 12))
        }
    }

    func testTheAnchorFollowsTheReadingDirection() {
        func center(_ anchor: String, rightToLeft: Bool = false) -> CGPoint {
            LoomOverlayOptions(.record(["anchor": .string(anchor), "inset": .int(14)])).center(in: row, rightToLeft: rightToLeft)
        }
        XCTAssertEqual(center("leading"), CGPoint(x: 24, y: 115))
        XCTAssertEqual(center("trailing"), CGPoint(x: 196, y: 115))
        XCTAssertEqual(center("leading", rightToLeft: true), CGPoint(x: 196, y: 115))
        XCTAssertEqual(center("trailing", rightToLeft: true), CGPoint(x: 24, y: 115))
        XCTAssertEqual(center("top"), CGPoint(x: 110, y: 114))
        XCTAssertEqual(center("bottom"), CGPoint(x: 110, y: 116))
        XCTAssertEqual(center("elsewhere"), CGPoint(x: 110, y: 115))
    }

    func testARectangleNeedsFourFiniteNumbers() {
        XCTAssertEqual(LoomOverlayOptions.rect(.list([.int(1), .double(2.5), .int(3), .int(4)])), CGRect(x: 1, y: 2.5, width: 3, height: 4))
        XCTAssertNil(LoomOverlayOptions.rect(.list([.int(1), .int(2), .int(3)])))
        XCTAssertNil(LoomOverlayOptions.rect(.list([.int(1), .int(2), .int(3), .string("x")])))
        XCTAssertNil(LoomOverlayOptions.rect(.list([.int(1), .int(2), .int(3), .double(.nan)])))
        XCTAssertNil(LoomOverlayOptions.rect(.string("id")))
    }

    func testAFlightBendsAwayFromTheTargetAndAShortOneIsStraight() {
        let up = LoomParabola.points(from: CGPoint(x: 30, y: 270), to: CGPoint(x: 220, y: 60), elevation: 50)
        XCTAssertEqual(up.count, 10)
        XCTAssertEqual(up.first, CGPoint(x: 30, y: 270))
        XCTAssertEqual(up.last?.x ?? 0, 220, accuracy: 1e-9)
        XCTAssertEqual(up.last?.y ?? 0, 60, accuracy: 1e-9)
        XCTAssertGreaterThan(up[4].y, 270)
        let down = LoomParabola.points(from: CGPoint(x: 30, y: 60), to: CGPoint(x: 220, y: 270), elevation: 50)
        XCTAssertLessThan(down[3].y, 60)
        let short = LoomParabola.points(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 14, y: 12), elevation: 50, count: 3)
        XCTAssertEqual(short, [CGPoint(x: 10, y: 10), CGPoint(x: 12, y: 11), CGPoint(x: 14, y: 12)])
        XCTAssertNotEqual(LoomParabola.points(from: .zero, to: CGPoint(x: 5, y: 0), elevation: 50, count: 3)[1].y, 0)
        XCTAssertNotEqual(LoomParabola.points(from: .zero, to: CGPoint(x: 0, y: 5), elevation: 50, count: 3)[1].y, 2.5)
    }
}
