import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class FieldLimitTests: XCTestCase {
    private func field(_ limit: Int, own: String = "", secret: String = "") -> Element {
        let e = Element(node: 0, kind: .textField, scope: .empty)
        e.storedStyle.limit = limit
        e.storedStyle.rawText = own
        e.storedStyle.secretField = secret
        return e
    }

    private func typed(_ head: String, _ tail: String = "", in field: Element) -> LoomFieldLimit {
        LoomFieldLimit(head + tail, in: field, composing: false, caret: head.utf16.count)
    }

    func testOnlyMoreCharactersThanTheLimitAreTooMany() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("VStack { TextField(\"PIN\").limit(4); TextField(\"Name\") }"), trust: .app)
        var fields: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .textField { fields.append($0) } }
        XCTAssertEqual(fields.count, 2)
        XCTAssertEqual(["", "1234", "12345"].map { LoomFieldLimit.isExceeded(by: $0, in: fields[0]) }, [false, false, true])
        XCTAssertFalse(LoomFieldLimit.isExceeded(by: String(repeating: "a", count: 1000), in: fields[1]))
        XCTAssertFalse(LoomFieldLimit.isExceeded(by: "👩‍👩‍👧👍🏽e\u{301}", in: field(3)))
    }

    func testTheLastTypedCharactersGoAndTheTextAfterTheCaretStays() {
        XCTAssertEqual(typed("123456", in: field(4)), .cut("1234", caret: 4))
        XCTAssertEqual(typed("19", "234", in: field(4)), .cut("1234", caret: 1))
        XCTAssertEqual(typed("1ab", "234", in: field(4)), .cut("1234", caret: 1))
        XCTAssertEqual(typed("1", "234567", in: field(4)), .cut("234567", caret: 0))
    }

    func testACharacterIsCutAsAWhole() {
        XCTAssertEqual(typed("ab👩‍👩‍👧", in: field(2)), .cut("ab", caret: 2))
        XCTAssertEqual(typed("👍🏽x", "yz", in: field(3)), .cut("👍🏽yz", caret: 4))
    }

    func testALongerTextOfTheDocumentStaysButDoesNotGrow() {
        let long = field(3, own: "abcdef")
        XCTAssertEqual(typed("abcdef", in: long), .keep)
        XCTAssertEqual(typed("abcde", in: long), .keep)
        XCTAssertEqual(typed("abcdefg", in: long), .cut("abcdef", caret: 6))
        XCTAssertEqual(typed("abcd", in: field(3, own: "ab")), .cut("abc", caret: 3))
        XCTAssertEqual(typed("abcdef", in: field(3, own: "abcdef", secret: "pin")), .cut("abc", caret: 3))
    }

    func testNothingIsCutWhileAnInputMethodComposes() {
        var asked: [String] = []
        func composing(_ value: Bool) -> Bool { asked.append("composing"); return value }
        func caret() -> Int { asked.append("caret"); return 5 }
        XCTAssertEqual(LoomFieldLimit("12345", in: field(4), composing: composing(true), caret: caret()), .wait)
        XCTAssertEqual(LoomFieldLimit("12345", in: field(4, own: "abcde"), composing: composing(false), caret: caret()), .keep)
        XCTAssertEqual(asked, ["composing", "composing"])
        XCTAssertEqual(LoomFieldLimit("12345", in: field(4), composing: composing(false), caret: caret()), .cut("1234", caret: 4))
        XCTAssertEqual(asked, ["composing", "composing", "composing", "caret"])
    }
}
