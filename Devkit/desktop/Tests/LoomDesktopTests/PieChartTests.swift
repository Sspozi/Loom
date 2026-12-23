@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class PieChartTests: XCTestCase {
    private let size = CGSize(width: 300, height: 200)
    private var picked: [String] = []

    private func open(_ extra: String = "") throws -> (screen: Screen, chart: Element) {
        let source = """
        state items = [["id": "a", "count": 50, "color": "#FF3B30", "badge": "Photos"], ["id": "b", "count": 30, "color": "#34C759"], ["id": "c", "count": 20, "color": "#007AFF"]]
        state total = "1.2 GB"
        on more() { items = [["id": "a", "count": 10, "color": "#FF3B30"], ["id": "b", "count": 30, "color": "#34C759"]]; total = "1.3 GB" }
        ZStack { PieChart(items, text: total).frame(width: 300, height: 200).onChange { emit("picked", newValue) }\(extra) }
        """
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        screen.emitted = { [weak self] _, args in
            self?.picked.append(args.map(\.text).joined())
            return true
        }
        screen.frame(size, scale: 2, time: 0)
        return (screen, try XCTUnwrap(screen.runtime.root.firstPie))
    }

    private func settle(_ screen: Screen, from time: Double = 0, to end: Double = 4) {
        for step in 1...Int((end - time) * 60) { screen.frame(size, scale: 2, time: time + Double(step) / 60) }
    }

    private func point(_ chart: PieChart, _ index: Int) -> CGPoint {
        let angle = chart.sectors[index].middle
        return CGPoint(x: 150 + cos(angle) * 65, y: 100 + sin(angle) * 65)
    }

    func testSlicesCountUpFromTheirMean() throws {
        let (screen, element) = try open(), chart = PieChart.of(element)
        XCTAssertEqual(chart.sectors.count, 3)
        XCTAssertTrue(chart.sectors.allSatisfy { abs($0.count - 33) <= 1 })
        XCTAssertTrue(chart.isMoving(at: 0))
        settle(screen)
        XCTAssertEqual(chart.sectors.map(\.count), [50, 30, 20])
        XCTAssertEqual(chart.total, 100)
        XCTAssertFalse(chart.isMoving(at: 4))
        _ = screen.runtime.handle("more", [])
        screen.frame(size, scale: 2, time: 4)
        let counts = chart.sectors.map(\.count)
        XCTAssertEqual(counts[1], 30)
        XCTAssertTrue((11..<50).contains(counts[0]))
        XCTAssertNotNil(chart.roll)
        settle(screen, from: 4, to: 8)
        XCTAssertEqual(chart.sectors.map(\.count), [10, 30])
        XCTAssertNil(chart.roll)
    }

    func testHoverShrinksTheOtherSlicesAndShowsTheBadge() throws {
        let (screen, element) = try open(), chart = PieChart.of(element)
        settle(screen)
        screen.move(point(chart, 0), held: false)
        settle(screen, from: 4, to: 5)
        XCTAssertEqual(chart.hovered, "a")
        XCTAssertEqual(chart.sectors.map(\.radius), [91, 86, 86])
        XCTAssertEqual(chart.bubble?.badge, .string("Photos"))
        XCTAssertEqual(chart.fade.value(at: 5), 1)
        screen.move(point(chart, 1), held: false)
        settle(screen, from: 5, to: 6)
        XCTAssertEqual(chart.sectors.map(\.radius), [86, 91, 86])
        XCTAssertNil(chart.bubble)
        screen.move(CGPoint(x: 150, y: 100), held: false)
        settle(screen, from: 6, to: 7)
        XCTAssertNil(chart.hovered)
        XCTAssertEqual(chart.sectors.map(\.radius), [91, 91, 91])
    }

    func testSlicesThatGrowUnderAStillPointerTakeOverTheHover() throws {
        let (screen, element) = try open(), chart = PieChart.of(element)
        let angle = CGFloat.pi / 3 + 2 * .pi * 0.4
        screen.move(CGPoint(x: 150 + cos(angle) * 65, y: 100 + sin(angle) * 65), held: false)
        screen.frame(size, scale: 2, time: 0)
        XCTAssertEqual(chart.hovered, "b")
        settle(screen)
        XCTAssertEqual(chart.hovered, "a")
        XCTAssertEqual(chart.sectors.map(\.radius), [91, 86, 86])
        XCTAssertFalse(chart.isMoving(at: 4))
    }

    func testParticlesStandStillInAnInactiveWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data(#"<svg viewBox="0 0 40 40" width="40" height="40"><circle cx="20" cy="20" r="20"/></svg>"#.utf8).write(to: folder.appendingPathComponent("star.svg"))
        let file = folder.appendingPathComponent("pie.loom")
        try Data(#"PieChart([["id": "a", "count": 3, "color": "red", "particle": "star"], ["id": "b", "count": 1, "color": "blue"]], text: "4").frame(width: 300, height: 200)"#.utf8).write(to: file)
        let screen = try Screen(Options([file.path, "--icons", folder.path]))
        var isActive = true
        screen.painter.glass.keyWindow = { isActive }
        settle(screen)
        let chart = PieChart.of(try XCTUnwrap(screen.runtime.root.firstPie))
        XCTAssertEqual(screen.painter.wake, 1.0 / 60)
        let moving = chart.drift
        screen.frame(size, scale: 2, time: 4.5)
        XCTAssertNotEqual(chart.drift, moving)
        isActive = false
        screen.frame(size, scale: 2, time: 5)
        XCTAssertNil(screen.painter.wake)
        isActive = true
        screen.frame(size, scale: 2, time: 65)
        XCTAssertEqual(screen.painter.wake, 1.0 / 60)
        var drift = chart.drift
        XCTAssertEqual(drift.time(at: 65, runs: true), 4.5, accuracy: 0.001)
    }

    func testAClickPicksTheSliceAndHidesItsBadge() throws {
        let (screen, element) = try open(), chart = PieChart.of(element)
        settle(screen)
        let p = point(chart, 0)
        screen.move(p, held: false)
        settle(screen, from: 4, to: 5)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.up(p, button: 0, clicks: 1, modifiers: 0)
        settle(screen, from: 5, to: 6)
        XCTAssertEqual(picked, ["a"])
        XCTAssertNil(chart.bubble)
        screen.move(CGPoint(x: p.x + 1, y: p.y), held: false)
        settle(screen, from: 6, to: 7)
        XCTAssertNotNil(chart.bubble)
        let hole = CGPoint(x: 150, y: 100)
        screen.down(hole, button: 0, clicks: 1, modifiers: 0)
        screen.up(hole, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(picked, ["a"])
    }

    func testADisabledChartRunsOnlyItsTap() throws {
        let (screen, element) = try open(".disabled(true).onTap { emit(\"explain\", \"why\") }")
        settle(screen)
        let p = point(PieChart.of(element), 0)
        screen.down(p, button: 0, clicks: 1, modifiers: 0)
        screen.up(p, button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(picked, ["why"])
    }

    private func total(_ text: String, side: CGFloat = 200) throws -> (line: PieChartTotal<TextBlock>, limit: CGFloat) {
        prepareDesktopText()
        let screen = try Screen(document: LoomCompiler.compile("""
        ZStack { PieChart([["id": "a", "count": 1, "color": "#FF3B30"]], text: "\(text)").frame(width: \(side), height: \(side)) }
        """), title: "", size: size, state: [:])
        screen.frame(size, scale: 2, time: 0)
        let chart = PieChart.of(try XCTUnwrap(screen.runtime.root.firstPie))
        return (chart.fittedTotal(screen.type), chart.layout.innerRadius * 2)
    }

    func testTheTotalFitsTheHoleOfTheRing() throws {
        let short = try total("7 GB")
        XCTAssertEqual(short.line.fontSize, 15)
        XCTAssertEqual(short.line.cells.map(\.text), ["7", " ", "G", "B"])
        XCTAssertEqual(short.line.cells[1].advance, 4)
        let digits = try total("111").line, wide = try total("000").line
        XCTAssertEqual(digits.size.width, wide.size.width)
        let long = try total("123,456 files", side: 100)
        XCTAssertLessThan(long.line.fontSize, 15)
        XCTAssertLessThanOrEqual(long.line.size.width, long.limit)
        let endless = try total(String(repeating: "W", count: 60), side: 60)
        XCTAssertLessThan(endless.line.fontSize, 6)
    }

    func testTheTotalRollsFromTheDigitsThatWereShown() throws {
        prepareDesktopText()
        let (screen, element) = try open(), chart = PieChart.of(element)
        settle(screen)
        XCTAssertNil(chart.roll)
        let before = chart.fittedTotal(screen.type)
        screen.send("more")
        screen.frame(size, scale: 2, time: 4.05)
        let after = chart.fittedTotal(screen.type)
        XCTAssertEqual(after.cells.map(\.text), ["1", ".", "3", " ", "G", "B"])
        let glyphs = try XCTUnwrap(chart.roll).glyphs(at: 4.05).filter { $0.text == "1" }
        XCTAssertEqual(glyphs.map(\.x).first ?? -1, Double(after.cells[0].x), accuracy: 0.01)
        XCTAssertEqual(before.cells[0].x, after.cells[0].x)
        settle(screen, from: 4.05, to: 6)
        XCTAssertNil(chart.roll)
    }

    func testShadeDarkensBothEdgesOfTheRing() {
        XCTAssertEqual(PieChartShade.shade(40), 1)
        XCTAssertEqual(PieChartShade.shade(75), 0)
        XCTAssertEqual(PieChartShade.shade(100), 1, accuracy: 1e-9)
        let bands = PieChartShade.bands(outer: 91)
        XCTAssertEqual(bands.first?.radius, 91)
        XCTAssertEqual(bands.map(\.radius), bands.map(\.radius).sorted(by: >))
        XCTAssertEqual(bands.last?.radius, 50)
        XCTAssertEqual(bands.last?.shade, 1)
        XCTAssertTrue(bands.contains { $0.shade == 0 })
    }

    func testParticlesStayInsideTheirSlice() {
        let sector = PieChartSector(index: 0, count: 1, start: .pi / 3, end: .pi, radius: 90)
        XCTAssertTrue(PieChartShade.holds(sector, angle: 2, distance: 60, reach: 4))
        XCTAssertFalse(PieChartShade.holds(sector, angle: 2, distance: 88, reach: 4))
        XCTAssertFalse(PieChartShade.holds(sector, angle: .pi / 3 + 0.01, distance: 60, reach: 4))
        XCTAssertFalse(PieChartShade.holds(sector, angle: 5, distance: 60, reach: 4))
        let wrapped = PieChartSector(index: 0, count: 1, start: 6, end: 7.2, radius: 90)
        XCTAssertTrue(PieChartShade.holds(wrapped, angle: 0.3, distance: 60, reach: 4))
    }
}

private extension Element {
    var firstPie: Element? { kind == .pieChart ? self : children.lazy.compactMap(\.firstPie).first }
}
