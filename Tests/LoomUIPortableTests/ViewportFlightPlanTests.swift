import LoomCore
@testable import LoomUI
import XCTest

final class ViewportFlightPlanTests: XCTestCase {
    private func frames(_ tracks: [String: Value]) throws -> LoomKeyframes {
        try XCTUnwrap(LoomKeyframes.parse(.record(LoomRecord(["duration": 0.5, "delay": 0.1, "since": 100].merging(tracks) { $1 }))))
    }

    private func plan(_ bubble: LoomKeyframes?, _ row: LoomKeyframes?, at now: Double = 100.2, limit: Double = 10) -> LoomViewportFlightPlan? {
        LoomViewportFlightPlan(bubble: bubble, row: row, now: now, maximumDuration: limit)
    }

    func testTheBubbleSetsTheClockAndTheRowFliesAlong() throws {
        let bubble = try frames(["x": [0, 10], "duration": 0.4]), row = try frames(["y": [0, 5, 9], "duration": 2])
        let both = try XCTUnwrap(plan(bubble, row))
        XCTAssertEqual([both.since, both.duration, both.delay], [100, 0.4, 0.1])
        XCTAssertEqual(both.flight.count, 3)
        XCTAssertEqual(plan(nil, row)?.duration, 2)
        XCTAssertNil(plan(nil, nil))
    }

    func testAFlightThatHasLandedOrNeverStartedIsNoFlight() throws {
        let bubble = try frames(["x": [0, 10]])
        XCTAssertNotNil(plan(bubble, nil, at: 100.59))
        XCTAssertNil(plan(bubble, nil, at: 100.61))
        XCTAssertNil(plan(try frames(["x": [0, 10], "since": .null]), nil))
        XCTAssertNil(plan(try frames(["opacity": [0, 1]]), nil), "nothing that moves a picture")
        var asked = 0
        _ = LoomViewportFlightPlan(bubble: nil, row: nil, now: { asked += 1; return 0 }(), maximumDuration: 1)
        XCTAssertEqual(asked, 0)
    }

    func testTheLimitCutsDurationAndDelay() throws {
        let slow = try frames(["x": [0, 10], "duration": 8, "delay": 4])
        let cut = try XCTUnwrap(plan(slow, nil, at: 101, limit: 1.5))
        XCTAssertEqual([cut.duration, cut.delay], [1.5, 1.5])
        XCTAssertNil(plan(slow, nil, at: 103, limit: 1.5))
        XCTAssertNotNil(plan(slow, nil, at: 103))
    }

    func testTimesCountOnlyWhenTheyFitTheFrames() throws {
        let bubble = try frames(["x": [0, 4, 10], "times": [0, 0.2, 1]])
        XCTAssertEqual(plan(bubble, nil)?.times, [0, 0.2, 1])
        XCTAssertNil(plan(bubble, try frames(["y": [0, 1, 2, 3]]))?.times)
        XCTAssertNil(plan(try frames(["x": [0, 10]]), nil)?.times)
    }

    func testTheSignatureChangesWithEverythingTheFlightDependsOn() throws {
        let plan = try XCTUnwrap(plan(frames(["x": [0, 10]]), nil)), rect = CGRect(x: 1, y: 2, width: 3, height: 4), other = CGRect(x: 1, y: 2, width: 3, height: 5)
        let signature = plan.signature(resting: rect, attached: rect, contentsFlipped: false)
        XCTAssertEqual(signature, plan.signature(resting: rect, attached: rect, contentsFlipped: false))
        let later = try XCTUnwrap(self.plan(frames(["x": [0, 10], "since": 100.1]), nil)), longer = try XCTUnwrap(self.plan(frames(["x": [0, 5, 10]]), nil))
        let changed = [plan.signature(resting: other, attached: rect, contentsFlipped: false), plan.signature(resting: rect, attached: other, contentsFlipped: false),
                       plan.signature(resting: rect, attached: rect, contentsFlipped: true), later.signature(resting: rect, attached: rect, contentsFlipped: false),
                       longer.signature(resting: rect, attached: rect, contentsFlipped: false)]
        XCTAssertEqual(Set(changed + [signature]).count, 6)
    }
}
