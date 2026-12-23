import XCTest
@testable import LoomCore

final class ShimmerSweepTests: XCTestCase {
    func testShimmerTravelsAcrossAreaFromOutsideItsOrigin() {
        var sweep = LoomShimmerSweep(area: CGSize(width: 120, height: 60), origin: CGPoint(x: 5, y: 8), band: 12, duration: 1.5, isStatic: true, vertical: false)
        XCTAssertEqual(sweep.frame, CGRect(x: -17, y: -8, width: 12, height: 60))
        XCTAssertEqual(sweep.motion, LoomShimmerMotion(travel: 132, duration: 1.5, isStatic: true, vertical: false))
        sweep.vertical = true
        XCTAssertEqual(sweep.frame, CGRect(x: -5, y: -20, width: 120, height: 12))
        XCTAssertEqual(sweep.motion, LoomShimmerMotion(travel: 72, duration: 1.5, isStatic: true, vertical: true))
    }

    func testOptionsFallBackToTheDocumentedSizes() {
        let size = CGSize(width: 300, height: 60)
        func sweep(_ fields: [String: Value]) -> LoomShimmerSweep { LoomShimmerSweep(LoomRecord(fields), size: size) }
        XCTAssertEqual(sweep([:]), LoomShimmerSweep(area: size, origin: .zero, band: 320, duration: 1.5, isStatic: false, vertical: false))
        XCTAssertEqual(sweep(["vertical": .bool(true), "static": .bool(true)]), LoomShimmerSweep(area: size, origin: .zero, band: 250, duration: 0.7, isStatic: true, vertical: true))
        XCTAssertEqual(sweep(["band": .int(0), "duration": .int(0), "within": .list([.int(20_000), .int(100)]), "at": .list([.int(40), .double(2.5)])]),
                       LoomShimmerSweep(area: CGSize(width: 16384, height: 100), origin: CGPoint(x: 40, y: 2.5), band: 1, duration: 0.05, isStatic: false, vertical: false))
        XCTAssertEqual(sweep(["within": .list([.int(0), .int(100)]), "at": .list([.int(40)])]), sweep([:]))
    }

    func testASweepRepeatsFromTheSameClockAndAStaticOneRests() {
        let moving = LoomShimmerMotion(travel: 100, duration: 1.5, isStatic: false, vertical: false)
        XCTAssertEqual(moving.moment(at: 1), .moving(0))
        XCTAssertEqual(moving.moment(at: 2.5), .moving(0))
        guard case let .moving(middle) = moving.moment(at: 1.75), case let .moving(later) = moving.moment(at: 4.75), case let .moving(before) = moving.moment(at: 0.25) else { return XCTFail("a sweep never rests") }
        XCTAssertEqual(middle, 68.4642, accuracy: 0.001)
        XCTAssertEqual(later, middle, accuracy: 1e-6)
        XCTAssertEqual(before, middle, accuracy: 1e-6)
        let still = LoomShimmerMotion(travel: 100, duration: 0.5, isStatic: true, vertical: false)
        XCTAssertEqual(still.moment(at: 1), .moving(0))
        XCTAssertEqual(still.moment(at: 1.5), .resting(1.5))
        XCTAssertEqual(still.moment(at: 2.75), .resting(0.25))
        XCTAssertEqual(still.moment(at: 3), .moving(0))
    }
}
