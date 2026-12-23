import XCTest
import LoomGeometry
@testable import LoomUI

final class ChartLegendLayerPlanTests: XCTestCase {
    func testLegendGuards() {
        XCTAssertTrue(LoomChartLegendLayerPlan.shouldRenderOnLayout(boundsWidth: 100))
        XCTAssertFalse(LoomChartLegendLayerPlan.shouldRenderOnLayout(boundsWidth: 0))
        XCTAssertEqual(LoomChartLegendLayerPlan.resolvedScale(contentsScale: 0), 1)
        XCTAssertEqual(LoomChartLegendLayerPlan.resolvedScale(contentsScale: 2), 2)
        XCTAssertTrue(LoomChartLegendLayerPlan.canShakeChip(index: 0, count: 2))
        XCTAssertFalse(LoomChartLegendLayerPlan.canShakeChip(index: -1, count: 2))
        XCTAssertFalse(LoomChartLegendLayerPlan.canShakeChip(index: 2, count: 2))
    }
}
