import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class SpritePlaybackTests: XCTestCase {
    func testFieldsRecognizeKindsAndClampStrength() {
        let kinds: [LoomSpriteFieldPlan.Kind] = [.vortex, .noise, .turbulence, .radialGravity, .drag, .gravity]
        for kind in kinds {
            let plan = LoomSpriteFieldPlan(.record(["field": .string(kind.rawValue)]))
            XCTAssertEqual(plan?.kind, kind)
            XCTAssertEqual(plan?.strength, 1)
        }
        XCTAssertNil(LoomSpriteFieldPlan(.record(["field": .string("unknown")])))
        XCTAssertNil(LoomSpriteFieldPlan(.null))
        XCTAssertEqual(LoomSpriteFieldPlan(.record(["field": .string("drag"), "strength": .int(-101)]))?.strength, -100)
        XCTAssertEqual(LoomSpriteFieldPlan(.record(["field": .string("noise"), "strength": .int(101)]))?.strength, 100)
    }

    func testPlaybackResetsOnlyFiniteBurstsOnResume() {
        let paused: Value = .record(["playing": .bool(false)])
        let burst: Value = .record(["count": .double(0.5)])
        var playback = LoomSpritePlayback()
        playback.birthRate = 150

        XCTAssertNil(playback.update(burst, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(paused, particleCount: 30_000, archived: false), .init(reset: false, birthRate: 0))
        XCTAssertNil(playback.update(paused, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(burst, particleCount: 30_000, archived: false), .init(reset: true, birthRate: 150))

        XCTAssertNotNil(playback.update(paused, particleCount: 30_000, archived: false))
        XCTAssertEqual(playback.update(.null, particleCount: 30_000, archived: false), .init(reset: false, birthRate: 150))
        XCTAssertNotNil(playback.update(paused, particleCount: 30_000, archived: true))
        XCTAssertEqual(playback.update(.null, particleCount: 30_000, archived: true), .init(reset: true, birthRate: 150))
        XCTAssertNotNil(playback.update(paused, particleCount: 0, archived: true))
        XCTAssertEqual(playback.update(.null, particleCount: 0, archived: true), .init(reset: false, birthRate: 150))
    }
}
