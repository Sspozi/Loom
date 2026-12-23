import XCTest
import LoomCore

final class FireTimerRingLayoutTests: XCTestCase {
    func testDiscAndStroke() {
        for inset in [CGFloat.nan, .infinity, -1] {
            XCTAssertEqual(FireTimerRingLayout.normalizeDisc(inset), 0)
        }
        XCTAssertEqual(FireTimerRingLayout.normalizeDisc(5000), 4096)
        XCTAssertEqual(FireTimerRingLayout.normalizeDisc(12), 12)
        XCTAssertEqual(FireTimerRingLayout.normalizeLineWidth(nil), 2)
        XCTAssertEqual(FireTimerRingLayout.normalizeLineWidth(100), 64)
        XCTAssertEqual(FireTimerRingLayout.normalizeLineWidth(3), 3)
        XCTAssertEqual(FireTimerRingLayout.discFrame(in: CGSize(width: 51, height: 41), disc: 12),
            CGRect(x: 20, y: 15, width: 12, height: 12))
    }

    func testRingUsesExactStrokeAfterConfiguration() throws {
        let size = CGSize(width: 101, height: 120)
        XCTAssertNil(FireTimerRingBox(size: size, lineWidth: 2, stateTimed: false))
        for width in [CGFloat.nan, .infinity, -1, 0, 100, 101] {
            XCTAssertNil(FireTimerRingBox(size: size, lineWidth: width, stateTimed: true))
        }
        let ring = try XCTUnwrap(FireTimerRingBox(size: size, lineWidth: 70, stateTimed: true))
        XCTAssertEqual(ring.geometry, FireTimerGeometry.make(size, lineWidth: 70))
        XCTAssertEqual(ring.box, CGRect(x: 1, y: 10, width: 100, height: 100))
    }
}
