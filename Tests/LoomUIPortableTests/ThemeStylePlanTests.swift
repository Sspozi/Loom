@testable import LoomUI
import XCTest

final class ThemeStylePlanTests: XCTestCase {
    private typealias Plan = LoomThemeStylePlan<UInt32, String, String>

    private func base(
        colors: [String: UInt32] = ["accent": 0x2481cc, "text": 0],
        fontSizes: [String: (CGFloat, String)] = ["body": (13, "medium"), "caption": (11, "regular")],
        nativeFonts: [String: String] = ["body": "Body Face", "caption": "Caption Face"],
        identity: Int = 42,
        isDark: Bool = false,
        colorFilter: LoomColorFilter? = nil,
        fontFamily: String? = "system"
    ) -> Plan.Base {
        Plan.Base(colors: colors, fontSizes: fontSizes, nativeFonts: nativeFonts, identity: identity,
                  isDark: isDark, colorFilter: colorFilter, fontFamily: fontFamily)
    }

    func testOverridesReplaceColorsAndPreserveWeightWhileClearingOnlyOverriddenNativeFonts() {
        let plan = Plan(colors: ["accent": 0x168acd, "highlight": 0xfefefe], fontSizes: ["body": 15, "extra": 18])
        let filter = LoomColorFilter(saturation: 0.5)
        let original = base(isDark: true, colorFilter: filter, fontFamily: "rounded")
        let result = plan.resolve(original) { colors, fonts, native, isDark, colorFilter, family in
            XCTAssertEqual(colors, ["accent": 0x168acd, "highlight": 0xfefefe, "text": 0])
            XCTAssertEqual(fonts["body"]?.0, 15)
            XCTAssertEqual(fonts["body"]?.1, "medium")
            XCTAssertEqual(fonts["extra"]?.0, 18)
            XCTAssertEqual(fonts["extra"]?.1, "regular")
            XCTAssertEqual(fonts["caption"]?.0, 11)
            XCTAssertEqual(native, ["caption": "Caption Face"])
            XCTAssertTrue(isDark)
            XCTAssertEqual(colorFilter, filter)
            XCTAssertEqual(family, "rounded")
            return 123
        }
        XCTAssertEqual(result.identity, 123)
        XCTAssertEqual(original.colors["accent"], 0x2481cc)
        XCTAssertEqual(original.fontSizes["body"]?.0, 13)
        XCTAssertEqual(original.nativeFonts["body"], "Body Face")
    }

    func testEquivalentBaseReusesThePreviousResultAndIdentity() {
        let plan = Plan(colors: [:], fontSizes: ["body": 15])
        let original = base()
        let prepared = plan.resolve(original) { _, _, _, _, _, _ in 123 }
        let repeated = plan.resolve(base()) { _, _, _, _, _, _ in
            XCTFail("Очередное применение той же темы должно использовать кеш.")
            return 456
        }
        XCTAssertEqual(repeated.identity, prepared.identity)
        XCTAssertEqual(repeated.fontSizes["body"]?.0, prepared.fontSizes["body"]?.0)
        XCTAssertEqual(repeated.nativeFonts, prepared.nativeFonts)
        XCTAssertEqual(plan.computations, 1)
    }

    func testCacheChecksEveryInputAndRetainsOnlyTheLatestBase() {
        let original = base()
        let variants = [
            base(colors: ["accent": 0x168acd, "text": 0]),
            base(fontSizes: ["body": (14, "medium"), "caption": (11, "regular")]),
            base(fontSizes: ["body": (13, "bold"), "caption": (11, "regular")]),
            base(fontSizes: ["body": (13, "medium")]),
            base(nativeFonts: ["body": "Body Face", "caption": "Other Face"]),
            base(identity: 43),
            base(isDark: true),
            base(colorFilter: LoomColorFilter(saturation: 0.5)),
            base(fontFamily: "serif"),
        ]
        for variant in variants {
            let plan = Plan(colors: ["accent": 0xaaaaaa], fontSizes: [:])
            XCTAssertEqual(plan.resolve(original) { _, _, _, _, _, _ in 1 }.identity, 1)
            XCTAssertEqual(plan.resolve(variant) { _, _, _, _, _, _ in 2 }.identity, 2)
            XCTAssertEqual(plan.resolve(original) { _, _, _, _, _, _ in 3 }.identity, 3)
            XCTAssertEqual(plan.computations, 3)
        }
    }
}
