import Foundation
import LoomCoreAnimation
@testable import LoomNavigation
import XCTest

final class StageMotionTests: XCTestCase {
    private func describe(from: Double = 30, to: Double, running: Bool = false, shown: Double? = nil, duration: TimeInterval = 0.4, animated: Bool = true) -> String {
        switch LoomStageChange(from: from, to: to, running: running, shown: shown, duration: duration, animated: animated) {
        case let .run(animation): return "\(animation.from) to \(animation.to) in \(animation.duration)"
        case .stop: return "stop"
        case .keep: return "keep"
        }
    }

    func testRunningChangeContinuesFromWhatIsOnScreen() {
        XCTAssertEqual(describe(to: 80), "30.0 to 80.0 in 0.4")
        XCTAssertEqual(describe(to: 80, shown: 50), "30.0 to 80.0 in 0.4")
        XCTAssertEqual(describe(to: 80, running: true, shown: 50), "50.0 to 80.0 in 0.4")
        XCTAssertEqual(describe(to: 80, running: true), "30.0 to 80.0 in 0.4")
        XCTAssertEqual(describe(from: 80, to: 80, running: true, shown: 50), "50.0 to 80.0 in 0.4")
    }

    func testRestingValueIsNotReadFromTheScreen() {
        var reads = 0
        func shown() -> Double? {
            reads += 1
            return 50
        }
        _ = LoomStageChange(from: 30, to: 80, running: false, shown: shown(), duration: 1, animated: true)
        XCTAssertEqual(reads, 0)
        _ = LoomStageChange(from: 30, to: 80, running: true, shown: shown(), duration: 1, animated: true)
        XCTAssertEqual(reads, 1)
    }

    func testImmediateChangeStopsOnlyARunningOne() {
        for (duration, animated) in [(0.4, false), (0, true), (-1, true), (.nan, true), (.infinity, true)] as [(TimeInterval, Bool)] {
            XCTAssertEqual(describe(to: 80, duration: duration, animated: animated), "keep")
            XCTAssertEqual(describe(to: 80, running: true, shown: 50, duration: duration, animated: animated), "stop")
            XCTAssertEqual(describe(from: 80, to: 80, running: true, shown: 50, duration: duration, animated: animated), "stop")
        }
    }

    func testChangeThatAlreadyShowsItsTargetStopsUnlessItWasHeadingThere() {
        XCTAssertEqual(describe(to: 80, running: true, shown: 80), "stop")
        XCTAssertEqual(describe(from: 80, to: 80, running: true, shown: 80), "keep")
        XCTAssertEqual(describe(from: 80, to: 80), "keep")
    }

    func testHeadersStackBelowWhatTheyReserveAndWhatTheyCover() {
        var rows = LoomHeaderRows()
        XCTAssertEqual(rows.overflow, 0)
        XCTAssertEqual(rows.add(height: 40, realHeight: 52), 0)
        XCTAssertEqual(rows.overflow, 12)
        XCTAssertEqual(rows.add(height: 30, realHeight: 10), 52)
        XCTAssertEqual(rows.overflow, 0)
        XCTAssertEqual(rows.add(height: 20, realHeight: 26), 70)
        XCTAssertEqual(rows.overflow, 6)
    }

    func testDismissedHeaderTravelsAboveTheStage() {
        XCTAssertEqual(LoomHeaderRows.dismissal(top: 10, height: 40), 50)
        XCTAssertEqual(LoomHeaderRows.dismissal(top: -10, height: 40), 30)
        XCTAssertNil(LoomHeaderRows.dismissal(top: -40, height: 40))
    }
}
