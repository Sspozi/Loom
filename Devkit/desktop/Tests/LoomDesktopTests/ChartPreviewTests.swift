@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ChartPreviewTests: XCTestCase {
    private let size = CGSize(width: 332, height: 298)
    private let small = CGSize(width: 300, height: 46)

    private func open(_ type: String, count: Int, scale: Double) throws -> Screen {
        let days = (0..<count).map { "\(1_704_067_200 + $0 * 86_400).0" }.joined(separator: ", ")
        let up = (0..<count).map { "\($0 % 7 + 1).0" }.joined(separator: ", "), down = (0..<count).map { "\(20 - $0 % 5).0" }.joined(separator: ", ")
        let screen = try Screen(document: LoomCompiler.compile("""
        state days = [\(days)]
        state series = [["id": "y0", "name": "Joined", "values": [\(up)]], ["id": "y1", "name": "Left", "values": [\(down)]]]
        state visible = ["y0", "y1"]
        on hide() { visible = ["y0"] }
        on clear() {
            days = []
            series = []
        }
        VStack(spacing: 0) {
            Chart(type: .\(type), series: series, x: days, visible: $visible, zoomToPie: true).height(250).fillWidth()
            ChartPreview(type: .\(type), series: series, x: days, visible: $visible).height(48).fillWidth()
        }
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: scale, time: 0)
        return screen
    }

    private func state(_ screen: Screen, _ kind: NodeKind) throws -> ChartState {
        ChartState.of(try XCTUnwrap(screen.runtime.root.children.first { $0.kind == kind }))
    }

    private func columns(_ shapes: [ChartShape]) throws -> Int {
        switch try XCTUnwrap(shapes.first).path {
        case let .bars(rects): return rects.count
        case let .line(points), let .polygon(points): return points.count
        }
    }

    func testChartsDrawOneColumnForEachPixelOfTheWindow() throws {
        for (scale, most) in [(1.0, 300), (2.0, 600), (3.0, 900)] {
            let screen = try open("stackedBars", count: 1_000, scale: scale)
            let chart = try columns(state(screen, .chart).plot(CGSize(width: 332, height: 250)).shapes(hovered: nil))
            let preview = try columns(XCTUnwrap(state(screen, .chartPreview).miniature(small)).shapes)
            for count in [chart, preview] {
                XCTAssertLessThanOrEqual(count, most + 1, "scale \(scale)")
                XCTAssertGreaterThan(count, most / 3, "scale \(scale)")
            }
        }
    }

    func testAWindowMovedToASharperDisplayRedrawsItsCharts() throws {
        let screen = try open("stackedBars", count: 1_000, scale: 1)
        let preview = try state(screen, .chartPreview), before = try columns(XCTUnwrap(preview.miniature(small)).shapes)
        screen.frame(size, scale: 2, time: 1)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.scale, 2)
        XCTAssertGreaterThan(try columns(XCTUnwrap(preview.miniature(small)).shapes), before)
        XCTAssertEqual(try state(screen, .chart).plot(CGSize(width: 332, height: 250)).plane.scale, 2)
    }

    func testAHiddenSeriesLeavesTheMiniature() throws {
        let screen = try open("line", count: 10, scale: 1), preview = try state(screen, .chartPreview)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).shapes.map(\.seriesIndex), [0, 1])
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.left, 1...20)
        _ = screen.runtime.handle("hide", [])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).shapes.map(\.seriesIndex), [0])
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.left, 1...7)
    }

    func testTheMiniatureOfAPieShowsTheDaysAroundItAndThenAllAgain() throws {
        let screen = try open("percent", count: 30, scale: 1), preview = try state(screen, .chartPreview)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.type, .percent)
        preview.show(ChartPieZoom(around: 10, in: preview.data))
        let days = try XCTUnwrap(preview.zoom).data.count, zoomed = try XCTUnwrap(preview.miniature(small))
        XCTAssertEqual(zoomed.plane.type, .stackedBars)
        XCTAssertEqual(zoomed.plane.data.count, days)
        XCTAssertLessThan(days, 30)
        preview.show(nil)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.type, .percent)
        XCTAssertEqual(try XCTUnwrap(preview.miniature(small)).plane.data.count, 30)
    }

    func testAPreviewWithoutDataOrRoomDrawsNothing() throws {
        let screen = try open("line", count: 10, scale: 1), preview = try state(screen, .chartPreview)
        XCTAssertNil(preview.miniature(CGSize(width: 1, height: 46)))
        XCTAssertNotNil(preview.miniature(small))
        _ = screen.runtime.handle("clear", [])
        screen.frame(size, scale: 1, time: 1)
        XCTAssertNil(preview.miniature(small))
    }
}
