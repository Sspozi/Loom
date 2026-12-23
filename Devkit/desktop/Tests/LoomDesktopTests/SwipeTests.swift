@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class SwipeTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)
    private var events: [String] = []
    private var now = 0.0

    private static let options = """
    leading: [["id": "read", "title": "Read"]],
    trailing: [["id": "pin", "title": "Pin"], ["id": "archive", "title": "Archive", "color": .red]]
    """

    private let reportsLift = Screen.reportsLift

    override func setUp() { Screen.reportsLift = true }
    override func tearDown() { Screen.reportsLift = reportsLift }

    private func open(_ source: String, state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state, rightToLeft: rightToLeft)
        (events, now) = ([], 0)
        screen.clock.uptime = { [unowned self] in self.now }
        screen.emitted = { name, arguments in
            self.events.append(([name] + arguments.map(\.text)).joined(separator: " "))
            return true
        }
        pass(screen, 0)
        return screen
    }

    private func list(_ reveal: String = SwipeTests.options, rightToLeft: Bool = false) throws -> Screen {
        try open("""
        state gone = false
        on remove() { gone = true }
        ScrollView { List(spacing: 0) { for row in range(gone ? 0 : 20) key row {
            Rect().frame(height: 50).fillWidth().id("row" + str(row)).onTap { emit("tap", row) }.reveal(\(reveal)) { emit("swipe", row, action) }
        } } }
        """, rightToLeft: rightToLeft)
    }

    private func pass(_ screen: Screen, _ seconds: Double) {
        now += seconds
        screen.frame(size, scale: 1, time: now)
    }

    private func swipe(_ screen: Screen, _ y: CGFloat = 25, x: CGFloat = 150, by dx: Double, lift: Bool = true) {
        for _ in 0..<10 {
            now += 0.05
            screen.scroll(CGPoint(x: x, y: y), dx: dx / 10, dy: 0, precise: true)
        }
        now += 0.2
        if lift { XCTAssertTrue(screen.lift()) }
        pass(screen, 0)
    }

    private func click(_ screen: Screen, _ x: CGFloat, _ y: CGFloat = 25) {
        screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0)
        pass(screen, 0)
    }

    private func left(_ screen: Screen, _ row: Int = 0) -> CGFloat {
        let id = "row\(row)"
        return stride(from: CGFloat(0), to: 300, by: 1).first { x in screen.hit(CGPoint(x: x + 0.5, y: CGFloat(row) * 50 + 25)) { $0.style.id == id } != nil } ?? 300
    }

    private func edge(_ screen: Screen) -> CGFloat {
        stride(from: CGFloat(299), through: 0, by: -1).first { x in screen.hit(CGPoint(x: x + 0.5, y: 25)) { $0.style.id == "row0" } != nil } ?? -1
    }

    private func scrolled(_ screen: Screen) -> CGFloat { screen.hit(CGPoint(x: 150, y: 150)) { $0.kind == .scroll }?.element.scrollOffset.y ?? -1 }

    func testTheWheelFindsTheScrollViewUncoveredWhenASwipeClosesImmediately() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            ScrollView { Rect().frame(height: 600).fillWidth() }
                .frame(height: 100).fillWidth().opacity(env.reduceMotion ? 1 : 0.9).id("row0")
                .reveal(\(Self.options)) { emit("swipe", action) }
            Spacer()
        }
        """, state: ["env.reduceMotion": .bool(true)])
        let point = CGPoint(x: 270, y: 25)
        let view = try XCTUnwrap(screen.hit(point) { $0.kind == .scroll }?.element)
        XCTAssertGreaterThan(view.maxScrollOffset, 0)
        swipe(screen, by: -100)
        pass(screen, 3)
        XCTAssertNil(screen.hit(point) { $0.kind == .scroll })
        XCTAssertEqual(view.scrollOffset.y, 0)
        screen.scroll(point, dx: 0, dy: -30, precise: false)
        XCTAssertTrue(screen.hit(point) { $0.kind == .scroll }?.element === view)
        XCTAssertGreaterThan(view.scrollOffset.y, 0)
    }

    func testTheWheelSkipsTheScrollViewMovedAwayWhenASwipeClosesImmediately() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Rect().frame(width: 150, height: 100)
                ScrollView { Rect().frame(height: 600).fillWidth() }.frame(width: 150, height: 100)
            }.frame(width: 300, height: 100).opacity(env.reduceMotion ? 1 : 0.9)
                .reveal(\(Self.options)) { emit("swipe", action) }
            Spacer()
        }
        """, state: ["env.reduceMotion": .bool(true)])
        let point = CGPoint(x: 90, y: 25)
        XCTAssertNil(screen.hit(point) { $0.kind == .scroll })
        swipe(screen, by: -100)
        pass(screen, 3)
        let view = try XCTUnwrap(screen.hit(point) { $0.kind == .scroll }?.element)
        XCTAssertGreaterThan(view.maxScrollOffset, 0)
        screen.scroll(point, dx: 0, dy: -30, precise: false)
        XCTAssertNil(screen.hit(point) { $0.kind == .scroll })
        XCTAssertEqual(view.scrollOffset.y, 0)
    }

    func testReducedMotionOpensTheRowAtOnce() throws {
        let source = "VStack(spacing: 0) { Rect().frame(height: 50).fillWidth().opacity(env.reduceMotion ? 1 : 0.9).id(\"row0\").reveal(\(Self.options)) { emit(\"swipe\", action) } Spacer() }"
        for reduced in [false, true] {
            let screen = try open(source, state: ["env.reduceMotion": .bool(reduced)])
            swipe(screen, by: -100)
            let atOnce = left(screen, 0), right = edge(screen)
            pass(screen, 3)
            XCTAssertEqual(atOnce, left(screen, 0))
            XCTAssertEqual(right == edge(screen), reduced)
        }
    }

    func testARowsOptionsFollowItsAnimatedPlace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), icons = folder.appendingPathComponent("icons")
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"24\" height=\"24\"><path d=\"M0 0h24v24H0z\"/></svg>".write(to: icons.appendingPathComponent("pin.svg"), atomically: true, encoding: .utf8)
        let file = folder.appendingPathComponent("row.loom")
        try """
        state gone = false
        VStack(spacing: 0) {
            Rect().frame(height: gone ? 0 : 100).fillWidth()
            Rect().frame(height: 50).fillWidth().animation(duration: 1, curve: "linear")
                .reveal(trailing: [["id": "pin", "title": "Pin", "icon": "pin"]]) { emit("swipe", action) }
            Spacer()
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([file.path, "--icons", icons.path, "--size", "300x200"]))
        var drawn = CGRect.null
        now = 0
        screen.clock.uptime = { [unowned self] in self.now }
        screen.draw { name, canvas, rect in
            if name == "pin" { drawn = canvas.t.bounds(rect) }
            return true
        }
        pass(screen, 0)
        swipe(screen, 125, by: -100)
        pass(screen, 3)
        let rest = drawn
        XCTAssertFalse(rest.isNull)
        screen.change(0) { $0.set("gone", .bool(true)) }
        pass(screen, 0)
        pass(screen, 0.5)
        XCTAssertEqual(drawn.minY, rest.minY - 50, accuracy: 0.5)
        pass(screen, 1)
        XCTAssertEqual(drawn.minY, rest.minY - 100, accuracy: 0.5)
    }

    func testASwipeShowsTheOptionsAndAClickRunsOneOnce() throws {
        let screen = try list()
        swipe(screen, by: -100)
        pass(screen, 3)
        XCTAssertEqual(left(screen), 0)
        XCTAssertNil(screen.hit(CGPoint(x: 290, y: 25)) { $0.style.id == "row0" })
        XCTAssertEqual(events, [])
        click(screen, 270)
        click(screen, 270)
        XCTAssertEqual(events, ["swipe 0 archive"])
        pass(screen, 3)
        XCTAssertNotNil(screen.hit(CGPoint(x: 290, y: 25)) { $0.style.id == "row0" })
        click(screen, 270)
        XCTAssertEqual(events, ["swipe 0 archive", "tap 0"])
    }

    func testAShortSlowSwipeClosesAndAFlickOpens() throws {
        let screen = try list()
        swipe(screen, by: 20)
        pass(screen, 3)
        XCTAssertEqual(left(screen), 0)
        for _ in 0..<4 {
            now += 0.01
            screen.scroll(CGPoint(x: 150, y: 25), dx: 5, dy: 0, precise: true)
        }
        XCTAssertTrue(screen.lift())
        pass(screen, 3)
        XCTAssertGreaterThan(left(screen), 40)
        XCTAssertEqual(events, [])
    }

    func testAFullSwipeRunsTheOutermostOptionOnlyWhenTheFingersLift() throws {
        let screen = try list()
        swipe(screen, by: -260, lift: false)
        pass(screen, 5)
        XCTAssertEqual(events, [])
        XCTAssertTrue(screen.lift())
        XCTAssertFalse(screen.lift())
        XCTAssertEqual(events, ["swipe 0 archive"])
        pass(screen, 3)
        swipe(screen, by: 260)
        XCTAssertEqual(events, ["swipe 0 archive", "swipe 0 read"])
        pass(screen, 3)
        for cancel in [{ screen.exit() }, screen.cancelScroll] {
            swipe(screen, by: -260, lift: false)
            cancel()
            XCTAssertFalse(screen.lift())
            pass(screen, 3)
            XCTAssertEqual(events.count, 2)
        }
    }

    func testAFillingOptionSlidesTheRowOutAndBringsItBack() throws {
        let screen = try list("trailing: [[\"id\": \"archive\", \"title\": \"Archive\", \"fill\": true]]")
        swipe(screen, by: -260)
        XCTAssertEqual(events, ["swipe 0 archive"])
        for _ in 0..<20 { pass(screen, 0.05) }
        XCTAssertNil(screen.hit(CGPoint(x: 5, y: 25)) { $0.style.id == "row0" })
        for _ in 0..<80 { pass(screen, 0.05) }
        XCTAssertNotNil(screen.hit(CGPoint(x: 290, y: 25)) { $0.style.id == "row0" })
        XCTAssertEqual(events.count, 1)
    }

    func testAClickOnTheWideButtonOfAReturningRowRunsThatButton() throws {
        let screen = try list()
        swipe(screen, by: -260, lift: false)
        screen.scroll(CGPoint(x: 150, y: 25), dx: 130, dy: 0, precise: true)
        now += 0.1
        XCTAssertTrue(screen.lift())
        XCTAssertEqual(events, [])
        let swipe = try XCTUnwrap(screen.painter.swipes.open)
        for _ in 0..<60 {
            pass(screen, 1.0 / 120)
            let header = swipe.layout.header(swipe.motion)
            let buttons = (0..<2).map { swipe.layout.buttonFrame(swipe.motion, $0, distance: header.distance) }
            let shared = buttons[0].slot.intersection(buttons[1].slot)
            guard buttons[0].opacity > 0.1, buttons[0].scale > 0.3, shared.width > 4 else { continue }
            click(screen, header.strip.minX + shared.midX)
            return XCTAssertEqual(events, ["swipe 0 archive"])
        }
        XCTFail("no button is under the wide one")
    }

    func testAFillingOptionSlidesFromTheMomentOfTheClick() throws {
        let screen = try list("trailing: [[\"id\": \"archive\", \"title\": \"Archive\", \"fill\": true]]")
        swipe(screen, by: -100)
        pass(screen, 3)
        let open = edge(screen), point = CGPoint(x: 270, y: 25)
        XCTAssertTrue((200..<290).contains(open))
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        now += 2
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        pass(screen, 0)
        XCTAssertEqual(events, ["swipe 0 archive"])
        XCTAssertEqual(edge(screen), open)
        pass(screen, 0.1)
        XCTAssertLessThan(edge(screen), open)
    }

    func testTheFirstMovementLocksTheAxis() throws {
        let screen = try list()
        let p = CGPoint(x: 150, y: 25)
        screen.scroll(p, dx: 2, dy: -10, precise: true)
        now += 0.02
        screen.scroll(p, dx: 80, dy: 0, precise: true)
        XCTAssertFalse(screen.lift())
        XCTAssertEqual(scrolled(screen), 10)
        XCTAssertEqual(left(screen), 0)
        now += 1
        screen.scroll(p, dx: 40, dy: -2, precise: true)
        now += 0.02
        screen.scroll(p, dx: 0, dy: -50, precise: true)
        XCTAssertEqual(left(screen), 40)
        XCTAssertEqual(scrolled(screen), 10)
        now += 5
        screen.scroll(p, dx: 5, dy: -50, precise: true)
        XCTAssertEqual(left(screen), 45)
        XCTAssertTrue(screen.lift())
    }

    func testAMouseWheelAndAMouseDragDoNotMoveTheRow() throws {
        let screen = try list()
        screen.scroll(CGPoint(x: 150, y: 25), dx: 120, dy: 0, precise: false)
        XCTAssertFalse(screen.lift())
        screen.down(CGPoint(x: 50, y: 25), button: 0, clicks: 1, modifiers: 0)
        screen.move(CGPoint(x: 200, y: 25), held: true)
        screen.up(CGPoint(x: 200, y: 25), button: 0, clicks: 1, modifiers: 0)
        pass(screen, 0)
        XCTAssertEqual(left(screen), 0)
        XCTAssertEqual(events, [])
    }

    func testAClickAScrollEscapeAndAnotherRowCloseTheOpenOne() throws {
        let screen = try list()
        let closers: [(Screen) -> Void] = [
            { self.click($0, 200) },
            { $0.scroll(CGPoint(x: 150, y: 125), dx: 0, dy: -1, precise: false) },
            { XCTAssertTrue($0.takes("escape", modifiers: 0)) },
            { $0.key("escape", modifiers: 0) },
        ]
        for close in closers {
            screen.scroll(CGPoint(x: 150, y: 125), dx: 0, dy: 100, precise: false)
            swipe(screen, by: 60)
            pass(screen, 3)
            XCTAssertGreaterThan(left(screen), 40)
            close(screen)
            pass(screen, 3)
            XCTAssertLessThan(left(screen), 1)
        }
        XCTAssertEqual(events, [])
        XCTAssertFalse(screen.takes("escape", modifiers: 0))
        swipe(screen, by: 60)
        pass(screen, 3)
        swipe(screen, 75, by: 60)
        pass(screen, 3)
        XCTAssertEqual(left(screen), 0)
        XCTAssertGreaterThan(left(screen, 1), 40)
        click(screen, 200, 125)
        XCTAssertEqual(events, ["tap 2"])
    }

    func testRightToLeftMirrorsTheSides() throws {
        let screen = try list(rightToLeft: true)
        swipe(screen, by: 260)
        pass(screen, 3)
        swipe(screen, by: -260)
        XCTAssertEqual(events, ["swipe 0 archive", "swipe 0 read"])
        pass(screen, 3)
        swipe(screen, by: 100)
        pass(screen, 3)
        click(screen, 30)
        XCTAssertEqual(events.last, "swipe 0 archive")
    }

    func testARemovedOrDisabledRowDropsItsSwipe() throws {
        let screen = try list()
        swipe(screen, by: 60)
        screen.send("remove")
        pass(screen, 0)
        XCTAssertFalse(screen.takes("escape", modifiers: 0))
        let disabled = try open("Rect().frame(width: 300, height: 50).disabled(true).reveal(\(Self.options)) { emit(\"swipe\", action) }")
        disabled.scroll(CGPoint(x: 150, y: 25), dx: 60, dy: 0, precise: true)
        XCTAssertFalse(disabled.lift())
    }

    func testAHiddenContainerDropsTheSwipeOfItsRow() throws {
        let screen = try open("""
        state gone = false
        on hide() { gone = true }
        VStack(spacing: 0) {
            VStack { Rect().frame(height: 50).fillWidth().reveal(\(Self.options)) { emit("swipe", action) } }.hidden(gone)
            Spacer()
        }
        """)
        swipe(screen, by: -100)
        screen.send("hide")
        pass(screen, 0)
        XCTAssertFalse(screen.takes("escape", modifiers: 0))
    }

    func testAnEdgeLeavesTheMiddleOfTheRowAlone() throws {
        let screen = try list(Self.options + ", edge: 60")
        screen.scroll(CGPoint(x: 150, y: 25), dx: 60, dy: 0, precise: true)
        XCTAssertFalse(screen.lift())
        now += 1
        swipe(screen, x: 20, by: 60)
        pass(screen, 3)
        XCTAssertGreaterThan(left(screen), 40)
    }

    func testOnSwipeRunsOnceWhenTheFingersLift() throws {
        for (rightToLeft, first) in [(false, -1), (true, 1)] {
            let screen = try open("Rect().frame(width: 300, height: 200).onSwipe { emit(\"page\", direction) }", rightToLeft: rightToLeft)
            swipe(screen, by: 40)
            XCTAssertEqual(events, [])
            swipe(screen, by: 60)
            swipe(screen, by: -60)
            XCTAssertEqual(events, ["page \(first)", "page \(-first)"])
        }
    }

    func testACancelledSwipeLetsTheNextGestureScrollImmediately() throws {
        let screen = try open("""
        ScrollView { Rect().frame(width: 300, height: 600).onSwipe { emit("page", direction) } }
        """)
        let p = CGPoint(x: 150, y: 25)
        screen.scroll(p, dx: 60, dy: 0, precise: true)
        screen.cancelScroll()
        screen.scroll(p, dx: 0, dy: -30, precise: true)
        _ = screen.lift()
        XCTAssertEqual(scrolled(screen), 30)
        XCTAssertEqual(events, [])
        now += 1
        swipe(screen, by: -60)
        XCTAssertEqual(events, ["page 1"])
    }

    func testACancelledPageTurnCannotSettleLater() throws {
        let screen = try open("""
        state page = 0
        Pager(selection: $page) { Rect()\nRect() }.frame(width: 300, height: 200).onChange { emit("page", newValue) }
        """)
        let p = CGPoint(x: 150, y: 25)
        let pager = try XCTUnwrap(screen.hit(p) { $0.isPager }?.element)
        screen.scroll(p, dx: -180, dy: 0, precise: true)
        XCTAssertEqual(pager.scrollOffset.x, 180)
        screen.cancelScroll()
        XCTAssertEqual(pager.scrollOffset.x, 0)
        XCTAssertEqual(pager.pagerKeep, -1)
        pass(screen, 1)
        XCTAssertEqual(events, [])
        screen.scroll(p, dx: -180, dy: 0, precise: true)
        XCTAssertTrue(screen.lift())
        XCTAssertEqual(events, ["page 1"])
    }

    func testACancelledScrollHasNoGlideOwner() throws {
        let screen = try list()
        let p = CGPoint(x: 150, y: 25)
        screen.scroll(p, dx: 0, dy: -30, precise: true)
        screen.cancelScroll()
        XCTAssertFalse(screen.glide(p, dx: 0, dy: -10))
        XCTAssertEqual(scrolled(screen), 30)
    }

    func testAnEmbeddedSwipeDragIsCancelledOnlyOnce() throws {
        let window = try open("Media(\"screen:child\").fillWidth().fillHeight()")
        let child = try open("""
        Rect().fillWidth().fillHeight().onSwipeDrag(leading: true) { emit("drag", phase, translation) }
        """)
        window.embedded = { $0 == "screen:child" ? child : nil }
        pass(window, 0)
        let p = CGPoint(x: 150, y: 25)
        window.scroll(p, dx: 60, dy: 0, precise: true)
        window.cancelScroll()
        window.cancelScroll()
        window.scroll(p, dx: 30, dy: 0, precise: true)
        XCTAssertTrue(window.lift())
        XCTAssertEqual(events, ["drag began 0", "drag changed 60", "drag cancelled 60", "drag began 0", "drag changed 30", "drag ended 30"])
    }

    func testOnSwipeDragReportsItsPhases() throws {
        let screen = try open("""
        Rect().frame(width: 300, height: 200).onSwipeDrag(leading: true) { emit("drag", phase, progress, translation) }
        """)
        let p = CGPoint(x: 150, y: 25)
        screen.scroll(p, dx: -30, dy: 0, precise: true)
        XCTAssertFalse(screen.lift())
        now += 1
        screen.scroll(p, dx: 30, dy: 0, precise: true)
        screen.scroll(p, dx: 45, dy: 0, precise: true)
        XCTAssertTrue(screen.lift())
        screen.scroll(p, dx: 30, dy: 0, precise: true)
        screen.exit()
        XCTAssertEqual(events, ["drag began 0 0", "drag changed 0.1 30", "drag changed 0.25 75", "drag ended 0.25 75", "drag began 0 0", "drag changed 0.1 30", "drag cancelled 0.1 30"])
    }

    func testAssistiveClientsGetTheOptionsAsActions() throws {
        let screen = try open("""
        Rect().frame(width: 300, height: 50).onTap { emit("tap") }.accessibility("Chat").accessibilityAction(["Pin"]) { emit("own", action) }
            .reveal(\(Self.options)) { emit("swipe", action) }
        """)
        let node = try XCTUnwrap(screen.accessNodes().first)
        XCTAssertEqual(node.names, ["Pin", "Read", "Archive"])
        for index in 0..<3 { screen.perform(node, .named, value: Double(index), text: "") }
        XCTAssertEqual(events, ["own 0", "swipe read", "swipe archive"])
    }

    func testTheViewsInARowOfferItsSwipeActions() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Alice")
                Rect().frame(width: 40, height: 40).onTap { emit("call") }.accessibility("Call").accessibilityAction(["Pin"]) { emit("own", action) }
                Rect().frame(width: 40, height: 40).onTap { }.disabled(true).accessibility("Video")
            }
            .frame(width: 300, height: 50).reveal(\(Self.options)) { emit("swipe", action) }
            Text("Footer")
        }
        """)
        let nodes = screen.accessNodes()
        XCTAssertEqual(nodes.map(\.label), ["Alice", "Call", "Video", "Footer"])
        XCTAssertEqual(nodes.map(\.names), [["Read", "Pin", "Archive"], ["Pin", "Read", "Archive"], [], []])
        screen.perform(nodes[0], .named, value: 1, text: "")
        screen.perform(nodes[1], .named, value: 0, text: "")
        screen.perform(nodes[1], .named, value: 2, text: "")
        XCTAssertEqual(events, ["swipe pin", "own 0", "swipe archive"])
    }
}
