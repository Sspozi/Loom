import LoomCore
import XCTest

final class PieChartBubbleTests: XCTestCase {
    func testTheTextSitsInTheMiddleOfTheBubble() {
        let bubble = PieChartBubble(label: CGSize(width: 41, height: 15))
        XCTAssertEqual(bubble.size, CGSize(width: 57, height: 25))
        XCTAssertEqual(bubble.textPosition, CGPoint(x: 8, y: 5))
        XCTAssertEqual(bubble.materialSize, CGSize(width: 77, height: 35))
        XCTAssertEqual(bubble.materialOrigin, CGPoint(x: -10, y: -5))
        XCTAssertEqual(bubble.frame(centeredAt: CGPoint(x: 100, y: 50)), CGRect(x: 71.5, y: 37.5, width: 57, height: 25))
    }

    func testALabelIsAWholeNumberOfPointsWideAndLeavesRoomBelow() {
        XCTAssertEqual(PieChartBubble.label(width: 40.2, lineHeight: 17), CGSize(width: 41, height: 19))
        XCTAssertEqual(PieChartBubble.label(width: 0, lineHeight: 8), CGSize(width: 0, height: 8))
    }
}
