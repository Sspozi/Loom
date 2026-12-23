import LoomCompiler
@testable import LoomCore
import XCTest
@testable import LoomUI

final class RevealAlignmentTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private var runtime: LoomRuntime!

    private func rows(_ height: Int = 30, insets: String = "") throws -> (scroll: Element, rows: [Element]) {
        runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state gone = -1
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40)
            ScrollView {
                VStack(spacing: 0) { for n in range(20) key n { Rect().frame(width: 200, height: \(height)).hidden(n == gone) } }
            }\(insets).frame(height: 100)
        }
        """))
        layout()
        let scroll = try XCTUnwrap(runtime.root.children.last)
        XCTAssertEqual(scroll.frame, CGRect(x: 0, y: 40, width: 200, height: 100))
        return (scroll, try XCTUnwrap(scroll.layoutChildren.first).layoutChildren)
    }

    private func layout() {
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 200, height: 140))
    }

    private func alignment(_ row: Element, in scroll: Element, _ edge: LoomRevealEdge, previous: Element? = nil, presented: CGFloat? = nil) -> LoomMinimalRevealAlignment {
        LoomMinimalRevealAlignment(row: row, scroll: scroll, edge: edge, previous: previous, presentedOffset: presented)
    }

    private func hidden(_ rows: [Element], by scroll: Element) -> [Int] {
        rows.indices.filter { LoomMinimalRevealAlignment.scroll(hiding: rows[$0]) === scroll }
    }

    func testOnlyARowOutOfSightNeedsAScroll() throws {
        let (scroll, rows) = try rows()
        XCTAssertEqual(hidden(rows, by: scroll), Array(3..<20))
        scroll.scrollOffset.y = 20
        XCTAssertEqual(hidden(rows, by: scroll), [0] + Array(4..<20))
        runtime.set("gone", 9)
        layout()
        XCTAssertEqual(hidden(rows, by: scroll), [0] + Array(4..<20).filter { $0 != 9 })
        XCTAssertNil(LoomMinimalRevealAlignment.scroll(hiding: scroll))
    }

    func testARowUnderTheBottomInsetIsOutOfSight() throws {
        let (scroll, rows) = try rows(insets: ".contentInsets(top: 24, bottom: 16)")
        scroll.scrollOffset.y = 14
        XCTAssertEqual(hidden(rows, by: scroll), Array(2..<20))
        XCTAssertEqual(alignment(rows[2], in: scroll, .bottom).nextOffset, 30)
    }

    func testARowStopsAtTheEdgeItComesFromWithRoomForItsNeighbour() throws {
        let (scroll, rows) = try rows()
        XCTAssertEqual(alignment(rows[5], in: scroll, .bottom).nextOffset, 80)
        XCTAssertEqual(alignment(rows[5], in: scroll, .bottom, previous: rows[6]).nextOffset, 110)
        scroll.scrollOffset.y = 300
        XCTAssertEqual(alignment(rows[5], in: scroll, .top).nextOffset, 150)
        XCTAssertEqual(alignment(rows[5], in: scroll, .top, previous: rows[4]).nextOffset, 120)
    }

    func testAScrollEndsWithTheContentAndMovesNothingAtItsTarget() throws {
        let (scroll, rows) = try rows()
        XCTAssertEqual(alignment(rows[19], in: scroll, .bottom, previous: rows[18]).nextOffset, 500)
        XCTAssertNil(alignment(rows[0], in: scroll, .top).nextOffset)
        scroll.scrollOffset.y = 80
        XCTAssertNil(alignment(rows[5], in: scroll, .bottom).nextOffset)
        let (inset, first) = try self.rows(insets: ".contentInsets(top: 24, bottom: 16)")
        XCTAssertTrue(alignment(first[1], in: inset, .top, previous: first[0]).target.canAnimate)
        XCTAssertFalse(alignment(first[0], in: inset, .top, previous: first[1]).target.canAnimate)
    }

    func testEveryRowIsInSightAfterOneScroll() throws {
        for insets in ["", ".contentInsets(top: 24, bottom: 16)"] {
            let (scroll, rows) = try rows(insets: insets)
            for (index, row) in rows.enumerated() {
                for start in stride(from: CGFloat(0), through: scroll.maxScrollOffset, by: 37) {
                    scroll.scrollOffset.y = start
                    guard LoomMinimalRevealAlignment.scroll(hiding: row) != nil else { continue }
                    let above = LoomFocusTraversal.absoluteFrame(row).minY < scroll.frame.minY
                    let reveal = alignment(row, in: scroll, above ? .top : .bottom)
                    scroll.scrollOffset.y = try XCTUnwrap(reveal.nextOffset)
                    XCTAssertNil(LoomMinimalRevealAlignment.scroll(hiding: row), "row \(index) from \(start)")
                    XCTAssertNil(reveal.nextOffset)
                }
            }
        }
    }

    func testARowTallerThanItsScrollViewIsNotChasedForever() throws {
        let (scroll, rows) = try rows(160)
        let reveal = alignment(rows[2], in: scroll, .top)
        scroll.scrollOffset.y = try XCTUnwrap(reveal.nextOffset)
        XCTAssertEqual(scroll.scrollOffset.y, 320)
        XCTAssertNotNil(LoomMinimalRevealAlignment.scroll(hiding: rows[2]))
        XCTAssertNil(reveal.nextOffset)
    }

    func testALongScrollStartsOneViewportAwayFromItsTarget() throws {
        let (scroll, rows) = try rows()
        scroll.scrollOffset.y = 410
        let near = try XCTUnwrap(alignment(rows[16], in: scroll, .bottom, presented: 330).animationStart())
        XCTAssertEqual(near.offset, 330)
        XCTAssertTrue(near.near)
        let far = try XCTUnwrap(alignment(rows[16], in: scroll, .bottom, presented: 0).animationStart())
        XCTAssertEqual(far.offset, 310)
        XCTAssertFalse(far.near)
        XCTAssertNil(alignment(rows[16], in: scroll, .bottom).animationStart())
    }

    func testPendingRevealTakeCompletionIsSingleShot() {
        var called = 0
        let pending = LoomPendingReveal(id: "row-1", mode: .minimal(edge: .top, previous: "row-0")) {
            called += 1
        }
        let first = pending.takePlacementCompletion()
        XCTAssertNotNil(first)
        XCTAssertNil(pending.takePlacementCompletion())
        first?()
        XCTAssertEqual(called, 1)
    }

    func testAnimationStartNearAndFarClamping() {
        XCTAssertNil(LoomMinimalRevealMath.animationStart(presentedOffset: nil, target: 100, viewportHeight: 200, maxScrollOffset: 500))

        let near = LoomMinimalRevealMath.animationStart(presentedOffset: 250, target: 100, viewportHeight: 200, maxScrollOffset: 500)
        XCTAssertEqual(near?.offset, 250)
        XCTAssertEqual(near?.near, true)

        let farDown = LoomMinimalRevealMath.animationStart(presentedOffset: 0, target: 400, viewportHeight: 200, maxScrollOffset: 500)
        XCTAssertEqual(farDown?.offset, 200)
        XCTAssertEqual(farDown?.near, false)

        let farUp = LoomMinimalRevealMath.animationStart(presentedOffset: 700, target: 100, viewportHeight: 200, maxScrollOffset: 500)
        XCTAssertEqual(farUp?.offset, 300)
        XCTAssertEqual(farUp?.near, false)
    }

    func testTargetOffsetTopAndBottomEdges() {
        let top = LoomMinimalRevealMath.targetOffset(
            rowMinY: 320,
            rowHeight: 40,
            viewportMinY: 100,
            viewportHeight: 200,
            scrollOffsetY: 100,
            contentSizeHeight: 1000,
            insetTop: 20,
            insetBottom: 10,
            maxScrollOffset: 800,
            edge: .top,
            previousHeight: 30
        )
        XCTAssertEqual(top.offset, 270)
        XCTAssertTrue(top.canAnimate)

        let bottom = LoomMinimalRevealMath.targetOffset(
            rowMinY: 320,
            rowHeight: 40,
            viewportMinY: 100,
            viewportHeight: 200,
            scrollOffsetY: 100,
            contentSizeHeight: 1000,
            insetTop: 20,
            insetBottom: 10,
            maxScrollOffset: 800,
            edge: .bottom,
            previousHeight: 30
        )
        XCTAssertEqual(bottom.offset, 200)
        XCTAssertTrue(bottom.canAnimate)

        let clampedZero = LoomMinimalRevealMath.targetOffset(
            rowMinY: 50,
            rowHeight: 40,
            viewportMinY: 100,
            viewportHeight: 200,
            scrollOffsetY: 0,
            contentSizeHeight: 1000,
            insetTop: 20,
            insetBottom: 0,
            maxScrollOffset: 800,
            edge: .top,
            previousHeight: 10
        )
        XCTAssertEqual(clampedZero.offset, 0)
        XCTAssertFalse(clampedZero.canAnimate)
    }
}
