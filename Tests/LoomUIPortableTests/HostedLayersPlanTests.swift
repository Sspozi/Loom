import XCTest
@testable import LoomUI

final class HostedLayersPlanTests: XCTestCase {
    func testEmptySamplingIsNotApplied() {
        XCTAssertTrue(LoomHostedLayersPlan.shouldApplySampling("linear"))
        XCTAssertFalse(LoomHostedLayersPlan.shouldApplySampling(""))
        XCTAssertFalse(LoomHostedLayersPlan.shouldApplySampling(nil))
    }

    func testAPlayerStaysWhileOnlyTheFlagsOfItsSourceChange() {
        func change(_ old: String?, _ new: String, isPlayback: Bool = true) -> LoomHostedLayersPlan.SourceChange {
            LoomHostedLayersPlan.sourceChange(from: old, to: new, isPlayback: isPlayback)
        }
        XCTAssertEqual(change("lottie:duck:loop", "lottie:duck:loop"), .none)
        XCTAssertEqual(change("lottie:duck:loop", "lottie:duck:loop", isPlayback: false), .none)
        XCTAssertEqual(change("lottie:duck:loop", "lottie:duck:paused"), .keepsPlayer)
        XCTAssertEqual(change("lottie:data:7:loop", "lottie:data:7:once"), .keepsPlayer)
        XCTAssertEqual(change("lottie:duck:loop", "lottie:duck:paused", isPlayback: false), .replaces)
        XCTAssertEqual(change("lottie:duck", "lottie:cat"), .replaces)
        XCTAssertEqual(change("lottie:duck", "video:duck"), .replaces)
        XCTAssertEqual(change("lottie:duck", "lottie:data:duck"), .replaces)
        XCTAssertEqual(change(nil, "lottie:duck"), .replaces)
        XCTAssertEqual(change("duck", "duck2"), .replaces)
    }
}
