import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class ChartAxesStateTests: XCTestCase {
    private typealias Axes = ChartAxesState<String, String>

    private let data = ChartData(x: (0..<30).map { 1_704_067_200 + Double($0) * 86_400 }, series: [
        ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: (0..<30).map { Double($0) }),
        ChartSeries(id: "b", name: "B", color: nil, darkColor: nil, values: (0..<30).map { Double($0) * 2 }),
    ])

    private struct Input {
        var type = ChartType.line
        var options = ChartOptions()
        var visible = [true, true]
        var range = 0.0...1.0
        var left = 0.0...100.0
        var right: ClosedRange<Double>?
        var leftTicks = [ChartYTick(value: 50, normalizedY: 0.5, label: "50")]
        var rightTicks: [ChartYTick] = []
        var plotRect = CGRect(x: 16, y: 40, width: 300, height: 150)
        var theme = 1
        var space = "sRGB"
        var scale: CGFloat = 2
    }

    private func update(_ axes: inout Axes, _ input: Input) -> Axes.Change {
        axes.update(data: data, type: input.type, options: input.options, visible: input.visible,
                    viewport: ChartPlotViewport(range: input.range, left: input.left, right: input.right,
                                                leftTicks: input.leftTicks, rightTicks: input.rightTicks),
                    plotRect: input.plotRect, themeIdentity: input.theme, space: input.space, scale: input.scale)
    }

    private func vertical(_ input: Input, leftVisible: Bool = true) -> ChartVerticalAxis<String> {
        ChartVerticalAxis(plotRect: input.plotRect, left: input.left, right: input.right, leftTicks: input.leftTicks, rightTicks: input.rightTicks,
                          type: input.type, dualAxis: input.options.dualAxis, leftVisible: leftVisible, themeIdentity: input.theme,
                          space: input.space, scale: input.scale, currency: input.options.currency)
    }

    func testOnlyTheAxisThatChangedIsDrawnAgain() {
        var axes = Axes(), input = Input()
        XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: .day))
        XCTAssertEqual(update(&axes, input), .none)
        XCTAssertEqual(axes.redraws, 1)

        input.range = 0.25...1
        XCTAssertEqual(update(&axes, input), .draw(vertical: nil, labelFormat: .day))
        XCTAssertEqual(update(&axes, input), .none)
        XCTAssertEqual(axes.redraws, 2)

        let gridChanges: [(inout Input) -> Void] = [
            { $0.left = 0...200 }, { $0.right = 0...10 }, { $0.leftTicks = [] }, { $0.rightTicks = [ChartYTick(value: 5, normalizedY: 0.5, label: "5")] },
            { $0.type = .step }, { $0.options.dualAxis = true }, { $0.options.currency = "TON" },
        ]
        for change in gridChanges {
            change(&input)
            XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: nil))
            XCTAssertEqual(update(&axes, input), .none)
        }
        XCTAssertEqual(axes.redraws, 9)

        input.plotRect.size.width = 320
        XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: .day))
        XCTAssertEqual(axes.redraws, 10)
    }

    func testTheGridFollowsTheFirstSeriesOnly() {
        var axes = Axes(), input = Input()
        _ = update(&axes, input)
        input.visible = [true, false]
        XCTAssertEqual(update(&axes, input), .none)
        input.visible = []
        XCTAssertEqual(update(&axes, input), .none)
        input.visible = [false, true]
        XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input, leftVisible: false), labelFormat: nil))
    }

    func testLabelsLiveAsLongAsTheirStyle() {
        var axes = Axes(), input = Input()
        _ = update(&axes, input)
        axes.keep("Jan 6", at: 5)
        input.range = 0.5...1
        input.left = 0...7
        _ = update(&axes, input)
        XCTAssertEqual(axes.label(at: 5), "Jan 6")
        XCTAssertNil(axes.label(at: 6))

        for change: (inout Input) -> Void in [{ $0.theme = 2 }, { $0.scale = 1 }, { $0.space = "P3" }] {
            axes.keep("Jan 6", at: 5)
            change(&input)
            XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: .day))
            XCTAssertNil(axes.label(at: 5))
        }
        axes.keep("Jan 6", at: 5)
        input.options.xFormat = .hour
        XCTAssertEqual(update(&axes, input), .draw(vertical: nil, labelFormat: .hour))
        XCTAssertNil(axes.label(at: 5))
    }

    func testAFullLabelStoreStartsOver() {
        var axes = Axes()
        for tick in 0..<128 { axes.keep("\(tick)", at: tick) }
        XCTAssertEqual(axes.label(at: 0), "0")
        XCTAssertEqual(axes.label(at: 127), "127")
        axes.keep("128", at: 128)
        XCTAssertEqual(axes.label(at: 128), "128")
        XCTAssertNil(axes.label(at: 0))
        XCTAssertNil(axes.label(at: 127))
        axes.keep("0", at: 0)
        XCTAssertEqual(axes.label(at: 128), "128")
    }

    func testAPieHidesTheAxesOnceAndForgetsThem() {
        var axes = Axes(), input = Input(), pie = Input()
        pie.type = .pie
        XCTAssertEqual(update(&axes, pie), .none)
        _ = update(&axes, input)
        axes.keep("Jan 6", at: 5)
        XCTAssertEqual(update(&axes, pie), .hide)
        XCTAssertEqual(update(&axes, pie), .none)
        XCTAssertNil(axes.label(at: 5))
        XCTAssertEqual(axes.redraws, 1)
        XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: .day))

        axes.keep("Jan 6", at: 5)
        axes.invalidate()
        XCTAssertNil(axes.label(at: 5))
        XCTAssertEqual(update(&axes, input), .draw(vertical: vertical(input), labelFormat: .day))
        input.range = 0...0.5
        XCTAssertEqual(update(&axes, input), .draw(vertical: nil, labelFormat: .day))
    }

    func testTicksFollowTheVisibleRangeAndThePlotWidth() {
        var axes = Axes(), input = Input()
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [5, 13, 21, 29])
        input.range = 0...0.5
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [1, 5, 9, 13, 17])
        input.left = 0...3
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [1, 5, 9, 13, 17])

        input.range = 0...1
        input.plotRect.size.width = 365
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [1, 5, 9, 13, 17, 21, 25, 29])
        var bars = Axes()
        input.type = .bars
        _ = update(&bars, input)
        XCTAssertEqual(bars.ticks, [5, 13, 21, 29])

        input.type = .line
        input.range = 0.5...1
        input.plotRect = CGRect(x: 0, y: 0, width: 300, height: 150)
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [17, 21, 25, 29])
        input.plotRect.origin.x = 80
        _ = update(&axes, input)
        XCTAssertEqual(axes.ticks, [13, 17, 21, 25, 29])
    }

    func testLabelsFillSlotsWithoutGapsAndAreMadeOnce() {
        var axes = Axes(), input = Input()
        input.plotRect.size.width = 900
        _ = update(&axes, input)
        let ticks = axes.ticks
        XCTAssertGreaterThan(ticks.count, 3)
        let missing = data.x[ticks[1]]
        var made: [Double] = [], slots: [Int] = [], labels: [String] = [], frames: [CGRect] = []
        func place() -> Int {
            (made, slots, labels, frames) = ([], [], [], [])
            return axes.placeLabels(data: data, plotXMin: data.xMin, plotRect: input.plotRect, range: input.range, size: { _ in CGSize(width: 30, height: 12) }, make: {
                made.append($0)
                return $0 == missing ? nil : "\($0)"
            }, place: {
                slots.append($0)
                labels.append($1)
                frames.append($2)
            })
        }
        XCTAssertEqual(place(), ticks.count - 1)
        XCTAssertEqual(made, ticks.map { data.x[$0] })
        XCTAssertEqual(slots, Array(0..<ticks.count - 1))
        let shown = ticks.filter { data.x[$0] != missing }
        XCTAssertEqual(labels, shown.map { "\(data.x[$0])" })
        XCTAssertEqual(frames, shown.map {
            ChartAxisLayout.xTickLabelFrame(value: data.x[$0], plotXMin: data.xMin, xMax: data.xMax, visibleRange: input.range, plotRect: input.plotRect, labelSize: CGSize(width: 30, height: 12))
        })
        XCTAssertEqual(place(), ticks.count - 1)
        XCTAssertEqual(made, [missing])
    }
}
