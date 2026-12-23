import XCTest
@testable import LoomUI

final class KeyframeSamplesTests: XCTestCase {
    private let linear = (0.0, 0.0, 1.0, 1.0), easeIn = (0.42, 0.0, 1.0, 1.0)

    func testASweepTakesAStepForEveryFifteenDegrees() {
        let quarter = LoomKeyframeSamples.sweep([0, .pi / 2], times: nil) { _ in linear }
        XCTAssertEqual(quarter.count, 7)
        for (index, sample) in quarter.enumerated() {
            XCTAssertEqual(sample.angle, .pi / 12 * Double(index), accuracy: 1e-12)
            XCTAssertEqual(sample.time, Double(index) / 6, accuracy: 1e-12)
        }
        XCTAssertEqual(LoomKeyframeSamples.sweep([0, 100], times: nil) { _ in linear }.count, 49)
        XCTAssertEqual(LoomKeyframeSamples.sweep([1, 1], times: nil) { _ in linear }.count, 2)
        XCTAssertEqual(LoomKeyframeSamples.sweep([1, 1], times: nil) { _ in easeIn }.count, 9)
    }

    func testASweepKeepsItsKeyTimesAndEasesEachPart() {
        let samples = LoomKeyframeSamples.sweep([0, 0.1, -0.1], times: [0, 0.8, 1]) { $0 == 0 ? easeIn : linear }
        XCTAssertEqual(samples.map(\.time).last, 1)
        XCTAssertEqual(samples[8].angle, 0.1, accuracy: 1e-9)
        XCTAssertEqual(samples[8].time, 0.8, accuracy: 1e-12)
        XCTAssertLessThan(samples[4].angle, 0.05)
        XCTAssertEqual(samples.count, 10)
        XCTAssertEqual(LoomKeyframeSamples.sweep([0, 0.1, 0.2], times: [0, 1]) { _ in linear }.map(\.time), [0, 0.5, 1])
    }

    func testARevealCountsCharactersInAtMostAFewHundredSteps() {
        XCTAssertEqual(LoomKeyframeSamples.revealCounts(from: 0, to: 4, total: 10), [0, 1, 2, 3, 4])
        XCTAssertEqual(LoomKeyframeSamples.revealCounts(from: 12, to: 7.6, total: 10), [10, 9, 8])
        XCTAssertEqual(LoomKeyframeSamples.revealCounts(from: nil, to: -3, total: 10), [0])
        let long = LoomKeyframeSamples.revealCounts(from: 0, to: 2000, total: 1000)
        XCTAssertEqual(long[1], 3)
        XCTAssertEqual(long.last, 1000)
        XCTAssertEqual(long.count, 335)
    }

    func testARoundedRectNeverHasALargerRadiusThanItsSidesAllow() throws {
        let bounds = CGRect(x: 1, y: 2, width: 40, height: 30)
        let rects = try XCTUnwrap(LoomKeyframeSamples.roundedRects([10, -5], nil, [3, 3], bounds: bounds, radius: 8))
        XCTAssertEqual(rects.map(\.rect), [CGRect(x: 1, y: 2, width: 10, height: 30), CGRect(x: 1, y: 2, width: 0, height: 30)])
        XCTAssertEqual(rects.map(\.radius), [3, 0])
        XCTAssertEqual(LoomKeyframeSamples.roundedRects([10], nil, nil, bounds: bounds, radius: 8)?.first?.radius, 5)
        XCTAssertNil(LoomKeyframeSamples.roundedRects([1, 2], [1], nil, bounds: bounds, radius: 8))
        XCTAssertNil(LoomKeyframeSamples.roundedRects(nil, nil, nil, bounds: bounds, radius: 8))
    }

    func testStrokeTracksStayInTheirRange() {
        XCTAssertEqual(["lineDashPhase", "lineWidth", "strokeEnd"].map { LoomKeyframeSamples.stroke($0, -2) }, [-2, 0, 0])
        XCTAssertEqual(["lineDashPhase", "lineWidth", "strokeStart"].map { LoomKeyframeSamples.stroke($0, 7) }, [7, 7, 1])
    }
}
