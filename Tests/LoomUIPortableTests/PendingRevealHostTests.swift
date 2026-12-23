import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import XCTest

final class PendingRevealHostTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Screen: LoomPendingRevealHost {
        let runtime: LoomRuntime
        private let engine = LayoutEngine(measurer: Measurer())
        var pendingReveal: LoomPendingReveal? { didSet { oldValue?.leave(for: pendingReveal) } }
        var pendingRevealScheduled = false
        var isPlacingMinimalReveal = false
        var log: [String] = []
        var updates = 0
        var onMiss: () -> Void = {}

        init(rows: Int = 20) throws {
            let document = try LoomCompiler.compile(#"""
            state rows = 0
            state late = false
            state hidden = false
            ScrollView {
                if late { Rect().frame(width: 200, height: 30).hidden(hidden).id("late") }
                List(spacing: 0) { for n in range(rows) key n { Rect().frame(width: 200, height: 30).id("row-\(n)") } }
            }
            """#)
            runtime = LoomRuntime(document: document, initialState: ["rows": .int(rows)])
            runtime.rowHeightHint = { _, _ in 30 }
            layout()
        }

        private func layout() {
            _ = runtime.flush()
            engine.layout(runtime.root, in: CGSize(width: 200, height: 100))
        }

        func set(_ name: String, _ value: Value) {
            runtime.set(name, value)
            _ = runtime.flush()
            recheckPendingMinimalReveal()
            layout()
            if pendingReveal != nil { schedulePendingReveal() }
        }

        func place(_ id: String, edge: LoomRevealEdge = .bottom) {
            cancelPendingMinimalReveal()
            pendingReveal = LoomPendingReveal(id: id, mode: .minimal(edge: edge, previous: nil)) { [weak self] in self?.log.append("done \(id)") }
            schedulePendingReveal()
        }

        func center(_ id: String, flash: Bool = false) {
            pendingReveal = LoomPendingReveal(id: id, mode: .centered(flash: flash))
            schedulePendingReveal()
        }

        func element(id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                element.style.id == id ? element : element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func updateForMinimalReveal() {
            XCTAssertTrue(isPlacingMinimalReveal)
            updates += 1
            layout()
        }

        func reveal(id: String, animated: Bool, flash: Bool) -> Bool {
            XCTAssertFalse(isPlacingMinimalReveal)
            guard animated, let row = element(id: id), !row.style.hidden else {
                log.append("miss \(id)")
                onMiss()
                return false
            }
            log.append(flash ? "flash \(id)" : "center \(id)")
            return true
        }

        func revealMinimally(id: String, edge: LoomRevealEdge, previous: String?) {
            updateForMinimalReveal()
            guard let row = element(id: id), let scroll = LoomMinimalRevealAlignment.scroll(hiding: row) else { return log.append("in sight") }
            let alignment = LoomMinimalRevealAlignment(row: row, scroll: scroll, edge: edge, previous: nil, presentedOffset: nil)
            if let offset = alignment.nextOffset { scroll.scrollOffset.y = offset }
            log.append("scroll \(Int(scroll.scrollOffset.y))")
        }
    }

    private func turn() {
        let turn = expectation(description: "turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 20)
    }

    private func settle(_ screen: Screen, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<4 { turn() }
        XCTAssertFalse(screen.pendingRevealScheduled, file: file, line: line)
        XCTAssertFalse(screen.isPlacingMinimalReveal, file: file, line: line)
    }

    func testAMinimalRevealRunsOnceInTheNextTurnAndReportsAfterItsScroll() throws {
        let screen = try Screen()
        screen.place("row-9")
        XCTAssertEqual(screen.log, [])
        XCTAssertEqual(screen.updates, 0)
        settle(screen)
        XCTAssertEqual(screen.log, ["scroll 200", "done row-9"])
        XCTAssertNil(screen.pendingReveal)
        screen.place("row-7")
        settle(screen)
        XCTAssertEqual(screen.log.suffix(2), ["in sight", "done row-7"])
    }

    func testANewerRequestTakesTheTurnAndTheOlderOneOnlyReports() throws {
        let screen = try Screen()
        screen.place("row-9")
        screen.place("row-12")
        XCTAssertEqual(screen.log, ["done row-9"])
        settle(screen)
        XCTAssertEqual(screen.log, ["done row-9", "scroll 290", "done row-12"])
        XCTAssertNil(screen.pendingReveal)
        screen.place("row-3")
        screen.center("late")
        settle(screen)
        XCTAssertEqual(screen.log.suffix(2), ["done row-12", "done row-3"])
        XCTAssertEqual(screen.pendingReveal?.id, "late")
        XCTAssertEqual(screen.updates, 2)
    }

    func testARevealRequestedWhenAnotherOneReportsGetsItsOwnTurn() throws {
        let screen = try Screen()
        screen.pendingReveal = LoomPendingReveal(id: "row-9", mode: .minimal(edge: .bottom, previous: nil)) { [weak screen] in screen?.place("row-0", edge: .top) }
        screen.schedulePendingReveal()
        settle(screen)
        XCTAssertEqual(screen.log, ["scroll 200", "scroll 0", "done row-0"])
    }

    func testAMissingRowIsPlacedOnceItsListHasIt() throws {
        let screen = try Screen(rows: 5)
        screen.place("row-9")
        screen.schedulePendingReveal()
        settle(screen)
        screen.schedulePendingReveal()
        settle(screen)
        XCTAssertEqual(screen.updates, 1)
        let pending = try XCTUnwrap(screen.pendingReveal)
        screen.pendingReveal = pending
        XCTAssertEqual(screen.log, [])
        screen.set("rows", 20)
        settle(screen)
        XCTAssertEqual(screen.log, ["scroll 200", "done row-9"])
    }

    func testAChangedListWithoutTheRowEndsTheWait() throws {
        let screen = try Screen(rows: 5)
        screen.place("row-9")
        settle(screen)
        screen.set("rows", 9)
        XCTAssertNil(screen.pendingReveal)
        XCTAssertEqual(screen.log, ["done row-9"])
    }

    func testACenteredRevealWaitsForItsRowAndStaysWhileTheRowIsHidden() throws {
        let screen = try Screen()
        screen.center("late", flash: true)
        XCTAssertFalse(screen.pendingRevealScheduled)
        let pending = try XCTUnwrap(screen.pendingReveal)
        screen.runtime.set("hidden", true)
        screen.set("late", true)
        settle(screen)
        XCTAssertEqual(screen.log, ["miss late"])
        XCTAssertTrue(screen.pendingReveal === pending)
        screen.set("hidden", false)
        settle(screen)
        XCTAssertEqual(screen.log, ["miss late", "flash late"])
        XCTAssertNil(screen.pendingReveal)
    }

    func testAMissedCenteredRevealDoesNotReplaceANewerOne() throws {
        let screen = try Screen()
        screen.runtime.set("hidden", true)
        screen.set("late", true)
        screen.onMiss = { [weak screen] in screen?.place("row-9") }
        screen.center("late")
        settle(screen)
        XCTAssertEqual(screen.log, ["miss late", "scroll 200", "done row-9"])
        XCTAssertNil(screen.pendingReveal)
    }

    func testOnlyAMinimalRevealIsCancelledByAnotherScroll() throws {
        let screen = try Screen()
        screen.place("row-9")
        screen.cancelPendingMinimalReveal()
        settle(screen)
        XCTAssertEqual(screen.log, ["done row-9"])
        screen.center("late")
        screen.cancelPendingMinimalReveal()
        XCTAssertNotNil(screen.pendingReveal)
    }

    func testATurnInsideAnotherPlacementLeavesItsMark() throws {
        let screen = try Screen()
        screen.place("row-9")
        screen.isPlacingMinimalReveal = true
        turn()
        XCTAssertEqual(screen.log, ["scroll 200", "done row-9"])
        XCTAssertTrue(screen.isPlacingMinimalReveal)
    }
}
