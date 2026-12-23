@testable import LoomUI
import XCTest

final class ThemeBackendPolicyTests: XCTestCase {
    func testNamedSystemPalette() {
        let palette = LoomThemeBackendPolicy.systemColors(blue: 1, teal: 2, orange: 3, yellow: 4)
        XCTAssertEqual(palette, ["systemBlue": 1, "systemTeal": 2, "systemOrange": 3, "systemYellow": 4])
    }

    func testBrightnessPassesUnclampedProductToBackend() {
        XCTAssertEqual(LoomThemeBackendPolicy.brightness(0.75, amount: 2), 1.5)
        XCTAssertEqual(LoomThemeBackendPolicy.brightness(0.5, amount: 0.25), 0.125)
    }
}
