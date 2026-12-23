@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class ChartTests: XCTestCase {
    private let size = CGSize(width: 400, height: 340)
    private var events: [String] = []

    override func setUp() {
        events = []
    }

    private func open(type: String = "line", count: Int = 5, range: String = "[0.0, 1.0]", bound: Bool = true,
                      chart: [String] = [], preview: [String] = ["minRange: 0.1"]) throws -> Screen {
        let days = (0..<count).map { "\(1_704_067_200 + $0 * 86_400).0" }.joined(separator: ", ")
        let joined = (0..<count).map { "\(($0 + 1) * 10).0" }.joined(separator: ", ")
        let left = (0..<count).map { "\(($0 + 1) * 5).0" }.joined(separator: ", ")
        let bindings = bound ? ["range: $range", "visible: $visible"] : []
        func call(_ name: String, _ extra: [String]) -> String {
            "\(name)(" + (["type: .\(type)", "series: series", "x: days"] + bindings + extra).joined(separator: ", ") + ")"
        }
        let document = try LoomCompiler.compile("""
        state days = [\(days)]
        state series = [
            ["id": "y0", "name": "Joined", "color": "#34C759", "values": [\(joined)]],
            ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [\(left)]]
        ]
        state range = \(range)
        state visible = ["y0", "y1"]
        VStack(spacing: 0) {
            \(call("Chart", chart)).height(250).fillWidth()
                .onZoom { emit("zoom", x, index) }
                .onZoomOut { emit("zoomOut") }
            \(call("ChartPreview", preview)).height(48).fillWidth()
                .onChange { emit("range", newValue) }
            ChartLegend(series: series\(bound ? ", visible: $visible" : "")).fillWidth()
                .onChange { emit("visible", newValue) }
        }
        """)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.emitted = { [weak self] name, args in
            self?.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        events = []
        return screen
    }

    private func tap(_ screen: Screen, _ point: CGPoint) {
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
    }

    private func drag(_ screen: Screen, from start: CGPoint, through points: [CGPoint]) {
        screen.down(start, button: 0, clicks: 1, modifiers: 0)
        for point in points { screen.move(point, held: true) }
        screen.up(points.last ?? start, button: 0, clicks: 1, modifiers: 0)
    }

    private func list(_ event: String) -> [String]? {
        guard let line = events.last(where: { $0.hasPrefix(event + " ") }) else { return nil }
        return line.dropFirst(event.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: "[]")).components(separatedBy: ", ").filter { !$0.isEmpty }
    }

    private var range: [Double]? { list("range")?.compactMap(Double.init) }
    private var visible: [String]? { list("visible") }

    private func assertRange(_ expected: [Double], line: UInt = #line) {
        guard let range else { return XCTFail("no range written", line: line) }
        XCTAssertEqual(range.count, 2, line: line)
        for (actual, wanted) in zip(range, expected) { XCTAssertEqual(actual, wanted, accuracy: 1e-6, line: line) }
    }

    private func preview(_ fraction: Double) -> CGPoint { CGPoint(x: 16 + 368 * fraction, y: 274) }

    private func chipFrame(_ index: Int) throws -> CGRect {
        let type = try Typesetter(palette: Palette(file: nil, name: "Day"), images: Images(icons: nil, media: nil))
        return type.chips(["Joined", "Left"], width: size.width).frames[index].offsetBy(dx: 0, dy: 298)
    }

    private func chip(_ index: Int) throws -> CGPoint {
        let frame = try chipFrame(index)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    func testRightHandleResizesTheRangeAndKeepsMinRange() throws {
        let screen = try open(range: "[0.2, 0.8]")
        drag(screen, from: preview(0.8), through: [preview(0.9)])
        assertRange([0.2, 0.9])
        drag(screen, from: preview(0.9), through: [preview(0.5), preview(0.0)])
        assertRange([0.2, 0.3])
    }

    func testLeftHandleResizesTheRangeAndKeepsMinRange() throws {
        let screen = try open(range: "[0.2, 0.8]")
        drag(screen, from: preview(0.2), through: [preview(0.1)])
        assertRange([0.1, 0.8])
        drag(screen, from: preview(0.1), through: [preview(0.5), preview(1.0)])
        assertRange([0.7, 0.8])
    }

    func testDraggingTheMiddlePansWithoutResizing() throws {
        let screen = try open(range: "[0.2, 0.8]")
        screen.down(preview(0.5), button: 0, clicks: 1, modifiers: 0)
        screen.move(preview(0.6), held: true)
        assertRange([0.3, 0.9])
        screen.move(preview(1.0), held: true)
        assertRange([0.4, 1.0])
        screen.move(preview(0.0), held: true)
        assertRange([0.0, 0.6])
        screen.up(preview(0.0), button: 0, clicks: 1, modifiers: 0)
    }

    func testDoubleClickResetsTheRange() throws {
        let screen = try open(range: "[0.2, 0.8]")
        screen.down(preview(0.5), button: 0, clicks: 2, modifiers: 0)
        screen.up(preview(0.5), button: 0, clicks: 2, modifiers: 0)
        assertRange([0, 1])
    }

    func testClickingALegendChipHidesTheSeriesButNeverTheLast() throws {
        let screen = try open()
        tap(screen, try chip(0))
        XCTAssertEqual(visible, ["y1"])
        screen.frame(size, scale: 1, time: 2)
        XCTAssertEqual(events.count, 1)
        tap(screen, try chip(1))
        screen.frame(size, scale: 1, time: 3)
        XCTAssertEqual(visible, ["y1"])
        XCTAssertEqual(events.count, 1)
        tap(screen, try chip(0))
        XCTAssertEqual(visible, ["y0", "y1"])
    }

    func testHoldingALegendChipLeavesOnlyThatSeriesThenShowsAllAgain() throws {
        let screen = try open()
        let point = try chip(1)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 0.5)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(visible, ["y1"])
        XCTAssertEqual(events.count, 1)
        screen.frame(size, scale: 1, time: 1)
        screen.down(point, button: 0, clicks: 1, modifiers: 0)
        screen.frame(size, scale: 1, time: 1.5)
        screen.up(point, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(visible, ["y0", "y1"])
        XCTAssertEqual(events.count, 2)
    }

    func testAChipIsHeldWhileThePointerStaysOnIt() throws {
        let frame = try chipFrame(1), start = CGPoint(x: frame.minX + 1, y: frame.midY)
        let inside = CGPoint(x: frame.midX, y: frame.midY), outside = CGPoint(x: frame.minX - 1.5, y: frame.midY)
        for (move, held, released) in [(inside, ["y1"], ["y1"]), (outside, nil, ["y0"])] as [(CGPoint, [String]?, [String])] {
            events = []
            let screen = try open()
            screen.down(start, button: 0, clicks: 1, modifiers: 0)
            screen.move(move, held: true)
            screen.move(start, held: true)
            screen.frame(size, scale: 1, time: 5)
            XCTAssertEqual(visible, held)
            screen.up(start, button: 0, clicks: 1, modifiers: 0)
            XCTAssertEqual(visible, released)
            XCTAssertEqual(events.count, 1)
        }
    }

    func testClickingAZoomableChartFiresOnZoomWithXAndIndex() throws {
        let screen = try open(chart: ["zoomable: true"])
        tap(screen, CGPoint(x: 200, y: 100))
        XCTAssertEqual(events, ["zoom 1704240000 2"])
        events = []
        tap(screen, CGPoint(x: 384, y: 100))
        XCTAssertEqual(events, ["zoom 1704412800 4"])
    }

    func testClickingTheTooltipOpensTheDayItNames() throws {
        let screen = try open(chart: ["zoomable: true"])
        screen.move(CGPoint(x: 200, y: 100), held: false)
        screen.frame(size, scale: 1, time: 1)
        let chart = ChartState.of(try XCTUnwrap(screen.runtime.root.children.first { $0.kind == .chart }))
        let tooltip = try XCTUnwrap(chart.tooltip), point = CGPoint(x: tooltip.minX + 4, y: tooltip.midY)
        XCTAssertLessThan(point.x, 150)
        screen.move(point, held: false)
        tap(screen, point)
        XCTAssertEqual(events, ["zoom 1704240000 2"])
        events = []
        screen.frame(size, scale: 1, time: 2)
        screen.move(CGPoint(x: 384, y: 300), held: false)
        screen.frame(size, scale: 1, time: 3)
        XCTAssertNil(chart.tooltip)
        tap(screen, point)
        XCTAssertNotEqual(events, ["zoom 1704240000 2"])
    }

    func testALoadingOrFailedChartTakesNoClicks() throws {
        for reason in ["loading: true", "error: \"No data\""] {
            let screen = try open(chart: ["zoomable: true", reason])
            tap(screen, CGPoint(x: 200, y: 100))
            XCTAssertEqual(events, [], reason)
        }
    }

    func testClickingAnyPartOfABarZoomsIntoThatBar() throws {
        for type in ["bars", "stackedBars"] {
            let screen = try open(type: type, count: 7, chart: ["zoomable: true"])
            for index in 0..<7 {
                for part in [0.1, 0.4, 0.6, 0.9] { tap(screen, CGPoint(x: 16 + 368 * (Double(index) + part) / 7, y: 100)) }
                XCTAssertEqual(events, [String](repeating: "zoom \(1_704_067_200 + index * 86_400) \(index)", count: 4), type)
                events = []
            }
        }
    }

    func testDraggingAcrossTheChartDoesNotZoom() throws {
        let screen = try open(chart: ["zoomable: true"])
        drag(screen, from: CGPoint(x: 100, y: 100), through: [CGPoint(x: 200, y: 100), CGPoint(x: 300, y: 100)])
        drag(screen, from: CGPoint(x: 200, y: 100), through: [CGPoint(x: 300, y: 100), CGPoint(x: 200, y: 100)])
        XCTAssertEqual(events, [])
    }

    func testChartWithoutZoomableIgnoresClicks() throws {
        let screen = try open()
        tap(screen, CGPoint(x: 200, y: 100))
        XCTAssertEqual(events, [])
    }

    func testZoomOutPillFiresOnZoomOutAndPlotClicksDoNotZoomAgain() throws {
        let screen = try open(chart: ["zoomable: true", "zoomed: true"])
        tap(screen, CGPoint(x: 200, y: 100))
        XCTAssertEqual(events, [])
        tap(screen, CGPoint(x: 24, y: 20))
        XCTAssertEqual(events, ["zoomOut"])
    }

    func testPercentChartZoomsIntoAPieAndBack() throws {
        let screen = try open(type: "percent", count: 10, range: "[0.0, 0.5]", chart: ["zoomToPie: true"])
        tap(screen, CGPoint(x: 200, y: 100))
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(events, [])
        tap(screen, preview(0.97))
        XCTAssertEqual(range, nil)
        tap(screen, CGPoint(x: 24, y: 20))
        XCTAssertEqual(events, [])
        screen.frame(size, scale: 1, time: 2)
        tap(screen, preview(0.97))
        assertRange([0.5, 1])
    }

    func testPreviewWithoutBindingsStillMovesTheSiblingChart() throws {
        let screen = try open(bound: false, chart: ["zoomable: true"], preview: [])
        tap(screen, CGPoint(x: 384, y: 100))
        XCTAssertEqual(events, ["zoom 1704412800 4"])
        events = []
        drag(screen, from: preview(1.0), through: [preview(0.5)])
        assertRange([0, 0.5])
        events = []
        tap(screen, CGPoint(x: 384, y: 100))
        XCTAssertEqual(events, ["zoom 1704240000 2"])
    }

    private func legend(width: CGFloat) throws -> Screen {
        let document = try LoomCompiler.compile("""
        state series = [["id": "y0", "name": "A", "values": [1.0, 2.0]], ["id": "y1", "name": "B", "values": [1.0, 2.0]]]
        state visible = ["y0", "y1"]
        ChartLegend(series: series, visible: $visible).fillWidth().onChange { emit("visible", newValue) }
        """)
        let size = CGSize(width: width, height: 120)
        let screen = try Screen(document: document, title: "", size: size, state: [:])
        screen.emitted = { [weak self] name, args in
            self?.events.append(([name] + args.map(\.text)).joined(separator: " "))
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    func testLegendWrapsInANarrowWindow() throws {
        tap(try legend(width: 110), CGPoint(x: 30, y: 53))
        XCTAssertEqual(visible, ["y0"])
        events = []
        let wide = try legend(width: 300)
        tap(wide, CGPoint(x: 30, y: 53))
        XCTAssertEqual(events, [])
        tap(wide, CGPoint(x: 30, y: 15))
        XCTAssertEqual(visible, ["y1"])
    }

    private func previewShot(_ type: String, visible: [String]) throws -> Data {
        let document = try LoomCompiler.compile("""
        state days = [1704067200.0, 1704153600.0, 1704240000.0]
        state series = [
            ["id": "y0", "name": "Joined", "color": "#34C759", "values": [10.0, 50.0, 20.0]],
            ["id": "y1", "name": "Left", "color": "#FF3B30", "values": [20.0, 40.0, 10.0]],
            ["id": "y2", "name": "Banned", "color": "#2481CC", "values": [30.0, 25.0, 30.0]]
        ]
        state visible = []
        ChartPreview(type: .\(type), series: series, x: days, visible: $visible).fillWidth()
        """)
        let screen = try Screen(document: document, title: "", size: CGSize(width: 300, height: 48), state: ["visible": .list(visible.map { .string($0) })])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["preview.loom", "--shot", file.path])))
        return try Data(contentsOf: file)
    }

    func testGroupedBarPreviewFitsTheVisibleStack() throws {
        let all = try previewShot("bars", visible: ["y0", "y1", "y2"]), filtered = try previewShot("bars", visible: ["y0", "y2"])
        XCTAssertEqual(all, try previewShot("stackedBars", visible: ["y0", "y1", "y2"]))
        XCTAssertEqual(filtered, try previewShot("stackedBars", visible: ["y0", "y2"]))
        XCTAssertNotEqual(filtered, all)
    }

    func testBarsOfGroupedAndStackedChartsFitThePlot() {
        let days = (0..<7).map { 1_704_067_200 + Double($0) * 86_400 }
        let data = ChartData(x: days, series: [
            ChartSeries(id: "y0", name: "Joined", color: nil, darkColor: nil, values: [40, 80, 60, 100, 20, 90, 70]),
            ChartSeries(id: "y1", name: "Left", color: nil, darkColor: nil, values: [10, 30, 90, 20, 50, 40, 60])
        ])
        for type in [ChartType.bars, .stackedBars] {
            let plane = ChartPlane(data, type, size: CGSize(width: 368, height: 175), scale: 2, range: 0...1, left: 0...200, right: nil, weights: [1, 1])
            let rects = plane.shapes(ChartShapes()).flatMap { shape -> [CGRect] in
                guard case let .bars(rects) = shape.path else { return [] }
                return rects
            }
            XCTAssertEqual(rects.count, 14, "\(type)")
            for rect in rects {
                XCTAssertGreaterThanOrEqual(rect.minX, 0, "\(type)")
                XCTAssertLessThanOrEqual(rect.maxX, plane.size.width + 0.5, "\(type)")
                XCTAssertGreaterThanOrEqual(rect.minY, 0, "\(type)")
                XCTAssertLessThanOrEqual(rect.maxY, plane.size.height + 0.5, "\(type)")
            }
        }
    }

    func testHoveringAColumnLightsOnlyItsBars() {
        let data = ChartData(x: [1, 2, 3], series: [
            ChartSeries(id: "y0", name: "Joined", color: nil, darkColor: nil, values: [40, 80, 60]),
            ChartSeries(id: "y1", name: "Left", color: nil, darkColor: nil, values: [10, 30, 90])
        ])
        let plane = ChartPlane(data, .bars, size: CGSize(width: 300, height: 100), scale: 2, range: 0...1, left: 0...100, right: nil, weights: [1, 1])
        let layout = ChartShapes(), plain = plane.shapes(layout), hovered = plane.shapes(layout, hovered: 1)
        XCTAssertEqual(plain.map(\.path), hovered.map(\.path))
        XCTAssertEqual(plain.compactMap(\.highlight), [])
        XCTAssertEqual(hovered.compactMap(\.highlight), plain.compactMap { shape in
            guard case let .bars(rects) = shape.path else { return nil }
            return .bars([rects[1]])
        })
        XCTAssertEqual(hovered.count, 2)
    }
}
