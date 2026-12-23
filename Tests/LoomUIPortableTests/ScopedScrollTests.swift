import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class ScopedScrollTests: XCTestCase {
    private class Layer {}
    private final class Scroll: Layer {}

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var root: Element!

    private func show(_ source: String) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 200))
        root = runtime.root
        return try element("list")
    }

    private func element(_ id: String) throws -> Element {
        var found = root.style.id == id ? root : nil
        root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found)
    }

    private func scoped(_ scroll: Element, elsewhere: Element? = nil) -> LoomScopedScroll? {
        LoomScopedScroll(of: scroll, hasLayer: { $0.renderObject is Layer }, isScroll: { $0.renderObject is Scroll }, isHostedElsewhere: { $0 === elsewhere })
    }

    private let page = """
    ZStack(align: .topLeading) {
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 30.3)
            HStack(spacing: 0) {
                Rect().frame(width: 20.4, height: 50)
                ScrollView { Rect().frame(height: 900) }.id("list")
            }.id("row")
        }.id("column")
    }.id("page")
    """

    func testAScrollBelowPlainStacksBelongsToTheRoot() throws {
        let list = try show(page), plain = try XCTUnwrap(scoped(list))
        XCTAssertNil(plain.owner)
        let row = try element("row").frame, column = try element("column").frame, outer = try element("page").frame
        XCTAssertEqual(plain.offset { $1 }, CGPoint(x: outer.minX + column.minX + row.minX, y: outer.minY + column.minY + row.minY))
        XCTAssertGreaterThan(row.minY, 30)
        var order: [String] = []
        let snapped = plain.offset { element, frame in
            order.append(element.style.id)
            return frame.integral
        }
        XCTAssertEqual(order, ["page", "column", "row"])
        XCTAssertEqual(snapped.y, snapped.y.rounded())
    }

    func testTheNearestViewWithALayerOwnsTheScroll() throws {
        let list = try show(page)
        try element("page").renderObject = Layer()
        try element("column").renderObject = Layer()
        let scoped = try XCTUnwrap(scoped(list))
        XCTAssertTrue(scoped.owner === (try element("column")))
        XCTAssertEqual(scoped.offset { $1 }, try element("row").frame.origin)
        try element("row").renderObject = Scroll()
        XCTAssertTrue(self.scoped(list)?.owner === (try element("row")))
        try element("page").renderObject = Scroll()
        XCTAssertNil(self.scoped(list), "another scroll moves the owner")
        try element("page").renderObject = nil
        try element("row").renderObject = NSObject()
        XCTAssertNil(self.scoped(list), "drawn by something that is no layer")
    }

    func testOnlyStacksThatStayInPlaceMayLieBetween() throws {
        let list = try show(page), row = try element("row")
        XCTAssertNil(scoped(list, elsewhere: row))
        XCTAssertNotNil(scoped(list, elsewhere: list))
        for change in [{ $0.hidden = true }, { $0.aboveNatives = true }, { $0.belowNatives = true }] as [(inout Style) -> Void] {
            let list = try show(page)
            try element("column").updateStyle(change)
            XCTAssertNil(scoped(list))
        }
        XCTAssertNil(scoped(try show("ScrollView { ScrollView(.horizontal) { ScrollView { Rect().frame(height: 900) }.id(\"list\") } }")))
    }
}
