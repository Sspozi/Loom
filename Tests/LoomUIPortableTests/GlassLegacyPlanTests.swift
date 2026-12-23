import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class GlassLegacyPlanTests: XCTestCase {
    func testAppearanceFollowsTheThemeUnlessTheBackdropNamesOne() {
        for theme in [true, false] {
            XCTAssertTrue(LoomGlassAppearance.isDark(["appearance": "dark"], theme: theme))
            XCTAssertFalse(LoomGlassAppearance.isDark(["appearance": "light"], theme: theme))
            XCTAssertEqual(LoomGlassAppearance.isDark(["appearance": "chrome"], theme: theme), theme)
            XCTAssertEqual(LoomGlassAppearance.isDark(["material": "glass"], theme: theme), theme)
            XCTAssertEqual(LoomGlassAppearance.isDark("glass", theme: theme), theme)
            XCTAssertEqual(LoomGlassAppearance.isDark(.null, theme: theme), theme)
        }
    }

    func testOnlyTheCardTintFadesByDefault() {
        let card = LoomLegacyGlassMaterial(["material": "glass"], cornerRadius: 0, themeIsDark: false)
        XCTAssertNil(card.tint)
        XCTAssertEqual(card.tintAlpha, 0.3)
        XCTAssertEqual(LoomLegacyGlassMaterial(["tint": .null, "tintAlpha": 0.8], cornerRadius: 0, themeIsDark: false).tintAlpha, 0.8)
        let tinted = LoomLegacyGlassMaterial(["tint": "accent"], cornerRadius: 0, themeIsDark: false)
        XCTAssertEqual(tinted.tint, "accent")
        XCTAssertNil(tinted.tintAlpha)
        XCTAssertEqual(LoomLegacyGlassMaterial(["tint": "accent", "tintAlpha": 0.5], cornerRadius: 0, themeIsDark: false).tintAlpha, 0.5)
    }

    func testRadiusComesFromTheBackdropThenTheElement() {
        func radius(_ backdrop: Value, _ element: CGFloat) -> CGFloat {
            LoomLegacyGlassMaterial(backdrop, cornerRadius: element, themeIsDark: false).radius
        }
        XCTAssertEqual(radius(["radius": 4, "cornerRadius": 5], 6), 4)
        XCTAssertEqual(radius(["cornerRadius": 5], 6), 5)
        XCTAssertEqual(radius(["radius": 0], 6), 0)
        XCTAssertEqual(radius(["material": "glass"], 6), 6)
        XCTAssertEqual(radius(.null, 0), 16)
    }

    func testKeyRoundsColorsAndExpandsGray() {
        let dark = LoomLegacyGlassMaterial(["appearance": "dark"], cornerRadius: 0, themeIsDark: false)
        XCTAssertEqual(dark.key(tintComponents: [0.12345, 0.5, 1, 0.3], shaped: true), LoomGlassKey(dark: true, tint: [0.123, 0.5, 1, 0.3], shaped: true))
        XCTAssertEqual(dark.key(tintComponents: [0.2, 0.3], shaped: false), LoomGlassKey(dark: true, tint: [0.2, 0.2, 0.2, 0.3]))
        XCTAssertEqual(dark.key(tintComponents: [], shaped: false).tint, [])
        XCTAssertEqual(dark.border.rgb, 0xFFFFFF)
        XCTAssertEqual(dark.border.alpha, 0.10)
        let light = LoomLegacyGlassMaterial(.null, cornerRadius: 0, themeIsDark: false)
        XCTAssertEqual(light.border.rgb, 0)
        XCTAssertEqual(light.border.alpha, 0.04)
    }
}
