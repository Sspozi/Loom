import Foundation
import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class SecretFieldPortableTests: XCTestCase {
    private final class Holder: LoomSecretHolder {
        var secretText = ""
        var submitted: [String] = []

        func setSecretText(_ text: String) { secretText = text }
        func submitSecretText() { submitted.append(secretText) }
    }

    private final class TextHost: LoomSecretTextHost {
        var stringValue = ""
        var frame = CGRect.zero
        var bounds: CGRect { frame }
        var isHidden = false
        var childHosts: [LoomHost] { [] }
        func removeFromSuperview() {}
    }

    func testAnUnattachedFieldHoldsNothing() {
        let field = LoomSecretField()
        field.set("1234")
        field.submit()
        XCTAssertFalse(field.isAttached)
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.focus())
    }

    func testTheFieldReadsWritesAndSubmitsThroughItsHolder() {
        let field = LoomSecretField(), holder = Holder()
        var attached = 0, focused = 0
        field.onAttach = { attached += 1 }
        field.attach(holder) { focused += 1; return focused > 1 }
        XCTAssertEqual(attached, 1)
        XCTAssertTrue(field.isAttached(holder))
        field.set("1234")
        XCTAssertEqual(field.text, "1234")
        field.submit()
        field.clear()
        XCTAssertEqual(holder.secretText, "")
        XCTAssertEqual(holder.submitted, ["1234"])
        XCTAssertFalse(field.focus())
        XCTAssertTrue(field.focus())
    }

    func testOnlyTheCurrentHolderCanDetachAndADeadOneIsForgotten() {
        let field = LoomSecretField(), first = Holder()
        var second: Holder? = Holder()
        field.attach(first) { true }
        field.attach(second!) { true }
        field.detach(first)
        field.set("99")
        XCTAssertEqual(second?.secretText, "99")
        XCTAssertEqual(first.secretText, "")
        second = nil
        XCTAssertFalse(field.isAttached)
        XCTAssertEqual(field.text, "")
        XCTAssertFalse(field.focus())
        field.attach(first) { true }
        field.detach(first)
        XCTAssertFalse(field.isAttached)
        XCTAssertFalse(field.focus())
    }

    func testAHostTextFieldSubmitsWhatItShows() {
        let host = TextHost()
        var submitted: [String] = []
        let input = LoomFieldSecretInput(field: host) { submitted.append($0) }
        input.setSecretText("pa55")
        XCTAssertEqual(host.stringValue, "pa55")
        host.stringValue += "!"
        XCTAssertEqual(input.secretText, "pa55!")
        input.submitSecretText()
        XCTAssertEqual(submitted, ["pa55!"])
    }

    func testANewSecretReachesOnlyTheTextsThatShowIt() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        VStack {
            Text("").secretText("word").id("first")
            HStack {
                Text("word").id("plain")
                Text("").secretText("word", format: "2. %@").id("second")
            }
            Text("").secretText("words").id("other")
            TextField("Word").secretField("word").id("field")
        }
        """), trust: .app)
        var ids: [String] = [], reshaped: [String] = []
        runtime.root.forEachDescendant {
            $0.textStamp = $0.styleStamp
            ids.append($0.style.id)
        }
        XCTAssertEqual(ids.filter { !$0.isEmpty }, ["first", "plain", "second", "other", "field"])
        XCTAssertTrue(LoomSecretText.change("word", in: runtime.root, stored: true) { reshaped.append($0.style.id) })
        XCTAssertEqual(reshaped, ["first", "second"])
        runtime.root.forEachDescendant { XCTAssertEqual($0.textStamp != $0.styleStamp, reshaped.contains($0.style.id), $0.style.id) }
    }

    func testOnlyATextShowsASecretEvenAsTheRoot() {
        for (kind, shows) in [(NodeKind.text, true), (.textField, false), (.vstack, false)] {
            let root = Element(node: 0, kind: kind, scope: .empty)
            root.storedStyle.secretText = "word"
            var reshaped = 0
            XCTAssertEqual(LoomSecretText.change("word", in: root, stored: true) { _ in reshaped += 1 }, shows)
            XCTAssertEqual(reshaped, shows ? 1 : 0)
        }
    }

    func testASecretThatStaysTheSameOrHasNoNameChangesNothing() {
        let root = Element(node: 0, kind: .vstack, scope: .empty), plain = Element(node: 1, kind: .text, scope: .empty), word = Element(node: 2, kind: .text, scope: .empty)
        word.storedStyle.secretText = "word"
        root.children = [plain, word]
        var asked: [String] = [], reshaped = 0
        func change(_ name: String, stores: Bool) -> Bool {
            func store() -> Bool { asked.append(name); return stores }
            return LoomSecretText.change(name, in: root, stored: store()) { _ in reshaped += 1 }
        }
        XCTAssertFalse(change("", stores: true))
        XCTAssertEqual(asked, [])
        XCTAssertFalse(change("word", stores: false))
        XCTAssertFalse(change("nobody shows it", stores: true))
        XCTAssertEqual(asked, ["word", "nobody shows it"])
        XCTAssertEqual(reshaped, 0)
        XCTAssertTrue(change("word", stores: true))
        XCTAssertEqual(reshaped, 1)
    }
}
