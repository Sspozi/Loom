import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class ListMovesTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Page {
        let runtime: LoomRuntime
        private let engine = LayoutEngine(measurer: Measurer())
        var scroll: Element { runtime.root }
        let top: CGFloat = 15

        init() throws {
            runtime = LoomRuntime(document: try LoomCompiler.compile("""
            state rows = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
            ScrollView { List(spacing: 0) { for row in rows key row { Rect().frame(width: 200, height: 20 + row) } }.padding(top: 15) }
            """), trust: .app)
            layout()
            runtime.root.scrollOffset.y = 50
        }

        @discardableResult
        func layout() -> [LoomLazyRowMove] {
            let moves = runtime.flush().lazyRowMoves
            for list in runtime.lazyForEaches { for index in 0..<list.rowCount { runtime.realize(list, row: index) } }
            _ = runtime.flush()
            engine.layout(runtime.root, in: CGSize(width: 200, height: 100))
            return moves
        }

        func list() throws -> Element { try XCTUnwrap(runtime.lazyForEaches.first) }

        func move(_ key: Int) throws -> LoomLazyRowMove {
            let list = try list()
            let index = try XCTUnwrap(list.lazyRows?.firstIndex { $0.flatMap { runtime.rowKey(of: $0) } == .int(key) })
            return LoomLazyRowMove(list: list, key: .int(key), row: list.lazyRows?[index] ?? nil, oldOffset: list.rowOffsets[index])
        }

    }

    func testAMoveRemembersWhereTheRowWas() throws {
        let page = try Page(), move = LoomListMove(try page.move(3), in: page.scroll, top: page.top)
        XCTAssertEqual(move.key, .int(3))
        XCTAssertEqual(move.oldY, 15 + 43 - 50)
        XCTAssertEqual(move.oldHeight, 23)
        XCTAssertEqual(move.oldScrollOffset, 50)
        let list = try page.list()
        XCTAssertTrue(move.list === list)
        let missing = LoomListMove(LoomLazyRowMove(list: list, key: .int(99), row: nil, oldOffset: 70), in: page.scroll, top: page.top)
        XCTAssertEqual(missing.oldY, 35)
        XCTAssertEqual(missing.oldHeight, 0)
        XCTAssertNil(missing.oldRow)
    }

    func testAMovedRowTravelsOutOfTheScreen() throws {
        let page = try Page(), list = try page.list()
        XCTAssertTrue(page.runtime.applyListOps("rows", [.move(key: .int(3), to: 8)]))
        let moves = page.layout()
        XCTAssertEqual(moves.map(\.key), [.int(3)])
        let move = LoomListMove(try XCTUnwrap(moves.first), in: page.scroll, top: page.top)
        XCTAssertEqual(move.oldY, 15 + 43 - 50)
        XCTAssertEqual(move.oldHeight, 23)
        let index = try XCTUnwrap(page.runtime.lazyIndex(of: .int(3), in: list, hint: nil))
        XCTAssertEqual(index, 8)
        XCTAssertEqual(move.travel(to: index, in: page.scroll, top: page.top), .init(moves: true, startsOnScreen: true, endsOnScreen: false))
        XCTAssertEqual(move.travel(to: 2, in: page.scroll, top: page.top), .init(moves: false, startsOnScreen: true, endsOnScreen: true))
        XCTAssertNil(move.travel(to: 10, in: page.scroll, top: page.top))
        XCTAssertNil(move.travel(to: -1, in: page.scroll, top: page.top))
    }

    private func travel(from oldOffset: CGFloat, row: Bool = true, to index: Int, in page: Page) throws -> LoomListMove.Travel {
        let list = try page.list()
        let move = LoomLazyRowMove(list: list, key: .int(1), row: row ? list.lazyRows?[0] ?? nil : nil, oldOffset: oldOffset)
        return try XCTUnwrap(LoomListMove(move, in: page.scroll, top: page.top).travel(to: index, in: page.scroll, top: page.top))
    }

    func testARowIsSeenWhenAnyPartOfItIsOnScreen() throws {
        let page = try Page()
        for (offset, seen) in [(14, false), (14.1, true), (134.9, true), (135, false)] as [(CGFloat, Bool)] {
            XCTAssertEqual(try travel(from: offset, to: 0, in: page).startsOnScreen, seen, "\(offset)")
            XCTAssertFalse(try travel(from: offset, row: false, to: 0, in: page).startsOnScreen)
        }
        for (scroll, seen) in [(35.9, true), (36, false), (0, true)] as [(CGFloat, Bool)] {
            page.scroll.scrollOffset.y = scroll
            XCTAssertEqual(try travel(from: 0, to: 0, in: page).endsOnScreen, seen, "\(scroll)")
        }
        page.scroll.scrollOffset.y = 0
        XCTAssertTrue(try travel(from: 0, to: 3, in: page).endsOnScreen)
        XCTAssertFalse(try travel(from: 0, to: 4, in: page).endsOnScreen)
    }

    func testRowsCrossfadeWhenTheyMoveInView() {
        func fades(_ start: Bool, _ end: Bool, moves: Bool = true, throughout: Bool) -> Bool {
            LoomListMove.Travel(moves: moves, startsOnScreen: start, endsOnScreen: end).crossfades(whenSeenThroughout: throughout)
        }
        for throughout in [true, false] {
            XCTAssertTrue(fades(true, false, throughout: throughout))
            XCTAssertTrue(fades(false, true, throughout: throughout))
            XCTAssertFalse(fades(false, false, throughout: throughout))
            XCTAssertEqual(fades(true, true, throughout: throughout), throughout)
            XCTAssertFalse(fades(true, false, moves: false, throughout: throughout))
        }
    }

    func testSnapshotUsesTheFirstAttachedLayerOfTheVisibleOutgoingRow() {
        final class Layer {
            var attached = true
        }
        let row = Element(node: 0, kind: .vstack, scope: .empty)
        let group = Element(node: 1, kind: .group, scope: .empty)
        let child = Element(node: 2, kind: .rect, scope: .empty)
        let sibling = Element(node: 3, kind: .rect, scope: .empty)
        row.children = [group, sibling]
        group.children = [child]
        let top = Layer(), nested = Layer(), last = Layer()
        row.renderObject = top
        child.renderObject = nested
        sibling.renderObject = last
        func target(_ outgoing: Element?, visible: Bool = true) -> Layer? {
            let move = LoomListRowCrossfade(outgoing: outgoing, incoming: sibling, visibleOrigin: visible, scrollShift: 0)
            return move.snapshotTarget(isAttached: { $0.attached })
        }
        XCTAssertNil(target(nil))
        XCTAssertNil(target(row, visible: false))
        XCTAssertTrue(target(row) === top)
        top.attached = false
        XCTAssertTrue(target(row) === nested)
        nested.attached = false
        XCTAssertTrue(target(row) === last)
        last.attached = false
        XCTAssertNil(target(row))
    }

    func testARowThatStaysDoesNotMove() throws {
        let page = try Page()
        XCTAssertFalse(try travel(from: 21, to: 1, in: page).moves)
        XCTAssertFalse(try travel(from: 21.0005, to: 1, in: page).moves)
        XCTAssertTrue(try travel(from: 21.01, to: 1, in: page).moves)
        XCTAssertTrue(try travel(from: 20.99, to: 1, in: page).moves)
        let list = try page.list()
        let move = LoomListMove(LoomLazyRowMove(list: list, key: .int(2), row: nil, oldOffset: 21), in: page.scroll, top: page.top)
        page.scroll.scrollOffset.y = 40
        XCTAssertTrue(try XCTUnwrap(move.travel(to: 1, in: page.scroll, top: page.top)).moves)
    }
}
