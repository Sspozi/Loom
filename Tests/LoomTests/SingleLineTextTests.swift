import XCTest
import LoomCore

final class SingleLineTextTests: XCTestCase {
    func testTextWithoutLineFeedDoesNotReadSelection() {
        func selection() -> NSRange {
            XCTFail("Запрошено выделение строки без LF")
            return NSRange(location: 0, length: 0)
        }

        XCTAssertNil(LoomSingleLineText("одна строка\r", selection: selection()))
    }

    func testNormalizesMixedLineBreaksAndMapsUTF16Selection() {
        let normalized = LoomSingleLineText("a💬\r\nb\nc\r\n", selection: NSRange(location: 5, length: 5))

        XCTAssertEqual(normalized?.text, "a💬 b c ")
        XCTAssertEqual(normalized?.selection, NSRange(location: 4, length: 4))
    }

    func testMapsSelectionBetweenCarriageReturnAndLineFeed() {
        let normalized = LoomSingleLineText("a\r\nb", selection: NSRange(location: 2, length: 1))

        XCTAssertEqual(normalized?.text, "a b")
        XCTAssertEqual(normalized?.selection, NSRange(location: 2, length: 0))
    }

    func testPreservesCarriageReturnOutsideCRLF() {
        let normalized = LoomSingleLineText("a\r\rb\n", selection: NSRange(location: 0, length: 5))

        XCTAssertEqual(normalized?.text, "a\r\rb ")
        XCTAssertEqual(normalized?.selection, NSRange(location: 0, length: 5))
    }

    func testKeepsUTF16OffsetInsideSurrogatePair() {
        let normalized = LoomSingleLineText("a\r\n💬", selection: NSRange(location: 4, length: 0))

        XCTAssertEqual(normalized?.text, "a 💬")
        XCTAssertEqual(normalized?.selection, NSRange(location: 3, length: 0))
    }

    func testUsesFoundationMatchingForLineFeedWithCombiningMark() {
        let text = "\n\u{301}"
        let normalized = LoomSingleLineText(text, selection: NSRange(location: 0, length: 2))

        XCTAssertEqual(normalized?.text, text.replacingOccurrences(of: "\n", with: " "))
        XCTAssertEqual(normalized?.selection, NSRange(location: 0, length: 2))
    }

    func testRejectsSelectionOutsideTheString() {
        XCTAssertNil(LoomSingleLineText("a\nb", selection: NSRange(location: NSNotFound, length: 1)))
        XCTAssertNil(LoomSingleLineText("a\nb", selection: NSRange(location: 2, length: Int.max)))
    }
}
