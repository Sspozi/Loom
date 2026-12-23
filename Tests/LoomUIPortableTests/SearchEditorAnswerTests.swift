import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class SearchEditorAnswerTests: XCTestCase {
    private let closed = LoomSearchFieldModel()
    private let empty = LoomSearchFieldModel(state: .focus)
    private let typed = LoomSearchFieldModel(state: .focus, hasText: true)
    private let tokens = LoomSearchFieldModel(state: .focus, hasTokens: true)

    private func own(_ event: LoomSearchEditorEvent, _ model: LoomSearchFieldModel, responder: Bool = false) -> LoomSearchEditorAction? {
        event.answer(model, responder: responder, policy: nil)
    }

    func testAClickOpensTheFieldAndLaterOnlyBringsTheCaretBack() {
        XCTAssertEqual(own(.pointer, closed), .change(.focus, animated: true))
        XCTAssertEqual(own(.pointer, closed, responder: true), .change(.focus, animated: true))
        XCTAssertEqual(own(.pointer, typed), .refocus)
        XCTAssertNil(own(.pointer, typed, responder: true))
    }

    func testAnEditorThatStartsOpensTheField() {
        for event in [LoomSearchEditorEvent.became, .editingBegan, .accessibility] {
            XCTAssertEqual(own(event, closed, responder: true), .change(.focus, animated: true), event.rawValue)
        }
        XCTAssertNil(own(.became, empty, responder: true))
    }

    func testOnlyAnEmptyFieldClosesWhenTheEditorStops() {
        for event in [LoomSearchEditorEvent.resigned, .editingEnded, .windowDetached] {
            XCTAssertEqual(own(event, empty), .change(.none, animated: event != .windowDetached), event.rawValue)
            XCTAssertNil(own(event, typed), event.rawValue)
            XCTAssertNil(own(event, tokens), event.rawValue)
        }
        XCTAssertNil(own(.resigned, closed))
    }

    func testCancelTakesTheTextFirstAndClosesNext() {
        XCTAssertEqual(own(.cancel, typed), .clear)
        XCTAssertEqual(own(.cancel, LoomSearchFieldModel(hasText: true)), .clear)
        XCTAssertEqual(own(.cancel, empty), .change(.none, animated: true))
        XCTAssertEqual(own(.cancel, tokens), .change(.none, animated: true))
    }

    func testThePolicyOfAPageDecidesAlone() throws {
        let policy = LoomRuntime(document: try LoomCompiler.compile("""
        state editorAction = [:]
        on searchEditorEvent(event, focused, hasText, hasTokens, responder) {
            editorAction = ["name": event == "cancel" && focused && !hasText && hasTokens && responder ? "clear" : ""]
        }
        Spacer()
        """), trust: .app)
        XCTAssertEqual(LoomSearchEditorEvent.cancel.answer(tokens, responder: true, policy: policy), .clear)
        XCTAssertNil(LoomSearchEditorEvent.cancel.answer(tokens, responder: false, policy: policy))
        XCTAssertNil(LoomSearchEditorEvent.pointer.answer(closed, responder: false, policy: policy))
    }

    func testAPolicyThatDoesNotKnowTheEventStillKeepsTheFieldAsItIs() throws {
        let policy = LoomRuntime(document: try LoomCompiler.compile("Spacer()"), trust: .app)
        XCTAssertNil(LoomSearchEditorEvent.pointer.answer(closed, responder: false, policy: policy))
        XCTAssertNil(LoomSearchEditorEvent.resigned.answer(empty, responder: false, policy: policy))
    }
}
