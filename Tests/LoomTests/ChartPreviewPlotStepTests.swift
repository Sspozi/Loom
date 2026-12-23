import Foundation
import LoomCore
import XCTest

final class ChartPreviewPlotStepTests: XCTestCase {
    private struct Input {
        var data = ChartPreviewPlotStepTests.data([[1, 2, 3], [40, 20, 30]])
        var type = ChartType.line
        var options = ChartOptions()
        var visible = [true, true]
        var zoomed = false
        var size = CGSize(width: 300, height: 46)
        var scale: CGFloat = 2
        var space = "sRGB"
        var theme = 1
    }

    private static func data(_ values: [[Double]]) -> ChartData {
        ChartData(x: (values.first ?? []).indices.map { Double($0) }, series: values.enumerated().map {
            ChartSeries(id: "\($0.offset)", name: "\($0.offset)", color: nil, darkColor: nil, values: $0.element)
        })
    }

    private func step(_ key: inout ChartPreviewPlotKey<String>?, _ input: Input) -> ChartPreviewPlotStep {
        ChartPreviewPlotStep(replacing: &key, data: input.data, type: input.type, options: input.options, visibleMask: input.visible, isPieZoomed: input.zoomed,
                             size: input.size, scale: input.scale, space: input.space, themeIdentity: input.theme)
    }

    private func name(_ step: ChartPreviewPlotStep) -> String {
        switch step {
        case .keep: return "keep"
        case .clear: return "clear"
        case .draw: return "draw"
        }
    }

    private func plot(_ step: ChartPreviewPlotStep) -> ChartPlotInput? {
        guard case let .draw(plot) = step else { return nil }
        return plot
    }

    private func firstPlot(_ change: (inout Input) -> Void = { _ in }) throws -> ChartPlotInput {
        var key: ChartPreviewPlotKey<String>?, input = Input()
        change(&input)
        return try XCTUnwrap(plot(step(&key, input)))
    }

    func testAChangeOfTheInputDrawsThePlotOnceMore() {
        var key: ChartPreviewPlotKey<String>?, input = Input()
        XCTAssertEqual(name(step(&key, input)), "draw")
        XCTAssertEqual(name(step(&key, input)), "keep")
        let changes: [(inout Input) -> Void] = [
            { $0.size.width = 301 }, { $0.size.height = 47 }, { $0.scale = 1 }, { $0.space = "P3" }, { $0.type = .area }, { $0.options.dualAxis = true },
            { $0.visible = [true, false] }, { $0.theme = 2 }, { $0.data = ChartPreviewPlotStepTests.data([[1, 2, 3, 4], [40, 20, 30, 10]]) },
            { $0.data = ChartPreviewPlotStepTests.data([[1, 2, 3, 4], [40, 20, 30, 10], [5, 6, 7, 8]]) },
        ]
        for (index, change) in changes.enumerated() {
            change(&input)
            XCTAssertEqual(name(step(&key, input)), "draw", "change \(index)")
            XCTAssertEqual(name(step(&key, input)), "keep", "change \(index)")
        }
    }

    func testOtherOptionsKeepThePlotUntilTheKeyIsDropped() throws {
        var key: ChartPreviewPlotKey<String>?, input = Input()
        _ = step(&key, input)
        input.options.style = .classic
        input.options.title = "Views"
        input.data = Self.data([[7, 8, 9], [40, 20, 30]])
        XCTAssertEqual(name(step(&key, input)), "keep")
        key = nil
        XCTAssertEqual(try XCTUnwrap(plot(step(&key, input))).data, input.data)
        XCTAssertEqual(name(step(&key, input)), "keep")
    }

    func testAnEmptyOrFlatPreviewIsClearedAndForgotten() {
        var key: ChartPreviewPlotKey<String>?
        for change: (inout Input) -> Void in [{ $0.data = .empty }, { $0.size.width = 1 }, { $0.size.height = 1 }] {
            _ = step(&key, Input())
            var input = Input()
            change(&input)
            XCTAssertEqual(name(step(&key, input)), "clear")
            XCTAssertNil(key)
            XCTAssertEqual(name(step(&key, Input())), "draw")
        }
        var small = Input()
        small.size = CGSize(width: 1.5, height: 1.5)
        XCTAssertEqual(name(step(&key, small)), "draw")
    }

    func testEachTypeOfChartHasItsMiniature() throws {
        let miniatures: [ChartType: (type: ChartType, left: ClosedRange<Double>)] = [
            .line: (.line, 1...40), .area: (.area, 0...40), .stackedArea: (.stackedArea, 0...41), .bars: (.stackedBars, 0...41),
            .stackedBars: (.stackedBars, 0...41), .percent: (.percent, 0...100), .step: (.step, 0...40), .pie: (.percent, 0...100),
        ]
        for type in ChartType.allCases {
            let miniature = try XCTUnwrap(miniatures[type]), plot = try firstPlot { $0.type = type }
            XCTAssertEqual(plot.type, miniature.type, type.rawValue)
            XCTAssertEqual(plot.left, miniature.left, type.rawValue)
            XCTAssertNil(plot.right, type.rawValue)
        }
    }

    func testAChartOpenedAsAPieShowsBars() throws {
        for type in [ChartType.percent, .pie] {
            let plot = try firstPlot { $0.type = type; $0.zoomed = true }
            XCTAssertEqual(plot.type, .stackedBars)
            XCTAssertEqual(plot.left, 0...41)
        }
    }

    func testAHiddenSeriesIsNeitherDrawnNorMeasured() throws {
        let one = try firstPlot { $0.visible = [true, false] }
        XCTAssertEqual(one.weights, [1, 0])
        XCTAssertEqual(one.left, 1...3)
        let stacked = try firstPlot { $0.type = .bars; $0.visible = [false, true] }
        XCTAssertEqual(stacked.weights, [0, 1])
        XCTAssertEqual(stacked.left, 0...40)
        let unknown = try firstPlot { $0.visible = [false] }
        XCTAssertEqual(unknown.weights, [0, 1])
        XCTAssertEqual(unknown.left, 20...40)
    }

    func testTwoAxesHaveTwoScales() throws {
        let line = try firstPlot { $0.options.dualAxis = true }
        XCTAssertEqual(line.left, 1...3)
        XCTAssertEqual(line.right, 20...40)
        let step = try firstPlot { $0.type = .step; $0.options.dualAxis = true }
        XCTAssertEqual(step.left, 0...3)
        XCTAssertEqual(step.right, 0...40)
    }

    func testThePlotShowsAllOfTheDataAtTheSizeOfThePreview() throws {
        let plot = try firstPlot { $0.scale = 1.5 }
        XCTAssertEqual(plot.data, Input().data)
        XCTAssertEqual(plot.range, 0...1)
        XCTAssertEqual(plot.size, CGSize(width: 300, height: 46))
        XCTAssertEqual(plot.scale, 1.5)
        XCTAssertTrue(plot.preview)
        XCTAssertNil(plot.hoveredIndex)
    }
}
