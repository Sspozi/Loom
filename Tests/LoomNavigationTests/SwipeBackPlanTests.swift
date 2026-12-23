import Foundation
@testable import LoomNavigation
import XCTest

final class SwipeBackPlanTests: XCTestCase {
    private let geometry = LoomStageGeometry(width: 600, slotLeading: 120, slotTrailing: 30)

    func testCancelledSwipeReturnsBothPagesToWhereTheSwipeStarted() {
        let metrics: [LoomPageMetrics] = [.init(), .init(insetLeft: 8), .init(keepLeft: 200, insetLeft: 4), .init(fullSlide: true), .init(keepLeft: 600)]
        for active in metrics {
            for shift in [nil, 80] as [CGFloat?] {
                let plan = LoomSwipeBackPlan(geometry: geometry, active: active, previous: .init(insetLeft: 12), shift: shift)
                let start = plan.frame(at: 0)
                XCTAssertEqual(start, .init(activeX: plan.activeRestX, previousX: plan.previousRestX, activeOpacity: 1, travelled: 0))
                XCTAssertEqual(plan.frame(at: -40), start)
            }
        }
    }

    func testPreviousPageStartsBehindTheActiveOneByDepthShiftOrItsWholeWidth() {
        func start(_ active: LoomPageMetrics, shift: CGFloat? = nil) -> CGFloat {
            LoomSwipeBackPlan(geometry: geometry, active: active, previous: .init(insetLeft: 12), shift: shift).previousRestX
        }
        XCTAssertEqual(start(.init()), -138)
        XCTAssertEqual(start(.init(), shift: 80), -68)
        XCTAssertEqual(start(.init(fullSlide: true), shift: 80), -438)
    }

    func testPageThatKeepsItsLeftColumnLeavesThePreviousPageInPlace() {
        let kept = LoomSwipeBackPlan(geometry: geometry, active: .init(keepLeft: 200, insetLeft: 4), previous: .init(insetLeft: 12), shift: 80)
        XCTAssertFalse(kept.coversPrevious)
        XCTAssertEqual(kept.activeRestX, 204)
        XCTAssertEqual(kept.previousRestX, 12)
        XCTAssertEqual(kept.frame(at: 90).previousX, 12)
        XCTAssertEqual(kept.frame(at: 90).activeX, 294)

        let whole = LoomSwipeBackPlan(geometry: geometry, active: .init(keepLeft: 600, insetLeft: 4), previous: .init(), shift: nil)
        XCTAssertTrue(whole.coversPrevious)
        XCTAssertEqual(whole.activeRestX, 4)
    }

    func testTravelStopsAtTheEdgeOfTheStage() {
        let plan = LoomSwipeBackPlan(geometry: geometry, active: .init(insetLeft: 8), previous: .init(insetLeft: 12), shift: nil)
        let middle = plan.frame(at: 90)
        XCTAssertEqual(middle.activeX, 98)
        XCTAssertEqual(middle.previousX, -108)
        XCTAssertEqual(middle.activeOpacity, 0.7, accuracy: 0.00001)
        XCTAssertEqual(middle.travelled, 90)
        XCTAssertEqual(plan.frame(at: 900), .init(activeX: 600, previousX: 12, activeOpacity: 0, travelled: 592))
    }
}
