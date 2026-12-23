@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PagerTests: XCTestCase {
    func testASwipeOverAStripThatBlocksPagingKeepsThePage() throws {
        func pages(_ strip: String, swipedAt y: CGFloat) throws -> [String] {
            let size = CGSize(width: 200, height: 200)
            let screen = try Screen(document: LoomCompiler.compile("""
            state page = 0
            ZStack(alignment: .topLeading) {
                Pager(selection: $page) { Rect(); Rect() }.frame(width: 200, height: 200).onChange { emit("page", newValue) }
                \(strip)
            }
            """), title: "", size: size, state: [:])
            var events: [String] = []
            screen.emitted = { events.append($1.map(\.text).joined()); return true }
            screen.frame(size, scale: 1, time: 0)
            screen.scroll(CGPoint(x: 100, y: y), dx: -120, dy: 0, precise: true)
            screen.frame(size, scale: 1, time: 5)
            return events
        }
        let strip = "HStack { Text(\"Emoji\") }.frame(width: 200, height: 40).background(.card)"
        XCTAssertEqual(try pages(strip, swipedAt: 20), ["1"])
        XCTAssertEqual(try pages(strip + ".blocksPaging()", swipedAt: 20), [])
        XCTAssertEqual(try pages(strip + ".blocksPaging(false)", swipedAt: 20), ["1"])
        XCTAssertEqual(try pages(strip + ".blocksPaging()", swipedAt: 100), ["1"])
        XCTAssertEqual(try pages(strip + ".blocksPaging()\nRect().frame(width: 200, height: 40)", swipedAt: 20), ["1"])
    }

    func testASwipeThatTurnsThePageGoesOnOverAViewThatBlocksPaging() throws {
        let size = CGSize(width: 200, height: 200)
        let screen = try Screen(document: LoomCompiler.compile("""
        state page = 0
        ZStack {
            Pager(selection: $page) { Rect(); Rect().frame(width: 200, height: 200).blocksPaging() }.frame(width: 200, height: 200)
        }
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 1, time: 0)
        for step in 1...6 {
            screen.scroll(CGPoint(x: 180, y: 100), dx: -20, dy: 0, precise: true)
            screen.frame(size, scale: 1, time: Double(step) / 60)
        }
        screen.frame(size, scale: 1, time: 5)
        XCTAssertEqual(screen.runtime.value(of: "page"), .int(1))
        screen.scroll(CGPoint(x: 100, y: 100), dx: 120, dy: 0, precise: true)
        screen.frame(size, scale: 1, time: 10)
        XCTAssertEqual(screen.runtime.value(of: "page"), .int(1))
    }

    func testASwipeSettlesOnTheNearestPage() throws {
        let document = try LoomCompiler.compile("""
        state page = 0
        Pager(selection: $page) {
            Rect().onTap { emit("tap", 0) }
            Rect().onTap { emit("tap", 1) }
            Rect().onTap { emit("tap", 2) }
        }.frame(width: 200, height: 200)
            .onChange { emit("page", newValue) }
        """)
        let size = CGSize(width: 200, height: 200), point = CGPoint(x: 100, y: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var events: [String] = []
        screen.emitted = { name, args in
            events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.scroll(point, dx: -120, dy: 0, precise: true)
        screen.down(CGPoint(x: 150, y: 100), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 150, y: 100), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["tap 1"])
        screen.frame(size, scale: 1, time: 5)
        XCTAssertEqual(events, ["tap 1", "page 1"])
    }

    func testAPageThatWasLeftIsNotDrawn() throws {
        let document = try LoomCompiler.compile("""
        state page = 0
        Pager(selection: $page) {
            VStack { Image("first").frame(width: 40, height: 40).offset(x: 170) }.fillWidth().fillHeight()
            VStack { Image("second").frame(width: 40, height: 40) }.fillWidth().fillHeight()
        }
        """)
        let size = CGSize(width: 200, height: 200), point = CGPoint(x: 100, y: 100)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        var drawn: [String] = []
        screen.draw { name, _, _ in
            drawn.append(name)
            return true
        }
        func pages(at time: Double) -> [String] {
            screen.frame(size, scale: 1, time: time)
            drawn = []
            screen.frame(size, scale: 1, time: time)
            return drawn
        }
        XCTAssertEqual(pages(at: 0), ["first"])
        screen.scroll(point, dx: -40, dy: 0, precise: true)
        XCTAssertEqual(pages(at: 0.1), ["first", "second"])
        _ = pages(at: 4)
        XCTAssertEqual(pages(at: 5), ["first"])
        screen.show(["page": .int(1)])
        _ = pages(at: 5.5)
        XCTAssertEqual(pages(at: 6), ["second"])
    }

    private let size = CGSize(width: 200, height: 200)
    private var time = 0.0

    private func open(_ source: String, _ state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state, rightToLeft: rightToLeft)
        time = 0
        screen.clock.uptime = { [unowned self] in self.time }
        _ = painted(screen, after: 0)
        return screen
    }

    private func painted(_ screen: Screen, after seconds: Double) -> [String: CGFloat] {
        var shown: [String: CGFloat] = [:]
        screen.draw { name, canvas, rect in
            shown[name] = canvas.t.bounds(rect).minX
            return true
        }
        time += seconds
        screen.frame(size, scale: 1, time: time)
        return shown
    }

    private static let pages = """
    state page = 0
    on show(p) { page = p }
    Pager(selection: $page) { for i in range(4) { Media("\\(i)").fillWidth().fillHeight() } }.fillWidth().fillHeight().opacity(env.reduceMotion ? 1 : 0.5)
    """

    func testChangingTheSelectionSlidesToThatPage() throws {
        for mirrored in [false, true] {
            let screen = try open(Self.pages, rightToLeft: mirrored), side: CGFloat = mirrored ? -1 : 1
            screen.send("show", [.int(1)])
            XCTAssertEqual(painted(screen, after: 0), ["0": 0, "1": 200 * side])
            let moving = painted(screen, after: 0.1), old = try XCTUnwrap(moving["0"]) * side
            XCTAssertTrue((-199 ... -20).contains(old), "\(old)")
            XCTAssertEqual(moving["1"].map { $0 * side }, old + 200)
            XCTAssertEqual(painted(screen, after: 1), ["1": 0])
            screen.send("show", [.int(3)])
            XCTAssertEqual(painted(screen, after: 0), ["1": 0, "3": 200 * side])
            screen.send("show", [.int(0)])
            _ = painted(screen, after: 0.1)
            XCTAssertEqual(painted(screen, after: 1), ["0": 0])
        }
    }

    func testAReleasedPageSlidesToItsPlace() throws {
        let screen = try open(Self.pages), point = CGPoint(x: 100, y: 100)
        screen.scroll(point, dx: -120, dy: 0, precise: true)
        XCTAssertEqual(painted(screen, after: 0), ["0": -120, "1": 80])
        _ = screen.lift()
        XCTAssertEqual(painted(screen, after: 0)["1"], 80)
        let moving = try XCTUnwrap(painted(screen, after: 0.1)["1"])
        XCTAssertTrue((1...79).contains(moving), "\(moving)")
        XCTAssertEqual(painted(screen, after: 1), ["1": 0])
        screen.scroll(point, dx: -40, dy: 0, precise: true)
        time += 0.2
        _ = screen.lift()
        XCTAssertEqual(painted(screen, after: 0)["1"], -40)
        XCTAssertEqual(painted(screen, after: 1), ["1": 0])
    }

    func testASwipeCatchesAMovingPage() throws {
        let screen = try open(Self.pages)
        screen.send("show", [.int(1)])
        _ = painted(screen, after: 0)
        let caught = try XCTUnwrap(painted(screen, after: 0.1)["1"])
        screen.scroll(CGPoint(x: 100, y: 100), dx: 10, dy: 0, precise: true)
        XCTAssertEqual(try XCTUnwrap(painted(screen, after: 0)["1"]), caught + 10, accuracy: 0.01)
    }

    func testReducedMotionChangesThePageAtOnce() throws {
        let screen = try open(Self.pages, ["env.reduceMotion": .bool(true)])
        screen.send("show", [.int(1)])
        XCTAssertEqual(painted(screen, after: 0), ["1": 0])
    }

    func testACentredStripSlidesToItsRevealedChild() throws {
        for row in ["HStack", "List"] {
            let screen = try open("""
            state tab = 0
            on show(t) { tab = t }
            ScrollView(.horizontal, reveal: "tab-\\(tab)", justify: .center) {
                \(row == "List" ? "List(.horizontal, spacing: 0)" : "HStack(spacing: 0)") { for i in range(20) key i { Media("\\(i)").frame(width: 50, height: 40).id("tab-\\(i)") } }
            }.fillWidth()
            """)
            screen.send("show", [.int(6)])
            XCTAssertEqual(painted(screen, after: 0)["0"], 0, row)
            let moving = try XCTUnwrap(painted(screen, after: 0.1)["3"])
            XCTAssertLessThan(moving, 149, row)
            XCTAssertGreaterThan(moving, -75, row)
            XCTAssertEqual(painted(screen, after: 1)["6"], 75, row)
            XCTAssertEqual(painted(screen, after: 1)["6"], 75, row)
        }
    }

    func testASlideThatIsHiddenEndsAtItsPlace() throws {
        for (selection, modifier) in [("outer", ""), ("still", ".hidden(outer == 1)")] {
            let screen = try open("""
            state outer = 0
            state still = 0
            state page = 0
            on show(p) { page = p }
            on turn(p) { outer = p }
            Pager(selection: $\(selection)) {
                Pager(selection: $page) { Media("0"); Media("1") }.fillWidth().fillHeight()\(modifier)
                Media("2")
            }.fillWidth().fillHeight()
            """)
            screen.send("show", [.int(1)])
            _ = painted(screen, after: 0)
            _ = painted(screen, after: 0.05)
            screen.send("turn", [.int(1)])
            _ = painted(screen, after: 0)
            _ = painted(screen, after: 0.05)
            _ = painted(screen, after: 1)
            screen.send("turn", [.int(0)])
            _ = painted(screen, after: 0)
            XCTAssertEqual(painted(screen, after: 1), ["1": 0], selection)
        }
    }

    func testAHiddenStripStillReachesItsRevealedChild() throws {
        let screen = try open("""
        state tab = 0
        state away = false
        on show(t) { tab = t }
        on hide(h) { away = h }
        ScrollView(.horizontal, reveal: "tab-\\(tab)", justify: .center) {
            HStack(spacing: 0) { for i in range(20) key i { Media("\\(i)").frame(width: 50, height: 40).id("tab-\\(i)") } }
        }.fillWidth().hidden(away)
        """)
        screen.send("show", [.int(6)])
        _ = painted(screen, after: 0)
        _ = painted(screen, after: 0.05)
        screen.send("hide", [.bool(true)])
        _ = painted(screen, after: 0)
        _ = painted(screen, after: 0.05)
        screen.send("hide", [.bool(false)])
        XCTAssertEqual(painted(screen, after: 0)["6"], 75)
    }

    func testRevealingAViewEndsTheSlideOfItsStrip() throws {
        let screen = try open("""
        state tab = 0
        on show(t) { tab = t }
        ScrollView(.horizontal, reveal: "tab-\\(tab)", justify: .center) {
            HStack(spacing: 0) { for i in range(20) key i { Media("\\(i)").frame(width: 50, height: 40).id("tab-\\(i)").accessibility("Tab \\(i)", role: "button") } }
        }.fillWidth()
        """)
        screen.send("show", [.int(6)])
        _ = painted(screen, after: 0)
        _ = painted(screen, after: 0.05)
        let node = try XCTUnwrap(screen.accessNodes().first { $0.label == "Tab 10" })
        screen.perform(node, .reveal, value: 0, text: "")
        XCTAssertEqual(painted(screen, after: 0)["10"], 150)
        XCTAssertEqual(painted(screen, after: 1)["10"], 150)
    }

    func testAScrollFromAnActionReplacesTheSlide() throws {
        let screen = try open("""
        import scroll
        state tab = 0
        on show(t) { tab = t }
        on jump() { scroll.toOffset("strip", 400, false) }
        on both() { tab = 3; scroll.toOffset("strip", 100, false) }
        ScrollView(.horizontal, reveal: "tab-\\(tab)", justify: .center) {
            HStack(spacing: 0) { for i in range(20) key i { Media("\\(i)").frame(width: 50, height: 40).id("tab-\\(i)") } }
        }.fillWidth().id("strip")
        """)
        screen.send("show", [.int(6)])
        _ = painted(screen, after: 0)
        _ = painted(screen, after: 0.05)
        screen.send("jump")
        XCTAssertEqual(painted(screen, after: 0.01)["8"], 0)
        XCTAssertEqual(painted(screen, after: 1)["8"], 0)
        screen.send("both")
        XCTAssertEqual(painted(screen, after: 0.01)["2"], 0)
        XCTAssertEqual(painted(screen, after: 1)["2"], 0)
    }

    func testAStripOverThePagesKeepsTheirSwipes() throws {
        let document = try LoomCompiler.compile("""
        state blocks = true
        ZStack(alignment: .top) {
            Pager {
                Rect()
                Rect()
            }.frame(width: 200, height: 200)
            HStack { Rect().frame(width: 40, height: 30) }.frame(width: 200, height: 40).background(.white).blocksPaging(blocks)
        }
        """)
        let size = CGSize(width: 200, height: 200), strip = CGPoint(x: 100, y: 15), page = CGPoint(x: 100, y: 120)
        func offset(blocks: Bool, _ points: [CGPoint], pause: Double = 0) throws -> CGFloat {
            let screen = try Screen(document: document, title: "", size: size, state: ["blocks": .bool(blocks)])
            for (step, point) in points.enumerated() {
                screen.frame(size, scale: 1, time: Double(step) * (0.01 + pause))
                screen.scroll(point, dx: -30, dy: 0, precise: true)
            }
            return try XCTUnwrap(screen.hit(page) { $0.isPager }?.element).scrollOffset.x
        }
        XCTAssertEqual(try offset(blocks: true, [strip]), 0)
        XCTAssertEqual(try offset(blocks: false, [strip]), 30)
        XCTAssertEqual(try offset(blocks: true, [page]), 30)
        XCTAssertEqual(try offset(blocks: true, [page, strip]), 60)
    }
}
