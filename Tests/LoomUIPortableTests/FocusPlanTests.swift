import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class FocusPlanTests: XCTestCase {
    private func element(_ source: String, id: String = "it") throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("state text = \"\"\nVStack { \(source) }"), trust: .app)
        _ = runtime.flush()
        return try XCTUnwrap(runtime.root.children.first)
    }

    func testAPreviewAndADisabledFieldKeepTheFocusTheyHave() throws {
        let field = try element("TextField(text: $text)"), disabled = try element("TextField(text: $text).disabled(true)")
        let search = try element("SearchField(text: $text).disabled(true)"), button = try element("Rect().disabled(true).onTap { text = \"a\" }")
        XCTAssertEqual(FocusPlan.request(field, isPassive: false), .focus)
        XCTAssertEqual(FocusPlan.request(field, isPassive: true), .ignore)
        XCTAssertEqual(FocusPlan.request(disabled, isPassive: false), .ignore)
        XCTAssertEqual(FocusPlan.request(search, isPassive: false), .ignore)
        XCTAssertEqual(FocusPlan.request(button, isPassive: false), .focus)
        XCTAssertEqual(FocusPlan.request(nil, isPassive: false), .clear)
        XCTAssertEqual(FocusPlan.request(nil, isPassive: true), .clear)
    }

    func testTheControlOfAFieldAnswersBeforeItsTextAndTheView() throws {
        func answer(_ e: Element, control: String?, field: String?) -> (name: String, ring: Bool) {
            let responder = FocusPlan.responder(for: e, control: { _ in control }, field: { _ in field })
            switch responder {
            case let .control(name), let .field(name): return (name, responder.keepsRing)
            case .view: return ("view", responder.keepsRing)
            }
        }
        let field = try element("TextField(text: $text)"), search = try element("SearchField(text: $text)"), shape = try element("Rect().onTap { text = \"a\" }")
        XCTAssertTrue(answer(field, control: "control", field: "text") == ("control", false))
        XCTAssertTrue(answer(field, control: nil, field: "text") == ("text", true))
        XCTAssertTrue(answer(field, control: nil, field: nil) == ("view", true))
        XCTAssertTrue(answer(search, control: "control", field: "text") == ("control", false))
        XCTAssertTrue(answer(search, control: nil, field: "text") == ("view", true))
        XCTAssertTrue(answer(shape, control: "control", field: "text") == ("view", true))
    }

    func testAFieldHoldsTheFocusThroughItsInputAndAShapeThroughTheView() throws {
        let field = try element("TextField(text: $text)"), other = try element("TextField(text: $text)"), shape = try element("Rect().onTap { text = \"a\" }")
        XCTAssertTrue(FocusPlan.holdsResponder(field, input: field, viewResponds: false))
        XCTAssertFalse(FocusPlan.holdsResponder(field, input: other, viewResponds: true))
        XCTAssertFalse(FocusPlan.holdsResponder(field, input: nil, viewResponds: true))
        XCTAssertTrue(FocusPlan.holdsResponder(shape, input: nil, viewResponds: true))
        XCTAssertFalse(FocusPlan.holdsResponder(shape, input: shape, viewResponds: false))
    }

    func testWithoutAWindowTheFocusedFieldIsTheInput() throws {
        let field = try element("TextField(text: $text)"), shape = try element("Rect().onTap { text = \"a\" }")
        XCTAssertTrue(FocusPlan.input(isInWindow: false, responding: nil, focused: field) === field)
        XCTAssertNil(FocusPlan.input(isInWindow: false, responding: field, focused: shape))
        XCTAssertNil(FocusPlan.input(isInWindow: false, responding: field, focused: nil))
        XCTAssertNil(FocusPlan.input(isInWindow: true, responding: nil, focused: field))
        XCTAssertTrue(FocusPlan.input(isInWindow: true, responding: field, focused: nil) === field)
    }

    func testTheFocusedFieldIsPublishedOncePerChange() throws {
        let named = try element("TextField(text: $text).id(\"name\")"), plain = try element("TextField(text: $text)")
        XCTAssertEqual(FocusPlan.published(named, after: ""), "name")
        XCTAssertNil(FocusPlan.published(named, after: "name"))
        XCTAssertEqual(FocusPlan.published(nil, after: "name"), "")
        XCTAssertNil(FocusPlan.published(nil, after: ""))
        XCTAssertNil(FocusPlan.published(plain, after: ""))
    }
}
