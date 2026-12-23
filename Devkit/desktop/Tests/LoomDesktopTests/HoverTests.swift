@testable import LoomDesktop
import LoomCompiler
import XCTest

final class HoverTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testLeavingTheWindowReportsTheLastPoint() throws {
        let screen = try open("""
        Rect().frame(width: 100, height: 100).margin(leading: 10, top: 20).onHover { emit("hover", hovering, x, y) }
        """)
        screen.move(CGPoint(x: 15, y: 25), held: false)
        screen.move(CGPoint(x: 30, y: 50), held: false)
        screen.exit()
        XCTAssertEqual(events, ["hover true 5 5", "hover true 20 30", "hover false 20 30"])
    }

    func testAPressAndARepaintDoNotRepeatTheSamePoint() throws {
        let screen = try open("""
        state wide = 60
        Rect().frame(width: 100, height: 100).onHover { emit("hover", hovering, x, y) }.onTap { wide = 80 }
        """)
        let point = CGPoint(x: 15, y: 25)
        screen.move(point, held: false)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        screen.hoverAfterScroll(point)
        XCTAssertEqual(events, ["hover true 15 25"])
        screen.hoverAfterScroll(CGPoint(x: 16, y: 25))
        XCTAssertEqual(events, ["hover true 15 25", "hover true 16 25"])
    }

    func testMovingOffAViewReportsThePointInThatView() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40)
            HStack(spacing: 0) {
                Rect().frame(width: 100, height: 160).onHover { emit("left", hovering, x, y) }
                Rect().frame(width: 100, height: 160).onHover { emit("right", hovering, x, y) }
            }
        }
        """)
        screen.move(CGPoint(x: 90, y: 50), held: false)
        screen.move(CGPoint(x: 120, y: 60), held: false)
        screen.move(CGPoint(x: 130, y: 10), held: false)
        XCTAssertEqual(events, ["left true 90 10", "left false 120 20", "right true 20 20", "right false 30 -30"])
    }

    func testARemovedViewReportsTheLastPointItSaw() throws {
        let screen = try open("""
        state shown = true
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40)
            VStack(spacing: 0) {
                if shown { Rect().frame(width: 200, height: 160).onHover { emit("hover", hovering, x, y) } }
            }
        }
        """)
        screen.move(CGPoint(x: 20, y: 70), held: false)
        screen.change(0) { $0.set("shown", .bool(false)) }
        screen.frame(size, scale: 1, time: 1)
        screen.move(CGPoint(x: 25, y: 80), held: false)
        XCTAssertEqual(events, ["hover true 20 30", "hover false 20 30"])
    }

    func testScrollingAnEmbeddedScreenUnderThePointerTransfersHover() throws {
        let window = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 40).onHover { emit("window", hovering, x, y) }
                Media("screen:child").frame(width: 200, height: 80)
                Rect().frame(width: 200, height: 400)
            }
        }.frame(width: 200, height: 200)
        """)
        let child = try open("""
        Rect().fillWidth().fillHeight().onHover { emit("child", hovering, x, y) }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        let p = CGPoint(x: 10, y: 20)
        window.move(p, held: false)

        XCTAssertTrue(window.scroll(p, dx: 0, dy: -60, precise: true))
        XCTAssertEqual(events, ["window true 10 20", "window false 10 80", "child true 10 40"])
    }

    func testScrollingOverTwoRowsInsideAnEmbeddedScreenTransfersHover() throws {
        let window = try open("""
        ScrollView {
            VStack(spacing: 0) {
                Media("screen:child").frame(width: 200, height: 80)
                Rect().frame(width: 200, height: 400)
            }
        }.frame(width: 200, height: 200)
        """)
        let child = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40).onHover { emit("first", hovering, x, y) }
            Rect().frame(width: 200, height: 40).onHover { emit("second", hovering, x, y) }
        }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        let p = CGPoint(x: 10, y: 20)
        window.move(p, held: false)

        XCTAssertTrue(window.scroll(p, dx: 0, dy: -30, precise: true))
        XCTAssertEqual(events, ["first true 10 20", "first false 10 50", "second true 10 10"])

        events = []
        window.down(p, button: 0, clicks: 1, modifiers: 0)
        window.move(CGPoint(x: 12, y: 22), held: true)
        window.up(CGPoint(x: 12, y: 22), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["second true 12 12"])
    }

    func testRemovingAnEmbeddedScreenTransfersHoverBeforeTheNextMove() throws {
        let window = try open("""
        state shown = true
        ZStack(alignment: .topLeading) {
            Rect().fillWidth().fillHeight().onHover { emit("window", hovering, x, y) }
            if shown { Media("screen:child").padding(10).frame(width: 200, height: 200) }
        }.fillWidth().fillHeight()
        """)
        var child: Screen? = try open("""
        Rect().fillWidth().fillHeight().onHover { emit("child", hovering, x, y) }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 20, y: 30), held: false)

        child = nil
        window.show(["shown": .bool(false)])
        window.frame(size, scale: 1, time: 1)

        let handoff = ["child true 10 20", "child false 10 20", "window true 20 30"]
        XCTAssertEqual(events, handoff)
        window.exit()
        XCTAssertEqual(events, handoff + ["window false 20 30"])
    }

    func testRemovingAHoveredSubtreeExitsAtTheLastLocalPoint() throws {
        let screen = try open("""
        state shown = true
        ZStack(alignment: .topLeading) {
            if shown {
                ZStack(alignment: .topLeading) {
                    Rect().frame(width: 50, height: 50).offset(x: 10, y: 15)
                        .onHover { emit("pad", hovering, x, y) }.id("pad")
                }.frame(width: 80, height: 80).offset(x: 30, y: 35)
            }
        }.fillWidth().fillHeight()
        """)
        let p = CGPoint(x: 60, y: 80)
        screen.move(p, held: false)
        screen.show(["shown": .bool(false)])
        screen.frame(size, scale: 1, time: 1)

        XCTAssertNil(screen.hit(p) { $0.style.id == "pad" })
        XCTAssertEqual(events, ["pad true 20 30", "pad false 20 30"])
        screen.exit()
        XCTAssertEqual(events.count, 2)
    }

    func testEmbeddedScreenTransitionsUseTheCurrentPoint() throws {
        let window = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40).onHover { emit("window", hovering, x, y) }
            Media("screen:child").padding(10).frame(width: 200, height: 160)
        }.fillWidth().fillHeight()
        """)
        let child = try open("""
        Rect().fillWidth().fillHeight().onHover { emit("child", hovering, x, y) }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 10, y: 20), held: false)
        window.move(CGPoint(x: 20, y: 60), held: false)
        window.move(CGPoint(x: 30, y: 25), held: false)
        window.move(CGPoint(x: 40, y: 70), held: false)
        window.exit()

        XCTAssertEqual(events, [
            "window true 10 20",
            "window false 20 60",
            "child true 10 10",
            "child false 20 -25",
            "window true 30 25",
            "window false 40 70",
            "child true 30 20",
            "child false 30 20"
        ])
    }

    func testScrollUsesTheNewPositionBeforeTheNextFrame() throws {
        for embedded in [false, true] {
            events = []
            let pad = #"Rect().fillWidth().frame(height: 40).onHover { emit("pad", hovering, x, y) }"#
            let row = embedded ? #"Media("screen:child").frame(width: 200, height: 40)"# : pad
            let screen = try open("""
            ScrollView {
                VStack(spacing: 0) {
                    \(row)
                    Rect().frame(width: 200, height: 400)
                }
            }.frame(width: 200, height: 200)
            """)
            if embedded {
                let child = try open(pad)
                screen.embedded = { $0 == "screen:child" ? child : nil }
            }
            screen.frame(size, scale: 1, time: 0)
            let p = CGPoint(x: 10, y: 20)
            screen.move(p, held: false)
            XCTAssertTrue(screen.scroll(p, dx: 0, dy: -60, precise: true))
            let offset = try XCTUnwrap(screen.hit(p) { $0.kind == .scroll }?.element.scrollOffset.y)
            XCTAssertEqual(offset, 60)
            XCTAssertEqual(events, ["pad true 10 20", "pad false 10 80"], "embedded = \(embedded)")
        }
    }

    func testPressInsideAnEmbeddedScreenWithoutMovingFirst() throws {
        let window = try open("""
        Media("screen:child").frame(width: 200, height: 100)
        """)
        let child = try open("""
        Rect().fillWidth().fillHeight().onHover { emit("child", hovering, x, y) }
        """)
        window.embedded = { _ in child }
        window.frame(size, scale: 1, time: 0)
        let point = CGPoint(x: 10, y: 20)
        window.down(point, button: 0, clicks: 1, modifiers: 0)
        window.up(point, button: 0, clicks: 1, modifiers: 0)
        window.exit()
        XCTAssertEqual(events, ["child true 10 20", "child false 10 20"])
    }

    func testHidingAnAncestorExitsOnlyOnce() throws {
        let screen = try open("""
        state gone = false
        VStack {
            Rect().frame(width: 200, height: 200).onHover { emit("pad", hovering, x, y) }
        }.hidden(gone)
        """)
        screen.move(CGPoint(x: 20, y: 30), held: false)
        screen.show(["gone": .bool(true)])
        screen.frame(size, scale: 1, time: 1)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(events, ["pad true 20 30", "pad false 20 30"])
    }

    func testVisiblePageDoesNotRepeatHoverWhileSettling() throws {
        let screen = try open("""
        state page = 0
        Pager(selection: $page) {
            Rect()
            Rect().onHover { emit("page", hovering, x, y) }
            Rect()
        }.frame(width: 200, height: 200)
        """)
        let point = CGPoint(x: 100, y: 100)
        XCTAssertTrue(screen.scroll(point, dx: -120, dy: 0, precise: true))
        screen.frame(size, scale: 1, time: 0.01)
        screen.frame(size, scale: 1, time: 0.02)
        XCTAssertEqual(events, ["page true 20 100"])
    }

    func testWheelEnteringAnEmbeddedScreenExitsTheParentFirst() throws {
        let window = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 40).onHover { emit("window", hovering, x, y) }
            Media("screen:child").frame(width: 200, height: 160)
        }.fillWidth().fillHeight()
        """)
        let child = try open("""
        ScrollView {
            Rect().frame(width: 200, height: 400).onHover { emit("child", hovering, x, y) }
        }.elastic("none").fillWidth().fillHeight()
        """)
        window.embedded = { _ in child }
        window.frame(size, scale: 1, time: 0)
        window.move(CGPoint(x: 10, y: 20), held: false)
        XCTAssertTrue(window.scroll(CGPoint(x: 20, y: 60), dx: 0, dy: -5, precise: true))
        XCTAssertEqual(events, ["window true 10 20", "window false 20 60", "child true 20 25"])

        events = []
        XCTAssertFalse(window.scroll(CGPoint(x: 10, y: 20), dx: 0, dy: 5, precise: true))
        XCTAssertEqual(events, ["child false 10 -15", "window true 10 20"])
        events = []
        let p = CGPoint(x: 20, y: 60)
        XCTAssertTrue(window.scroll(p, dx: 0, dy: 5, precise: true))
        XCTAssertEqual(events, ["window false 20 60", "child true 20 20"])
        window.move(CGPoint(x: 10, y: 20), held: false)
        events = []
        XCTAssertFalse(window.scroll(p, dx: 0, dy: 5, precise: true))
        XCTAssertFalse(window.scroll(p, dx: 0, dy: 5, precise: true))
        XCTAssertEqual(events, ["window false 20 60", "child true 20 20"])
    }

    func testEmbeddedScrollBlockerStillReceivesHoverOnEntry() throws {
        let window = try open("""
        Media("screen:child").fillWidth().fillHeight()
        """)
        let child = try open("""
        Rect().fillWidth().fillHeight().swallowsScroll().onHover { emit("child", hovering, x, y) }
        """)
        window.embedded = { _ in child }
        window.frame(size, scale: 1, time: 0)
        let point = CGPoint(x: 15, y: 30)
        XCTAssertTrue(window.scroll(point, dx: 0, dy: -10, precise: true))
        XCTAssertTrue(window.scroll(point, dx: 0, dy: -10, precise: true))
        window.exit()
        XCTAssertEqual(events, ["child true 15 30", "child false 15 30"])
    }
}
