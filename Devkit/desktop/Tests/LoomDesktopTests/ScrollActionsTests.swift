@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ScrollActionsTests: XCTestCase {
    private let size = CGSize(width: 180, height: 100)

    private func open(_ source: String, rtl: Bool = false) throws -> Screen {
        let document = try LoomCompiler.compile("import scroll\n" + source)
        let screen = try Screen(document: document, title: "", size: size, state: [:], rightToLeft: rtl)
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func find(_ screen: Screen, _ id: String) -> Element? {
        if screen.runtime.root.style.id == id { return screen.runtime.root }
        var found: Element?
        screen.runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func assertFlight(_ screen: Screen, _ action: String, at start: Double, from: CGFloat, to: CGFloat, _ samples: [(elapsed: Double, progress: CGFloat)],
                              _ offset: () -> CGFloat, line: UInt = #line) {
        XCTAssertTrue(screen.runtime.handle(action, []), line: line)
        for (elapsed, progress) in samples {
            screen.frame(size, scale: 1, time: start + elapsed)
            XCTAssertEqual(offset(), from + (to - from) * progress, accuracy: 0.05, "\(action) after \(elapsed) s", line: line)
        }
    }

    func testScrollsSpringLikeMacOSAndStartNoFurtherThanAViewportAway() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(height: 300)
            Rect().frame(height: 20).id("target")
            Rect().frame(height: 300)
        } }.id("list")
        on near() { scroll.toOffset("list", 80) }
        on show() { scroll.reveal("target", 10) }
        on bottom() { scroll.to("list", "bottom") }
        on top() { scroll.to("list", "top") }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        let spring: [(elapsed: Double, progress: CGFloat)] = [(0, 0), (0.05, 0.3797), (0.1, 0.7397), (0.2, 0.9679), (0.34, 0.9987), (0.36, 1)]
        assertFlight(screen, "near", at: 1, from: 0, to: 80, spring) { list.scrollOffset.y }
        assertFlight(screen, "show", at: 2, from: 190, to: 290, spring) { list.scrollOffset.y }
        assertFlight(screen, "bottom", at: 3, from: 420, to: 520, spring) { list.scrollOffset.y }
        assertFlight(screen, "top", at: 4, from: 100, to: 0, spring) { list.scrollOffset.y }
    }

    func testStripsSpringAcrossTheWholeDistance() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack { Rect().frame(width: 1000, height: 30) } }.id("strip")
        on move() { scroll.toOffset("strip", 600) }
        """)
        let strip = try XCTUnwrap(find(screen, "strip"))
        assertFlight(screen, "move", at: 1, from: 0, to: 600, [(0, 0), (0.1, 0.7342), (0.2, 0.9663), (0.36, 1)]) { strip.scrollOffset.x }
    }

    func testAFlightFollowsATargetThatMoves() throws {
        let source = """
        state tall = false
        ScrollView { VStack(spacing: 0) {
            Rect().frame(height: tall ? 400 : 300)
            Rect().frame(height: 20).id("target")
            Rect().frame(height: 300)
        } }.id("list")
        on go() { scroll.to("target", "top") }
        on show() { scroll.reveal("target", 10) }
        on grow() { tall = true }
        """
        for (action, end) in [("go", 300), ("show", 290)] as [(String, CGFloat)] {
            let screen = try open(source), list = try XCTUnwrap(find(screen, "list"))
            assertFlight(screen, action, at: 1, from: end - 100, to: end, [(0, 0), (0.1, 0.7397)]) { list.scrollOffset.y }
            assertFlight(screen, "grow", at: 1, from: end, to: end + 100, [(0.2, 0.9679), (0.34, 0.9987), (0.36, 1)]) { list.scrollOffset.y }
        }
    }

    func testAFarScrollOfALazyListNeverShowsItsEndBeforeItLands() throws {
        for rows in ["for i in range(1000) key i { Rect().frame(height: i < 1 ? 60 : 30) }", "for i in range(7) key i { Rect().frame(height: i < 4 ? 40 : 5) }"] {
            let screen = try open("ScrollView { List(spacing: 0) { \(rows) } }.id(\"list\")\non go() { scroll.to(\"list\", \"bottom\") }")
            let list = try XCTUnwrap(find(screen, "list"))
            XCTAssertTrue(screen.runtime.handle("go", []))
            var offsets: [CGFloat] = []
            for elapsed in [0, 0.02, 0.05, 0.1, 0.2, 0.36] {
                screen.frame(size, scale: 1, time: 1 + elapsed)
                offsets.append(list.scrollOffset.y)
            }
            XCTAssertEqual(offsets[0], max(0, list.maxScrollOffset - size.height), accuracy: 0.5, rows)
            XCTAssertEqual(offsets, offsets.sorted(), rows)
            XCTAssertEqual(offsets.last ?? 0, list.maxScrollOffset, accuracy: 0.5, rows)
        }
    }

    func testAFarScrollKeepsTheRowItAimsAt() throws {
        let screen = try open("""
        ScrollView { List(spacing: 0) { for i in range(100) key i { Rect().frame(height: 30).id("row-\\(i)") } } }.id("list")
        on go() { scroll.to("row-5", "top", true, 400) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        assertFlight(screen, "go", at: 1, from: 450, to: 550, [(0, 0), (0.1, 0.7397), (0.36, 1)]) { list.scrollOffset.y }
    }

    func testHidingTargetStopsAnAnimatedScroll() throws {
        let screen = try open("""
        state gone = false
        ScrollView { VStack(spacing: 0) {
            Rect().frame(height: 300)
            Rect().frame(height: 20).id("target").hidden(gone)
            Rect().frame(height: 300)
        } }.id("list")
        on go() { scroll.to("target", "center") }
        on hide() { gone = true }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 1.1)
        let offset = list.scrollOffset.y
        XCTAssertGreaterThan(offset, 0)
        XCTAssertTrue(screen.runtime.handle("hide", []))
        screen.frame(size, scale: 1, time: 1.4)
        XCTAssertEqual(list.scrollOffset.y, offset, accuracy: 1)
    }

    func testScrollIgnoresTargetInsideHiddenContainer() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(height: 300)
            VStack { Rect().frame(height: 20).id("target") }.hidden(true)
            Rect().frame(height: 300)
        } }.id("list")
        on go() { scroll.to("target", "center", false) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertNotNil(find(screen, "target"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(list.scrollOffset.y, 0)
    }

    func testScrollToAnUnselectedPage() throws {
        let screen = try open("""
        state page = 0
        Pager(selection: $page) {
            Rect()
            Rect().id("second")
        }.id("pager")
        on go() { scroll.to("second", "center", false) }
        """)
        let pager = try XCTUnwrap(find(screen, "pager"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(pager.scrollOffset.x, size.width, accuracy: 1)
    }

    private func movingList() throws -> (Screen, Element, CGFloat) {
        let screen = try open("""
        ScrollView { Rect().frame(height: 800) }.id("list")
        on go() { scroll.toOffset("list", 400, true) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 1.1)
        let moving = list.scrollOffset.y
        XCTAssertGreaterThan(moving, 0)
        return (screen, list, moving)
    }

    func testGrabbingTheThumbStopsProgrammaticScrollingWithoutDragging() throws {
        let (screen, list, moving) = try movingList()
        let knob = try XCTUnwrap(ScrollBar.Track(list)).knob
        let point = CGPoint(x: knob.midX, y: knob.midY)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertTrue(screen.bar.held === list)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 1.4)
        XCTAssertEqual(list.scrollOffset.y, moving, accuracy: 1)
    }

    func testNavigationKeysInterruptProgrammaticScrolling() throws {
        for key in ["home", "end", "up", "down", "pageup", "pagedown"] {
            let (screen, list, moving) = try movingList()
            screen.key(key, modifiers: 0)
            let requested = list.scrollOffset.y
            XCTAssertNotEqual(requested, moving, key)
            screen.frame(size, scale: 1, time: 1.4)
            XCTAssertEqual(list.scrollOffset.y, requested, accuracy: 1, key)
        }
    }

    func testScrollToRealizesAndCentersALazyRow() throws {
        let screen = try open("""
        ScrollView {
            List(spacing: 0) { for i in range(100) key i {
                Text("Row \\(i)").frame(height: 30).id("row-\\(i)")
            } }
        }.id("list")
        on go() { scroll.to("row-60", "center") }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertNil(find(screen, "row-60"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 1.15)
        XCTAssertGreaterThan(list.scrollOffset.y, 0)
        XCTAssertLessThan(list.scrollOffset.y, 1765)
        screen.frame(size, scale: 1, time: 1.4)
        let row = try XCTUnwrap(find(screen, "row-60"))
        XCTAssertEqual(screen.window(row).bounds(CGRect(origin: .zero, size: row.frame.size)).midY, 50, accuracy: 1)
    }

    func testCenterSurvivesMeasuringTallerRowsNearTheTarget() throws {
        for animated in [true, false] {
            let screen = try open("""
            ScrollView {
                List(spacing: 0) { for i in range(100) key i {
                    Text("Row \\(i)").frame(height: i < 10 ? 24 : 70).id("row-\\(i)")
                } }
            }.id("list")
            on go() { scroll.to("row-60", "center", \(animated)) }
            """)
            XCTAssertTrue(screen.runtime.handle("go", []))
            screen.frame(size, scale: 1, time: 1)
            if animated {
                screen.frame(size, scale: 1, time: 1.15)
                screen.frame(size, scale: 1, time: 1.4)
            }
            screen.frame(size, scale: 1, time: 2)
            let row = try XCTUnwrap(find(screen, "row-60"))
            let frame = screen.window(row).bounds(CGRect(origin: .zero, size: row.frame.size))
            XCTAssertEqual(frame.midY, size.height / 2, accuracy: 1, "animated: \(animated)")
        }
    }

    func testAnActionScrollsTheShownAlternativeOfViewThatFits() throws {
        for container in ["VStack", "List"] {
            let feed = "ScrollView { \(container)(spacing: 0) { for i in range(40) key i { Rect().frame(height: 30).id(\"row-\\(i)\") } } }"
            for width in [180, 600] as [CGFloat] {
                let screen = try open("""
                ViewThatFits {
                    \(feed).frame(minWidth: 400).id("feed")
                    \(feed).id("feed")
                }
                on move() { scroll.toOffset("feed", 60, false) }
                on last() { scroll.to("row-39", "bottom", false) }
                """)
                let window = CGSize(width: width, height: 100)
                screen.frame(window, scale: 1, time: 0.5)
                var feeds: [Element] = []
                screen.runtime.root.forEachDescendant { if $0.style.id == "feed" { feeds.append($0) } }
                XCTAssertEqual(feeds.count, 2)
                let shown = try XCTUnwrap(feeds.first { !$0.isInactiveAlternative })
                for (i, step) in [("move", 60), ("last", 1100)].enumerated() {
                    XCTAssertTrue(screen.runtime.handle(step.0, []))
                    screen.frame(window, scale: 1, time: Double(i + 1))
                    XCTAssertEqual(shown.scrollOffset.y, CGFloat(step.1), accuracy: 1, "\(container) in \(width) points")
                }
            }
        }
    }

    func testOffsetsRevealAndEdges() throws {
        let screen = try open("""
        ScrollView { VStack(spacing: 0) {
            Rect().frame(height: 300)
            Rect().frame(height: 20).id("target")
            Rect().frame(height: 300)
        } }.id("list")
        on shift() { scroll.toOffset("list", 100, false); scroll.by("list", 30, false) }
        on show() { scroll.reveal("target", 10, false) }
        on bottom() { scroll.to("list", "bottom", false) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        for (i, step) in [("shift", 130), ("show", 290), ("show", 290), ("bottom", 520)].enumerated() {
            XCTAssertTrue(screen.runtime.handle(step.0, []))
            screen.frame(size, scale: 1, time: Double(i + 1))
            XCTAssertEqual(list.scrollOffset.y, CGFloat(step.1), accuracy: 1)
        }
    }

    func testEveryStepOfARepeatedScrollCounts() throws {
        let screen = try open("""
        ScrollView { Rect().frame(height: 2000) }.id("list")
        on down() { scroll.by("list", 100) }
        on back() { scroll.by("list", -50, false) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        for step in 0..<4 {
            let time = 1 + Double(step) / 5
            XCTAssertTrue(screen.runtime.handle("down", []))
            screen.frame(size, scale: 1, time: time)
            screen.frame(size, scale: 1, time: time + 0.1)
        }
        XCTAssertLessThan(list.scrollOffset.y, 399)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(list.scrollOffset.y, 400, accuracy: 1)
        XCTAssertTrue(screen.runtime.handle("down", []))
        screen.frame(size, scale: 1, time: 3)
        screen.frame(size, scale: 1, time: 3.1)
        XCTAssertTrue(screen.runtime.handle("back", []))
        screen.frame(size, scale: 1, time: 3.2)
        XCTAssertEqual(list.scrollOffset.y, 450, accuracy: 1)
    }

    func testEveryStepOfARepeatedScrollCountsFromTheLeadingEdge() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack { Rect().frame(width: 1000, height: 30) } }.id("strip")
        on next() { scroll.by("strip", 100) }
        """, rtl: true)
        let strip = try XCTUnwrap(find(screen, "strip"))
        for step in 0..<2 {
            XCTAssertTrue(screen.runtime.handle("next", []))
            screen.frame(size, scale: 1, time: 1 + Double(step) / 10)
        }
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(strip.scrollOffset.x, 620, accuracy: 1)
    }

    func testHorizontalOffsetsAreMeasuredFromTheLeadingEdge() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack { Rect().frame(width: 1000, height: 30) } }.id("strip")
        on move() { scroll.toOffset("strip", 80, false); scroll.by("strip", 30, false) }
        """, rtl: true)
        let strip = try XCTUnwrap(find(screen, "strip"))
        XCTAssertTrue(screen.runtime.handle("move", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(strip.scrollOffset.x, 710, accuracy: 1)
    }

    func testPointerScrollCancelsMotion() throws {
        let screen = try open("""
        ScrollView { VStack { Rect().frame(height: 1000) } }.id("list")
        on move() { scroll.to("list", "bottom") }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertTrue(screen.runtime.handle("move", []))
        screen.frame(size, scale: 1, time: 1)
        screen.apply(ScrollStep(targetID: "list", axis: .vertical, newOffset: 32, consumed: 32), to: list)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(list.scrollOffset.y, 32)
    }

    func testHorizontalOffsetsAndInterruption() throws {
        let screen = try open("""
        ScrollView(.horizontal) { HStack { Rect().frame(width: 1000, height: 30) } }.id("strip")
        on move() { scroll.toOffset("strip", 600) }
        on stop() { scroll.toOffset("strip", 30, false); scroll.by("strip", -50, false) }
        """)
        let strip = try XCTUnwrap(find(screen, "strip"))
        XCTAssertTrue(screen.runtime.handle("move", []))
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertGreaterThan(strip.scrollOffset.x, 0)
        XCTAssertTrue(screen.runtime.handle("stop", []))
        screen.frame(size, scale: 1, time: 1.2)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(strip.scrollOffset.x, 0)
    }

    func testNestedScrollContainersAnchorAndReveal() throws {
        let screen = try open("""
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Rect().frame(width: 180, height: 150)
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        Rect().frame(width: 150, height: 40)
                        Rect().frame(width: 60, height: 40).id("cell")
                        Rect().frame(width: 390, height: 40)
                    }
                }.frame(width: 180, height: 40).id("strip")
                Rect().frame(width: 180, height: 400)
            }
        }.fillWidth().fillHeight().id("outer")
        on centerCell() { scroll.to("cell", "center", false) }
        on revealCell() { scroll.reveal("cell", 10, false) }
        """)
        let outer = try XCTUnwrap(find(screen, "outer"))
        let strip = try XCTUnwrap(find(screen, "strip"))
        outer.scrollOffset.y = 40
        XCTAssertTrue(screen.runtime.handle("centerCell", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(strip.scrollOffset.x, 90, accuracy: 1)
        XCTAssertEqual(outer.scrollOffset.y, 40, accuracy: 1)
        XCTAssertTrue(screen.runtime.handle("revealCell", []))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(outer.scrollOffset.y, 140, accuracy: 1)
        XCTAssertEqual(strip.scrollOffset.x, 90, accuracy: 1)

        let nested = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: 120)
                ScrollView {
                    VStack(spacing: 0) {
                        Rect().frame(height: 200)
                        Rect().frame(height: 20).id("innerTarget")
                        Rect().frame(height: 200)
                    }
                }.frame(height: 80).id("inner")
                Rect().frame(height: 300)
            }
        }.fillWidth().fillHeight().id("outer")
        on moveInner() { scroll.to("innerTarget", "top", false, 5) }
        """)
        let outerVertical = try XCTUnwrap(find(nested, "outer"))
        let innerVertical = try XCTUnwrap(find(nested, "inner"))
        outerVertical.scrollOffset.y = 60
        XCTAssertTrue(nested.runtime.handle("moveInner", []))
        nested.frame(size, scale: 1, time: 1)
        XCTAssertEqual(innerVertical.scrollOffset.y, 205, accuracy: 1)
        XCTAssertEqual(outerVertical.scrollOffset.y, 60, accuracy: 1)
    }

    func testHorizontalRightToLeftAnchorsAndOffsets() throws {
        let screen = try open("""
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                Rect().frame(width: 200, height: 30)
                Rect().frame(width: 100, height: 30).id("item")
                Rect().frame(width: 300, height: 30)
            }
        }.frame(width: 180, height: 30).id("strip")
        on toEnd() { scroll.to("strip", "end", false) }
        on toStart() { scroll.to("strip", "start", false) }
        on step() { scroll.by("strip", 50, false) }
        on itemEnd() { scroll.to("item", "end", false) }
        """, rtl: true)
        let strip = try XCTUnwrap(find(screen, "strip"))
        XCTAssertTrue(screen.runtime.handle("toEnd", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(strip.scrollOffset.x, 0, accuracy: 1)
        XCTAssertTrue(screen.runtime.handle("toStart", []))
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(strip.scrollOffset.x, 420, accuracy: 1)
        XCTAssertTrue(screen.runtime.handle("step", []))
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(strip.scrollOffset.x, 370, accuracy: 1)
        XCTAssertTrue(screen.runtime.handle("itemEnd", []))
        screen.frame(size, scale: 1, time: 4)
        XCTAssertEqual(strip.scrollOffset.x, 300, accuracy: 1)
    }

    func testScrollToUsesLayoutCoordinatesDespiteVisualTransforms() throws {
        let screen = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(height: 200)
                Rect().frame(height: 20).offset(y: 60).scale(0.5).id("target")
                Rect().frame(height: 300)
            }
        }.id("list")
        on go() { scroll.to("target", "top", false) }
        """)
        let list = try XCTUnwrap(find(screen, "list"))
        XCTAssertTrue(screen.runtime.handle("go", []))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(list.scrollOffset.y, 200, accuracy: 1)
    }
}
