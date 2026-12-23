@testable import LoomCore
import XCTest

final class WheelAxisTests: XCTestCase {
    func testAGestureIsHeldBackForFourPointsAndThenPassedOnWhole() {
        var wheel = LoomWheelAxis()
        XCTAssertNil(wheel.move(dx: -2, dy: 1))
        XCTAssertNil(wheel.move(dx: -1.5, dy: 0))
        XCTAssertEqual(wheel.move(dx: -0.5, dy: 0), .init(axis: .horizontal, distance: -4))
        XCTAssertEqual(wheel.move(dx: 1, dy: -80), .init(axis: .horizontal, distance: 1))
    }

    func testTravelCountsBothWaysAndATieIsVertical() {
        var wheel = LoomWheelAxis()
        XCTAssertNil(wheel.move(dx: 3, dy: 0))
        XCTAssertEqual(wheel.move(dx: -3, dy: 5), .init(axis: .horizontal, distance: 0))
        wheel = LoomWheelAxis()
        XCTAssertEqual(wheel.move(dx: 9, dy: -9), .init(axis: .vertical, distance: -9))
    }

    func testAShortGestureIsDecidedWhenItEnds() {
        var wheel = LoomWheelAxis()
        XCTAssertNil(wheel.move(dx: 1, dy: 0))
        XCTAssertEqual(wheel.move(dx: 1, dy: 0, ended: true), .init(axis: .horizontal, distance: 2))
        wheel = LoomWheelAxis()
        XCTAssertEqual(wheel.move(dx: 0, dy: 0, ended: true)?.axis, .vertical)
    }
}
