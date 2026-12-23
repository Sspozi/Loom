import LoomCore
import XCTest

final class ChartPreviewChromeTests: XCTestCase {
    func testHandleAppearanceAndVisibility() {
        XCTAssertFalse(ChartPreviewChrome.shouldRenderMiniPlot(isDataEmpty: true, width: 100, height: 40))
        XCTAssertFalse(ChartPreviewChrome.shouldRenderMiniPlot(isDataEmpty: false, width: 1, height: 40))
        XCTAssertTrue(ChartPreviewChrome.shouldRenderMiniPlot(isDataEmpty: false, width: 100, height: 40))

        let glassDark = ChartPreviewChrome.handleAppearance(isGlass: true, isDark: true)
        XCTAssertEqual(glassDark.cornerRadius, 4)
        XCTAssertEqual(glassDark.borderWidth, 0.5)
        XCTAssertEqual(glassDark.borderAlpha, 0.2)
        XCTAssertEqual(glassDark.shadowOpacity, 0.35)
        XCTAssertTrue(glassDark.usesLightBorder)

        let glassLight = ChartPreviewChrome.handleAppearance(isGlass: true, isDark: false)
        XCTAssertEqual(glassLight.borderAlpha, 0.1)
        XCTAssertEqual(glassLight.shadowOpacity, 0.18)
        XCTAssertFalse(glassLight.usesLightBorder)

        let flat = ChartPreviewChrome.handleAppearance(isGlass: false, isDark: false)
        XCTAssertEqual(flat.cornerRadius, 1)
        XCTAssertEqual(flat.borderWidth, 0)
        XCTAssertEqual(flat.shadowOpacity, 0)
    }

    func testHandleBitmapSize() {
        let size = ChartPreviewChrome.handleBitmapSize(handleSize: CGSize(width: 10.2, height: 40), padding: 3, scale: 2)
        XCTAssertEqual(size.pixelWidth, 33)
        XCTAssertEqual(size.pixelHeight, 92)
        XCTAssertEqual(size.logicalWidth, 16.5)
        XCTAssertEqual(size.logicalHeight, 46)
    }
}
