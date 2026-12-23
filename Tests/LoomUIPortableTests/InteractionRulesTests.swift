import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest
@testable import LoomUI

final class InteractionRulesTests: XCTestCase {
    private func runtime(_ source: String) throws -> LoomRuntime {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source, trust: .app), trust: .app)
        _ = runtime.flush()
        return runtime
    }

    func testAHiddenOrTransparentProxyHoldsItsElement() {
        XCTAssertFalse(LoomInteractionRules.isHeld(isHidden: false, opacity: nil))
        XCTAssertFalse(LoomInteractionRules.isHeld(isHidden: false, opacity: 0.1))
        XCTAssertTrue(LoomInteractionRules.isHeld(isHidden: false, opacity: 0))
        XCTAssertTrue(LoomInteractionRules.isHeld(isHidden: true, opacity: 1))
    }

    func testAProxyNeedsAVisibleFrame() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertTrue(LoomInteractionRules.hasProxy(CGRect(x: 90, y: 90, width: 20, height: 20), in: bounds))
        XCTAssertFalse(LoomInteractionRules.hasProxy(CGRect(x: 10, y: 10, width: 0, height: 20), in: bounds))
        XCTAssertFalse(LoomInteractionRules.hasProxy(CGRect(x: 10, y: 10, width: 20, height: 0), in: bounds))
        XCTAssertFalse(LoomInteractionRules.hasProxy(CGRect(x: 120, y: 10, width: 20, height: 20), in: bounds))
    }

    func testAProxyInUseIsKept() {
        XCTAssertTrue(LoomInteractionRules.canDrop(isHeld: false, isHidden: false))
        XCTAssertFalse(LoomInteractionRules.canDrop(isHeld: true, isHidden: false))
        XCTAssertFalse(LoomInteractionRules.canDrop(isHeld: false, isHidden: true))
        var ids: Set = ["a"]
        LoomInteractionRules.conceal("b", true, in: &ids)
        LoomInteractionRules.conceal("a", false, in: &ids)
        XCTAssertEqual(ids, ["b"])
    }

    func testTheCornerRadiusOfTheProxy() throws {
        func radius(_ modifiers: String, layer: CGFloat = 0, _ size: CGSize = CGSize(width: 100, height: 60)) throws -> CGFloat {
            LoomInteractionRules.cornerRadius(try runtime("Rect().frame(width: 10, height: 10)\(modifiers)").root.style, layer: layer, size: size)
        }
        XCTAssertEqual(try radius("", layer: 90), 90)
        XCTAssertEqual(try radius(".morphRadius(12.0)", layer: 5), 12)
        XCTAssertEqual(try radius(".morphRadius(90.0)"), 30)
        XCTAssertEqual(try radius(".morphRadius(-4.0)"), 0)
        XCTAssertEqual(try radius(".morphRadius()", layer: 7), 7)
        XCTAssertEqual(try radius(".morphRadius()", layer: 70), 30)
        XCTAssertEqual(try radius(".morphRadius().cornerRadius(9)"), 9)
        XCTAssertEqual(try radius(".morphRadius().glass(radius: 11)"), 11)
        XCTAssertEqual(try radius(".morphRadius().glass()"), 16)
        XCTAssertEqual(try radius(".morphRadius()"), 0)
    }

    func testOnlyShownElementsKeepTheirProxies() throws {
        let runtime = try runtime("""
        VStack {
            Text("a").id("a")
            VStack { Text("b").id("b") }
            Text("c").id("c")
            ViewThatFits {
                Text("d").id("d")
                Text("e").id("e")
            }
        }.id("root")
        """)
        XCTAssertEqual(LoomInteractionRules.liveIDs(under: runtime.root, among: ["root", "a", "b", "d", "e", "gone", ""]), ["root", "a", "b", "d"])
    }

    func testTheSnapshotRoundsUp() throws {
        let size = try XCTUnwrap(LoomInteractionRules.pixels(CGSize(width: 10.3, height: 4.1), scale: 2))
        XCTAssertEqual([size.width, size.height], [21, 9])
        XCTAssertNil(LoomInteractionRules.pixels(CGSize(width: 0, height: 4), scale: 2))
        XCTAssertNil(LoomInteractionRules.pixels(CGSize(width: 4, height: 0), scale: 2))
    }
}
