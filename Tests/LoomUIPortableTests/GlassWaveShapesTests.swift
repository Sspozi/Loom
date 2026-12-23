import LoomCore
@testable import LoomUI
import XCTest

final class GlassWaveShapesTests: XCTestCase {
    private func spec(_ change: (inout LoomGlassWaveSpec) -> Void = { _ in }) -> LoomGlassWaveSpec {
        var spec = LoomGlassWaveSpec()
        spec.seed = 7
        change(&spec)
        return spec
    }

    private func shapes(_ spec: LoomGlassWaveSpec) -> LoomGlassWaveShapes {
        var shapes = LoomGlassWaveShapes()
        XCTAssertTrue(shapes.configure(spec, after: LoomGlassWaveSpec()))
        return shapes
    }

    func testOnlyAnotherSeedOrNumberOfCrestsRestartsTheWave() {
        let first = spec()
        var wave = shapes(first)
        wave.advance(by: 0.4)
        let moved = wave.parameters(width: 200, spec: first)
        XCTAssertFalse(wave.configure(spec { $0.amplitude = 9; $0.travel = 3; $0.flat = true; $0.animated = false }, after: first))
        XCTAssertEqual(wave.parameters(width: 200, spec: first), moved)
        XCTAssertTrue(wave.configure(spec { $0.crests = 2 }, after: first))
        XCTAssertTrue(wave.configure(first, after: spec { $0.seed = 8 }))
        XCTAssertEqual(wave.parameters(width: 200, spec: first), LoomGlassWaveModel(crests: 3, seed: 7).parameters(width: 200, spec: first))
    }

    func testDiscLastsAsLongAsTheSpecHasOne() throws {
        let bar = spec(), round = spec { $0.disc = 60 }
        var wave = shapes(bar)
        XCTAssertNil(wave.disc)
        XCTAssertFalse(wave.configure(round, after: bar))
        XCTAssertEqual(try XCTUnwrap(wave.disc).active, true)
        wave.advance(by: 0.4)
        let presence = try XCTUnwrap(wave.disc).presence
        XCTAssertFalse(wave.configure(spec { $0.disc = 80; $0.animated = false }, after: round))
        XCTAssertEqual(wave.disc?.presence, presence)
        XCTAssertEqual(wave.disc?.active, false)
        XCTAssertTrue(wave.configure(spec { $0.disc = 80; $0.seed = 8 }, after: round))
        XCTAssertNotEqual(wave.disc?.presence, presence)
        XCTAssertFalse(wave.configure(spec { $0.seed = 8 }, after: spec { $0.disc = 80; $0.seed = 8 }))
        XCTAssertNil(wave.disc)
    }

    func testLevelIsHeardOnceUntilTheWaveRestarts() {
        let first = spec()
        var wave = shapes(first)
        XCTAssertTrue(wave.hears(0))
        XCTAssertFalse(wave.hears(0))
        XCTAssertTrue(wave.hears(0.5))
        XCTAssertFalse(wave.configure(spec { $0.maxLevel = 3 }, after: first))
        XCTAssertFalse(wave.hears(0.5))
        XCTAssertTrue(wave.configure(spec { $0.seed = 8 }, after: first))
        XCTAssertTrue(wave.hears(0.5))
    }

    func testLevelIsAShareOfTheMaximum() {
        let round = spec { $0.disc = 60; $0.maxLevel = 2 }
        var wave = shapes(round)
        wave.setLevel(0.5, of: round)
        XCTAssertEqual([wave.model?.target, wave.disc?.target], [0.25, 0.25])
    }

    func testOnlyTheShownShapeMoves() {
        let bar = spec(), round = spec { $0.disc = 60 }
        var wave = shapes(round)
        let still = wave.model?.parameters(width: 200, spec: bar), resting = wave.parameters(width: 200, spec: round)
        wave.advance(by: 0.4)
        XCTAssertEqual(wave.model?.parameters(width: 200, spec: bar), still)
        XCTAssertNotEqual(wave.parameters(width: 200, spec: round), resting)
        XCTAssertEqual(wave.parameters(width: 200, spec: round), wave.disc?.parameters(disc: 60, flat: false))
        XCTAssertFalse(wave.configure(bar, after: round))
        wave.advance(by: 0.4)
        XCTAssertNotEqual(wave.parameters(width: 200, spec: bar), still)
        XCTAssertEqual(wave.parameters(width: 200, spec: bar), wave.model?.parameters(width: 200, spec: bar))
    }

    func testNothingIsDrawnBeforeTheFirstConfiguration() {
        XCTAssertNil(LoomGlassWaveShapes().parameters(width: 200, spec: LoomGlassWaveSpec()))
    }
}
