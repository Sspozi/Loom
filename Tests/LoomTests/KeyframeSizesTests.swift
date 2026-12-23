@testable import LoomCore
import XCTest

final class KeyframeSizesTests: XCTestCase {
    private let size = CGSize(width: 40, height: 30)
    private let model = CGRect(x: 10, y: 20, width: 40, height: 30)

    func testACircleFollowsItsShorterSide() {
        XCTAssertEqual(LoomKeyframeSizes.circleRadii([10, 50], nil, size: size), [5, 15])
        XCTAssertEqual(LoomKeyframeSizes.circleRadii(nil, [80], size: size), [20])
        XCTAssertEqual(LoomKeyframeSizes.circleRadii([10, 50], [-4, 60], size: size), [0, 25])
        XCTAssertNil(LoomKeyframeSizes.circleRadii([1, 2], [1], size: size))
        XCTAssertNil(LoomKeyframeSizes.circleRadii(nil, nil, size: size))
    }

    func testAViewGrowsFromItsLeadingAndTopEdge() {
        let half = CGPoint(x: 0.5, y: 0.5)
        XCTAssertEqual(LoomKeyframeSizes.frame(model, width: 100, height: nil, anchor: half, movesAnchor: true), CGRect(x: 10, y: 20, width: 100, height: 30))
        XCTAssertEqual(LoomKeyframeSizes.frame(model, width: 0, height: 10, anchor: half, movesAnchor: true), CGRect(x: 10, y: 20, width: 0, height: 10))
    }

    func testAnAnchoredViewGrowsAroundItsAnchor() {
        XCTAssertEqual(LoomKeyframeSizes.frame(model, width: 100, height: 10, anchor: CGPoint(x: 0.5, y: 1), movesAnchor: false), CGRect(x: -20, y: 40, width: 100, height: 10))
        XCTAssertEqual(LoomKeyframeSizes.frame(model, width: nil, height: 0, anchor: .zero, movesAnchor: false), CGRect(x: 10, y: 20, width: 40, height: 0))
    }

    func testANegativeSizeIsEmpty() {
        XCTAssertEqual(LoomKeyframeSizes.frame(model, width: -8, height: nil, anchor: CGPoint(x: 0.5, y: 0.5), movesAnchor: true), CGRect(x: 10, y: 20, width: 0, height: 30))
        XCTAssertEqual(LoomKeyframeSizes.circleRadius(width: -8, height: 5), 0)
    }

    func testTheEdgeOffsetIsNothingAtTheModelSize() {
        XCTAssertEqual(LoomKeyframeSizes.edgeOffset(40, of: 40, anchor: 0.5), 0)
        XCTAssertEqual(LoomKeyframeSizes.edgeOffset(60, of: 40, anchor: 0.5), 10)
        XCTAssertEqual(LoomKeyframeSizes.edgeOffset(60, of: 40, anchor: 0), 0)
    }
}
