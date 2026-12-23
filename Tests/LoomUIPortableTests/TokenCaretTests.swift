@testable import LoomUI
import XCTest

final class TokenCaretTests: XCTestCase {
    func testTheCaretFollowsTheMovingEndOfTheSelection() {
        var caret = LoomTokenCaret()
        XCTAssertEqual(caret.character(in: NSRange(location: 4, length: 3), focused: true, length: 10), NSRange(location: 3, length: 1))
        caret.moved(from: NSRange(location: 4, length: 2), to: NSRange(location: 4, length: 3))
        XCTAssertEqual(caret.character(in: NSRange(location: 4, length: 3), focused: true, length: 10), NSRange(location: 6, length: 1))
        caret.moved(from: NSRange(location: 4, length: 3), to: NSRange(location: 3, length: 4))
        XCTAssertEqual(caret.character(in: NSRange(location: 3, length: 4), focused: true, length: 10), NSRange(location: 2, length: 1))
        caret.moved(from: nil, to: NSRange(location: 3, length: 4))
        XCTAssertEqual(caret, LoomTokenCaret())
    }

    func testAnUnfocusedOrEmptyFieldShowsItsStart() {
        let caret = LoomTokenCaret()
        XCTAssertEqual(caret.character(in: NSRange(location: 8, length: 0), focused: false, length: 10), NSRange(location: 0, length: 1))
        XCTAssertEqual(caret.character(in: NSRange(location: 0, length: 0), focused: true, length: 0), NSRange(location: 0, length: 0))
    }

    func testTheLineIsNeverShorterThanTheField() {
        XCTAssertEqual(LoomTokenCaret.lineWidth(text: 20.2, visible: 100, padding: 5), 100)
        XCTAssertEqual(LoomTokenCaret.lineWidth(text: 120.2, visible: 100, padding: 5), 131)
    }

    func testTheTextMovesOnlyAsFarAsTheCaretNeeds() {
        func offset(_ x: CGFloat, from current: CGFloat, line: CGFloat = 300) -> CGFloat {
            LoomTokenCaret.offset(showing: CGRect(x: x, y: 0, width: 10, height: 16), padding: 5, from: current, visible: 100, line: line)
        }
        XCTAssertEqual(offset(50, from: 0), 0)
        XCTAssertEqual(offset(120, from: 0), 35)
        XCTAssertEqual(offset(120, from: 60), 60)
        XCTAssertEqual(offset(40, from: 60), 35)
        XCTAssertEqual(offset(0, from: 60), 0)
        XCTAssertEqual(offset(290, from: 0), 200)
        XCTAssertEqual(offset(20, from: 0, line: 100), 0)
    }
}
