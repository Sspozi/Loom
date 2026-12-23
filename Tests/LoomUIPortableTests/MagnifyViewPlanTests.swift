import XCTest
import LoomGeometry

final class MagnifyViewPlanTests: XCTestCase {
    func testGeometryAndZoomMath() {
        XCTAssertEqual(LoomMagnifyViewPlan.floorPixels(10.75, scale: 2), 10.5)
        XCTAssertEqual(LoomMagnifyViewPlan.contentFrame(frame: CGRect(x: 20, y: 40, width: 200, height: 100), magnify: 2), CGRect(x: 10, y: 20, width: 100, height: 50))
        XCTAssertTrue(LoomMagnifyViewPlan.shouldRefocus(previous: CGSize(width: 10, height: 10), next: CGSize(width: 12, height: 10)))
        XCTAssertFalse(LoomMagnifyViewPlan.shouldRefocus(previous: CGSize(width: 10, height: 10), next: CGSize(width: 11, height: 10)))
        XCTAssertEqual(LoomMagnifyViewPlan.magnifiedSize(contentSize: CGSize(width: 50.3, height: 25.4), magnify: 2, scale: 2), CGSize(width: 100.5, height: 50.5))
        XCTAssertEqual(LoomMagnifyViewPlan.focusedRect(container: CGSize(width: 200, height: 100), content: CGSize(width: 100, height: 40)), CGRect(x: 50, y: 30, width: 100, height: 40))
        XCTAssertEqual(LoomMagnifyViewPlan.smartMagnifyDelta(container: CGSize(width: 400, height: 200), magnified: CGSize(width: 100, height: 100), currentMagnify: 1), 2)
        XCTAssertEqual(LoomMagnifyViewPlan.smartMagnifyDelta(container: CGSize(width: 400, height: 200), magnified: CGSize(width: 100, height: 100), currentMagnify: 2.5), -1.5)
        XCTAssertEqual(LoomMagnifyViewPlan.clampedMagnify(current: 1, delta: -2, minMagnify: 1, maxMagnify: 8), 1)
        XCTAssertEqual(LoomMagnifyViewPlan.clampedMagnify(current: 7, delta: 5, minMagnify: 1, maxMagnify: 8), 8)
        XCTAssertEqual(
            LoomMagnifyViewPlan.clampedOrigin(CGPoint(x: 10, y: -300), container: CGSize(width: 100, height: 100), content: CGSize(width: 200, height: 200), scale: 1),
            CGPoint(x: 0, y: -100)
        )
        XCTAssertEqual(
            LoomMagnifyViewPlan.zoomedOrigin(location: CGPoint(x: 500, y: 500), past: CGRect(x: 0, y: 0, width: 100, height: 100), container: CGSize(width: 200, height: 200), nextSize: CGSize(width: 100, height: 100), scale: 1),
            CGPoint(x: 50, y: 50)
        )
        XCTAssertEqual(LoomMagnifyViewPlan.snappedWheelMagnify(current: 1.05, deltaY: -10, inverted: false, precise: true), 1)
    }
}
