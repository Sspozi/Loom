import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class AutomationInspectionPolicyTests: XCTestCase {
    private typealias Policy = AutomationInspectionPolicy

    func testTappableQueriesPassOverSecureFields() throws {
        let document = try LoomCompiler.compile("""
        state pin = "sample-code"
        VStack {
            VStack { Text("Match") }.hidden(true)
            VStack { Text("Match") }.opacity(0)
            Text("Match")
            TextField("Code", text: $pin).secure().id("field")
        }.id("container")
        """)
        let runtime = LoomRuntime(document: document, trust: .app)
        try withExtendedLifetime(runtime) {
            let root = try XCTUnwrap(runtime.root)
            let label = root.children[2]
            let field = root.children[3]
            XCTAssertFalse(Policy.matchesTappableQuery(field, query: "sample", lowercasedQuery: "sample"))
            XCTAssertTrue(Policy.findTappable(in: root, query: "mAt") { _ in true } === label)
            XCTAssertTrue(Policy.findTappable(in: root, query: "container") { $0.style.text == "Match" } === label)
            XCTAssertTrue(Policy.findTappable(in: root, query: "field") { $0 === root } === root)
        }
    }
}
