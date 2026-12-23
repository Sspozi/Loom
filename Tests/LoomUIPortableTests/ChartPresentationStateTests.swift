import XCTest
import LoomCore
@testable import LoomUI

final class ChartPresentationStateTests: XCTestCase {
    private typealias Layout = ChartPresentationLayout

    func testHeaderClipAndErrorLabelUseLocalCoordinates() {
        let bounds = CGRect(x: 8, y: 4, width: 201, height: 101)
        XCTAssertTrue(Layout.canRender(bounds: bounds))
        XCTAssertFalse(Layout.canRender(bounds: CGRect(x: 0, y: 0, width: 1, height: 30)))
        XCTAssertEqual(Layout.headerFrame(bounds: bounds, headerHeight: ChartHeaderLayout.height), CGRect(x: 0, y: 0, width: 201, height: 40))
        let plot = ChartHoverState.plotRect(in: bounds, header: true)
        let clip = Layout.plotClip(plotRect: plot, sideInset: ChartHoverState.sideInset)
        XCTAssertEqual(clip.frame, CGRect(x: 0, y: 39, width: 201, height: 28))
        XCTAssertEqual(clip.boundsOrigin, CGPoint(x: -16, y: -1))
        XCTAssertEqual(Layout.errorLabelFrame(bounds: bounds, labelSize: CGSize(width: 300, height: 20)),
                       CGRect(x: 16, y: 40, width: 169, height: 20))
        XCTAssertTrue(Layout.needsAxisResync(axisScaleHeight: 25, plotHeight: plot.height))
        XCTAssertFalse(Layout.needsAxisResync(axisScaleHeight: 26, plotHeight: plot.height))
        XCTAssertFalse(Layout.shouldRenderChrome(isRenderingCurrentEpoch: true))
    }

    func testSkeletonKeepsAtLeastOneSeriesAndHonorsReducedMotion() {
        XCTAssertEqual(Layout.skeletonSeriesCount(0), 1)
        XCTAssertEqual(Layout.skeletonSeriesCount(4), 4)
        XCTAssertTrue(Layout.skeletonAnimated(optionsAnimated: true, reduceMotion: false))
        XCTAssertFalse(Layout.skeletonAnimated(optionsAnimated: true, reduceMotion: true))
        XCTAssertFalse(Layout.skeletonAnimated(optionsAnimated: false, reduceMotion: false))
        XCTAssertEqual(ChartSkeletonShimmerSpec.fromLocations, [-1, -0.5, 0])
        XCTAssertEqual(ChartSkeletonShimmerSpec.toLocations, [1, 1.5, 2])
        XCTAssertEqual(ChartSkeletonShimmerSpec.duration, 1.35)
    }

    func testAnErrorWinsOverLoadingAndBothHideThePlot() {
        func stage(_ error: String = "", loading: Bool = false, series: Int = 0, header: Bool = true) -> ChartStage {
            ChartStage(error: error, loading: loading, skeletonSeries: series, header: header)
        }
        func shown(_ stage: ChartStage) -> [Bool] { [stage.showsHeader, stage.showsPlot, stage.showsSkeleton, stage.showsError] }
        XCTAssertEqual(stage("No data", loading: true), .error)
        XCTAssertEqual(shown(stage("No data")), [false, false, false, true])
        XCTAssertEqual(stage(loading: true), .skeleton(series: 1))
        XCTAssertEqual(stage(loading: true, series: 3), .skeleton(series: 3))
        XCTAssertEqual(shown(stage(loading: true)), [false, false, true, false])
        XCTAssertEqual(shown(stage()), [true, true, false, false])
        XCTAssertEqual(shown(stage(header: false)), [false, true, false, false])
        XCTAssertEqual(Layout.errorLabelWidth(bounds: CGRect(x: 0, y: 0, width: 200, height: 90)), 168)
    }
}
