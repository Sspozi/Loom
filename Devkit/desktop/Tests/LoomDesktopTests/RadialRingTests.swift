@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class RadialRingTests: XCTestCase {
    private let size = CGSize(width: 60, height: 60)

    private func open(_ kind: String = "remote", progress: String = "0.2", _ arguments: String = "", state: [String: Value] = [:]) throws -> (screen: Screen, ring: RadialRing) {
        let source = """
        state kind = "\(kind)"
        state progress = \(progress)
        on show(value, amount) { kind = value; progress = amount }
        VStack { RadialProgress(kind, progress: progress\(arguments)).opacity(env.reduceMotion ? 1 : 0.9) }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: state)
        screen.frame(size, scale: 1, time: 0)
        return (screen, RadialRing.of(try XCTUnwrap(screen.runtime.root.firstRing)))
    }

    private func show(_ screen: Screen, _ kind: String, _ progress: Value, at time: Double) {
        _ = screen.runtime.handle("show", [.string(kind), progress])
        screen.frame(size, scale: 1, time: time)
    }

    func testTheArrowFlowsIntoTheRing() throws {
        let (screen, ring) = try open()
        XCTAssertNil(screen.painter.wake)
        show(screen, "fetching", .double(0.5), at: 1)
        XCTAssertNotNil(screen.painter.wake)
        let flowing = ring.model.frame(at: 1.2)
        XCTAssertEqual(try XCTUnwrap(flowing.flow), 0.5, accuracy: 0.4)
        XCTAssertEqual(flowing.ring.alpha, 0)
        let done = ring.model.frame(at: 3)
        XCTAssertNil(done.flow)
        XCTAssertEqual(done.ring, RadialRingKey(alpha: 1, progress: 0.5))
    }

    func testAGlyphFadesIntoTheNextOneAndRests() throws {
        let (screen, ring) = try open("play")
        show(screen, "success", .double(0), at: 1)
        let middle = ring.model.frame(at: 1.1)
        XCTAssertEqual(middle.old, .glyph(.play))
        XCTAssertEqual(middle.alpha + middle.oldAlpha, 1, accuracy: 0.001)
        screen.frame(size, scale: 1, time: 1.1)
        XCTAssertNotNil(screen.painter.wake)
        screen.frame(size, scale: 1, time: 2)
        XCTAssertNil(screen.painter.wake)
        XCTAssertNil(ring.model.frame(at: 2).old)
    }

    func testAProgressChangeGlidesAndTheRingKeepsTurning() throws {
        let (screen, ring) = try open("fetching")
        show(screen, "fetching", .double(0.8), at: 1)
        let middle = ring.model.frame(at: 1.1).ring.progress
        XCTAssertGreaterThan(middle, 0.2)
        XCTAssertLessThan(middle, 0.8)
        screen.frame(size, scale: 1, time: 5.25)
        XCTAssertNotNil(screen.painter.wake)
        XCTAssertNotEqual(ring.angle(at: 5.25), ring.angle(at: 5.5))
    }

    func testAStillRingRestsAfterItsChange() throws {
        let (screen, _) = try open("fetching", progress: "0.2", ", twist: false")
        show(screen, "fetching", .double(0.8), at: 1)
        XCTAssertNotNil(screen.painter.wake)
        for step in 1...20 { screen.frame(size, scale: 1, time: 1 + Double(step) / 40) }
        XCTAssertNil(screen.painter.wake)
    }

    func testWithoutAnimationTheStateChangesAtOnce() throws {
        let (screen, ring) = try open("play", progress: "0.2", ", animated: false, twist: false")
        show(screen, "success", .double(0), at: 1)
        XCTAssertNil(screen.painter.wake)
        XCTAssertNil(ring.model.frame(at: 1).old)
    }

    func testReducedMotionFadesWithoutScaling() throws {
        let (screen, ring) = try open("play", state: ["env.reduceMotion": .bool(true)])
        show(screen, "success", .double(0), at: 1)
        let middle = ring.model.frame(at: 1.1)
        XCTAssertEqual(middle.old, .glyph(.play))
        XCTAssertEqual(middle.scale, 1)
        XCTAssertEqual(middle.oldScale, 1)
    }

    private func fade(finishes: Bool) throws -> CGFloat {
        func amount(_ value: Double) -> Value { .record(["value": .double(value), "finishFadeOnUpdate": .bool(finishes)]) }
        let (screen, ring) = try open("play")
        show(screen, "impossible", amount(0.2), at: 1)
        show(screen, "impossible", amount(0.4), at: 1.05)
        return ring.model.frame(at: 1.05).ring.alpha
    }

    func testAProgressUpdateCanFinishTheRingsFade() throws {
        XCTAssertEqual(try fade(finishes: true), 1)
        XCTAssertLessThan(try fade(finishes: false), 1)
    }

    func testANewUpdateIDAppliesTheSameStateAgain() throws {
        func amount(_ id: Int) -> Value { .record(["value": .double(0.4), "finishFadeOnUpdate": .bool(true), "updateID": .int(id)]) }
        let (screen, ring) = try open("play")
        show(screen, "impossible", amount(1), at: 1)
        show(screen, "impossible", amount(1), at: 1.05)
        XCTAssertLessThan(ring.model.frame(at: 1.05).ring.alpha, 1)
        show(screen, "impossible", amount(2), at: 1.06)
        XCTAssertEqual(ring.model.frame(at: 1.06).ring.alpha, 1)
    }
}

private extension Element {
    var firstRing: Element? {
        if kind == .radialProgress { return self }
        for child in children { if let found = child.firstRing { return found } }
        return nil
    }
}
