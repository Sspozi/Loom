import LoomCore
import XCTest

final class ColorLookupTests: XCTestCase {
    private final class Asked { var missing: [String] = [] }

    private struct Shades: LoomColorLookup {
        var isDark = false
        let asked = Asked()
        func named(_ token: String) -> String? { ["accent", "text"].contains(token) ? token : nil }
        func literal(_ rgba: UInt32) -> String { "#" + String(rgba, radix: 16) }
        func faded(_ color: String, by opacity: Double) -> String { "\(color)@\(opacity)" }
        func opaque(_ color: String, alpha: Double) -> String { "\(color)=\(alpha)" }
        func shaded(_ color: String, by factor: Double) -> String? { factor > 2 ? nil : "\(color)*\((factor * 100).rounded() / 100)" }
        func mixed(_ from: String, _ to: String, at fraction: Double) -> String? { "mix(\(from),\(to),\(fraction))" }
        func blended(_ from: String, _ to: String, at fraction: Double) -> String? { "blend(\(from),\(to),\(fraction))" }
        func blendedHSB(_ from: String, _ to: String, at fraction: Double) -> String? { "hsb(\(from),\(to),\(fraction))" }
        func missing(_ token: String) { asked.missing.append(token) }
    }

    func testATokenIsLookedUpAndMayBeDarkerOrLighter() {
        let shades = Shades()
        XCTAssertEqual(shades.resolve(.token("accent")), "accent")
        XCTAssertEqual(shades.resolve(.token("accent.darker")), "accent*0.85")
        XCTAssertEqual(shades.resolve(.token("text.lighter")), "text*1.15")
        XCTAssertNil(shades.resolve(.token("nope.darker")))
        XCTAssertEqual(shades.asked.missing, [])
        XCTAssertNil(shades.resolve(.token("nope")))
        XCTAssertEqual(shades.asked.missing, ["nope"])
    }

    func testAThemedColourFollowsTheTheme() {
        let ref = ColorRef.themed(.rgba(0x11), .themed(.token("nope"), .token("text")))
        XCTAssertEqual(Shades().resolve(ref), "#11")
        XCTAssertEqual(Shades(isDark: true).resolve(ref), "text")
    }

    func testChangesOfAColourAreAppliedFromTheInside() {
        let shades = Shades()
        XCTAssertEqual(shades.resolve(.alpha(.fixed(.shade(.token("accent"), 0.5), 0.9), 0.3)), "accent*0.5=0.9@0.3")
        for ref in [ColorRef.alpha(.token("nope"), 1), .fixed(.token("nope"), 1), .shade(.token("nope"), 1), .shade(.token("accent"), 3)] {
            XCTAssertNil(shades.resolve(ref), "\(ref)")
        }
    }

    func testAMixtureNeedsBothColours() {
        let shades = Shades()
        let mixtures: [(ColorRef, ColorRef) -> ColorRef] = [{ .mix($0, $1, 0.25) }, { .mixColors($0, $1, 0.25) }, { .mixHSB($0, $1, 0.25) }]
        XCTAssertEqual(mixtures.map { shades.resolve($0(.token("accent"), .rgba(0xff))) }, ["mix(accent,#ff,0.25)", "blend(accent,#ff,0.25)", "hsb(accent,#ff,0.25)"])
        for mixture in mixtures {
            XCTAssertNil(shades.resolve(mixture(.token("nope"), .token("text"))))
            XCTAssertNil(shades.resolve(mixture(.token("text"), .token("nope"))))
        }
    }

    func testAMixtureOfThemedColoursIsMixedForEachTheme() {
        let ref = ColorRef.mixColors(.themed(.token("text"), .token("accent")), .alpha(.token("text"), 0.5), 0.75)
        XCTAssertEqual(Shades().resolve(ref), "blend(text,text@0.5,0.75)")
        XCTAssertEqual(Shades(isDark: true).resolve(ref), "blend(accent,text@0.5,0.75)")
    }
}
