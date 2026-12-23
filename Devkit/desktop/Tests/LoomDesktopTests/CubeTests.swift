@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class CubeTests: XCTestCase {
    private struct Side {
        let t: Affine
        let alpha: Double
    }

    private let size = CGSize(width: 200, height: 200)

    private func open(_ faces: String = "", cube: String = "[\"progress\": p, \"direction\": way, \"settle\": settle]", frame: String = "width: 100, height: 40") throws -> Screen {
        let faces = faces.isEmpty ? "Media(\"one\").frame(\(frame)).onTap { emit(\"one\") }\nMedia(\"two\").frame(\(frame)).onTap { emit(\"two\") }" : faces
        let source = """
        state p = 0.0
        state way = "right"
        state settle = false
        state on = true
        ZStack {
            ZStack {
                \(faces)
            }.frame(\(frame)).cube(on ? \(cube) : nil)
        }.frame(width: 200, height: 200)
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.clock.uptime = { 0 }
        return screen
    }

    private func drawn(_ screen: Screen, at time: Double = 0) -> [String: Side] {
        var log: [String: Side] = [:]
        screen.draw { name, canvas, _ in
            log[name] = Side(t: canvas.t, alpha: canvas.alpha)
            return true
        }
        screen.frame(size, scale: 1, time: time)
        return log
    }

    private func assertFlat(_ side: Side?, line: UInt = #line) throws {
        let side = try XCTUnwrap(side, line: line), t = side.t
        XCTAssertEqual(side.alpha, 1, line: line)
        for (a, b) in zip([t.a, t.b, t.c, t.d, t.tx, t.ty], [1.0, 0, 0, 1, 50, 80]) { XCTAssertEqual(a, b, accuracy: 1e-6, line: line) }
    }

    func testOnlyOneFaceIsDrawnAtEachEnd() throws {
        for way in ["left", "right"] {
            let screen = try open()
            screen.show(["way": .string(way)])
            var sides = drawn(screen)
            XCTAssertEqual(Array(sides.keys), ["one"])
            try assertFlat(sides["one"])
            screen.show(["p": .double(1)])
            sides = drawn(screen, at: 1)
            XCTAssertEqual(Array(sides.keys), ["two"])
            try assertFlat(sides["two"])
        }
    }

    func testBothFacesNarrowAndFadeInBetween() throws {
        let screen = try open()
        for (way, sign) in [("right", 1.0), ("left", -1)] {
            screen.show(["p": .double(0.25), "way": .string(way)])
            let sides = drawn(screen), one = try XCTUnwrap(sides["one"]), two = try XCTUnwrap(sides["two"])
            XCTAssertEqual(one.alpha, 0.75, accuracy: 1e-6)
            XCTAssertEqual(two.alpha, 0.25, accuracy: 1e-6)
            XCTAssertEqual(one.t.a, cos(.pi / 8), accuracy: 0.02)
            XCTAssertEqual(two.t.a, sin(.pi / 8), accuracy: 0.02)
            let centers = [one, two].map { ($0.t.apply(50, 20).x - 100) * sign }
            XCTAssertGreaterThan(centers[0], 5)
            XCTAssertLessThan(centers[1], -30)
            XCTAssertEqual(one.t.apply(50, 20).y, 100, accuracy: 1e-6)
        }
    }

    func testAChangeToAnEndSettlesAndADragFollowsAtOnce() throws {
        let screen = try open()
        screen.show(["settle": .bool(true)])
        _ = drawn(screen)
        screen.show(["p": .double(0.5)])
        XCTAssertEqual(try XCTUnwrap(drawn(screen, at: 1)["two"]).alpha, 0.5, accuracy: 1e-6)
        screen.show(["p": .double(1)])
        XCTAssertEqual(try XCTUnwrap(drawn(screen, at: 2)["two"]).alpha, 0.5, accuracy: 1e-6)
        let middle = drawn(screen, at: 2.125), one = try XCTUnwrap(middle["one"]), two = try XCTUnwrap(middle["two"])
        XCTAssertEqual(one.t.a, sin(.pi / 8), accuracy: 0.02)
        XCTAssertGreaterThan(two.alpha, 0.8)
        XCTAssertLessThan(two.alpha, 0.95)
        XCTAssertEqual(one.alpha + two.alpha, 1, accuracy: 1e-6)
        let end = drawn(screen, at: 2.3)
        XCTAssertEqual(Array(end.keys), ["two"])
        try assertFlat(end["two"])
    }

    func testWithoutSettleTheCubeJumpsToTheEnd() throws {
        let screen = try open()
        _ = drawn(screen)
        screen.show(["p": .double(1)])
        XCTAssertEqual(Array(drawn(screen, at: 1).keys), ["two"])
    }

    func testLargeFacesTurnAboutTheirBox() throws {
        let small = try open(), large = try open(cube: "[\"progress\": p, \"direction\": way, \"box\": [50, 80, 100, 40]]", frame: "width: 200, height: 200")
        for screen in [small, large] { screen.show(["p": .double(0.4)]) }
        let a = drawn(small), b = drawn(large)
        for name in ["one", "two"] {
            let inner = try XCTUnwrap(a[name]).t.apply(50, 20), outer = try XCTUnwrap(b[name]).t.apply(100, 100)
            XCTAssertEqual(inner.x, outer.x, accuracy: 1e-6)
            XCTAssertEqual(inner.y, outer.y, accuracy: 1e-6)
        }
    }

    func testAClickReachesTheVisibleFace() throws {
        let screen = try open()
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        func click(_ x: Double) -> [String] {
            events = []
            screen.down(CGPoint(x: x, y: 100), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: x, y: 100), button: 0, clicks: 1, modifiers: 0)
            return events
        }
        _ = drawn(screen)
        XCTAssertEqual(click(100), ["one"])
        screen.show(["p": .double(0.25)])
        _ = drawn(screen, at: 1)
        XCTAssertEqual(click(60), ["two"])
        XCTAssertEqual(click(120), ["one"])
        screen.show(["p": .double(1)])
        _ = drawn(screen, at: 2)
        XCTAssertEqual(click(100), ["two"])
    }

    func testFacesFromALoopTurnAndLieFlatWithoutACube() throws {
        let screen = try open("for name in [\"one\", \"two\"] key name { Media(name).frame(width: 100, height: 40) }")
        XCTAssertEqual(Array(drawn(screen).keys), ["one"])
        screen.show(["on": .bool(false)])
        let sides = drawn(screen, at: 1)
        XCTAssertEqual(Set(sides.keys), ["one", "two"])
        for name in ["one", "two"] { try assertFlat(sides[name]) }
    }
}
