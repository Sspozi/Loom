import Foundation
import LoomCore
import XCTest

final class ChartLegendChipTests: XCTestCase {
    private func chips(_ names: [String], visible: [Bool], width: CGFloat = 200, glass: Bool = true, dark: Bool = false) -> [ChartLegendChip] {
        let series = names.map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }
        return ChartLegendChip.all(for: series, visible: visible, width: width, glass: glass, dark: dark) { CGFloat($0.count) * 8 }
    }

    func testGlassChips() {
        let light = chips(["Joined", "Left"], visible: [true, false])
        XCTAssertEqual(light.map(\.title), ["✓ Joined", "Left"])
        XCTAssertEqual(light.map(\.frame), [CGRect(x: 16, y: 0, width: 88, height: 30), CGRect(x: 112, y: 0, width: 72, height: 30)])
        XCTAssertEqual(light.map(\.cornerRadius), [15, 15])
        XCTAssertEqual(light.map(\.isFilled), [true, false])
        XCTAssertEqual(light.map(\.borderWidth), [1, 1])
        XCTAssertEqual(light.map(\.border), [.white(0.38), .series(0.55)])
        XCTAssertEqual(light.map(\.text), [.white(1), .series(1)])
        XCTAssertEqual(light[0].sheen?.frame, CGRect(x: 1, y: 1, width: 86, height: 28))
        XCTAssertEqual(light[0].sheen?.cornerRadius, 14)
        XCTAssertNil(light[1].sheen)
        XCTAssertEqual(chips(["Joined", "Left"], visible: [true, false], dark: true).map(\.border), [.white(0.22), .series(0.55)])
    }

    func testTheSheenFadesOutAboveTheLowerEdge() {
        XCTAssertEqual(ChartLegendChip.Sheen.stops.map(\.at), [0, 0.6, 1])
        XCTAssertEqual(ChartLegendChip.Sheen.stops.map(\.alpha), [0.24, 0, 0])
        XCTAssertEqual(ChartLegendChipLayout.fontSize, 14)
    }

    func testClassicChips() {
        let classic = chips(["Joined", "Left"], visible: [true, false], glass: false, dark: true)
        XCTAssertEqual(classic.map(\.title), ["✓ Joined", "Left"])
        XCTAssertEqual(classic.map(\.cornerRadius), [6, 6])
        XCTAssertEqual(classic.map(\.isFilled), [true, false])
        XCTAssertEqual(classic.map(\.borderWidth), [0, 1])
        XCTAssertEqual(classic.map(\.border), [.series(1), .series(1)])
        XCTAssertEqual(classic.map(\.text), [.white(1), .series(1)])
        XCTAssertTrue(classic.allSatisfy { $0.sheen == nil })
    }

    func testChipsWrapAndLongNamesAreCut() {
        let wrapped = chips(["Joined", "Left", "A very long series name"], visible: [false, false])
        XCTAssertEqual(wrapped.map(\.isFilled), [false, false, true])
        XCTAssertEqual(wrapped[2].title, "✓ A very long ser…")
        XCTAssertEqual(wrapped[2].frame, CGRect(x: 16, y: 38, width: 168, height: 30))
    }

    func testChipsUseTheFittedTitleFromTheFrameMeasurement() {
        let names = ["Joined", "A very long series name", "🇮🇹 Café"]
        let series = names.map { ChartSeries(id: $0, name: $0, color: nil, darkColor: nil, values: []) }
        for width: CGFloat in [240, 104, 72, 240] {
            var measurements: [String] = []
            let layout = ChartLegendLayout.frames(width: width, titles: names) { text in
                measurements.append(text)
                return CGFloat(text.count) * 8
            }
            var rendered: [String] = []
            let chips = ChartLegendChip.all(for: series, visible: [false, true], width: width, glass: false, dark: false) { text in
                rendered.append(text)
                return CGFloat(text.count) * 8
            }
            XCTAssertEqual(rendered, measurements)
            XCTAssertEqual(rendered.filter { names.contains($0) }, names)
            XCTAssertEqual(chips.map(\.frame), layout.frames)
            let titles = names.map { name in ChartLegendLayout.fittedTitle(name, width: width) { CGFloat($0.count) * 8 } }
            XCTAssertEqual(chips.map(\.title), [titles[0], "✓ " + titles[1], "✓ " + titles[2]])
        }
    }

    func testTheSheenOfATinyChipHasNoNegativeSize() {
        let chip = ChartLegendChip(title: "", frame: CGRect(x: 0, y: 0, width: 1, height: 1), isOn: true, glass: true, dark: false)
        XCTAssertEqual(chip.sheen?.frame, CGRect(x: 1, y: 1, width: 0, height: 0))
    }

    func testOneSeriesNeedsNoLegend() {
        XCTAssertTrue(chips([], visible: []).isEmpty)
        XCTAssertTrue(chips(["Joined"], visible: [true]).isEmpty)
        XCTAssertTrue(chips(["Joined", "Left"], visible: [true, true], width: 1).isEmpty)
        XCTAssertEqual(chips(["Joined", "Left"], visible: [true, true], width: 1.5).count, 2)
    }
}
