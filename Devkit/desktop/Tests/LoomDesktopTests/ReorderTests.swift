@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ReorderTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []
    private var time = 0.0

    private static let list = """
    state rows = ["a", "b", "c", "d"]
    state fixed = ""
    state busy = false
    VStack(spacing: 0) {
        for row in rows key row {
            Rect().frame(width: 200, height: 40).id(row).moveDisabled(row == fixed).onTap { emit("tap", row) }
        }.onMove { emit("move", from, to) }
        Spacer()
    }.busy(busy)
    """

    private static let chips = """
    VStack(spacing: 0) {
        HStack(spacing: 0) {
            for chip in ["a", "b", "c", "d"] key chip {
                Rect().frame(width: 50, height: 40).id(chip).onTap { emit("tap", chip) }
            }.onMove { emit("move", from, to) }
        }
        Spacer()
    }
    """

    private func open(_ source: String, state: [String: Value] = [:], rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state, rightToLeft: rightToLeft)
        screen.clock.uptime = { 0 }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        events = []
        time = 0
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func press(_ screen: Screen, _ x: Double, _ y: Double) { screen.down(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }
    private func drag(_ screen: Screen, _ x: Double, _ y: Double) { screen.move(CGPoint(x: x, y: y), held: true) }
    private func release(_ screen: Screen, _ x: Double, _ y: Double) { screen.up(CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }

    private func settle(_ screen: Screen) {
        time += 1
        screen.frame(size, scale: 1, time: time)
    }

    private func ids(_ screen: Screen, _ points: [CGPoint]) -> String {
        points.map { screen.hit($0) { !$0.style.id.isEmpty }?.element.style.id ?? "-" }.joined()
    }

    private func column(_ screen: Screen) -> String { ids(screen, [20, 60, 100, 140].map { CGPoint(x: 100, y: $0) }) }
    private func line(_ screen: Screen) -> String { ids(screen, [25, 75, 125, 175].map { CGPoint(x: $0, y: 20) }) }

    func testARowFollowsThePointerAndMovesOnceWhenItLands() throws {
        let screen = try open(Self.list)
        press(screen, 100, 10)
        drag(screen, 100, 60)
        settle(screen)
        XCTAssertEqual(column(screen), "bacd")
        XCTAssertEqual(screen.reorder?.position(at: time), CGPoint(x: 0, y: 50))
        drag(screen, 130, 110)
        XCTAssertEqual(column(screen), "bcad")
        XCTAssertEqual(screen.reorder?.position(at: time + 1), CGPoint(x: 0, y: 100))
        release(screen, 130, 110)
        XCTAssertEqual(events, [])
        settle(screen)
        XCTAssertEqual(events, ["move 0 2"])
        XCTAssertNil(screen.reorder)
        settle(screen)
        XCTAssertEqual(events, ["move 0 2"])
        XCTAssertEqual(column(screen), "bcad")
    }

    func testTheNeighbourSlidesIntoTheFreeSlot() throws {
        let screen = try open(Self.list)
        press(screen, 100, 20)
        drag(screen, 100, 60)
        let reorder = try XCTUnwrap(screen.reorder), neighbour = try XCTUnwrap(reorder.loop.children.first)
        XCTAssertFalse(neighbour === reorder.row)
        XCTAssertGreaterThan(reorder.slide(of: neighbour, at: time).y, 20)
        XCTAssertEqual(reorder.slide(of: neighbour, at: time + 1), .zero)
        XCTAssertFalse(reorder.isMoving(at: time + 1))
    }

    func testAMoveInsideTheRowDoesNotLiftIt() throws {
        let screen = try open(Self.list)
        press(screen, 100, 5)
        drag(screen, 150, 35)
        XCTAssertEqual(screen.reorder?.drag.isActive, false)
        release(screen, 150, 35)
        settle(screen)
        XCTAssertEqual(events, [])
        press(screen, 100, 5)
        drag(screen, 102, 5)
        release(screen, 102, 5)
        settle(screen)
        XCTAssertEqual(events, ["tap a"])
    }

    func testARowDroppedWhereItStartedNeitherMovesNorTaps() throws {
        let screen = try open(Self.list)
        press(screen, 100, 60)
        drag(screen, 100, 110)
        drag(screen, 100, 61)
        release(screen, 100, 61)
        settle(screen)
        XCTAssertEqual(events, [])
        XCTAssertEqual(column(screen), "abcd")
    }

    func testAFixedRowNeitherLiftsNorLetsAnotherAcross() throws {
        let screen = try open(Self.list, state: ["fixed": .string("c")])
        press(screen, 100, 100)
        drag(screen, 100, 20)
        XCTAssertNil(screen.reorder)
        release(screen, 100, 20)
        press(screen, 100, 20)
        drag(screen, 100, 150)
        release(screen, 100, 150)
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
        XCTAssertEqual(column(screen), "bacd")
    }

    func testEscapePutsTheRowBack() throws {
        let screen = try open(Self.list)
        XCTAssertFalse(screen.takes("escape", modifiers: 0))
        press(screen, 100, 20)
        drag(screen, 100, 110)
        XCTAssertEqual(column(screen), "bcad")
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        XCTAssertEqual(column(screen), "abcd")
        drag(screen, 100, 140)
        release(screen, 100, 20)
        settle(screen)
        XCTAssertEqual(events, [])
        XCTAssertEqual(column(screen), "abcd")
    }

    func testAPointerThatLostItsButtonPutsTheRowBack() throws {
        let screen = try open(Self.list)
        press(screen, 100, 20)
        drag(screen, 100, 110)
        screen.exit()
        XCTAssertEqual(screen.reorder?.drag.phase, .dragging)
        screen.move(CGPoint(x: 100, y: 110), held: false)
        XCTAssertNil(screen.reorder)
        settle(screen)
        XCTAssertEqual(events, [])
        XCTAssertEqual(column(screen), "abcd")
    }

    func testMovingThePointerWhileTheRowLandsKeepsTheMove() throws {
        let screen = try open(Self.list)
        press(screen, 100, 20)
        drag(screen, 100, 70)
        release(screen, 100, 70)
        screen.move(CGPoint(x: 100, y: 90), held: false)
        XCTAssertFalse(screen.takes("escape", modifiers: 0))
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
    }

    func testAPressWhileTheRowLandsFinishesTheMoveFirst() throws {
        let screen = try open(Self.list)
        press(screen, 100, 20)
        drag(screen, 100, 70)
        release(screen, 100, 70)
        press(screen, 100, 140)
        release(screen, 100, 140)
        XCTAssertEqual(events, ["move 0 1", "tap d"])
    }

    func testANewListOrABusyRowEndsTheDrag() throws {
        for (name, value, order) in [("rows", Value.list(["d", "c", "b", "a"].map { .string($0) }), "dcba"), ("busy", .bool(true), "----")] {
            let screen = try open(Self.list)
            press(screen, 100, 20)
            drag(screen, 100, 110)
            screen.change(0) { $0.set(name, value) }
            settle(screen)
            XCTAssertNil(screen.reorder)
            release(screen, 100, 110)
            settle(screen)
            XCTAssertEqual(events, [])
            XCTAssertEqual(column(screen), order)
        }
    }

    func testAChipDragsAlongItsLineOnly() throws {
        let screen = try open(Self.chips)
        press(screen, 25, 20)
        drag(screen, 25, 120)
        XCTAssertEqual(screen.reorder?.drag.isActive, false)
        drag(screen, 130, 30)
        XCTAssertEqual(line(screen), "bcad")
        XCTAssertEqual(screen.reorder?.position(at: time + 1), CGPoint(x: 105, y: 0))
        release(screen, 130, 30)
        settle(screen)
        XCTAssertEqual(events, ["move 0 2"])
    }

    func testAChipDragsToTheLeftInARightToLeftLine() throws {
        let screen = try open(Self.chips, rightToLeft: true)
        XCTAssertEqual(line(screen), "dcba")
        press(screen, 175, 20)
        drag(screen, 75, 20)
        XCTAssertEqual(line(screen), "dacb")
        release(screen, 75, 20)
        settle(screen)
        XCTAssertEqual(events, ["move 0 2"])
    }

    func testAHeldChipLiftsAfterTheDelay() throws {
        let screen = try open(Self.chips.replacingOccurrences(of: ".onMove {", with: ".onMove(hold: true) {"))
        press(screen, 25, 20)
        drag(screen, 125, 20)
        settle(screen)
        XCTAssertNil(screen.reorder)
        release(screen, 125, 20)
        press(screen, 25, 20)
        settle(screen)
        XCTAssertEqual(screen.reorder?.drag.phase, .dragging)
        drag(screen, 75, 20)
        release(screen, 75, 20)
        settle(screen)
        press(screen, 25, 20)
        settle(screen)
        release(screen, 25, 20)
        settle(screen)
        XCTAssertEqual(events, ["move 0 1"])
    }

    func testAHeldRowEasesToThePointerOnceItLeavesItsPlace() throws {
        let screen = try open(Self.list.replacingOccurrences(of: ".onMove {", with: ".onMove(hold: true) {"))
        press(screen, 100, 20)
        settle(screen)
        drag(screen, 130, 20)
        XCTAssertEqual(screen.reorder?.position(at: time), .zero)
        drag(screen, 130, 50)
        XCTAssertEqual(screen.reorder?.position(at: time), .zero)
        XCTAssertEqual(screen.reorder?.position(at: time + 1), CGPoint(x: 0, y: 30))
    }

    func testALiftedChipKeepsItsColumnWhenItsPlaceMovesToAnotherLine() throws {
        let screen = try open("""
        state chips = [["id": "a", "width": 50], ["id": "b", "width": 100], ["id": "c", "width": 100], ["id": "d", "width": 50]]
        Wrap(spacing: 0) {
            for chip in chips key chip.id { Rect().frame(width: chip.width, height: 40).id(chip.id) }.onMove { emit("move", from, to) }
        }.frame(width: 200)
        """)
        press(screen, 100, 20)
        drag(screen, 100, 60)
        XCTAssertEqual(ids(screen, [CGPoint(x: 25, y: 20), CGPoint(x: 100, y: 20)]), "ac")
        XCTAssertEqual(screen.reorder?.slot.origin.x, 0)
        XCTAssertEqual(screen.reorder?.position(at: time + 1).x, 50)
    }

    func testCellsOfAGridMoveInBothDirections() throws {
        let screen = try open("""
        Grid(columns: 2, spacing: 0) {
            for cell in ["a", "b", "c", "d"] key cell { Rect().frame(width: 100, height: 100).id(cell) }.onMove { emit("move", from, to) }
        }
        """)
        press(screen, 50, 50)
        drag(screen, 52, 52)
        XCTAssertEqual(screen.reorder?.drag.isActive, false)
        drag(screen, 150, 160)
        XCTAssertEqual(screen.reorder?.position(at: time + 1), CGPoint(x: 100, y: 110))
        release(screen, 150, 160)
        settle(screen)
        XCTAssertEqual(events, ["move 0 3"])
        XCTAssertEqual(ids(screen, [CGPoint(x: 50, y: 50), CGPoint(x: 150, y: 50), CGPoint(x: 50, y: 150), CGPoint(x: 150, y: 150)]), "bcda")
    }

    func testAListScrollsWhileThePointerIsPastItsEdge() throws {
        for list in ["VStack", "List"] {
            let screen = try open("""
            VStack(spacing: 0) {
                ScrollView { \(list)(spacing: 0) { for row in range(100) key row { Rect().frame(width: 200, height: 40).id("\\(row)") }.onMove { emit("move", from, to) } } }.frame(width: 200, height: 160)
                Rect().frame(width: 200, height: 40)
            }
            """)
            let scroll = try XCTUnwrap(screen.hit(CGPoint(x: 100, y: 20)) { $0.kind == .scroll }?.element)
            press(screen, 100, 20)
            drag(screen, 100, 150)
            XCTAssertEqual(scroll.scrollOffset.y, 0, list)
            for step in 1...60 {
                drag(screen, 100, 200)
                time += 0.01
                screen.frame(size, scale: 1, time: time)
                XCTAssertEqual(scroll.scrollOffset.y, CGFloat(step) * 40, list)
            }
            XCTAssertEqual(screen.reorder?.drag.hole, 65, list)
            XCTAssertEqual(ids(screen, [CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 140)]), "6164", list)
            drag(screen, 100, 140)
            release(screen, 100, 140)
            settle(screen)
            XCTAssertEqual(events, ["move 0 63"], list)
            XCTAssertEqual(scroll.scrollOffset.y, 2400, list)
            XCTAssertEqual(ids(screen, [CGPoint(x: 100, y: 20), CGPoint(x: 100, y: 140)]), "610", list)
        }
    }

    func testARecycledRowDoesNotFlyAcrossTheList() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            ScrollView { List(spacing: 0) { for row in range(400) key row { Rect().frame(width: 200, height: 40).id("\\(row)") }.onMove { emit("move", from, to) } } }.frame(width: 200, height: 160)
            Rect().frame(width: 200, height: 40)
        }
        """)
        press(screen, 100, 20)
        var names: [ObjectIdentifier: Set<String>] = [:]
        for _ in 1...60 {
            drag(screen, 100, 200)
            time += 0.01
            screen.frame(size, scale: 1, time: time)
            let reorder = try XCTUnwrap(screen.reorder)
            for row in reorder.loop.children {
                XCTAssertLessThanOrEqual(abs(reorder.slide(of: row, at: time).y), 80)
                if let rect = row.layoutChildren.first { names[ObjectIdentifier(row), default: []].insert(rect.style.id) }
            }
        }
        XCTAssertTrue(names.values.contains { $0.count > 1 })
    }

    func testADragInsideAHeldChipKeepsTheDragWhenTheHoldIsDue() throws {
        let screen = try open("""
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) { for chip in ["a", "b"] key chip { Rect().frame(width: 50, height: 40).id(chip).onDrag { emit("drag", ended) } }.onMove(hold: true) { emit("move", from, to) } }
            Spacer()
        }
        """)
        press(screen, 25, 20)
        drag(screen, 35, 20)
        XCTAssertNil(screen.reorder)
        settle(screen)
        XCTAssertNil(screen.reorder)
        release(screen, 35, 20)
        XCTAssertEqual(events, ["drag false", "drag true"])
    }

    func testEscapeInAScrolledLazyListKeepsItsPlace() throws {
        let screen = try open("""
        ScrollView { List(spacing: 0) { for row in range(100) key row { Rect().frame(width: 200, height: 40).id("\\(row)") }.onMove { emit("move", from, to) } } }
        """)
        screen.scroll(CGPoint(x: 100, y: 100), dx: 0, dy: -800, precise: true)
        settle(screen)
        XCTAssertEqual(ids(screen, [CGPoint(x: 100, y: 20)]), "20")
        press(screen, 100, 20)
        drag(screen, 100, 140)
        settle(screen)
        XCTAssertEqual(ids(screen, [20, 60, 100, 140, 180].map { CGPoint(x: 100, y: $0) }), "2122232024")
        XCTAssertTrue(screen.takes("escape", modifiers: 0))
        settle(screen)
        XCTAssertEqual(ids(screen, [20, 60, 100, 140, 180].map { CGPoint(x: 100, y: $0) }), "2021222324")
        XCTAssertEqual(events, [])
    }

    func testAStripScrollsWhileThePointerIsPastItsEdge() throws {
        let screen = try open("""
        VStack(alignment: .leading, spacing: 0) { ScrollView(.horizontal) { HStack(spacing: 0) { for chip in range(20) key chip { Rect().frame(width: 50, height: 40).id("\\(chip)") }.onMove { emit("move", from, to) } } }.frame(width: 160, height: 40); Spacer() }
        """)
        let scroll = try XCTUnwrap(screen.hit(CGPoint(x: 25, y: 20)) { $0.kind == .hscroll }?.element)
        press(screen, 25, 20)
        drag(screen, 60, 20)
        XCTAssertEqual(scroll.scrollOffset.x, 0)
        drag(screen, 172, 20)
        XCTAssertEqual(scroll.scrollOffset.x, 12)
        drag(screen, -500, 20)
        XCTAssertEqual(scroll.scrollOffset.x, 0)
        XCTAssertEqual(screen.reorder?.position(at: time + 1), .zero)
        release(screen, -500, 20)
        settle(screen)
        XCTAssertEqual(events, [])
    }

    func testAControlOrADragInsideTheRowKeepsThePointer() throws {
        let screen = try open("""
        state level = 0.5
        VStack(spacing: 0) {
            for row in ["a", "b", "c", "d"] key row {
                HStack(spacing: 0) {
                    Slider(value: $level).frame(width: 100, height: 40)
                    Rect().frame(width: 100, height: 40).onDrag { emit("drag", ended) }
                }
            }.onMove { emit("move", from, to) }
        }
        """)
        press(screen, 50, 20)
        XCTAssertNil(screen.reorder)
        drag(screen, 50, 100)
        release(screen, 50, 100)
        press(screen, 150, 20)
        drag(screen, 150, 100)
        release(screen, 150, 100)
        settle(screen)
        XCTAssertEqual(events, ["drag false", "drag true"])
    }

    func testARowOfAnEmbeddedScreenMovesAndCancels() throws {
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 40); Media(\"screen:child\").frame(width: 200, height: 160) }")
        let child = try open(Self.list)
        window.embedded = { $0 == "screen:child" ? child : nil }
        settle(window)
        press(window, 100, 60)
        drag(window, 100, 100)
        XCTAssertTrue(window.takes("escape", modifiers: 0))
        release(window, 100, 100)
        settle(window)
        XCTAssertEqual(events, [])
        press(window, 100, 60)
        drag(window, 100, 100)
        release(window, 100, 100)
        settle(window)
        XCTAssertEqual(events, ["move 0 1"])
    }
}
