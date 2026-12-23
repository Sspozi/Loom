import Foundation
@testable import LoomUI
import XCTest

final class ReorderDragTests: XCTestCase {
    private func drag(from: Int = 1, range: ClosedRange<Int> = 0...4, horizontal: Bool = false, hold: Bool = false, grid: Bool = false, lazy: Bool = false) -> ReorderDrag {
        ReorderDrag(from: from, range: range, down: CGPoint(x: 20, y: 50), row: CGRect(x: 0, y: 40, width: 100, height: 40), horizontal: horizontal, hold: hold, grid: grid, lazy: lazy)
    }

    func testAListRowLiftsOnceThePointerLeavesIt() {
        var rows = drag()
        XCTAssertFalse(rows.startsLift(at: CGPoint(x: 500, y: 79)))
        XCTAssertTrue(rows.startsLift(at: CGPoint(x: 20, y: 80)))
        XCTAssertTrue(rows.startsLift(at: CGPoint(x: 20, y: 39)))
        var strip = drag(horizontal: true)
        XCTAssertFalse(strip.startsLift(at: CGPoint(x: 99, y: 500)))
        XCTAssertTrue(strip.startsLift(at: CGPoint(x: 100, y: 50)))
    }

    func testAGridCellLiftsAfterMoreThanFourPointsInAnyDirection() {
        var cell = drag(grid: true)
        XCTAssertFalse(cell.startsLift(at: CGPoint(x: 24, y: 50)))
        XCTAssertTrue(cell.startsLift(at: CGPoint(x: 23, y: 53)))
    }

    func testAHeldRowLiftsOnlyIfThePointerStayedStill() {
        var still = drag(hold: true)
        XCTAssertFalse(still.startsLift(at: CGPoint(x: 22, y: 48)))
        XCTAssertTrue(still.finishHold())
        XCTAssertEqual(still.down, CGPoint(x: 22, y: 48))
        var moved = drag(hold: true)
        XCTAssertFalse(moved.startsLift(at: CGPoint(x: 20, y: 90)))
        XCTAssertFalse(moved.finishHold())
        XCTAssertEqual(moved.down, CGPoint(x: 20, y: 50))
    }

    func testTheLiftedRowFollowsItsAxisAndStopsAtTheStartOfTheContent() {
        let current = CGPoint(x: 7, y: 40)
        XCTAssertEqual(drag().position(at: CGPoint(x: 90, y: 60.4), from: current, contentStart: nil), CGPoint(x: 7, y: 50))
        XCTAssertEqual(drag().position(at: CGPoint(x: 90, y: -90), from: current, contentStart: nil), CGPoint(x: 7, y: 0))
        XCTAssertEqual(drag().position(at: CGPoint(x: 90, y: -90), from: current, contentStart: -30), CGPoint(x: 7, y: -30))
        let strip = drag(horizontal: true)
        XCTAssertEqual(strip.position(at: CGPoint(x: -40, y: 0), from: current, contentStart: nil), CGPoint(x: -60, y: 40))
        XCTAssertEqual(strip.position(at: CGPoint(x: -40, y: 0), from: current, contentStart: 12), CGPoint(x: 12, y: 40))
    }

    func testAGridCellFollowsBothAxesFromWhereItWasLifted() {
        var cell = drag(grid: true)
        cell.lift(at: CGPoint(x: 10, y: 40))
        XCTAssertEqual(cell.position(at: CGPoint(x: -20, y: -20), from: .zero, contentStart: 0), CGPoint(x: -30, y: -30))
    }

    func testOnlyTheFirstStepOfAnOrdinaryRowSprings() {
        var row = drag()
        XCTAssertTrue(row.springsToPointer())
        XCTAssertFalse(row.springsToPointer())
        var cell = drag(grid: true), heldTab = drag(horizontal: true, hold: true), heldRow = drag(hold: true)
        XCTAssertFalse(cell.springsToPointer())
        XCTAssertFalse(heldTab.springsToPointer())
        XCTAssertTrue(heldRow.springsToPointer())
    }

    func testScrollingStartsOutsideTheVisibleFrame() {
        let frame = CGRect(x: 10, y: 100, width: 200, height: 300)
        XCTAssertEqual(drag().autoscroll(at: CGPoint(x: 0, y: 90), in: frame), -10)
        XCTAssertEqual(drag().autoscroll(at: CGPoint(x: 0, y: 100), in: frame), 0)
        XCTAssertEqual(drag().autoscroll(at: CGPoint(x: 0, y: 425), in: frame), 25)
        XCTAssertEqual(drag(horizontal: true).autoscroll(at: CGPoint(x: 0, y: 0), in: frame), -10)
        XCTAssertEqual(drag(horizontal: true).autoscroll(at: CGPoint(x: 215, y: 0), in: frame), 5)
    }

