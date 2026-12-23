import XCTest
@testable import LoomCore

final class MovingMaskTests: XCTestCase {
    private func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }

    func testPendingAndThinkingReadTheirOptions() {
        XCTAssertEqual(LoomPendingSweep("pending", width: 200), LoomPendingSweep(band: 80, alpha: 0.3, period: 1, curve: .easeOut))
        XCTAssertEqual(LoomPendingSweep("thinking", width: 200), LoomPendingSweep(band: 200, alpha: 0.6, period: 1, curve: .easeInOut))
        XCTAssertEqual(LoomPendingSweep("thinking", width: 20)?.band, 80)
        XCTAssertEqual(LoomPendingSweep(record(["value": "pending", "period": .int(2), "alpha": .double(1.5), "band": .int(-4)]), width: 50), LoomPendingSweep(band: 80, alpha: 1.5, period: 2))
        XCTAssertEqual(LoomPendingSweep(alpha: 1.5, period: 0).middle, 1)
        XCTAssertEqual(LoomPendingSweep(alpha: 1.5, period: 0).duration, 0.05)
        for other in ["shimmer", "circle", .null, record(["image": "star"])] as [Value] { XCTAssertNil(LoomPendingSweep(other, width: 50)) }
    }

    func testAShimmerIsFullInTheMiddleOfItsBand() throws {
        let start = try XCTUnwrap(LoomMovingMask("shimmer", width: 100, at: 0)), half = try XCTUnwrap(LoomMovingMask("shimmer", width: 100, at: 0.8))
        XCTAssertEqual(start.center, -30, accuracy: 1e-6)
        XCTAssertEqual(start.alpha(at: 0), 0.35, accuracy: 1e-6)
        XCTAssertEqual(half.center, 50, accuracy: 1e-6)
        for (x, alpha) in [(50, 1), (65, 0.675), (35, 0.675), (80, 0.35), (20, 0.35), (90, 0.35)] as [(CGFloat, CGFloat)] { XCTAssertEqual(half.alpha(at: x), alpha, accuracy: 1e-6) }
        XCTAssertEqual(try XCTUnwrap(LoomMovingMask("shimmer", width: 100, at: 2.4)).center, 50, accuracy: 1e-6)
    }

    func testAShimmerIsAsWideAsTheGradientOnTheMac() throws {
        for (time, stops) in [(0, SpoilerDustPlan.shimmerFromLocations), (LoomTextShimmer.duration.nextDown, SpoilerDustPlan.shimmerToLocations)] {
            let mask = try XCTUnwrap(LoomMovingMask("shimmer", width: 200, at: time))
            for (edge, stop) in zip([mask.center - mask.reach, mask.center, mask.center + mask.reach], stops) { XCTAssertEqual(Double(edge), 200 * stop, accuracy: 1e-6) }
        }
    }

    func testAPendingDipCrossesFromEdgeToEdge() throws {
        let start = try XCTUnwrap(LoomMovingMask("pending", width: 100, at: 3))
        XCTAssertEqual([start.center, start.reach, start.middle, start.rest], [-40, 40, 0.3, 1])
        let half = try XCTUnwrap(LoomMovingMask("thinking", width: 100, at: 0.5))
        XCTAssertEqual(half.center, 50, accuracy: 1e-6)
        XCTAssertEqual(half.alpha(at: 50), 0.6, accuracy: 1e-6)
        XCTAssertEqual(half.alpha(at: 0), 1, accuracy: 1e-6)
        XCTAssertNil(LoomMovingMask("circle", width: 100, at: 0))
    }
}
