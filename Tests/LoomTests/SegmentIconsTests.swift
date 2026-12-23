import LoomCore
import LoomGeometry
import XCTest

final class SegmentIconsTests: XCTestCase {
    private var strip = LoomSegmentIconStrip()
    private var ready = true

    private func poses(_ time: Double) -> (icons: [LoomSegmentIconStrip.Pose], moves: Bool) {
        strip.poses(at: time, isReady: { _ in ready }) { CGRect(x: 19 * CGFloat($0), y: 0, width: 18, height: 18) }
    }

    func testRepeatedIconNamesAreReusedOnce() {
        let (kept, unused) = LoomSegmentIcons.reuse(["a", "b", "a", "c"], for: ["a", "a", "a", "d"])
        XCTAssertEqual(kept, [0, 2, nil, nil])
        XCTAssertEqual(unused, [1, 3])
    }

    func testTheFirstIconsAppearAtOnce() {
        strip.update(["star", "new"], animated: false, at: 0)
        let shown = poses(0)
        XCTAssertEqual(shown.icons.map(\.opacity), [1, 1])
        XCTAssertFalse(shown.moves)
    }

    func testANewIconPopsInOnceItsPictureIsThere() {
        strip.update(["star"], animated: false, at: 0)
        _ = poses(0)
        ready = false
        strip.update(["new", "star"], animated: true, at: 1)
        XCTAssertEqual(poses(5).icons.map(\.opacity), [0, 1])
        XCTAssertFalse(poses(5).moves)
        ready = true
        _ = poses(6)
        let middle = poses(6.1)
        XCTAssertEqual(middle.icons[0].opacity, 0.5, accuracy: 0.0001)
        XCTAssertEqual(middle.icons[0].frame.midX, 9, accuracy: 0.0001)
        XCTAssertEqual(middle.icons[0].frame.width, 9.09, accuracy: 0.0001)
        XCTAssertEqual(middle.icons[1].name, "star")
        XCTAssertEqual(middle.icons[1].frame, CGRect(x: 19, y: 0, width: 18, height: 18))
        XCTAssertEqual(middle.icons[1].opacity, 1)
        XCTAssertTrue(middle.moves)
        XCTAssertFalse(poses(6.2).moves)
    }

    func testAnIconLeavesFromItsPlace() {
        strip.update(["star", "new"], animated: false, at: 0)
        _ = poses(0)
        strip.update([], animated: true, at: 1)
        let half = poses(1.125)
        XCTAssertEqual(half.icons.map(\.opacity), [0.5, 0.5])
        XCTAssertEqual(half.icons.map(\.frame.midX), [9, 28])
        XCTAssertTrue(poses(1.3).icons.isEmpty)
        strip.update(["star"], animated: false, at: 2)
        _ = poses(2)
        strip.update([], animated: false, at: 3)
        XCTAssertTrue(poses(3).icons.isEmpty)
    }

    func testAnIconThatWasNeverSeenLeavesAtOnce() {
        ready = false
        strip.update(["star"], animated: true, at: 0)
        _ = poses(0)
        strip.update([], animated: true, at: 0.1)
        XCTAssertTrue(poses(0.1).icons.isEmpty)
    }
}