    func testADestinationStaysInTheMovableRange() {
        XCTAssertEqual(drag(from: 2, range: 1...3).destination(9) { _ in false }, 3)
        XCTAssertEqual(drag(from: 2, range: 1...3).destination(0) { _ in false }, 1)
    }

    func testALazyRowStopsBeforeTheFirstRowThatCannotMove() {
        var visited: [Int] = []
        let row = drag(from: 1, range: 0...9, lazy: true)
        XCTAssertEqual(row.destination(6) { visited.append($0); return $0 != 4 }, 3)
        XCTAssertEqual(visited, [2, 3, 4])
        XCTAssertEqual(row.destination(0) { _ in true }, 0)
        XCTAssertEqual(row.destination(1) { _ in XCTFail("Nothing lies between"); return true }, 1)
    }

    func testADragMovesFromWaitingToLanding() {
        var row = drag()
        XCTAssertFalse(row.isActive)
        row.lift(at: .zero)
        XCTAssertEqual(row.phase, .dragging)
        XCTAssertFalse(row.hasMoved)
        row.moveHole(to: 3)
        XCTAssertTrue(row.hasMoved)
        row.land()
        XCTAssertTrue(row.isActive)
        XCTAssertTrue(row.isLanding)
        row.moveHole(to: 1)
        XCTAssertFalse(row.hasMoved)
    }

    func testOnlyARowAtTheEdgeOfItsCardTakesTheCardCorners() {
        let card = CGRect(x: 0, y: 0, width: 100, height: 200)
        func shape(_ y: CGFloat, radius: CGFloat = 12) -> ReorderLiftShape {
            ReorderLiftShape(slot: CGRect(x: 0, y: y, width: 100, height: 40), card: card, cornerRadius: radius)
        }
        XCTAssertNil(shape(80).card)
        XCTAssertEqual(shape(0).card, card)
        XCTAssertEqual(shape(160).card, card.offsetBy(dx: 0, dy: -160))
        XCTAssertEqual(shape(0, radius: 500).radius, 50)
        XCTAssertNil(ReorderLiftShape(slot: card, card: nil, cornerRadius: 9).card)
        XCTAssertEqual(ReorderLiftShape(slot: card, card: nil, cornerRadius: 9).radius, 0)
    }

    func testVoiceOverOffersOnlyTheMovesThatStayInRange() {
        XCTAssertEqual(ReorderMove.available(from: 1, in: 0...2), [.back, .forward])
        XCTAssertEqual(ReorderMove.available(from: 0, in: 0...2), [.forward])
        XCTAssertEqual(ReorderMove.available(from: 2, in: 0...2), [.back])
        XCTAssertEqual(ReorderMove.available(from: 0, in: 0...0), [])
        XCTAssertEqual(ReorderMove.back.title(horizontal: false).fallback, "Move Up")
        XCTAssertEqual(ReorderMove.forward.title(horizontal: true).key, "VoiceOver.Common.MoveLater")
    }

    func testVoiceOverUsesLocalizedMoveNamesAndFallsBackOnlyForMissingKeys() {
        let strip = ReorderMove.actions(from: 2, in: 1...3, horizontal: true) { key in
            key == "VoiceOver.Common.MoveEarlier" ? "Früher" : key
        }
        XCTAssertEqual(strip.map(\.name), ["Früher", "Move Later"])
        XCTAssertEqual(strip.map(\.offset), [-1, 1])
        let list = ReorderMove.actions(from: 2, in: 1...3, horizontal: false) { key in
            key == "VoiceOver.Common.MoveUp" ? nil : ""
        }
        XCTAssertEqual(list.map(\.name), ["Move Up", ""])
    }

    func testVoiceOverRechecksTheCurrentRowAndRangeWhenInvoked() {
        let offered = ReorderMove.actions(from: 4, in: 4...6, horizontal: false) { _ in nil }
        XCTAssertEqual(offered.map(\.name), ["Move Down"])
        guard let action = offered.first else { return }
        XCTAssertEqual(ReorderMove.destination(from: 5, by: action.offset, in: 4...6), 6)
        XCTAssertNil(ReorderMove.destination(from: 5, by: action.offset, in: 4...5))
        XCTAssertNil(ReorderMove.destination(from: 6, by: action.offset, in: 4...6))
    }
}
