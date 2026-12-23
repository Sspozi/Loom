import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class ChartHoverOverlayTests: XCTestCase {
    private let data = ChartData(x: [1, 2, 3], series: [
        ChartSeries(id: "a", name: "Joined", color: nil, darkColor: nil, values: [30, 15, 5]),
        ChartSeries(id: "b", name: "Left", color: nil, darkColor: nil, values: [10, 0, 5]),
    ])
    private let slices = [
        ChartPieSlice(seriesIndex: 0, sum: 45, fraction: 0.75, startAngle: 0, endAngle: 4, percentText: "75%"),
        ChartPieSlice(seriesIndex: 1, sum: 15, fraction: 0.25, startAngle: 4, endAngle: 6, percentText: "25%"),
    ]
    private let plot = CGRect(x: 16, y: 40, width: 200, height: 100)

    private func overlay(_ type: ChartType, index: Int?, slice: Int? = nil, mask: [Bool] = [true, true]) -> ChartHoverOverlay {
        let viewport = ChartPlotViewport(range: 0...1, left: 0...30, right: nil, leftTicks: [], rightTicks: [])
        return ChartHoverOverlay(data: data, type: type, dualAxis: false, visibleMask: mask, hoveredIndex: index, hoveredSlice: slice, slices: slices, plotRect: plot, viewport: viewport)
    }

    func testALineShowsItsSampleWithALineBulletsAndATooltip() throws {
        let shown = overlay(.line, index: 1)
        XCTAssertEqual(shown.crosshair, CGRect(x: 100, y: 0, width: 1, height: 100))
        XCTAssertEqual(shown.bullets.map(\.seriesIndex), [0, 1])
        XCTAssertEqual(shown.bullets.map(\.frame), [CGRect(x: 96, y: 46, width: 8, height: 8), CGRect(x: 96, y: 96, width: 8, height: 8)])
        let tooltip = try XCTUnwrap(shown.tooltip)
        XCTAssertEqual(tooltip.index, 1)
        XCTAssertEqual(tooltip.anchorX, 116)
        XCTAssertEqual(overlay(.line, index: 1, mask: [false, true]).bullets.map(\.seriesIndex), [1])
    }

    func testBarsShowOnlyTheTooltip() {
        let shown = overlay(.bars, index: 2)
        XCTAssertNil(shown.crosshair)
        XCTAssertEqual(shown.bullets, [])
        XCTAssertEqual(shown.tooltip?.index, 2)
        XCTAssertEqual(shown.tooltip?.anchorX, 216)
    }

    func testAPieShowsTheTooltipOfItsSliceAndIgnoresTheSample() {
        let shown = overlay(.pie, index: 1, slice: 0)
        XCTAssertNil(shown.crosshair)
        XCTAssertEqual(shown.bullets, [])
        XCTAssertEqual(shown.tooltip?.index, 0)
        XCTAssertEqual(shown.tooltip?.pieSum, 45)
        XCTAssertEqual(shown.tooltip?.anchorX, 50)
        XCTAssertNil(overlay(.pie, index: 1).tooltip)
        XCTAssertNil(overlay(.pie, index: 1, slice: 2).tooltip)
    }

    func testNothingIsShownWithoutASample() {
        for index in [nil, -1, 3] as [Int?] {
            let shown = overlay(.area, index: index, slice: 0)
            XCTAssertNil(shown.crosshair)
            XCTAssertEqual(shown.bullets, [])
            XCTAssertNil(shown.tooltip)
        }
    }

    func testTheTextListsTheVisibleSeriesOrNamesTheSlice() {
        func text(_ type: ChartType, index: Int, mask: [Bool] = [true, true]) -> ChartTooltip? {
            ChartHoverOverlay.tooltipText(data: data, type: type, options: ChartOptions(), visibleMask: mask, zoomed: false, index: index, pieSum: 45)
        }
        XCTAssertEqual(text(.line, index: 0)?.rows.map(\.label), ["Joined", "Left"])
        XCTAssertEqual(text(.line, index: 0)?.rows.map(\.value), ["30", "10"])
        XCTAssertEqual(text(.line, index: 0, mask: [false, true])?.rows.map(\.label), ["Left"])
        XCTAssertNil(text(.line, index: 0, mask: [false, false]))
        XCTAssertNil(text(.line, index: 3))
        XCTAssertEqual(text(.pie, index: 1, mask: [false, false])?.rows.map(\.label), ["Left"])
        XCTAssertEqual(text(.pie, index: 1)?.rows.map(\.value), ["45"])
        XCTAssertNil(text(.pie, index: 2))
    }

    func testTheBoxCoversWholePixelsAndItsOutlineStandsOnHalfPoints() throws {
        let box = try XCTUnwrap(ChartTooltipBox(size: CGSize(width: 90, height: 43.75), scale: 1.5))
        XCTAssertEqual(box.pixelWidth, 135)
        XCTAssertEqual(box.pixelHeight, 66)
        XCTAssertEqual(box.outline, CGRect(x: 0.5, y: 0.5, width: 89, height: 42.75))
        XCTAssertNil(ChartTooltipBox(size: .zero, scale: 2))
        XCTAssertNil(ChartTooltipBox(size: CGSize(width: 90, height: 0), scale: 2))
    }
}
