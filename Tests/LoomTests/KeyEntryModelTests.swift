import LoomCore
import XCTest

final class KeyEntryModelTests: XCTestCase {
    private func entry(_ text: String, _ start: Int, _ end: Int) -> LoomKeyEntry { LoomKeyEntry(text: text, markers: .list([.int(start), .int(end)])) }

    func testTheSelectionComesFromTheMarkersInEitherOrderAndStaysInTheText() {
        XCTAssertEqual(entry("12.5", 1, 3).selection, 1..<3)
        XCTAssertEqual(entry("12.5", 3, 1).selection, 1..<3)
        XCTAssertEqual(entry("12.5", -4, 99).selection, 0..<4)
        XCTAssertEqual(entry("12.5", 7, 9).selection, 4..<4)
        XCTAssertEqual(LoomKeyEntry(text: "12.5", markers: .list([.int(2)])).selection, 2..<2)
        XCTAssertEqual(LoomKeyEntry(text: "12.5", markers: .list([.int(2), .string("x")])).selection, 2..<2)
        for markers in [Value.null, .list([]), .list([.string("x"), .int(2)]), .int(3)] {
            XCTAssertEqual(LoomKeyEntry(text: "12.5", markers: markers).selection, 0..<0)
        }
    }

    func testOffsetsCountCharactersAndRangesCountUTF16() {
        let flag = entry("1🇫🇷e\u{301}5", 1, 3)
        XCTAssertEqual(flag.selected, "🇫🇷e\u{301}")
        XCTAssertEqual(flag.utf16Range(flag.selection), NSRange(location: 1, length: 6))
        XCTAssertEqual(flag.utf16Range(4..<4), NSRange(location: 8, length: 0))
        XCTAssertEqual(flag.utf16Range(9..<12), NSRange(location: 8, length: 0))
        XCTAssertEqual(flag.characterRange(NSRange(location: 1, length: 6)), 1..<3)
        XCTAssertEqual(flag.characterRange(NSRange(location: 5, length: 99)), 2..<4)
        XCTAssertEqual(flag.characterRange(NSRange(location: -3, length: 4)), 0..<1)
        XCTAssertEqual(flag.characterRange(NSRange(location: 40, length: 2)), 4..<4)
        XCTAssertEqual(entry("", 0, 0).selected, "")
    }

    func testARangeWithTheLargestLengthEndsAtTheEndOfTheText() {
        let text = entry("12.5", 0, 0)
        XCTAssertEqual(text.characterRange(NSRange(location: 1, length: Int.max)), 1..<4)
        XCTAssertEqual(text.characterRange(NSRange(location: Int.max, length: Int.max)), 4..<4)
        XCTAssertEqual(text.characterRange(NSRange(location: -2, length: Int.min)), 0..<0)
    }

    func testARangeInsideACharacterFallsBackToTheEndsOfTheText() {
        let text = entry("🙂🙂", 0, 0)
        XCTAssertEqual(text.characterRange(NSRange(location: 1, length: 1)), 0..<1)
        XCTAssertEqual(text.characterRange(NSRange(location: 2, length: 1)), 1..<2)
        XCTAssertEqual(text.characterRange(NSRange(location: 3, length: 0)), 0..<2)
    }

    func testBindingsBecomeActions() {
        for name in ["insertNewline:", "insertLineBreak:", "insertNewlineIgnoringFieldEditor:"] { XCTAssertEqual(LoomKeyEntry.action(for: name), .submit) }
        XCTAssertEqual(LoomKeyEntry.action(for: "insertTab:"), .moveFocus(forward: true))
        XCTAssertEqual(LoomKeyEntry.action(for: "insertTabIgnoringFieldEditor:"), .moveFocus(forward: true))
        XCTAssertEqual(LoomKeyEntry.action(for: "insertBacktab:"), .moveFocus(forward: false))
        XCTAssertEqual(LoomKeyEntry.action(for: "selectAll:"), .selectAll)
        XCTAssertEqual(LoomKeyEntry.action(for: "cancelOperation:"), .pass)
        XCTAssertEqual(LoomKeyEntry.action(for: "deleteWordBackward:"), .command("deleteToStart", shift: false))
        XCTAssertEqual(LoomKeyEntry.action(for: "moveUp:"), .command("home", shift: false))
        XCTAssertEqual(LoomKeyEntry.action(for: "moveWordRightAndModifySelection:"), .command("end", shift: true))
        XCTAssertEqual(LoomKeyEntry.action(for: "noop:"), .ignore)
    }

    func testRecordsCarryWhatADocumentReads() {
        XCTAssertEqual(LoomKeyEntry.command("cut"), ["kind": "command", "name": "cut", "shift": false])
        XCTAssertEqual(LoomKeyEntry.command("left", shift: true), ["kind": "command", "name": "left", "shift": true])
        XCTAssertEqual(LoomKeyEntry.text("insert", "5"), ["kind": "insert", "text": "5"])
        XCTAssertEqual(LoomKeyEntry.focus(true), ["kind": "focus", "focused": true])
        XCTAssertEqual(LoomKeyEntry.select(1..<4), ["kind": "select", "start": 1, "end": 4])
        XCTAssertEqual(LoomKeyEntry.pointer("click", at: CGPoint(x: 30, y: 10), clicks: 2, shift: true, wasFocused: false),
                       ["kind": "click", "x": 30.0, "y": 10.0, "clicks": 2, "shift": true, "wasFocused": false])
    }
}
