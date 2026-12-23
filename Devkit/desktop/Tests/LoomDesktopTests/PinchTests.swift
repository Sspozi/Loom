@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PinchTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)
    private var events: [String] = []

    private func open(_ source: String, rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.emitted = { name, args in
            self.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        return screen
    }

    func testAPinchStaysWithTheViewItStartedOver() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onMagnify { emit("top", magnification, ended, x, y, cancelled) }
            Rect().frame(width: 200, height: 100).onMagnify { emit("bottom", magnification, ended) }
        }
        """)
        screen.frame(size, scale: 1, time: 0)
        screen.pinch(CGPoint(x: 20, y: 90), by: 0, .began)
        screen.pinch(CGPoint(x: 20, y: 120), by: 0.5, .changed)
        screen.pinch(CGPoint(x: 20, y: 120), by: 0, .cancelled)
        screen.pinch(CGPoint(x: 20, y: 120), by: 0.5, .changed)
        XCTAssertEqual(events, ["top 0 false 20 90 false", "top 0.5 false 20 120 false", "top 0 true 20 120 true"])
    }

    func testReplacingTheScreenCancelsAPinchAtItsLastPoint() throws {
        let screen = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"pinch\", magnification, ended, x, y, cancelled) }")
        let previous = Desktop.screen
        defer { Desktop.screen = previous }
        Desktop.screen = screen
        screen.frame(size, scale: 1, time: 0)
        screen.pinch(CGPoint(x: 10, y: 20), by: 0, .began)
        Desktop.screen = screen
        screen.pinch(CGPoint(x: 30, y: 40), by: 0.5, .changed)
        Desktop.screen = try open("Rect()")
        screen.pinch(CGPoint(x: 50, y: 60), by: 0, .ended)
        XCTAssertEqual(events, ["pinch 0 false 10 20 false", "pinch 0.5 false 30 40 false", "pinch 0 true 30 40 true"])
    }

    func testReplacingAPinchedChildCancelsOnlyTheDepartingScreen() throws {
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 50); Media(\"screen:child\").frame(width: 200, height: 150) }")
        var child = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"old\", magnification, ended, x, y, cancelled) }")
        window.embedded = { _ in child }
        window.frame(size, scale: 1, time: 0)
        window.pinch(CGPoint(x: 30, y: 60), by: 0, .began)
        window.frame(size, scale: 1, time: 1)
        window.pinch(CGPoint(x: 40, y: 80), by: 0.5, .changed)
        child = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"new\", ended, cancelled) }")
        window.frame(size, scale: 1, time: 2)
        window.pinch(CGPoint(x: 50, y: 90), by: 0, .ended)
        window.pinch(CGPoint(x: 50, y: 90), by: 0, .began)
        window.pinch(CGPoint(x: 50, y: 90), by: 0, .ended)
        XCTAssertEqual(events, ["old 0 false 30 10 false", "old 0.5 false 40 30 false", "old 0 true 40 30 true", "new false false", "new true false"])
    }

    func testADetachedDragCannotTakeTheNextPinch() throws {
        let window = try open("Media(\"screen:child\").frame(width: 200, height: 200)")
        let child = try open("Rect().fillWidth().fillHeight().onDrag { }.onMagnify { emit(\"old\", ended, cancelled) }")
        let next = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"new\", ended, cancelled) }")
        let p = CGPoint(x: 20, y: 50)
        window.embedded = { _ in child }
        window.frame(size, scale: 1, time: 0)
        window.down(p, button: 0, clicks: 1, modifiers: 0)
        window.move(CGPoint(x: 80, y: 90), held: true)
        window.pinch(p, by: 0, .began)
        window.embedded = { _ in next }
        window.frame(size, scale: 1, time: 1)
        window.pinch(p, by: 0, .began)
        window.pinch(p, by: 0, .ended)
        window.up(p, button: 0, clicks: 1, modifiers: 0)
        withExtendedLifetime(child) {}
        XCTAssertEqual(events, ["old false false", "old true true", "new false false", "new true false"])
    }

    func testFinishingAPinchCanDismissItsOwnScreen() throws {
        let screen = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"pinch\", ended, cancelled) }")
        let previous = Desktop.screen
        defer { Desktop.screen = previous }
        Desktop.screen = screen
        screen.emitted = { _, args in
            self.events.append(args.map(\.text).joined(separator: " "))
            if args.first == .bool(true) { Desktop.screen = nil }
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.pinch(CGPoint(x: 10, y: 20), by: 0, .began)
        screen.pinch(CGPoint(x: 30, y: 40), by: 0, .ended)
        XCTAssertEqual(events, ["false false", "true false"])
    }

    func testARightToLeftViewReportsTheLogicalPositionOfAPinch() throws {
        let view = "Rect().frame(width: 200, height: 200).onMagnify { emit(\"pinch\", x, y) }", flips = ".flipsForRightToLeft()"
        let logical = ["pinch 180 90", "pinch 170 90"], physical = ["pinch 20 90", "pinch 30 90"]
        for (source, expected) in [(view, logical), (view + flips, logical), ("ZStack { \(view) }" + flips, logical), (view + ".layoutDirection(.leftToRight)", physical)] {
            let screen = try open(source, rightToLeft: true)
            screen.frame(size, scale: 1, time: 0)
            screen.pinch(CGPoint(x: 20, y: 90), by: 0, .began)
            screen.pinch(CGPoint(x: 30, y: 90), by: 0.5, .changed)
            XCTAssertEqual(events, expected, source)
            events = []
        }
    }

    func testAPinchFollowsTheDraggedViewUntilThePinchEnds() throws {
        let screen = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onDrag { emit("drag", ended) }.onMagnify { emit("top", y, ended, cancelled) }
            Rect().frame(width: 200, height: 100).onMagnify { emit("bottom", ended) }
        }
        """)
        screen.frame(size, scale: 1, time: 0)
        let away = CGPoint(x: 20, y: 150)
        screen.down(CGPoint(x: 20, y: 50), button: 0, clicks: 1, modifiers: 0)
        screen.move(away, held: true)
        screen.pinch(away, by: 0, .began)
        screen.up(away, button: 0, clicks: 1, modifiers: 0)
        screen.pinch(away, by: 0.5, .changed)
        screen.pinch(away, by: 0, .cancelled)
        screen.pinch(away, by: 0.5, .changed)
        screen.pinch(away, by: 0, .began)
        screen.pinch(away, by: 0, .ended)
        XCTAssertEqual(events, [
            "drag false", "top 150 false false", "drag true", "top 150 false false", "top 150 true true", "bottom false", "bottom true",
        ])
    }

    func testAPinchFollowsThePointerGestureAcrossEmbeddedScreenBoundaries() throws {
        let window = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onPress { }.onMagnify { emit("parent", y, ended) }
            Media("screen:child").frame(width: 200, height: 100)
        }
        """)
        let child = try open("Rect().fillWidth().fillHeight().onDrag { }.onMagnify { emit(\"child\", y, ended) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        let top = CGPoint(x: 20, y: 50), bottom = CGPoint(x: 20, y: 150)
        for (start, away) in [(top, bottom), (bottom, top)] {
            window.down(start, button: 0, clicks: 1, modifiers: 0)
            window.move(away, held: true)
            window.pinch(away, by: 0, .began)
            window.pinch(away, by: 0, .ended)
            window.up(away, button: 0, clicks: 1, modifiers: 0)
        }
        XCTAssertEqual(events, ["parent 150 false", "parent 150 true", "child -50 false", "child -50 true"])
    }

    func testADragWithoutMagnificationLeavesThePinchAtThePointer() throws {
        let window = try open("""
        VStack(spacing: 0) {
            Rect().frame(width: 200, height: 100).onMagnify { emit("parent", ended) }
            Media("screen:child").frame(width: 200, height: 100)
        }
        """)
        let child = try open("Rect().fillWidth().fillHeight().onDrag { }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        let away = CGPoint(x: 20, y: 50)
        window.down(CGPoint(x: 20, y: 150), button: 0, clicks: 1, modifiers: 0)
        window.move(away, held: true)
        window.pinch(away, by: 0, .began)
        window.pinch(away, by: 0, .ended)
        window.up(away, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(events, ["parent false", "parent true"])
    }

    func testADragCannotTakeANewPinchWhenItBecomesBusyOrDisabled() throws {
        for modifier in ["busy", "disabled"] {
            let screen = try open("""
            state locked = false
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 100).onDrag { locked = true }.onMagnify { emit("top") }.\(modifier)(locked)
                Rect().frame(width: 200, height: 100).onMagnify { emit("bottom") }
            }
            """)
            screen.frame(size, scale: 1, time: 0)
            let away = CGPoint(x: 20, y: 150)
            screen.down(CGPoint(x: 20, y: 50), button: 0, clicks: 1, modifiers: 0)
            screen.move(away, held: true)
            screen.frame(size, scale: 1, time: 0.1)
            screen.pinch(away, by: 0, .began)
            screen.pinch(away, by: 0, .ended)
            screen.up(away, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(events, ["bottom", "bottom"], modifier)
            events = []
        }
    }

    func testAControlAboveTakesThePinchFromAViewThatYields() throws {
        let screen = try open("""
        ZStack { Rect().frame(width: 200, height: 200).onMagnify { emit("pinch") }.yieldsToControls(); Rect().frame(width: 60, height: 60).onTap { emit("tap") } }
        """)
        screen.frame(size, scale: 1, time: 0)
        screen.pinch(CGPoint(x: 100, y: 100), by: 0, .began)
        XCTAssertEqual(events, [])
        screen.pinch(CGPoint(x: 10, y: 10), by: 0, .began)
        XCTAssertEqual(events, ["pinch"])
    }

    func testAPinchedViewWithAnAnimationFollowsTheFingers() throws {
        let screen = try open("""
        state zoom = 1
        ZStack { Image("face").frame(width: 40, height: 40) }.frame(width: 200, height: 200)
            .scale(zoom).animation(duration: 1, curve: "linear").onMagnify { zoom = zoom + magnification }
        """)
        var width: CGFloat?
        screen.draw { _, canvas, rect in
            width = canvas.t.bounds(rect).width
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        screen.pinch(CGPoint(x: 100, y: 100), by: 0, .began)
        screen.pinch(CGPoint(x: 100, y: 100), by: 0.5, .changed)
        screen.frame(size, scale: 1, time: 0.1)
        XCTAssertEqual(try XCTUnwrap(width), 60, accuracy: 0.001)
    }

    func testAnEmbeddedScreenTakesThePinch() throws {
        let window = try open("VStack(spacing: 0) { Rect().frame(width: 200, height: 50); Media(\"screen:child\").frame(width: 200, height: 150) }")
        let child = try open("Rect().fillWidth().fillHeight().onMagnify { emit(\"child\", magnification, x, y) }")
        window.embedded = { $0 == "screen:child" ? child : nil }
        window.frame(size, scale: 1, time: 0)
        window.pinch(CGPoint(x: 30, y: 60), by: 0, .began)
        window.pinch(CGPoint(x: 30, y: 60), by: 0.25, .changed)
        XCTAssertEqual(events, ["child 0 30 10", "child 0.25 30 10"])
    }
}
