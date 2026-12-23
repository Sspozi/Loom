import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class RenderCullingTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var runtime: LoomRuntime!
    private let window = LoomDrawnRows(createMargin: 100, keepMargin: 300, prefetchSlack: 50, deferredDetach: 2)
    private let screen = CGRect(x: 0, y: 1000, width: 200, height: 400)

    private func load(_ source: String) throws {
        runtime = LoomRuntime(document: try LoomCompiler.compile(source))
        for rows in runtime.lazyForEaches { for index in 0..<rows.rowCount { runtime.realize(rows, row: index) } }
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 400))
    }

    private func view(_ id: String) throws -> Element {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(runtime.root), id)
    }

    private func bare(_ kind: NodeKind, _ children: [Element] = []) -> Element {
        let e = Element(node: 0, kind: kind, scope: .empty)
        e.children = children
        for child in children { child.parent = e }
        return e
    }

    func testAViewIsDrawnNearTheScreenAndDroppedFarFromIt() {
        func check(_ frame: CGRect, new: LoomDrawnRows.Place, drawn: LoomDrawnRows.Place, line: UInt = #line) {
            XCTAssertEqual(window.place(of: frame, drawn: false, in: screen), new, "new", line: line)
            XCTAssertEqual(window.place(of: frame, drawn: true, in: screen), drawn, "drawn", line: line)
        }
        func row(_ y: CGFloat) -> CGRect { CGRect(x: 0, y: y, width: 200, height: 20) }
        func column(_ x: CGFloat) -> CGRect { CGRect(x: x, y: 1100, width: 50, height: 20) }
        check(row(1200), new: .entering, drawn: .kept)
        check(row(1499), new: .entering, drawn: .kept)
        check(row(1501), new: .waiting, drawn: .kept)
        check(row(1699), new: .waiting, drawn: .kept)
        check(row(1701), new: .gone, drawn: .gone)
        check(row(881), new: .entering, drawn: .kept)
        check(row(879), new: .waiting, drawn: .kept)
        check(row(681), new: .waiting, drawn: .kept)
        check(row(679), new: .gone, drawn: .gone)
        check(column(299), new: .entering, drawn: .kept)
        check(column(301), new: .waiting, drawn: .kept)
        check(column(501), new: .gone, drawn: .gone)
        check(column(-149), new: .entering, drawn: .kept)
        check(column(-151), new: .waiting, drawn: .kept)
        check(column(-351), new: .gone, drawn: .gone)
    }

    func testAWaitingViewAsksForLayersAheadOnlyWhereTheyAreKeptForLong() {
        func asks(_ x: CGFloat, _ y: CGFloat, by window: LoomDrawnRows? = nil) -> Bool {
            (window ?? self.window).projects(CGRect(x: x, y: y, width: 200, height: 20), in: screen)
        }
        XCTAssertTrue(asks(0, 1649))
        XCTAssertFalse(asks(0, 1651))
        XCTAssertTrue(asks(0, 731))
        XCTAssertFalse(asks(0, 729))
        XCTAssertTrue(asks(449, 1100))
        XCTAssertFalse(asks(451, 1100))
        XCTAssertFalse(asks(0, 1410, by: LoomDrawnRows(createMargin: 300, keepMargin: 300, prefetchSlack: 50, deferredDetach: 2)), "everything that is kept is created at once")
    }

    func testRowsOfListsAndContentOfScrollsAreAskedForTheirPlace() throws {
        try load("""
        state on = true
        VStack(spacing: 0) {
            ScrollView { VStack { Rect().frame(width: 10, height: 10).id("inner") }.id("content") }.frame(width: 200, height: 50).id("scroll")
            ScrollView { if on { Rect().frame(width: 10, height: 10).id("shown") } }.frame(width: 200, height: 50)
            ScrollView { List { for n in range(1) key n { HStack { Rect().frame(width: 10, height: 10).id("dot") }.id("row") } }.id("list") }.frame(width: 200, height: 50)
            ScrollView(.horizontal) { HList { for n in range(1) key n { Rect().frame(width: 10, height: 10).id("cell") } }.id("line") }.frame(width: 200, height: 50)
        }.id("root")
        """)
        for id in ["content", "shown", "list", "row", "line", "cell"] { XCTAssertTrue(LoomCulling.isCandidate(try view(id)), id) }
        for id in ["root", "scroll", "inner", "dot"] { XCTAssertFalse(LoomCulling.isCandidate(try view(id)), id) }
    }

    func testAFrameThatEndsAtTheScreenEdgeTouchesIt() {
        func touches(_ x: CGFloat, _ y: CGFloat) -> Bool { LoomCulling.touches(CGRect(x: x, y: y, width: 50, height: 20), screen) }
        XCTAssertTrue(touches(0, 1100))
        XCTAssertTrue(touches(200, 1100))
        XCTAssertFalse(touches(200.5, 1100))
        XCTAssertTrue(touches(-50, 1100))
        XCTAssertFalse(touches(-50.5, 1100))
        XCTAssertTrue(touches(0, 1400))
        XCTAssertFalse(touches(0, 1400.5))
        XCTAssertTrue(touches(0, 980))
        XCTAssertFalse(touches(0, 979.5))
    }

    func testAContainerCullsItsChildrenOnceItLeavesTheScreen() throws {
        try load("""
        ScrollView { VStack(spacing: 0) {
            HStack(spacing: 0) { Rect().frame(width: 100, height: 300) }.id("line")
            Rect().frame(width: 200, height: 700)
        }.id("column") }
        """)
        let column = try view("column"), line = try view("line")
        XCTAssertEqual(column.frame, CGRect(x: 0, y: 0, width: 200, height: 1000))
        func culls(_ e: Element, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, chained: Bool = false) -> Bool {
            LoomCulling.cullsChildren(e, in: CGRect(x: x, y: y, width: width, height: height), chained: chained)
        }
        XCTAssertTrue(culls(column, 0, 0, 200, 400))
        XCTAssertFalse(culls(column, 0, 0, 200, 1000), "all of it is on the screen")
        XCTAssertTrue(culls(column, 0, 0, 200, 999))
        XCTAssertTrue(culls(column, 0, 1, 200, 1000))
        XCTAssertTrue(culls(column, 1, 0, 200, 1000))
        XCTAssertTrue(culls(column, 0, 0, 199, 1000))
        XCTAssertFalse(culls(line, 0, 100, 200, 400), "its own container does not cull")
        XCTAssertTrue(culls(line, 0, 100, 200, 400, chained: true))
        line.storedStyle.offsetX = 4
        XCTAssertFalse(culls(line, 0, 100, 200, 400, chained: true), "it is drawn outside its frame")
        let kinds = NodeKind.allCases.filter { LoomCulling.placesChildren(bare($0)) }
        XCTAssertEqual(kinds, [.vstack, .hstack, .grid, .wrap])
    }

    func testViewsThatHoldOthersOrANativeControlAreNotPlain() {
        func special(_ views: LoomPlainViews) -> Set<NodeKind> { Set(NodeKind.allCases.filter { !views.isPlain(bare(.vstack, [bare(.rect), bare($0)])) }) }
        let fixed: Set<NodeKind> = [.textField, .scroll, .hscroll, .list, .hlist, .particles]
        var views = LoomPlainViews(hosting: [])
        XCTAssertEqual(special(views), fixed)
        views.host([.toggle, .keyEntry])
        XCTAssertEqual(special(views), fixed.union([.toggle, .keyEntry]))
        for kind in NodeKind.allCases { XCTAssertEqual(NodeKind.allCases.filter(LoomPlainViews(hosting: [kind]).hosts), [kind]) }
        let moved = bare(.rect)
        moved.storedStyle.rotation = 3
        XCTAssertFalse(views.isPlain(bare(.vstack, [bare(.hstack, [moved])])))
    }

    func testALargeTreeIsNotSearchedToItsEnd() {
        let views = LoomPlainViews(hosting: [])
        XCTAssertTrue(views.isPlain(bare(.vstack, (0..<63).map { _ in bare(.rect) })))
        XCTAssertFalse(views.isPlain(bare(.vstack, (0..<64).map { _ in bare(.rect) })))
        XCTAssertTrue(views.isPlain(bare(.vstack, [bare(.hstack, (0..<61).map { _ in bare(.rect) }), bare(.rect)])))
        XCTAssertFalse(views.isPlain(bare(.vstack, [bare(.hstack, (0..<62).map { _ in bare(.rect) }), bare(.rect)])))
    }

    func testAnAnswerIsKeptUntilTheViewOrTheNativeControlsChange() {
        var views = LoomPlainViews(hosting: [])
        let toggle = bare(.toggle), row = bare(.vstack, [toggle])
        XCTAssertTrue(views.isPlain(row))
        toggle.storedStyle.offsetY = 9
        XCTAssertTrue(views.isPlain(row), "answered from memory")
        row.cullPlain = 0
        XCTAssertFalse(views.isPlain(row))
        toggle.storedStyle.offsetY = 0
        XCTAssertFalse(views.isPlain(row), "answered from memory")
        views.host([])
        XCTAssertTrue(views.isPlain(row))
        views.host([.toggle])
        XCTAssertFalse(views.isPlain(row))
        for _ in 0..<(1 << 14) - 3 { views.host([]) }
        XCTAssertTrue(views.isPlain(row))
        XCTAssertEqual(row.cullPlain, 0x8001)
        toggle.storedStyle.offsetY = 9
        XCTAssertTrue(views.isPlain(row), "the last answer that fits is remembered too")
        views.host([])
        XCTAssertFalse(views.isPlain(row))
        XCTAssertEqual(row.cullPlain, 2)
    }

    func testOnlyViewsThatNothingChangesFromOutsideMayRest() throws {
        let resting = NodeKind.allCases.filter { LoomStillViews.mayRest(bare($0)) }
        XCTAssertEqual(Set(resting), [.vstack, .hstack, .zstack, .text, .image, .spacer, .divider, .rect, .circle, .grid, .wrap, .svg, .button, .conditional, .forEach,
                                      .group, .bind, .waveform, .radialProgress, .progress])
        let media = bare(.media)
        media.renderObject = runtimeStandIn
        XCTAssertTrue(LoomStillViews.mayRest(media))
        let changes: [(String, (inout Style) -> Void)] = [
            ("above", { $0.aboveNatives = true }), ("below", { $0.belowNatives = true }), ("order", { $0.zIndex = -1 }), ("cube", { $0.cube = .int(1) }),
            ("glass", { $0.glassGroup = 0 }), ("surface", { $0.backdrop = .string("glass") }), ("masking", { $0.maskContent = true }),
            ("blend", { $0.blend = "multiply" }), ("mask", { $0.mask = .string("content") }),
        ]
        for (name, change) in changes {
            let e = bare(.vstack)
            e.updateStyle(change)
            XCTAssertFalse(LoomStillViews.mayRest(e), name)
        }
        let tilted = bare(.vstack)
        tilted.updateStyle { $0.rotation = 4 }
        XCTAssertTrue(LoomStillViews.mayRest(tilted))
        try load("ScrollView { List { for n in range(3) key n { Rect().frame(width: 10, height: 10) } } }")
        XCTAssertFalse(LoomStillViews.mayRest(try XCTUnwrap(runtime.lazyForEaches.first)))
    }

    private let runtimeStandIn = NSObject()

    func testAViewRestsWhenAllItsChildrenDo() {
        let children = [bare(.rect), bare(.text), bare(.rect)], row = bare(.hstack, children)
        XCTAssertFalse(LoomStillViews.childrenRest(row))
        for child in children { child.walkStatic = true }
        XCTAssertTrue(LoomStillViews.childrenRest(row))
        children[2].walkStatic = false
        XCTAssertFalse(LoomStillViews.childrenRest(row))
        XCTAssertTrue(LoomStillViews.childrenRest(bare(.rect)))
    }

    func testAScrolledColumnDrawsWhatIsNearAndKeepsItForAWhile() throws {
        let cells = (0..<40).map { "HStack(spacing: 0) { Rect().frame(width: 100, height: 50).id(\"a\($0)\") Rect().frame(width: 100, height: 50).id(\"b\($0)\") }.id(\"r\($0)\")" }
        try load("ScrollView { VStack(spacing: 0) { Rect().frame(width: 200, height: 10) \(cells.joined(separator: "\n")) }.id(\"column\") }.id(\"scroll\")")
        let views = LoomPlainViews(hosting: []), column = try view("column")
        let rows = try (0..<40).map { try view("r\($0)") }
        var visits = 0
        func drop(_ e: Element) {
            e.rendered = false
            e.children.forEach(drop)
        }
        func walk(_ e: Element, in visible: CGRect, culls: Bool) {
            if LoomCulling.isCandidate(e) || (culls && !LoomCulling.touches(e.frame, visible) && views.isPlain(e)) {
                switch window.place(of: e.frame, drawn: e.rendered, in: visible) {
                case .kept, .entering: break
                case .gone: return drop(e)
                case .waiting: return
                }
            }
            visits += 1
            e.rendered = true
            let inside = LoomCulling.placesChildren(e) && LoomCulling.cullsChildren(e, in: visible, chained: culls)
            for child in e.children { walk(child, in: visible.offsetBy(dx: -e.frame.minX, dy: -e.frame.minY), culls: inside) }
        }
        var expected = Set<Int>()
        for y: CGFloat in [0, 120, 270, 900, 1000, 1320, 1600, 1200, 600, 0] {
            let visible = CGRect(x: 0, y: y, width: 200, height: 400)
            visits = 0
            walk(column, in: visible, culls: false)
            for (index, row) in rows.enumerated() {
                let gap = max(row.frame.minY - visible.maxY, visible.minY - row.frame.maxY)
                if gap < 100 || (gap < 300 && expected.contains(index)) { expected.insert(index) } else { expected.remove(index) }
            }
            XCTAssertEqual(Set(rows.indices.filter { rows[$0].rendered }), expected, "\(y)")
            if y == 0 { XCTAssertEqual(visits, 2 + 3 * expected.count) }
        }
        XCTAssertEqual(expected, Set(0..<14))
    }
}
