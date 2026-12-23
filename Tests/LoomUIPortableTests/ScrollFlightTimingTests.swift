import XCTest
@testable import LoomUI

final class ScrollFlightTimingTests: XCTestCase {
    func testPinFlightSamplesElapsedTimeAndPreservesOvershoot() {
        let path = LoomScrollFlightTiming.pinTrack(from: 40, begin: 2, end: 2.03125) { elapsed in
            elapsed * 40
        }
        XCTAssertEqual(path.times, [2, 2.0078125, 2.015625, 2.0234375, 2.03125])
        XCTAssertEqual(path.offsets, [-40, -27.5, -15, -2.5, 10])
    }

    func testShortPinFlightIncludesBothEndpoints() {
        let path = LoomScrollFlightTiming.pinTrack(from: -12, begin: 3, end: 3.00390625) { $0 * 256 }
        XCTAssertEqual(path.times, [3, 3.00390625])
        XCTAssertEqual(path.offsets, [12, 0])
        let stopped = LoomScrollFlightTiming.pinTrack(from: 5, begin: 0, end: 0) { _ in 0 }
        XCTAssertEqual(stopped.times, [0, 0])
        XCTAssertEqual(stopped.offsets, [-5, -5])
    }

    func testCriticalSpringClampsMinimumDuration() {
        let clamped = LoomScrollFlightTiming.criticalSpring(duration: 0.01)
        let floor = LoomScrollFlightTiming.criticalSpring(duration: 0.05)
        XCTAssertEqual(clamped, floor)
        let w = LoomLayerScrolling.scrollSettle / 0.05
        XCTAssertEqual(floor.mass, 1)
        XCTAssertEqual(floor.initialVelocity, 0)
        XCTAssertEqual(floor.stiffness, CGFloat(w * w), accuracy: 1e-4)
        XCTAssertEqual(floor.damping, CGFloat(2 * w), accuracy: 1e-4)

        let normal = LoomScrollFlightTiming.criticalSpring(duration: 0.4)
        let wn = LoomLayerScrolling.scrollSettle / 0.4
        XCTAssertEqual(normal.stiffness, CGFloat(wn * wn), accuracy: 1e-4)
        XCTAssertEqual(normal.damping, CGFloat(2 * wn), accuracy: 1e-4)
    }

    func testGlideKeyframesNormalizeTimesAndOffsets() throws {
        let empty = LoomGlideTrack(times: [], offsets: [], position: 0)
        XCTAssertNil(LoomScrollFlightTiming.glideKeyframes(empty))

        let track = LoomGlideTrack(times: [10, 10.5, 11], offsets: [0, 25, 50], position: -100)
        let kf = try XCTUnwrap(LoomScrollFlightTiming.glideKeyframes(track, hold: 0.5))
        XCTAssertEqual(kf.span, 1.5, accuracy: 1e-9)
        XCTAssertEqual(kf.offsets, [100, 75, 50])
        XCTAssertEqual(kf.keyTimes.count, 4)
        XCTAssertEqual(kf.keyTimes[0], 0, accuracy: 1e-9)
        XCTAssertEqual(kf.keyTimes[1], 0.5 / 1.5, accuracy: 1e-9)
        XCTAssertEqual(kf.keyTimes[2], 1.0 / 1.5, accuracy: 1e-9)
        XCTAssertEqual(kf.keyTimes[3], 1, accuracy: 1e-9)
    }

    func testTrackingBlendPruneAndRevealDisplacement() {
        let blend = LoomTrackingBlend(from: 20, begin: 10, duration: 1)
        XCTAssertEqual(LoomScrollFlightTiming.trackingBlendFrom(moved: 5, existing: nil, at: 10.5), 5)
        XCTAssertEqual(LoomScrollFlightTiming.trackingBlendFrom(moved: 5, existing: blend, at: 10.5), 15, accuracy: 1e-6)
        XCTAssertEqual(LoomScrollFlightTiming.trackingBlendFrom(moved: 5, existing: blend, at: 12), 5, accuracy: 1e-6)

        XCTAssertFalse(LoomScrollFlightTiming.shouldPruneCounterKeys(count: 32))
        XCTAssertTrue(LoomScrollFlightTiming.shouldPruneCounterKeys(count: 33))
        XCTAssertEqual(LoomScrollFlightTiming.glidePinHoldDuration, 3600)

        XCTAssertEqual(LoomScrollFlightTiming.revealDisplacement(from: 10.2, target: 4.6, scale: 2), 10.0 - (-4.5))
        XCTAssertEqual(LoomScrollFlightTiming.revealDisplacement(from: 10.6, target: 4.6, scale: 0), 11.0 - (-5.0))
    }
}
