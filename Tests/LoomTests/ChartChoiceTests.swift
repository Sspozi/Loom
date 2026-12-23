import LoomCompiler
@testable import LoomCore
import XCTest

final class ChartChoiceTests: XCTestCase {
    private var runtime: LoomRuntime!

    private func card(chart: String = "", preview: String = "", legend: String = "", listens: Bool = false) throws -> (chart: Element, preview: Element, legend: Element) {
        let action = listens ? ".onChange { other = newValue }" : ""
        runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state days = [1, 2, 3]
        state lines = [["id": "a", "name": "Joined", "values": [1, 2, 3]], ["id": "b", "name": "Left", "values": [3, 2, 1]]]
        state range = [0, 1]
        state other = [0, 1]
        state visible = ["a", "b"]
        VStack {
            Chart(type: .line, series: lines, x: days\(chart))
            ChartPreview(type: .line, series: lines, x: days\(preview))\(action)
            ChartLegend(series: lines\(legend))\(action)
        }
        """))
        func find(_ kind: NodeKind, in element: Element) -> Element? {
            element.kind == kind ? element : element.children.lazy.compactMap { find(kind, in: $0) }.first
        }
        return (try XCTUnwrap(find(.chart, in: runtime.root)), try XCTUnwrap(find(.chartPreview, in: runtime.root)), try XCTUnwrap(find(.chartLegend, in: runtime.root)))
    }

    func testAChartWithTheSameRangeFollowsThePreviewAtOnce() throws {
        let bound = try card(chart: ", range: $range", preview: ", range: $range")
        XCTAssertEqual(ChartChoice.range(in: bound.preview, chart: bound.chart, showsPie: false), ChartChoice(movesSiblings: true, isReported: true))
        let free = try card()
        XCTAssertEqual(ChartChoice.range(in: free.preview, chart: free.chart, showsPie: false), ChartChoice(movesSiblings: true, isReported: false))
    }

    func testAChartWithAnotherRangeWaitsForTheDocument() throws {
        for ranges in [(", range: $other", ", range: $range"), ("", ", range: $range")] {
            let card = try card(chart: ranges.0, preview: ranges.1)
            XCTAssertEqual(ChartChoice.range(in: card.preview, chart: card.chart, showsPie: false), ChartChoice(movesSiblings: false, isReported: true))
        }
        let silent = try card(chart: ", range: $range")
        XCTAssertEqual(ChartChoice.range(in: silent.preview, chart: silent.chart, showsPie: false), ChartChoice(movesSiblings: false, isReported: false))
    }

    func testTheDaysOfAPieStayBetweenThePreviewAndTheChart() throws {
        let card = try card(chart: ", range: $other", preview: ", range: $range", listens: true)
        XCTAssertEqual(ChartChoice.range(in: card.preview, chart: card.chart, showsPie: true), ChartChoice(movesSiblings: true, isReported: false))
        XCTAssertEqual(ChartChoice.range(in: card.preview, chart: card.chart, showsPie: false), ChartChoice(movesSiblings: false, isReported: true))
    }

    func testAnActionHearsOfARangeWithoutABinding() throws {
        let card = try card(listens: true)
        XCTAssertEqual(ChartChoice.range(in: card.preview, chart: card.chart, showsPie: false), ChartChoice(movesSiblings: true, isReported: true))
    }

    func testBoundSeriesReachTheChartsThroughTheDocument() throws {
        XCTAssertEqual(ChartChoice.series(in: try card(legend: ", visible: $visible").legend), ChartChoice(movesSiblings: false, isReported: true))
        XCTAssertEqual(ChartChoice.series(in: try card().legend), ChartChoice(movesSiblings: true, isReported: false))
        XCTAssertEqual(ChartChoice.series(in: try card(listens: true).legend), ChartChoice(movesSiblings: true, isReported: true))
    }
}
