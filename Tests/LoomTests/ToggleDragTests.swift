import LoomCore
import XCTest

final class ToggleDragTests: XCTestCase {
    private func drag(on: Bool = false) -> LoomToggleDrag { LoomToggleDrag(at: CGPoint(x: 100, y: 50), shown: on, value: on) }

    func testAPressThatHardlyMovesIsNotADrag() {
        var d = drag()
        XCTAssertFalse(d.move(to: CGPoint(x: 102, y: 52), unit: 1))
        XCTAssertFalse(d.isDragged)
        XCTAssertEqual(d.offset, 0)
        XCTAssertTrue(d.move(to: CGPoint(x: 100, y: 53), unit: 1))
        XCTAssertFalse(d.side)
        XCTAssertEqual(d.offset, 0)
        XCTAssertTrue(d.move(to: CGPoint(x: 101, y: 50), unit: 1), "a drag stays one when it comes back")
    }

    func testTheSideChangesPastTheMiddleOfTheTravel() {
        for on in [false, true] {
            for (dx, unit, turned) in [(6.9, 1.0, false), (7, 1, false), (7.1, 1, true), (13.9, 2, false), (14.1, 2, true), (-40, 1, false)] {
                var d = drag(on: on)
                d.move(to: CGPoint(x: 100 + (on ? -dx : dx), y: 50), unit: unit)
                XCTAssertEqual(d.side, on != turned, "\(on) \(dx) \(unit)")
                XCTAssertEqual(d.turns(to: d.side, from: on), turned, "\(on) \(dx) \(unit)")
            }
        }
    }

    func testAMirroredSwitchTurnsOnTowardsItsLeft() {
        var d = drag()
        d.move(to: CGPoint(x: 90, y: 50), unit: 1, mirrored: true)
        XCTAssertTrue(d.side)
        d.move(to: CGPoint(x: 110, y: 50), unit: 1, mirrored: true)
        XCTAssertFalse(d.side)
        XCTAssertLessThan(d.offset, 0)
    }

    func testTheKnobGivesWayButStaysCloseToItsSide() {
        var d = drag()
        var last: CGFloat = 0
        for dx in stride(from: 3.0, through: 7, by: 1) {
            d.move(to: CGPoint(x: 100 + dx, y: 50), unit: 1)
            XCTAssertEqual(d.offset, 3 * dx / (dx + 3), accuracy: 1e-9)
            XCTAssertGreaterThan(d.offset, last)
            last = d.offset
        }
        d.move(to: CGPoint(x: 114, y: 50), unit: 1)
        XCTAssertEqual(d.offset, 0, accuracy: 1e-9)
        d.move(to: CGPoint(x: 9999, y: 50), unit: 1)
        XCTAssertLessThan(d.offset, 3)
        d.move(to: CGPoint(x: -9999, y: 50), unit: 2)
        XCTAssertGreaterThan(d.offset, -6)
    }

    func testASwitchWithoutASizeStillFollowsTheDirection() {
        var d = drag()
        XCTAssertTrue(d.move(to: CGPoint(x: 104, y: 50), unit: 0))
        XCTAssertTrue(d.side)
        XCTAssertEqual(d.offset, 0)
    }

    func testAShownSideThatTheHostHasNotAnsweredYetIsTheOneToLeave() {
        var d = LoomToggleDrag(at: .zero, shown: true, value: false)
        d.move(to: CGPoint(x: -14, y: 0), unit: 1)
        XCTAssertFalse(d.side)
        XCTAssertTrue(d.turns(to: d.side, from: false))
        d.move(to: CGPoint(x: 1, y: 0), unit: 1)
        XCTAssertTrue(d.side)
        XCTAssertFalse(d.turns(to: d.side, from: false))
    }
}
