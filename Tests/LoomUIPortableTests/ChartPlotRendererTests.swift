import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class ChartPlotRendererTests: XCTestCase {
    private final class Shape {
        let isMain = Thread.isMainThread
    }

    private enum Shapes: ChartPathBuilder {
        static func polyline(_ points: [CGPoint], closed: Bool) -> Shape { Shape() }
        static func outline(_ line: Shape, step: Bool) -> Shape { line }
        static func underlay(_ line: Shape, end: CGPoint, start: CGPoint) -> Shape? { nil }
        static func rectangles(_ rects: [CGRect]) -> Shape { Shape() }
        static func rectangle(_ rect: CGRect) -> Shape { Shape() }
    }

    private struct Input {
        var data = ChartData(x: [0, 10, 20, 30, 40], series: [ChartSeries(id: "a", name: "A", color: nil, darkColor: nil, values: [1, 2, 3, 4, 5])])
        var type = ChartType.bars
        var upper = 1.0
        var height: CGFloat = 100
        var hovered: Int?
    }

    private struct Picture {
        let shape: Shape?
        let request: ChartPlotRequest
        let isLate: Bool
    }

    private final class Chart {
        let queue = DispatchQueue(label: "chart-plot")
        private(set) var pictures: [Picture] = []
        private(set) lazy var plot = ChartPlotRenderer<Shapes>(queue: queue) { [weak self] paths, request in
            self?.pictures.append(Picture(shape: paths.first?.path, request: request, isLate: true))
        }

        var uppers: [Double] { pictures.map(\.request.viewport.range.upperBound) }
        var presentedUpper: Double? { plot.presentedViewport?.range.upperBound }

        @discardableResult
        func update(_ input: Input, dragging: Bool = false) -> String {
            var motion = ChartMotion()
            motion.aimWeights(visible: [true])
            switch plot.step(data: input.data, type: input.type, options: ChartOptions(), plotRect: CGRect(x: 16, y: 40, width: 300, height: input.height),
                             scale: 2, viewport: ChartPlotViewport(range: 0...input.upper, left: 0...5, right: nil, leftTicks: [], rightTicks: []),
                             motion: motion, hoveredIndex: input.hovered, themeIdentity: 1) {
            case .keep: return "keep"
            case .clear: return "clear"
            case .pie: return "pie"
            case let .series(request):
                guard let paths = plot.draw(request, offMain: dragging) else { return "later" }
                pictures.append(Picture(shape: paths.first?.path, request: request, isLate: false))
                return "now"
            }
        }
    }

    private func settle(_ queue: DispatchQueue) {
        for _ in 0 ..< 3 {
            queue.sync {}
            let drained = expectation(description: "main queue")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 10)
        }
    }

    func testADragKeepsThePictureUntilTheNextOneIsDrawn() {
        let chart = Chart()
        XCTAssertEqual(chart.update(Input()), "now")
        XCTAssertFalse(chart.plot.isRenderingCurrentEpoch)
        XCTAssertEqual(chart.update(Input(upper: 0.6), dragging: true), "later")
        chart.queue.sync {}
        XCTAssertEqual(chart.update(Input(upper: 0.6)), "keep")
        XCTAssertTrue(chart.plot.isRenderingCurrentEpoch)
        XCTAssertEqual(chart.presentedUpper, 1)
        XCTAssertEqual(chart.uppers, [1])

        settle(chart.queue)
        XCTAssertFalse(chart.plot.isRenderingCurrentEpoch)
        XCTAssertEqual(chart.presentedUpper, 0.6)
        XCTAssertEqual(chart.uppers, [1, 0.6])
        XCTAssertEqual(chart.pictures.map(\.isLate), [false, true])
        XCTAssertEqual(chart.pictures.map(\.shape?.isMain), [true, false])
        XCTAssertEqual(chart.pictures.last?.request.rect, CGRect(x: 16, y: 40, width: 300, height: 100))
    }

    func testADragSkipsTheRangesBetweenTheOneInWorkAndTheLatest() {
        let chart = Chart()
        chart.queue.suspend()
        for upper in [0.9, 0.8, 0.7, 0.6] { XCTAssertEqual(chart.update(Input(upper: upper), dragging: true), "later") }
        chart.queue.resume()
        XCTAssertNil(chart.presentedUpper)
        settle(chart.queue)
        XCTAssertEqual(chart.uppers, [0.9, 0.6])
        XCTAssertEqual(chart.presentedUpper, 0.6)
        chart.update(Input(upper: 0.5), dragging: true)
        settle(chart.queue)
        XCTAssertEqual(chart.uppers, [0.9, 0.6, 0.5])
    }

    func testAPlotDrawnAtOnceReplacesTheOnesOfTheDrag() {
        for next in [Input(upper: 0.6, height: 150), Input(upper: 0.6, hovered: 1), Input(type: .line, upper: 0.6), Input(upper: 0.3)] {
            let chart = Chart()
            chart.queue.suspend()
            for upper in [0.9, 0.6] { chart.update(Input(upper: upper), dragging: true) }
            XCTAssertEqual(chart.update(next), "now")
            XCTAssertFalse(chart.plot.isRenderingCurrentEpoch)
            XCTAssertEqual(chart.presentedUpper, next.upper)
            chart.queue.resume()
            settle(chart.queue)
            XCTAssertEqual(chart.uppers, [next.upper])
            XCTAssertEqual(chart.presentedUpper, next.upper)
            chart.update(Input(upper: 0.2), dragging: true)
            settle(chart.queue)
            XCTAssertEqual(chart.uppers, [next.upper, 0.2])
        }
    }

    func testAPieAnEmptyPlotAndAForgottenOneDropThePictureInWork() {
        let ends: [(name: String, end: (Chart) -> Void)] = [
            ("pie", { XCTAssertEqual($0.update(Input(type: .pie)), "pie") }), ("empty", { XCTAssertEqual($0.update(Input(data: .empty)), "clear") }),
            ("forgotten", { $0.plot.forget() }), ("reset", { $0.plot.reset() }),
        ]
        for (name, end) in ends {
            let chart = Chart()
            chart.update(Input())
            chart.update(Input(upper: 0.6), dragging: true)
            end(chart)
            XCTAssertNil(chart.presentedUpper, name)
            XCTAssertFalse(chart.plot.isRenderingCurrentEpoch, name)
            chart.update(Input(upper: 0.4), dragging: true)
            settle(chart.queue)
            XCTAssertEqual(chart.uppers, [1, 0.4], name)
        }
    }

    func testAForgottenPlotIsDrawnAgainFromTheSameBarsAndNewDataFromNewOnes() {
        let chart = Chart()
        chart.update(Input())
        XCTAssertEqual(chart.update(Input()), "keep")
        chart.plot.forget()
        XCTAssertEqual(chart.update(Input()), "now")
        chart.plot.reset()
        XCTAssertEqual(chart.update(Input()), "now")
        let bars = chart.pictures.map(\.shape)
        XCTAssertNotNil(bars[0])
        XCTAssertTrue(bars[0] === bars[1])
        XCTAssertFalse(bars[1] === bars[2])
    }

    func testTheBarsOfADragAreNotSharedWithTheMainThreadWhileTheyAreDrawn() {
        let chart = Chart()
        chart.update(Input())
        chart.update(Input(hovered: 1))
        chart.queue.suspend()
        chart.update(Input(upper: 0.6), dragging: true)
        chart.update(Input(hovered: 2))
        chart.update(Input(hovered: 3))
        chart.queue.resume()
        settle(chart.queue)
        chart.update(Input(hovered: 4))
        chart.update(Input())
        let bars = chart.pictures.map(\.shape)
        XCTAssertEqual(bars.compactMap { $0 }.count, 6)
        XCTAssertTrue(bars[0] === bars[1])
        XCTAssertFalse(bars[1] === bars[2])
        XCTAssertFalse(bars[2] === bars[3])
        XCTAssertFalse(bars[1] === bars[4])
        XCTAssertTrue(bars[4] === bars[5])
    }

    func testTheQueueDoesNotKeepAClosedChart() throws {
        var chart: Chart? = Chart()
        weak var plot: ChartPlotRenderer<Shapes>?
        plot = chart?.plot
        let queue = try XCTUnwrap(chart?.queue)
        queue.suspend()
        chart?.update(Input(), dragging: true)
        XCTAssertNotNil(plot)
        chart = nil
        XCTAssertNil(plot)
        queue.resume()
        settle(queue)
    }
}
