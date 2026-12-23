import LoomCore
import XCTest

final class FieldCaretTests: XCTestCase {
    func testTheCaretStaysAfterTheSameLetterOrDigit() {
        XCTAssertEqual(LoomFieldCaret.location(after: "12 34", replacing: "1234", caret: 3..<3), 4)
        XCTAssertEqual(LoomFieldCaret.location(after: "AXBC", replacing: "AxBC", caret: 2..<2), 2)
        XCTAssertEqual(LoomFieldCaret.location(after: "ab-cd", replacing: "ABCd", caret: 3..<3), 4)
        XCTAssertEqual(LoomFieldCaret.location(after: "ПРИВЕТ", replacing: "ПРиВЕТ", caret: 3..<3), 3)
        XCTAssertEqual(LoomFieldCaret.location(after: "xyz", replacing: "abc", caret: 1..<1), 3)
    }

    func testTheCaretStaysAfterALetterWhoseCapitalHasAnotherSmallForm() {
        XCTAssertEqual(LoomFieldCaret.location(after: "KITAP", replacing: "KıTAP", caret: 2..<2), 2)
        XCTAssertEqual(LoomFieldCaret.location(after: "ΟΣΦΙΑ", replacing: "ΟςΦΙΑ", caret: 2..<2), 2)
        XCTAssertEqual(LoomFieldCaret.location(after: "ΜM", replacing: "µM", caret: 1..<1), 1)
        XCTAssertEqual(LoomFieldCaret.location(after: "SA", replacing: "ſA", caret: 1..<1), 1)
        XCTAssertEqual(LoomFieldCaret.location(after: "kitap", replacing: "KITAP", caret: 2..<2), 2)
        XCTAssertEqual(LoomFieldCaret.location(after: "KXTAP", replacing: "KıTAP", caret: 2..<2), 5)
    }
}
