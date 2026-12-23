import LoomCore
import XCTest

final class PressTravelTests: XCTestCase {
    private let start = CGPoint(x: 40, y: 60)

    private func point(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
        CGPoint(x: start.x + dx, y: start.y + dy)
    }

    func testAPressBecomesADragAtItsThresholdAndStaysOne() {
        var press = LoomPressTravel(from: start)
        press.move(to: point(2, 2), threshold: LoomPressTravel.dragThreshold)
        XCTAssertFalse(press.isDrag)
        press.move(to: point(0, -3), threshold: LoomPressTravel.dragThreshold)
        XCTAssertTrue(press.isDrag)
        press.move(to: start, threshold: LoomPressTravel.dragThreshold)
        XCTAssertTrue(press.isDrag)
    }

    func testTheThresholdIsTheDistanceFromTheStart() {
        var press = LoomPressTravel(from: start)
        press.move(to: point(5, 0), threshold: 10)
        press.move(to: point(-5, 0), threshold: 10)
        XCTAssertFalse(press.isDrag)
        press.move(to: point(6, 8), threshold: 10)
        XCTAssertTrue(press.isDrag)
    }

    func testAPressThatDoesNotMoveIsNoDrag() {
        XCTAssertFalse(LoomPressTravel.reaches(start, from: start, threshold: 0))
        XCTAssertTrue(LoomPressTravel.reaches(point(0.5, 0), from: start, threshold: 0))
        XCTAssertFalse(LoomPressTravel.reaches(point(.nan, 0), from: start, threshold: 0))
    }

    func testTheThresholdMayBeNegativeHugeOrTiny() {
        XCTAssertTrue(LoomPressTravel.reaches(point(4, 0), from: start, threshold: -5))
        XCTAssertFalse(LoomPressTravel.reaches(CGPoint(x: 1e160, y: 0), from: .zero, threshold: 1e200))
        XCTAssertFalse(LoomPressTravel.reaches(CGPoint(x: 1e-201, y: 0), from: .zero, threshold: 1e-200))
    }

    func testALongPressStaysNearTheStartOnBothAxes() {
        var press = LoomPressTravel(from: start)
        press.move(to: point(2.5, 0), threshold: 3)
        XCTAssertFalse(press.allowsLongPress(at: point(2.5, 0)))
        XCTAssertTrue(press.allowsLongPress(at: point(2, -2)))
        press.move(to: point(4, 0), threshold: 3)
        XCTAssertFalse(press.allowsLongPress(at: start))
    }
}
