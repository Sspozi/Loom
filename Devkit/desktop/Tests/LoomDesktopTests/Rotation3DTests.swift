@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class Rotation3DTests: XCTestCase {
    private let size = CGSize(width: 200, height: 200)

    private func open(_ source: String, _ state: [String: Value] = [:]) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state)
        screen.clock.uptime = { 0 }
        return screen
    }

    private func drawn(_ screen: Screen, at time: Double = 0) -> [String: Affine] {
        var log: [String: Affine] = [:]
        screen.draw { name, canvas, _ in
            log[name] = canvas.place
            return true
        }
        screen.frame(size, scale: 1, time: time)
        return log
    }

    private func picture(_ modifiers: String, state: String = "") -> String {
        "\(state)\nZStack { ZStack { Media(\"face\").frame(width: 100, height: 40) }.frame(width: 100, height: 40)\(modifiers) }.frame(width: 200, height: 200)"
    }

    private func assertEqual(_ a: Affine?, _ b: Affine, accuracy: Double = 1e-9, _ message: String = "", line: UInt = #line) {
        guard let a else { return XCTFail("nothing drawn \(message)", line: line) }
        for (x, y) in [(a.a, b.a), (a.b, b.b), (a.c, b.c), (a.d, b.d), (a.tx, b.tx), (a.ty, b.ty)] { XCTAssertEqual(x, y, accuracy: accuracy, message, line: line) }
    }

    func testAViewNarrowsAroundItsCenter() throws {
        assertEqual(try drawn(open(picture(".rotation3D(60)")))["face"], Affine(a: 0.5, tx: 75, ty: 80))
        assertEqual(try drawn(open(picture(".rotation3D(-60, axis: \"y\", perspective: 0)")))["face"], Affine(a: 0.5, tx: 75, ty: 80))
        assertEqual(try drawn(open(picture(".rotation3D(60, axis: \"x\")")))["face"], Affine(d: 0.5, tx: 50, ty: 90))
        assertEqual(try drawn(open(picture(".rotation3D(180)")))["face"], Affine(a: -1, tx: 150, ty: 80))
        assertEqual(try drawn(open(picture(".rotation3D(30, axis: \"z\")")))["face"], try XCTUnwrap(drawn(open(picture(".rotation(30)")))["face"]))
    }

    func testTheTurnComesBeforeTheOtherTransforms() throws {
        assertEqual(try drawn(open(picture(".rotation3D(60).rotation(90).scale(2).offset(x: 10, y: 20)")))["face"], Affine(a: 0, b: 1, c: -2, d: 0, tx: 150, ty: 70))
    }

    func testPerspectiveMovesTheFarEdgeCloserToTheAnchor() throws {
        let near = try XCTUnwrap(drawn(open(picture(".anchor(\"leading\").rotation3D(60, perspective: 100)")))["face"])
        let far = try XCTUnwrap(drawn(open(picture(".anchor(\"leading\").rotation3D(60, perspective: 0)")))["face"])
        assertEqual(far, Affine(a: 0.5, tx: 50, ty: 80))
        XCTAssertNotEqual(near.a, far.a, accuracy: 0.01)
        let turned = try XCTUnwrap(LoomRotation3D(.record(["value": .double(60), "perspective": .double(100)]))).transform
        let center = near.apply(50, 20), w = 1 + 50 * Double(turned.m14)
        XCTAssertEqual(center.x, 50 + 25 / w, accuracy: 1e-9)
        XCTAssertEqual(center.y, 100, accuracy: 1e-9)
    }

    func testAOneSidedViewIsHiddenWhenItIsTurnedAway() throws {
        for (angle, shown) in [(0, true), (80, true), (100, false), (180, false), (260, false), (280, true), (-100, false)] {
            for axis in ["x", "y"] {
                XCTAssertEqual(try drawn(open(picture(".rotation3D(\(angle), axis: \"\(axis)\").backface(false)")))["face"] != nil, shown, "\(axis) \(angle)")
                XCTAssertNotNil(try drawn(open(picture(".rotation3D(\(angle), axis: \"\(axis)\").backface(true)")))["face"])
            }
        }
        XCTAssertNotNil(try drawn(open(picture(".rotation3D(180, axis: \"z\").backface(false)")))["face"])
        XCTAssertNotNil(try drawn(open(picture(".scaleX(-1).rotation3D(20).backface(false)")))["face"])
    }

    func testALineOfTextStaysInTheMiddleOfATurnedView() {
        func line(_ t: Affine) -> [Double] {
            let p = t.line(20, 30, width: 60, rise: 4)
            return [p.x, p.y, p.scale]
        }
        XCTAssertEqual(line(Affine(tx: 5, ty: 7)), [25, 37, 1])
        XCTAssertEqual(line(Affine(a: 2, d: 2, tx: 5, ty: 7)), [45, 67, 2])
        XCTAssertEqual(line(Affine(a: 0, b: 1, c: -1, d: 0)), [-30, 20, 1])
        XCTAssertEqual(line(Affine(a: 0.5, tx: 25)), [35, 28, 0.5])
        XCTAssertEqual(line(Affine(a: -1, tx: 100)), [20, 30, 1])
        XCTAssertEqual(line(Affine(a: -0.5, tx: 100)), [60, 28, 0.5])
        XCTAssertEqual(line(Affine(d: 0.5, ty: 10)), [35, 25, 0.5])
        XCTAssertEqual(line(Affine(a: 0, tx: 50))[2], 0)
    }

    func testAFlippedCardShowsAndClicksOneSide() throws {
        let screen = try open("""
        state angle = 0
        ZStack {
            Media("front").frame(width: 100, height: 40).rotation3D(angle).backface(false).onTap { emit("front") }
            Media("back").frame(width: 100, height: 40).rotation3D(angle + 180).backface(false).onTap { emit("back") }
        }.frame(width: 200, height: 200)
        """)
        var events: [String] = []
        screen.emitted = { name, _ in events.append(name); return true }
        for (angle, side) in [(0.0, "front"), (180, "back"), (300, "front")] {
            screen.show(["angle": .double(angle)])
            XCTAssertEqual(Array(drawn(screen, at: angle).keys), [side])
            screen.down(CGPoint(x: 100, y: 100), button: 0, clicks: 1, modifiers: 0)
            screen.up(CGPoint(x: 100, y: 100), button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(events, [side])
            events = []
        }
        XCTAssertNil(screen.hit(CGPoint(x: 55, y: 100)) { $0.style.onTap != nil })
        XCTAssertNotNil(screen.hit(CGPoint(x: 80, y: 100)) { $0.style.onTap != nil })
    }

    func testAnAnimatedTurnPassesThroughTheAnglesBetween() throws {
        let screen = try open(picture(".rotation3D(on ? 180 : 0).backface(false).animation(1, curve: \"linear\")", state: "state on = false"))
        assertEqual(drawn(screen)["face"], Affine(tx: 50, ty: 80))
        screen.show(["on": .bool(true)])
        _ = drawn(screen, at: 1)
        assertEqual(drawn(screen, at: 1 + 1.0 / 3)["face"], Affine(a: 0.5, tx: 75, ty: 80))
        XCTAssertNil(drawn(screen, at: 1 + 2.0 / 3)["face"])
        XCTAssertNil(drawn(screen, at: 3)["face"])
        screen.show(["on": .bool(false)])
        _ = drawn(screen, at: 4)
        assertEqual(drawn(screen, at: 4 + 2.0 / 3)["face"], Affine(a: 0.5, tx: 75, ty: 80))
    }

    func testAOneSidedViewStaysHiddenWhileItsTurnIsRemoved() throws {
        let screen = try open(picture(".rotation3D(on ? 180 : null).backface(false).animation(1, curve: \"linear\")", state: "state on = true"))
        XCTAssertNil(drawn(screen)["face"])
        screen.show(["on": .bool(false)])
        _ = drawn(screen, at: 1)
        XCTAssertNil(drawn(screen, at: 1 + 1.0 / 3)["face"])
        assertEqual(drawn(screen, at: 1 + 2.0 / 3)["face"], Affine(a: 0.5, tx: 75, ty: 80))
        assertEqual(drawn(screen, at: 3)["face"], Affine(tx: 50, ty: 80))
    }

    func testATurnTakesTheShortWayAndKeepsItsPerspective() throws {
        func turn(_ x: Double, _ y: Double, perspective: Double = 500) throws -> LoomRotation3D {
            var out = try XCTUnwrap(LoomRotation3D(.record(["value": .double(1), "perspective": .double(perspective)])))
            out.degrees = SIMD3(x, y, 0)
            return out
        }
        XCTAssertEqual(try turn(0, 350).blended(turn(0, 10), 0.5).degrees.y, 0, accuracy: 1e-9)
        XCTAssertEqual(try turn(0, 40).blended(turn(20, 0), 0.5).degrees, SIMD3(10, 20, 0))
        XCTAssertEqual(try LoomRotation3D().blended(turn(0, 40), 0.25), try turn(0, 10))
        XCTAssertEqual(try turn(0, 40).blended(LoomRotation3D(), 0.25), try turn(0, 30))
        XCTAssertEqual(try turn(0, 40, perspective: 100).blended(turn(0, 40, perspective: 200), 0.5).depth, -0.0075, accuracy: 1e-12)
    }
}
