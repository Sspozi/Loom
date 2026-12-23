import XCTest
@testable import LoomCore

final class ChartAppearanceTests: XCTestCase {
    func testLightAndDarkColors() {
        let light = ChartColors(dark: false), dark = ChartColors(dark: true)
        XCTAssertEqual(light.gridLine, ChartTint(0x182D3B, 0.10))
        XCTAssertEqual(dark.gridLine, ChartTint(0x8596AB, 0.20))
        XCTAssertEqual(light.previewFrame, ChartTint(0xCAD4DE, 1))
        XCTAssertEqual(dark.previewHandle, ChartTint(0x000000, 0.34))
        XCTAssertEqual(light.tooltipOpacity, 0.96)
        XCTAssertEqual(dark.tooltipOpacity, 0.94)
    }

    func testSeriesWithoutAColorCycleThroughTheList() {
        XCTAssertEqual(ChartColors.fallbackSeries(0), ChartTint(0x3497ED))
        XCTAssertEqual(ChartColors.fallbackSeries(7), ChartTint(0xFF2D55))
        XCTAssertEqual(ChartColors.fallbackSeries(8), ChartColors.fallbackSeries(0))
        XCTAssertEqual(Set((0..<8).map { ChartColors.fallbackSeries($0).rgb }).count, 8)
    }

    func testASeriesTakesItsDarkColorThenItsColorThenTheList() {
        func ink(_ color: ColorRef?, _ darkColor: ColorRef?, at index: Int = 1, dark: Bool) -> String {
            let series = ChartSeries(id: "a", name: "A", color: color, darkColor: darkColor, values: [])
            return ChartColors.ink(of: series, at: index, dark: dark, resolve: { ref -> String? in
                guard case let .token(name) = ref, name != "unknown" else { return nil }
                return name
            }, tint: { String($0.rgb, radix: 16) })
        }
        XCTAssertEqual(ink(.token("day"), .token("night"), dark: false), "day")
        XCTAssertEqual(ink(.token("day"), .token("night"), dark: true), "night")
        XCTAssertEqual(ink(.token("day"), nil, dark: true), "day")
        XCTAssertEqual(ink(.token("day"), .token("unknown"), dark: true), "day")
        XCTAssertEqual(ink(nil, .token("night"), dark: false), "f34c44")
        XCTAssertEqual(ink(.token("unknown"), nil, dark: true), "f34c44")
        XCTAssertEqual(ink(nil, nil, at: 8, dark: true), "3497ed")
    }

    func testToncoinIsAnOutlineWithAStem() throws {
        let icon = try XCTUnwrap(ChartCurrencyIcon(currency: "TON"))
        XCTAssertEqual(icon.paint, .stroke(width: 1.1))
        XCTAssertEqual(icon.outlines.count, 2)
        XCTAssertEqual(icon.outlines[0].last, .close)
        XCTAssertEqual(icon.outlines[1], [.move(CGPoint(x: 4, y: 1)), .line(CGPoint(x: 4, y: 7.3))])
    }

    func testStarHasTenCornersAroundItsCenter() throws {
        let icon = try XCTUnwrap(ChartCurrencyIcon(currency: "XTR"))
        XCTAssertEqual(icon.paint, .fill(ChartTint(0xFFAA00)))
        let corners = icon.outlines.joined().compactMap { step -> CGPoint? in
            switch step {
            case let .move(point), let .line(point): return point
            case .curve, .close: return nil
            }
        }
        XCTAssertEqual(corners.count, 10)
        for (index, corner) in corners.enumerated() {
            XCTAssertEqual(hypot(Double(corner.x) - 4.2, Double(corner.y) - 4.2), index % 2 == 0 ? 4 : 1.75, accuracy: 1e-9)
        }
        XCTAssertEqual(Double(corners[0].y), 0.2, accuracy: 1e-9)
    }

    func testOtherCurrenciesHaveNoIcon() {
        XCTAssertNil(ChartCurrencyIcon(currency: ""))
        XCTAssertNil(ChartCurrencyIcon(currency: "USD"))
    }
}
