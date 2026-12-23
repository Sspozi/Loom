import LoomCore
import XCTest

final class ChartSkeletonGradientTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 0, width: 100, height: 10)

    func testStaticProfileKeepsOnlyInteriorBends() {
        let gradient = ChartSkeletonGradient(phase: 0.5)
        let stops = gradient.stops(in: bounds, width: bounds.width)
        XCTAssertEqual(stops.map(\.position), [0, 0.5, 1])
        XCTAssertEqual(stops.map(\.intensity), [0, 1, 0])
    }

    func testShineEntersAndLeavesTheVisibleRegion() {
        let start = ChartSkeletonGradient(phase: -0.5).stops(in: bounds, width: bounds.width)
        let entering = ChartSkeletonGradient(phase: 0.25).stops(in: bounds, width: bounds.width)
        let end = ChartSkeletonGradient(phase: 1.5).stops(in: bounds, width: bounds.width)
        XCTAssertEqual(start.map(\.position), [0, 1])
        XCTAssertEqual(start.map(\.intensity), [0, 0])
        XCTAssertEqual(entering.map(\.position), [0, 0.25, 0.75, 1])
        XCTAssertEqual(entering.map(\.intensity), [0.5, 1, 0, 0])
        XCTAssertEqual(end.map(\.position), start.map(\.position))
        XCTAssertEqual(end.map(\.intensity), start.map(\.intensity))
    }

    func testOffsetBoneProjectsAllThreeBendsIntoLocalCoordinates() {
        let rect = CGRect(x: -25, y: 0, width: 150, height: 10)
        let stops = ChartSkeletonGradient(phase: 0.5).stops(in: rect, width: bounds.width)
        XCTAssertEqual(stops.map(\.position), [0, 1.0 / 6, 0.5, 5.0 / 6, 1])
        XCTAssertEqual(stops.map(\.intensity), [0, 0, 1, 0, 0])
    }

    func testInvalidWidthsDoNotProduceNonFiniteStops() {
        let gradient = ChartSkeletonGradient(phase: 0.5)
        XCTAssertTrue(gradient.stops(in: .zero, width: bounds.width).isEmpty)
        XCTAssertTrue(gradient.stops(in: bounds, width: 0).isEmpty)
    }
}
