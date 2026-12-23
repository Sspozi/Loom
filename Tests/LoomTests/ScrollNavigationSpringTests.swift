import LoomCore
import XCTest

final class ScrollNavigationSpringTests: XCTestCase {
    func testAScrollSettlesWithinItsDuration() {
        let curve = LoomScrollNavigationPlan.spring(duration: LoomRevealMotion.duration)
        for (elapsed, progress) in [(0, 0), (0.05, 0.3797), (0.1, 0.7397), (0.2, 0.9679), (0.3, 0.9967), (0.35, 1)] {
            XCTAssertEqual(curve.progress(at: elapsed), progress, accuracy: 0.0001, "after \(elapsed) s")
        }
        for duration in [0.05, 0.35, 2] {
            XCTAssertEqual(LoomScrollNavigationPlan.spring(duration: duration).progress(at: duration * 0.9999), 0.999, accuracy: 0.0001)
        }
        XCTAssertEqual(LoomScrollNavigationPlan.spring(duration: 0.01).kind, LoomScrollNavigationPlan.spring(duration: 0.05).kind)
    }
}
