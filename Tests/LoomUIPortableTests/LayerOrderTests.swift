import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class LayerOrderTests: XCTestCase {
    private final class Layer {
        let name: String
        weak var host: Layer?
        init(_ name: String, in host: Layer?) {
            self.name = name
            self.host = host
        }
    }

    private let host = Layer("host", in: nil)
    private var runtime: LoomRuntime?
    private var named: [String: Element] = [:]

    private func make(_ kind: NodeKind, _ name: String = "", _ children: [Element] = []) -> Element {
        let e = Element(node: 0, kind: kind, scope: .empty)
        e.children = children
        e.rendered = true
        for child in children { child.parent = e }
        named[name] = e
        return e
    }

    private func draw(_ names: String..., in other: Layer? = nil) throws {
        for name in names { try XCTUnwrap(named[name], name).renderObject = Layer(name, in: other ?? host) }
    }

    private func slot(_ name: String, holder: String? = nil, lifted: String? = nil) throws -> String {
        let slot = LoomLayerOrder.slot(for: try XCTUnwrap(named[name], name), layer: { $0.renderObject as? Layer }, isHere: { $0.host === self.host },
                                       holdsLayers: { e in holder.map { self.named[$0] === e } == true }, isLifted: { e in lifted.map { self.named[$0] === e } == true })
        switch slot {
        case .append: return "append"
        case .first: return "first"
        case let .above(layer): return "above \(layer.name)"
        case let .below(layer): return "below \(layer.name)"
        }
    }

    private func page() -> Element {
        let choice = make(.conditional, "if", [make(.rect, "d")])
        choice.rendered = false
        return make(.vstack, "page", [make(.rect, "a"), make(.hstack, "line", [make(.rect, "b"), make(.rect, "c")]), choice, make(.rect, "e")])
    }

    func testANewLayerGoesAboveTheNearestOneBeforeIt() throws {
        let root = page()
        try draw("a", "b", "e")
        XCTAssertEqual(try slot("c"), "above b")
        XCTAssertEqual(try slot("d"), "above b", "the last layer inside the line")
        XCTAssertEqual(try slot("b"), "above a", "nothing before it in the line")
        XCTAssertEqual(try slot("a"), "first")
        try draw("c")
        XCTAssertEqual(try slot("e"), "above c")
        try draw("d")
        XCTAssertEqual(try slot("e"), "above d")
        XCTAssertEqual(root.children.count, 4)
    }

    func testViewsWithoutALayerHereAreSkipped() throws {
        let root = page()
        try draw("a", "b", "c", "d")
        try XCTUnwrap(named["d"]).updateStyle { $0.hidden = true }
        XCTAssertEqual(try slot("e"), "above c", "a hidden view has no place")
        try draw("c", in: Layer("other", in: nil))
        XCTAssertEqual(try slot("e"), "above b", "its layer is somewhere else")
        let line = try XCTUnwrap(named["line"])
        line.rendered = false
        XCTAssertEqual(try slot("e"), "above a", "the line gets its layers later")
        line.rendered = true
        line.updateStyle { $0.clip = true }
        XCTAssertEqual(try slot("e"), "above a", "the line gets a layer of its own")
        XCTAssertEqual(root.children.count, 4)
    }

    func testTheSearchEndsAtTheLayerAroundTheView() throws {
        let root = make(.vstack, "screen", [make(.rect, "z"), page()])
        try draw("z")
        XCTAssertEqual(try slot("a"), "above z")
        XCTAssertEqual(try slot("a", holder: "page"), "first")
        XCTAssertEqual(try slot("b", holder: "line"), "first")
        XCTAssertEqual(try slot("c", lifted: "c"), "first")
        XCTAssertEqual(try slot("c", lifted: "line"), "first")
        try draw("b")
        XCTAssertEqual(try slot("c", lifted: "line"), "above b", "found before the line is asked")
        XCTAssertEqual(root.children.count, 2)
    }

    func testAPartOfALazyRowLooksOnlyInsideItsRow() throws {
        let runtime = LoomRuntime(document: try LoomCompiler.compile("ScrollView { List { for n in range(3) key n { HStack { Rect().id(\"a\\(n)\") VStack { Rect().id(\"b\\(n)\") Rect().id(\"d\\(n)\") } Rect().id(\"c\\(n)\") } } } }"))
        let rows = try XCTUnwrap(runtime.lazyForEaches.first)
        for index in 0..<3 { runtime.realize(rows, row: index) }
        _ = runtime.flush()
        func visit(_ e: Element) {
            e.rendered = true
            named[e.style.id] = e
            e.children.forEach(visit)
        }
        visit(rows)
        self.runtime = runtime
        try draw("a0", "b0", "c0")
        XCTAssertEqual(try slot("a1"), "append", "the rows before it do not count")
        try draw("c1")
        XCTAssertEqual(try slot("a1"), "below c1")
        try draw("d1")
        XCTAssertEqual(try slot("b1"), "below d1", "the closest one after it")
        try draw("b1")
        XCTAssertEqual(try slot("a1"), "below b1")
        try draw("a1")
        XCTAssertEqual(try slot("c1"), "above d1")
        XCTAssertEqual(try slot("b1"), "above a1")
    }

    func testTheSearchGivesUpInALargeTree() throws {
        func column(_ count: Int) throws {
            _ = make(.vstack, "page", [make(.rect, "a"), make(.vstack, "many", (0..<count).map { _ in make(.spacer) }), make(.rect, "z")])
            try draw("a")
        }
        try column(254)
        XCTAssertEqual(try slot("z"), "above a")
        try column(255)
        XCTAssertEqual(try slot("z"), "append")
        func line(_ count: Int) throws {
            _ = make(.vstack, "page", [make(.rect, "a"), make(.rect, "z")] + (0..<count).map { _ in make(.rect) })
            try draw("a")
        }
        try line(255)
        XCTAssertEqual(try slot("z"), "above a")
        try line(256)
        XCTAssertEqual(try slot("z"), "append")
        try line(257)
        XCTAssertEqual(try slot("z"), "append")
    }

    private func wanted(_ sublayers: [String], _ children: [Element]) -> [String]? {
        let layers = named.compactMapValues { $0.renderObject as? Layer }
        return LoomLayerOrder.wanted(children, among: sublayers.compactMap { layers[$0] }, layer: { $0.renderObject as? Layer }, isHere: { $0.host === self.host })?.map(\.name)
    }

    func testLayersAreSortedLikeTheirViewsOnlyWhenTheyAreNot() throws {
        let children = page().children
        try draw("a", "b", "c", "d", "e")
        XCTAssertNil(wanted(["a", "b", "c", "d", "e"], children))
        XCTAssertEqual(wanted(["b", "a", "c", "d", "e"], children), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(wanted(["a", "b", "c", "e", "d"], children), ["a", "b", "c", "d", "e"])
        try draw("d", in: Layer("other", in: nil))
        XCTAssertNil(wanted(["a", "b", "c", "e"], children), "a layer somewhere else does not count")
        XCTAssertEqual(wanted(["c", "b", "e", "a"], children), ["a", "b", "c", "e"])
        try XCTUnwrap(named["line"]).updateStyle { $0.hidden = true }
        XCTAssertNil(wanted(["c", "b", "a", "e"], children))
        XCTAssertNil(wanted(["e", "a"], [children[0]]), "one layer is always in order")
        try draw("line")
        try XCTUnwrap(named["line"]).updateStyle { $0.hidden = false }
        try XCTUnwrap(named["line"]).rendered = false
        XCTAssertEqual(wanted(["line", "a", "e"], children), ["a", "line", "e"], "what a layer holds is not looked at")
        XCTAssertNil(wanted(["a", "e"], children), "a layer that is not listed has no place")
    }

    func testALargeTreeIsNotSorted() throws {
        func sorts(_ count: Int) throws -> Bool {
            let children = [make(.rect, "a"), make(.rect, "b")] + (0..<count).map { _ in make(.spacer) }
            try draw("a", "b")
            return wanted(["b", "a"], children) != nil
        }
        XCTAssertTrue(try sorts(510))
        XCTAssertFalse(try sorts(511))
    }

    func testStacksGetALayerOnlyToPaintSomething() {
        let stacks: Set<NodeKind> = [.vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits], never: Set<NodeKind> = [.spacer, .conditional, .forEach, .group, .bind]
        for kind in NodeKind.allCases {
            let plain = make(kind), painted = make(kind), clipped = make(kind)
            painted.mayPaint = true
            clipped.updateStyle { $0.clip = true }
            XCTAssertEqual(LoomLayerOrder.needsLayer(plain), !stacks.contains(kind) && !never.contains(kind), "\(kind)")
            XCTAssertEqual(LoomLayerOrder.needsLayer(painted), !never.contains(kind), "\(kind)")
            XCTAssertEqual(LoomLayerOrder.needsLayer(clipped), !never.contains(kind), "\(kind)")
        }
    }
}
