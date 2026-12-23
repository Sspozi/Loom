@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class OverlayEffectsTests: XCTestCase {
    private let size = CGSize(width: 300, height: 300)
    private let play = #"effects.play("effect:1", "status", ["then": "land"])"#
    private var drawn: [String: CGRect] = [:]

    private func open(_ action: String, known: Bool = true, state: [String: Value] = [:]) throws -> Screen {
        let document = try LoomCompiler.compile("""
        import effects
        state landed = 0
        state off = false
        on go() { \(action) }
        on land() { landed += 1 }
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).offset(x: 200, y: 40).hidden(off).id("status")
        }.frame(width: 300, height: 300)
        """)
        let screen = try Screen(document: document, title: "", size: size, state: state)
        screen.painter.art = { [unowned self] name, _, rect in
            if known { drawn[name] = rect }
            return known
        }
        screen.frame(size, scale: 1, time: 0)
        XCTAssertTrue(screen.runtime.handle("go", []))
        return screen
    }

    private func frame(_ screen: Screen, _ time: Double) -> CGRect? {
        drawn = [:]
        screen.frame(size, scale: 1, time: time)
        return drawn.values.first
    }

    private func landed(_ screen: Screen) -> Int? {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        return screen.runtime.value(of: "landed")?.asInt
    }

    func testAFlightFollowsItsPathAndRunsThenOnLanding() throws {
        let screen = try open(#"effects.fly("sticker:1", [20, 260, 20, 20], "status", ["then": "land", "size": 26, "duration": 0.9])"#)
        XCTAssertEqual(frame(screen, 1), CGRect(x: 17, y: 257, width: 26, height: 26))
        XCTAssertEqual(screen.painter.wake, 1.0 / 60)
        let path = LoomParabola.points(from: CGPoint(x: 30, y: 270), to: CGPoint(x: 220, y: 60), elevation: 50)
        let middle = try XCTUnwrap(frame(screen, 1.3))
        XCTAssertEqual(middle.midX, path[3].x, accuracy: 0.01)
        XCTAssertEqual(middle.midY, path[3].y, accuracy: 0.01)
        XCTAssertEqual(landed(screen), 0)
        XCTAssertNil(frame(screen, 1.91))
        XCTAssertEqual(landed(screen), 1)
        XCTAssertEqual(screen.overlayEffects.count, 0)
        _ = frame(screen, 3)
        XCTAssertEqual(landed(screen), 1)
    }

    func testAnEffectStaysAtItsAnchorForItsDuration() throws {
        let screen = try open(#"effects.play("effect:9", "status", ["size": 80, "anchor": "trailing", "inset": 14, "duration": 2, "then": "land"])"#)
        XCTAssertEqual(frame(screen, 1), CGRect(x: 186, y: 20, width: 80, height: 80))
        XCTAssertEqual(try XCTUnwrap(screen.painter.wake), 2, accuracy: 0.001)
        XCTAssertNotNil(frame(screen, 2.9))
        XCTAssertNil(frame(screen, 3.1))
        XCTAssertEqual(landed(screen), 1)
    }

    func testThenRunsAtOnceWhenNothingCanBeShown() throws {
        let fly = #"effects.fly("sticker:1", "status", "status", ["then": "land"])"#
        for (action, known, state) in [(play, false, [:]), (play, true, ["off": .bool(true)]), (play.replacingOccurrences(of: "\"status\"", with: "\"gone\""), true, [:])] as [(String, Bool, [String: Value])] {
            let screen = try open(action, known: known, state: state)
            XCTAssertNil(frame(screen, 1), action)
            XCTAssertEqual(landed(screen), 1, action)
            XCTAssertEqual(screen.overlayEffects.count, 0)
        }
        let reduces = LoomStandardLibrary.reduceMotionOverride
        defer { LoomStandardLibrary.reduceMotionOverride = reduces }
        LoomStandardLibrary.reduceMotionOverride = true
        let screen = try open(fly)
        XCTAssertNil(frame(screen, 1))
        XCTAssertEqual(landed(screen), 1)
    }

    func testMoreEffectsThanTheLimitFinishAtOnce() throws {
        let screen = try open("\(Array(repeating: play, count: 5).joined(separator: "; "))")
        screen.overlayEffects.start(limit: 3, rightToLeft: false, still: false) { _ in CGRect(x: 0, y: 0, width: 10, height: 10) }
        XCTAssertEqual(screen.overlayEffects.count, 3)
        XCTAssertEqual(screen.overlayEffects.takeFinished().count, 2)
    }

    func testAnAnimatedPictureEndsWithItsLastFrameAndALoadingOneWaits() throws {
        let screen = try open(#"effects.play("effect:9", "status", ["then": "land"])"#)
        var picture = OverlayEffects.Picture.loading
        screen.overlayEffects.start(limit: 8, rightToLeft: false, still: false) { _ in CGRect(x: 0, y: 0, width: 10, height: 10) }
        XCTAssertNil(screen.overlayEffects.draw(at: 1) { _, _, _ in picture })
        picture = .drawn(length: 0.5)
        XCTAssertEqual(screen.overlayEffects.draw(at: 9) { XCTAssertEqual($2, 0); return picture }, 1.0 / 60)
        XCTAssertNotNil(screen.overlayEffects.draw(at: 9.4) { _, _, _ in picture })
        XCTAssertNil(screen.overlayEffects.draw(at: 9.6) { _, _, _ in picture })
        XCTAssertEqual(screen.overlayEffects.takeFinished().count, 1)
    }
}
