import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class RevealRowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var runtime: LoomRuntime!
    private let viewport = CGRect(x: 0, y: 40, width: 200, height: 200)

    private func page(_ content: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile("ScrollView { \(content) }"))
        layout()
        var scroll = runtime.root.kind == .scroll ? runtime.root : nil
        runtime.root.forEachDescendant { if scroll == nil, $0.kind == .scroll { scroll = $0 } }
        return try XCTUnwrap(scroll)
    }

    private func layout() {
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 200))
    }

    private func step(to y: CGFloat, height: CGFloat = 20, in scroll: Element, shown: CGFloat? = nil) -> LoomRevealRow.Step {
        LoomRevealRow.step(to: CGRect(x: 0, y: viewport.minY + y - scroll.scrollOffset.y, width: 200, height: height), in: scroll, viewport: viewport, scale: 2, shownOffset: shown)
    }

    func testAMissingRowIsMadeOnceAndLaidOut() throws {
        let scroll = try page("List(spacing: 0) { for n in range(90) key n { Rect().frame(width: 200, height: 20).id(\"row \\(n)\") } }")
        var updates = 0, made = 0
        func find(_ id: String) -> Element? {
            LoomRevealRow.find({ LoomRevealRow.descendant(id, of: scroll) }, make: { made += 1; return runtime.realizeRow(withId: id) != nil }, update: { updates += 1; layout() })
        }
        let row = try XCTUnwrap(find("row 60"))
        XCTAssertEqual(row.style.id, "row 60")
        XCTAssertEqual([updates, made], [2, 1])
        XCTAssertTrue(find("row 60") === row)
        XCTAssertEqual([updates, made], [3, 1])
        XCTAssertNil(find("nobody"))
        XCTAssertEqual([updates, made], [4, 2], "nothing was made, so nothing is laid out again")
        row.updateStyle { $0.hidden = true }
        XCTAssertNil(find("row 60"))
    }

    func testTheFirstViewWithTheNameBelowTheScrollCounts() throws {
        let scroll = try page("VStack { HStack { Rect().frame(width: 10, height: 10).id(\"twice\") }  Rect().frame(width: 20, height: 20).id(\"twice\")  Rect().id(\"once\") }")
        XCTAssertEqual(LoomRevealRow.descendant("twice", of: scroll)?.frame.width, 10)
        XCTAssertNotNil(LoomRevealRow.descendant("once", of: scroll))
        scroll.updateStyle { $0.id = "self" }
        XCTAssertNil(LoomRevealRow.descendant("self", of: scroll), "the scroll is not a row of itself")
    }

    func testARowIsBroughtToTheMiddleOfTheScreen() throws {
        let scroll = try page("Rect().frame(width: 200, height: 2000)")
        XCTAssertEqual(step(to: 1000, in: scroll), .jumps(to: 910))
        scroll.scrollOffset.y = 500
        XCTAssertEqual(step(to: 1000, in: scroll), .jumps(to: 910), "the same place, wherever the page stands")
        scroll.scrollOffset.y = 910
        XCTAssertEqual(step(to: 1000, in: scroll), .stays)
        XCTAssertEqual(step(to: 1990, height: 10, in: scroll), .jumps(to: 1800))
        XCTAssertEqual(step(to: 5, in: scroll), .jumps(to: 0))
    }

    func testAGlideStartsWhereThePageIsSeenOrOneScreenAway() throws {
        let scroll = try page("Rect().frame(width: 200, height: 2000)")
        scroll.scrollOffset.y = 800
        XCTAssertEqual(step(to: 1000, in: scroll, shown: 780), .glides(to: 910, from: 780, near: true))
        XCTAssertEqual(step(to: 1000, in: scroll, shown: 100), .glides(to: 910, from: 710, near: false))
        XCTAssertEqual(step(to: 1000, in: scroll, shown: 1700), .glides(to: 910, from: 1110, near: false))
        var asked = 0
        scroll.scrollOffset.y = 910
        _ = LoomRevealRow.step(to: CGRect(x: 0, y: 130, width: 200, height: 20), in: scroll, viewport: viewport, scale: 2, shownOffset: { asked += 1; return 0 }())
        XCTAssertEqual(asked, 0, "a row in place needs no start")
    }
}
