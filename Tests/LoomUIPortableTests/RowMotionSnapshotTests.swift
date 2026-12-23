import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class RowMotionSnapshotTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var runtime: LoomRuntime!
    private var list: Element { runtime.lazyForEaches[0] }

    override func setUpWithError() throws {
        runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state rows = [1, 2, 3, 4]
        state tall = 0
        ScrollView { List(spacing: 0) { for n in rows key n { Rect().frame(width: 100, height: n == tall ? 50 : 20) } }.padding(top: 5) }
        """))
    }

    private func layout() {
        for index in 0 ..< list.rowCount { runtime.realize(list, row: index) }
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 60))
    }

    private func show(_ rows: [Int?], tall: Int? = 0) {
        runtime.set("rows", .list(rows.map { $0.map(Value.int) ?? .null }))
        runtime.set("tall", tall.map(Value.int) ?? .null)
        _ = runtime.flush()
        layout()
    }

    private func snapshot() -> LoomRowMotionSnapshot? {
        LoomRowMotionSnapshot(of: list, until: { _ in 9 })
    }

    private func row(_ key: Int) throws -> Element {
        try XCTUnwrap(list.children.first { $0.key == .int(key) })
    }

    private func origin(_ snapshot: LoomRowMotionSnapshot, anchor: Int?) throws -> LoomRowMotionOrigin {
        try XCTUnwrap(snapshot.origin(to: try XCTUnwrap(snapshot.placesNow), anchor: anchor))
    }

    func testRowsMoveFromThePlacesTheyHadBeforeTheLayout() throws {
        layout()
        let scroll = try XCTUnwrap(list.verticalListPlace).scroll
        scroll.scrollOffset.y = 22
        let snapshot = try XCTUnwrap(snapshot())
        show([1, 2, 3, 4], tall: 2)
        scroll.scrollOffset.y = 40
        let now = try XCTUnwrap(snapshot.placesNow)
        XCTAssertEqual(now, LoomRowPlaces(offsets: [0, 20, 70, 90], heights: [20, 50, 20, 20], scroll: 40))
        let before = LoomRowPlaces(offsets: [0, 20, 40, 60], heights: [20, 20, 20, 20], scroll: 22)
        XCTAssertEqual(try origin(snapshot, anchor: nil), LoomRowMotionOrigin(from: before, to: now, top: 5, anchor: 0))
        XCTAssertEqual(try origin(snapshot, anchor: 3), LoomRowMotionOrigin(from: before, to: now, top: 5, anchor: 3))
        XCTAssertNil(snapshot.origin(to: now, anchor: 4))
        XCTAssertTrue(snapshot.list === list && snapshot.scroll === scroll)
        XCTAssertEqual(snapshot.until, 9)
    }

    func testOnlyAListWithAsManyRowsAsBeforeMovesInBlocks() throws {
        layout()
        let snapshot = try XCTUnwrap(snapshot())
        show([1, 3, 4])
        XCTAssertNil(snapshot.placesNow)
        show([1, 2, 3, 4, 5])
        XCTAssertNil(snapshot.placesNow)
        show([])
        XCTAssertNil(snapshot.placesNow)
        show([4, 3, 2, 1])
        XCTAssertNotNil(snapshot.placesNow)
        let offset = list.rowOffsets.removeLast()
        XCTAssertNil(snapshot.placesNow)
        list.rowOffsets.append(offset)
        XCTAssertNotNil(snapshot.placesNow)
        list.rowHeights.removeLast()
        XCTAssertNil(snapshot.placesNow)
    }

    func testAListWithoutPlacedRowsOrAShownScrollViewIsLeftOut() throws {
        XCTAssertNil(snapshot())
        layout()
        XCTAssertNotNil(snapshot())
        XCTAssertNil(LoomRowMotionSnapshot(of: list, until: { _ in nil }))
        list.offsetsValid = false
        XCTAssertNil(snapshot())
        show([])
        XCTAssertNil(snapshot())
    }

    func testAResizedAnchorHandsOutItsElementFromBeforeByKey() throws {
        layout()
        let snapshot = try XCTUnwrap(snapshot()), old = try row(2)
        show([1, 3, 4])
        show([2, 1, 3, 4], tall: 2)
        XCTAssertFalse(try row(2) === old)
        let resized = try XCTUnwrap(snapshot.resizedAnchor(of: try origin(snapshot, anchor: 0)))
        XCTAssertTrue(resized.old === old)
        XCTAssertEqual(resized.key, .int(2))
        XCTAssertNil(snapshot.resizedAnchor(of: try origin(snapshot, anchor: 1)))
    }

    func testANewRowOrARowWithoutAKeyHasNoElementFromBefore() throws {
        layout()
        let keyed = try XCTUnwrap(snapshot())
        show([1, 9, 3, 4], tall: 9)
        XCTAssertTrue(try origin(keyed, anchor: 1).resizesAnchor)
        XCTAssertNil(keyed.resizedAnchor(of: try origin(keyed, anchor: 1)))
        show([1, nil, 3, 4])
        let unkeyed = try XCTUnwrap(snapshot())
        show([1, nil, 3, 4], tall: nil)
        XCTAssertTrue(try origin(unkeyed, anchor: 1).resizesAnchor)
        XCTAssertNil(unkeyed.resizedAnchor(of: try origin(unkeyed, anchor: 1)))
    }
}
