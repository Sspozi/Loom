import XCTest
@testable import LoomCore

final class SlotFadeTests: XCTestCase {
    private func fade(_ stops: [Double], _ more: [String: Value] = [:]) -> LoomSlotFade? {
        LoomSlotFade(.record(more.merging(["verticalFade": .list(stops.map { .double($0) })]) { $1 }))
    }

    func testStopsStayInOrderInsideTheSlot() {
        XCTAssertEqual(fade([0.25, 0.75])?.locations, [0, 0.25, 0.75, 1])
        XCTAssertEqual(fade([-1, 2])?.locations, [0, 0, 1, 1])
        XCTAssertEqual(fade([0.75, 0.25])?.locations, [0, 0.75, 0.75, 1])
    }

    func testOnlyTwoFiniteStopsMakeAFade() {
        XCTAssertNil(LoomSlotFade(nil))
        XCTAssertNil(LoomSlotFade(.string("row")))
        XCTAssertNil(fade([0.5]))
        XCTAssertNil(fade([0.1, 0.2, 0.3]))
        XCTAssertNil(fade([0.1, .infinity]))
    }

    func testAPositiveDurationAnimatesWithTheNamedCurve() {
        XCTAssertNil(fade([0, 1])?.curve)
        XCTAssertNil(fade([0, 1], ["duration": .double(0)])?.curve)
        XCTAssertEqual(fade([0, 1], ["duration": .double(0.2)])?.curve, LoomCurve(kind: .timing("linear"), duration: 0.2, delay: 0))
        XCTAssertEqual(fade([0, 1], ["duration": .double(0.2), "curve": .string("easeOut")])?.curve, LoomCurve(kind: .timing("easeOut"), duration: 0.2, delay: 0))
    }
}
