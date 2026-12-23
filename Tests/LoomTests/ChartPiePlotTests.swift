import XCTest
@testable import LoomCore

final class ChartPiePlotTests: XCTestCase {
    private let data = ChartData(x: Array(1...9).map(Double.init), series: [
        ChartSeries(id: "a", name: "Joined", color: nil, darkColor: nil, values: Array(repeating: 30, count: 9)),
        ChartSeries(id: "b", name: "Left", color: nil, darkColor: nil, values: [10, 10, 10, 10, 90, 10, 10, 10, 10]),
    ])

    private func slices(zoom: ChartPieZoom? = nil, visible: [Bool] = [true, true], weights: [Double] = [1, 1]) -> [ChartPieSlice] {
        ChartPiePlot.slices(data: data, zoom: zoom, visible: visible, weights: weights, range: 0...1)
    }

    func testAZoomedPieShowsTheDayItWasOpenedOn() {
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: slices().map { ($0.seriesIndex, $0.sum) }), [0: 270, 1: 170])
        let zoom = ChartPieZoom(around: 4, in: data)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: slices(zoom: zoom).map { ($0.seriesIndex, $0.sum) }), [0: 30, 1: 90])
    }

    func testAHiddenSeriesLeavesThePie() {
        let shown = slices(visible: [false, true], weights: [0, 1])
        XCTAssertEqual(shown.map(\.seriesIndex), [1])
        XCTAssertEqual(ChartPiePlot.pieces(shown, size: CGSize(width: 200, height: 200), pops: []).map(\.label?.text), ["100%"])
    }

    func testPiecesKeepTheirSeriesAndOnlyTheRaisedOneMoves() throws {
        let slices = slices(), size = CGSize(width: 300, height: 150), layout = ChartPieLayout(size: size)
        let pieces = ChartPiePlot.pieces(slices, size: size, pops: [1])
        XCTAssertEqual(pieces.map(\.seriesIndex), slices.map(\.seriesIndex))
        XCTAssertEqual(pieces.map(\.startAngle), slices.map(\.startAngle))
        XCTAssertEqual(pieces.map(\.endAngle), slices.map(\.endAngle))
        XCTAssertEqual(pieces.map(\.radius), [70, 70])
        XCTAssertEqual(pieces[1].center, layout.center)
        let raised = pieces[0].center
        XCTAssertEqual(hypot(Double(raised.x - layout.center.x), Double(raised.y - layout.center.y)), 5, accuracy: 1e-9)
    }

    func testSmallSlicesHaveNoLabelAndLabelsAreCentered() {
        let sliver = ChartPieSlice(seriesIndex: 0, sum: 1, fraction: 0.01, startAngle: 0, endAngle: 0.06, percentText: "1%")
        XCTAssertNil(ChartPiePlot.pieces([sliver], size: CGSize(width: 100, height: 100), pops: []).first?.label)
        let label = ChartPiePlot.Label(text: "50%", fontSize: 12, center: CGPoint(x: 50, y: 20))
        XCTAssertEqual(label.origin(size: CGSize(width: 21, height: 15)), CGPoint(x: 39.5, y: 12.5))
    }
}
