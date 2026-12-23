import XCTest
@testable import LoomUI

final class PieChartSectionPlanTests: XCTestCase {
    func testGradientAndBrightnessAndParticles() {
        XCTAssertEqual(PieChartSectionPlan.gradientLocations, [0.5, 0.65, 0.75, 0.85, 1])

        XCTAssertEqual(PieChartSectionPlan.replicatorAngle(instances: 8), .pi / 4, accuracy: 1e-6)
        XCTAssertEqual(PieChartSectionPlan.replicatorAngle(instances: 0), 0)
        XCTAssertEqual(PieChartSectionPlan.particleScale(0), 1)
        XCTAssertEqual(PieChartSectionPlan.particleScale(2), 2)
        XCTAssertEqual(PieChartSectionPlan.particleSize(pixelWidth: 40, pixelHeight: 20, imageScale: 2), CGSize(width: 20, height: 10))
        XCTAssertEqual(PieChartSectionPlan.particleSize(pixelWidth: 40, pixelHeight: 20, imageScale: 0.5), CGSize(width: 40, height: 20))
    }

    func testTotalMetrics() {
        XCTAssertEqual(PieChartSectionPlan.totalLimit(for: CGSize(width: 100, height: 200)), 40, accuracy: 1e-6)
        XCTAssertEqual(
            PieChartSectionPlan.totalFrame(containerSize: CGSize(width: 100, height: 100), counterSize: CGSize(width: 31, height: 19)),
            CGRect(x: 35, y: 41, width: 31, height: 19)
        )
        XCTAssertEqual(PieChartSectionPlan.fontCacheLimit, 64)
        XCTAssertEqual(PieChartSectionPlan.labelCacheLimit, 256)
    }
}
