@testable import LoomDesktop
import LoomCompiler
import XCTest

final class PressRuleTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private let start = CGPoint(x: 100, y: 100)
    private var events: [String] = []

    private func open(_ source: String) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func press(_ screen: Screen, _ points: CGPoint..., clicks: Int = 1) -> [String] {
        events = []
        screen.down(points[0], button: 0, clicks: clicks, modifiers: 0)
        for p in points.dropFirst() { screen.move(p, held: true) }
        screen.up(points[points.count - 1], button: 0, clicks: clicks, modifiers: 0)
        return events
    }

    func testAPressThatMovedThreePointsDoesNotTap() throws {
        let screen = try open("Rect().frame(width: 200, height: 200).onTap { emit(\"tap\") }.onDoubleTap { emit(\"double\") }")
        let near = CGPoint(x: 102, y: 100), far = CGPoint(x: 112, y: 100)
        XCTAssertEqual(press(screen, start, near), ["tap"])
        XCTAssertEqual(press(screen, start, CGPoint(x: 103, y: 100)), [])
        XCTAssertEqual(press(screen, start, far, start), [])
        XCTAssertEqual(press(screen, start, near, clicks: 2), ["double", "tap"])
        XCTAssertEqual(press(screen, start, far, start, clicks: 2), [])
        XCTAssertEqual(press(screen, start), ["tap"])
        events = []
        screen.down(start, button: 0, clicks: 1, modifiers: 0)
        screen.up(far, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["tap"])
    }

    func testTheThresholdOfADragViewCountsForTheTapsItCovers() throws {
        let screen = try open("""
        HStack(spacing: 0) {
            VStack { Rect().frame(width: 100, height: 200).onTap { emit("inside") } }.onDrag { emit("drag", ended) }.dragThreshold(10)
            Rect().frame(width: 100, height: 200).onTap { emit("beside") }
        }
        """)
        XCTAssertEqual(press(screen, CGPoint(x: 50, y: 100), CGPoint(x: 56, y: 100)), ["inside"])
        XCTAssertEqual(press(screen, CGPoint(x: 50, y: 100), CGPoint(x: 60, y: 100)), ["drag false", "drag true"])
        XCTAssertEqual(press(screen, CGPoint(x: 150, y: 100), CGPoint(x: 156, y: 100)), [])
    }

    func testAPressIsForgottenOnceItEnds() throws {
        let screen = try open("Rect().frame(width: 200, height: 200).onTap { emit(\"tap\") }.onDoubleTap { emit(\"double\") }")
        let far = CGPoint(x: 120, y: 100)
        XCTAssertEqual(press(screen, start, far), [])
        XCTAssertNil(screen.travel)
        #if os(macOS)
        screen.down(start, button: 0, clicks: 2, modifiers: 2)
        screen.up(start, button: 0, clicks: 2, modifiers: 2)
        XCTAssertEqual(events, ["double"])
        #endif
        screen.down(start, button: 0, clicks: 1, modifiers: 0)
        screen.move(far, held: true)
        XCTAssertEqual(screen.travel?.isDrag, true)
        screen.move(far, held: false)
        XCTAssertNil(screen.travel)
    }

    func testADraggedToggleStillTurns() throws {
        let screen = try open("state on = false\nToggle(isOn: $on).frame(width: 200, height: 200).onChange { emit(\"on\", newValue) }")
        XCTAssertEqual(press(screen, CGPoint(x: 40, y: 100), CGPoint(x: 160, y: 100)), ["on true"])
        XCTAssertEqual(press(screen, CGPoint(x: 160, y: 100), CGPoint(x: 40, y: 100)), ["on false"])
    }

    func testALongPressLooksAtThePointerWhenItStarts() throws {
        let away = CGPoint(x: 100, y: 102.5), far = CGPoint(x: 100, y: 105)
        for (moves, expected) in [([away, start], ["hold"]), ([away], []), ([far, start], [])] {
            events = []
            let screen = try open("Rect().frame(width: 200, height: 200).onLongPress { emit(\"hold\") }")
            screen.down(start, button: 0, clicks: 1, modifiers: 0)
            for p in moves { screen.move(p, held: true) }
            screen.frame(size, scale: 1, time: 1)
            XCTAssertEqual(events, expected, "\(moves)")
        }
    }

    func testAViewWithOnPressTakesTheGesturesOfTheViewBelow() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 200, height: 200)
                .onDrag { emit("drag", ended) }.onMenu { emit("menu") }.onMagnify { emit("pinch", ended) }.yieldsToControls()
            Rect().frame(width: 60, height: 60).onPress { emit("press", pressed) }
        }
        """)
        func gestures(at p: CGPoint) -> [String] {
            var seen = press(screen, p, CGPoint(x: p.x + 20, y: p.y))
            events = []
            screen.down(p, button: 1, clicks: 1, modifiers: 0)
            screen.pinch(p, by: 0, .began)
            screen.pinch(p, by: 0, .ended)
            seen += events
            return seen
        }
        XCTAssertEqual(gestures(at: CGPoint(x: 30, y: 30)), ["press true", "press false"])
        XCTAssertEqual(gestures(at: start), ["drag false", "drag true", "menu", "pinch false", "pinch true"])
    }

    func testAViewWithOnPressAboveAFilterTakesTheFocus() throws {
        let screen = try open("""
        state query = ""
        VStack(spacing: 0) {
            TextField("Search", text: $query).fillWidth().frame(height: 40)
            ZStack(alignment: .topLeading) {
                Rect().fillWidth().frame(height: 40).takesFocus(false)
                Rect().frame(width: 40, height: 40).onPress { }
            }
            Rect().fillWidth().frame(height: 120).takesFocus(false).onTap { emit("query", query) }
        }
        """)
        let field = CGPoint(x: 100, y: 20), filter = CGPoint(x: 100, y: 60), handle = CGPoint(x: 20, y: 60), report = CGPoint(x: 100, y: 140)
        _ = press(screen, field)
        screen.type("ab")
        _ = press(screen, filter)
        screen.type("cd")
        XCTAssertEqual(press(screen, report), ["query abcd"])
        _ = press(screen, handle)
        screen.type("ef")
        XCTAssertEqual(press(screen, report), ["query abcd"])
    }
}
