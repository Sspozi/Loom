import XCTest
import LoomCore
@testable import LoomUI

final class FireTimerPaintScheduleTests: XCTestCase {
    func testRetimeReadsClockAndPainterOnlyAfterMatchingShape() {
        var clocks = 0, reads = 0
        func holding(_ value: Bool) -> Bool { clocks += 1; return value }
        func drawn(_ value: CGFloat?) -> CGFloat? { reads += 1; return value }
        func retime(_ mismatch: String = "", held: Bool = true, share: CGFloat? = 0.99) -> Bool {
            FireTimerRetimePolicy.canRetime(moving: mismatch == "moving", arcVisible: mismatch != "arc",
                timeoutSame: mismatch != "timeout", colorsSame: mismatch != "colors",
                lineWidthSame: mismatch != "width", discSame: mismatch != "disc",
                sizeSame: mismatch != "size", scaleSame: mismatch != "scale", sparksSame: mismatch != "sparks",
                holding: holding(held), drawnShare: drawn(share))
        }
        for field in ["moving", "arc", "timeout", "colors", "width", "disc", "size", "scale", "sparks"] {
            XCTAssertFalse(retime(field), field)
        }
        XCTAssertEqual(clocks, 0)
        XCTAssertEqual(reads, 0)
        XCTAssertFalse(retime(held: false))
        XCTAssertEqual(clocks, 1)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(retime())
        XCTAssertFalse(retime(share: 0.5))
        XCTAssertFalse(retime(share: nil))
        XCTAssertEqual(clocks, 4)
        XCTAssertEqual(reads, 3)
    }

    func testShapeAndPacing() {
        func schedule(side: CGFloat = 50, width: CGFloat = 2, scale: CGFloat = 2) -> FireTimerPaintSchedule {
            let geometry = FireTimerGeometry.make(CGSize(width: side, height: side), lineWidth: 2)
            return FireTimerPaintSchedule(geometry: geometry, lineWidth: width, scale: scale,
                remaining: 10, timeout: 10, wall: 5, colorCount: 2, perSecondStep: 1)
        }
        let plan = schedule()
        XCTAssertEqual(plan.left(at: 2), 8)
        XCTAssertEqual(plan.left(at: 12), 0)
        XCTAssertEqual(plan.share(at: 2), 0.8, accuracy: 0.0001)
        XCTAssertEqual(plan.share(at: 0), 0.99)
        XCTAssertEqual(plan.delay(at: 2), FireTimerPace.delay(remaining: 8, timeout: 10,
            radius: Double(plan.geometry.radius), scale: 2, wall: 7, colorCount: 2, perSecondStep: 1))
        XCTAssertNil(plan.delay(at: 10))
        var later = plan
        later.remaining = 4
        later.wall = 11
        XCTAssertTrue(plan.sameShape(later))
        XCTAssertFalse(plan.sameShape(schedule(side: 51)))
        XCTAssertFalse(plan.sameShape(schedule(width: 3)))
        XCTAssertFalse(plan.sameShape(schedule(scale: 1)))
    }

    func testMaskSelectionAndCache() {
        XCTAssertEqual(FireTimerPaintSchedule.maskAction(shapeChanged: false, share: 0.75, shared: true), .none)
        XCTAssertEqual(FireTimerPaintSchedule.maskAction(shapeChanged: true, share: 0, shared: true), .none)
        XCTAssertEqual(FireTimerPaintSchedule.maskAction(shapeChanged: true, share: -1, shared: false), .none)
        XCTAssertEqual(FireTimerPaintSchedule.maskAction(shapeChanged: true, share: 0.75, shared: true), .shared)
        XCTAssertEqual(FireTimerPaintSchedule.maskAction(shapeChanged: true, share: 0.75, shared: false), .direct(fraction: 0.25))
        let key = FireTimerMaskKey(side: 30, radius: 12, lineWidth: 2, scale: 2, share: 0.75)
        let cache = Set([key])
        XCTAssertTrue(cache.contains(FireTimerMaskKey(side: 30, radius: 12, lineWidth: 2, scale: 2, share: 0.75)))
        XCTAssertFalse(cache.contains(FireTimerMaskKey(side: 30, radius: 12, lineWidth: 2, scale: 2, share: 0.5)))
    }
}
