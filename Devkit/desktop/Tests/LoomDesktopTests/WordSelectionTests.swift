@testable import LoomDesktop
import XCTest

final class WordSelectionTests: XCTestCase {
    private func piece(_ text: String, _ offset: Int, _ unit: TextSelection.Unit) -> String { TextSelection.part(text, TextSelection.span(text, offset, unit)) }

    func testAMarkInsideAWordKeepsItWhole() {
        XCTAssertEqual(piece("I don't know", 3, .word), "don't")
        XCTAssertEqual(piece("I don't know", 5, .word), "don't")
        XCTAssertEqual(piece("It\u{2019}s 3.14, or 1,234.5", 1, .word), "It\u{2019}s")
        XCTAssertEqual(piece("Pi is 3.14, or 1,234.5", 7, .word), "3.14")
        XCTAssertEqual(piece("Pi is 3.14, or 1,234.5", 16, .word), "1,234.5")
        XCTAssertEqual(piece("see example.com.", 6, .word), "example.com")
        XCTAssertEqual(piece("see example.com.", 15, .word), ".")
        XCTAssertEqual(piece("one,two 'three'", 1, .word), "one")
        XCTAssertEqual(piece("one,two 'three'", 10, .word), "three")
        XCTAssertEqual(piece("Wait...", 5, .word), ".")
    }
}
