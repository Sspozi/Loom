import Foundation
@testable import LoomUI
import XCTest

final class TextDropTests: XCTestCase {
    private let word = NSRange(location: 4, length: 3)

    func testOnlyAPlaceWithinTheDraggedTextIsInside() {
        XCTAssertEqual((3...8).filter { LoomTextDrop.isInside($0, dragged: word) }, [5, 6])
        XCTAssertFalse(LoomTextDrop.isInside(5, dragged: nil))
    }

    func testTextMovesWithinItsEditorAndIsCopiedFromElsewhere() {
        let both = LoomTextDropOffer(copy: true, move: true)
        XCTAssertEqual(LoomTextDrop.action(offer: both, fromSelf: true), .move)
        XCTAssertEqual(LoomTextDrop.action(offer: both, fromSelf: false), .copy)
        XCTAssertEqual(LoomTextDrop.action(offer: LoomTextDropOffer(copy: true), fromSelf: true), .copy)
        XCTAssertEqual(LoomTextDrop.action(offer: LoomTextDropOffer(generic: true), fromSelf: false), .generic)
        XCTAssertEqual(LoomTextDrop.action(offer: LoomTextDropOffer(move: true), fromSelf: false), .none)
    }

    func testTextMovesOnlyWhileItsRangeExists() {
        XCTAssertEqual(LoomTextDrop.movable(word, action: .move, length: 7), word)
        XCTAssertNil(LoomTextDrop.movable(word, action: .move, length: 6))
        XCTAssertNil(LoomTextDrop.movable(word, action: .copy, length: 7))
        XCTAssertNil(LoomTextDrop.movable(nil, action: .move, length: 7))
    }

    func testThePlaceShiftsOnlyBehindTheRemovedText() {
        XCTAssertEqual([0, 4, 7, 10].map { LoomTextDrop.index($0, afterRemoving: word) }, [0, 4, 4, 7])
    }

    func testTheDraggedTextGoesAwayOnlyWhenItWasMoved() {
        XCTAssertEqual(LoomTextDrop.removedAtTheEnd(word, movedAway: true, length: 7), word)
        XCTAssertNil(LoomTextDrop.removedAtTheEnd(word, movedAway: false, length: 7))
        XCTAssertNil(LoomTextDrop.removedAtTheEnd(word, movedAway: true, length: 6))
    }

    func testAReadOnlyEditorOffersOnlyACopy() {
        XCTAssertEqual(LoomTextDrop.offer(withinApplication: true, isEditable: true), LoomTextDragOffer(copy: true, move: true))
        XCTAssertEqual(LoomTextDrop.offer(withinApplication: false, isEditable: true), LoomTextDragOffer(copy: true, delete: true))
        XCTAssertEqual(LoomTextDrop.offer(withinApplication: true, isEditable: false), LoomTextDragOffer(copy: true))
        XCTAssertEqual(LoomTextDrop.offer(withinApplication: false, isEditable: false), LoomTextDragOffer(copy: true))
    }

    func testDraggedTextFollowsEditsAroundItAndIsLostWhenEdited() {
        func range(_ location: Int, _ length: Int, _ delta: Int) -> NSRange? {
            LoomTextDrop.range(word, afterEditing: NSRange(location: location, length: length), changeInLength: delta)
        }
        XCTAssertEqual(range(0, 2, 2), NSRange(location: 6, length: 3))
        XCTAssertEqual(range(1, 0, -2), NSRange(location: 2, length: 3))
        XCTAssertEqual(range(4, 1, 1), NSRange(location: 5, length: 3))
        XCTAssertEqual(range(7, 5, 5), word)
        XCTAssertNil(range(5, 1, 1))
        XCTAssertNil(range(3, 1, -1))
    }

    func testAServiceNeedsASelectionToSendAndAnEditorToReturn() {
        func accepts(_ sends: Bool?, _ returns: Bool?, selected: Bool = true, editable: Bool = true) -> Bool {
            LoomTextService.isAccepted(sends: sends, returns: returns, hasSelection: selected, isEditable: editable)
        }
        XCTAssertFalse(accepts(nil, nil))
        XCTAssertTrue(accepts(true, nil, editable: false))
        XCTAssertFalse(accepts(true, nil, selected: false))
        XCTAssertFalse(accepts(false, nil))
        XCTAssertTrue(accepts(nil, true, selected: false))
        XCTAssertFalse(accepts(nil, true, editable: false))
        XCTAssertFalse(accepts(true, false))
        XCTAssertTrue(accepts(true, true))
    }
}
