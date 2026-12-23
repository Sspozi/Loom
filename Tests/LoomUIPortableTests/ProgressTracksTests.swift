import XCTest
import LoomCore
@testable import LoomUI

final class ProgressTracksTests: XCTestCase {
    private func spin(_ begin: Double = 0) throws -> RadialSpin {
        var model = RadialProgressModel()
        model.set(RadialState(glyph: RadialGlyph("fetching", icon: ""), progress: 0.5, force: false), animated: false, at: begin, reduceMotion: false)
        return try XCTUnwrap(RadialSpin(model.frames(from: begin)))
    }

    func testTheRingTurnsOnceUntilItStops() throws {
        var state = RadialSpinState()
        let spin = try spin()
        XCTAssertEqual(state.change(to: nil, isTurning: false), .keep)
        XCTAssertEqual(state.change(to: spin, isTurning: false), .turn(spin))
        XCTAssertEqual(state.change(to: spin, isTurning: true), .keep)
        XCTAssertEqual(state.shown, spin)
        XCTAssertEqual(state.change(to: nil, isTurning: true), .stop)
        XCTAssertNil(state.shown)
        XCTAssertEqual(state.change(to: nil, isTurning: true), .keep)
    }

    func testTheRingTurnsAgainWhenItsLayerLostTheAnimation() throws {
        var state = RadialSpinState()
        let spin = try spin()
        _ = state.change(to: spin, isTurning: false)
        XCTAssertEqual(state.change(to: spin, isTurning: false), .turn(spin))
    }

    func testTheEndlessArcGrowsAndThenShrinksFromItsStart() {
        let grow = InfiniteProgressTrack.grow, shrink = InfiniteProgressTrack.shrink
        XCTAssertEqual(grow.property, .strokeEnd)
        XCTAssertEqual(shrink.property, .strokeStart)
        XCTAssertEqual(grow.begin, 0)
        XCTAssertEqual(shrink.begin, 1.25)
        XCTAssertEqual(InfiniteProgressTrack.cycle, 2.5)
        XCTAssertEqual(grow.rest, .after)
        XCTAssertEqual(shrink.rest, .before)
        XCTAssertEqual([grow.from, grow.to, shrink.from, shrink.to], [0, 1, 0, 1])
    }

    func testOneTurnIsAFullCircle() {
        let turn = InfiniteProgressTrack.turn
        XCTAssertEqual(turn.to - turn.from, 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(turn.property.rawValue, "transform.rotation.z")
        XCTAssertEqual(turn.duration, 1.5)
        XCTAssertEqual(turn.rest, .none)
    }
}
