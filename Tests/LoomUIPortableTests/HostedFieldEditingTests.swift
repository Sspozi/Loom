import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class HostedFieldEditingTests: XCTestCase {
    private func make(_ source: String) throws -> (LoomRuntime, Element) {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        XCTAssertEqual(runtime.root.kind, .textField)
        return (runtime, runtime.root)
    }

    func testBoundEditRunsChangeOnceAndUsesTheTextAfterTheHandler() throws {
        let (runtime, field) = try make("""
        state draft = ""
        state changes = 0
        TextField("Title", text: $draft).onChange { changes += 1; draft = newValue + "!" }
        """)
        let change = LoomHostedField.edit(field, in: runtime, text: "Hi", secret: { _ in XCTFail() }, current: true)
        XCTAssertEqual(runtime.value(of: "changes"), .int(1))
        XCTAssertEqual(runtime.value(of: "draft"), .string("Hi!"))
        XCTAssertEqual(change?.text, "Hi!")
        XCTAssertEqual(change?.replace, true)
    }

    func testAnEditCanReplaceTheHostBeforeTheTextIsReadBack() throws {
        let (runtime, field) = try make("""
        state draft = ""
        TextField("Title", text: $draft)
        """)
        var reads = 0
        func editorText() -> String {
            reads += 1
            return "new"
        }
        let change = LoomHostedField.edit(field, in: runtime, text: editorText(), secret: { _ in XCTFail() }, current: runtime.value(of: "draft") == .string(""))
        XCTAssertNil(change)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(runtime.value(of: "draft"), .string("new"))
        let same = LoomHostedField.edit(field, in: runtime, text: "next", secret: { _ in XCTFail() }, current: true)
        XCTAssertEqual(same?.text, "next")
        XCTAssertEqual(same?.replace, false)
    }

    func testUnboundChangeAndSecretEditUseSeparateRoutes() throws {
        let (runtime, field) = try make("""
        state seen = ""
        TextField("Search").onChange { seen = newValue }
        """)
        let change = LoomHostedField.edit(field, in: runtime, text: "abc", secret: { _ in XCTFail() }, current: true)
        XCTAssertEqual(runtime.value(of: "seen"), .string("abc"))
        XCTAssertEqual(change?.replace, false)
        field.storedStyle.secretField = "password"
        var edits: [Value] = []
        XCTAssertNil(LoomHostedField.edit(field, in: runtime, text: "private", secret: { edits.append($0) }, current: true))
        XCTAssertEqual(edits, [.string("private")])
        XCTAssertEqual(runtime.value(of: "seen"), .string("abc"))
    }

    func testCommandPrecedenceAndLazyEditorRead() {
        let field = Element(node: 0, kind: .textField, scope: .empty)
        var reads = 0
        func command(taken: Bool = false, backspace: Bool = false, newline: Bool = false, empty: Bool = true) -> LoomHostedField.Command {
            func isEmpty() -> Bool { reads += 1; return empty }
            return LoomHostedField.command(field, taken: taken, backspace: backspace, newline: newline, empty: isEmpty())
        }
        XCTAssertEqual(command(), .pass)
        XCTAssertEqual(command(newline: true), .handled)
        XCTAssertEqual(command(backspace: true), .pass)
        field.storedStyle.onTap = 7
        field.storedStyle.onRemove = 8
        XCTAssertEqual(command(taken: true, backspace: true), .handled)
        XCTAssertEqual(command(taken: true, newline: true), .handled)
        XCTAssertEqual(command(newline: true), .submit(7))
        field.storedStyle.secretField = "password"
        XCTAssertEqual(command(newline: true), .submitSecret)
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(command(backspace: true, empty: false), .pass)
        XCTAssertEqual(command(backspace: true), .remove(8))
        XCTAssertEqual(reads, 2)
    }
}
