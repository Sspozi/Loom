import Foundation
import LoomCore
import LoomGeometry
import XCTest

final class MenuPanelLookTests: XCTestCase {
    private func look(_ backdrop: LoomMenuBackdrop, hasGlass: Bool = true, dark: Bool = false, hostsContent: Bool = true, rasterizes: Bool = true) -> LoomMenuPanelLook {
        LoomMenuPanelLook(backdrop, hasGlass: hasGlass, dark: dark, scale: 2, glassHostsContent: hostsContent, rasterizesVeil: rasterizes)
    }

    func testGlassFallsBackToBlurWhenTheSystemHasNone() {
        XCTAssertEqual(look(.glass).backdrop, .glass)
        XCTAssertEqual(look(.glass, hasGlass: false), look(.blur))
        XCTAssertEqual(look(.veil, hasGlass: false).backdrop, .veil)
    }

    func testOnlyGlassThatHostsItsContentLeavesPartsUnclipped() {
        XCTAssertTrue(look(.glass).hostsContentInGlass)
        XCTAssertFalse(look(.glass).clipsParts)
        XCTAssertTrue(look(.glass, hostsContent: false).clipsParts)
        for backdrop in [LoomMenuBackdrop.blur, .veil] {
            XCTAssertFalse(look(backdrop).hostsContentInGlass)
            XCTAssertTrue(look(backdrop).clipsParts)
        }
        XCTAssertTrue(look(.glass, hasGlass: false).clipsParts)
    }

    func testOnlyAVeilIsRasterized() {
        XCTAssertTrue(look(.veil).rasterizes)
        XCTAssertFalse(look(.veil, rasterizes: false).rasterizes)
        XCTAssertFalse(look(.blur).rasterizes)
        XCTAssertEqual([look(.veil), look(.blur), look(.glass)].map(\.rasterizationScale), [2, 2, nil])
    }

    func testEdgesAreLighterInsideAndDarkerOutside() {
        XCTAssertEqual([look(.blur).rim.alpha, look(.blur, dark: true).rim.alpha], [0.5, 0.1])
        XCTAssertEqual([look(.blur).hairline.alpha, look(.blur, dark: true).hairline.alpha], [0.2, 0.85])
        XCTAssertEqual([look(.blur).rim.width, look(.blur).hairline.width], [1, 0.5])
        XCTAssertEqual([look(.blur).rim.gray, look(.blur).hairline.gray], [1, 0])
    }

    func testGlassMenusCastADroppedShadow() {
        XCTAssertEqual(LoomMenuShadow.under(.glass, supportsGlass: true), LoomMenuShadow(radius: 8, opacity: 0.32, drop: 3))
        XCTAssertEqual(LoomMenuShadow.under(.glass, supportsGlass: false), LoomMenuShadow(radius: 8, opacity: 0.2))
        XCTAssertEqual(LoomMenuShadow.under(.veil, supportsGlass: true), .menu)
    }

    func testABubbleGrowsAroundItsPivotAndRoundsItsCorners() throws {
        let bubble = LoomMenuBubble(fromScale: 0.2, restingRadius: 12, size: CGSize(width: 200, height: 100))
        let pivot = CGPoint(x: 30, y: 40)
        let growth = LoomMenuGrowth(bubble, about: pivot, look: look(.blur))
        XCTAssertEqual(growth.fractions.first, 0)
        XCTAssertEqual(growth.fractions.last, 1)
        XCTAssertEqual(growth.transforms.first, .scale(0.2, about: pivot))
        XCTAssertEqual(growth.transforms.last, .scale(1, about: pivot))
        XCTAssertEqual(growth.opacities.first, 0)
        let radii = try XCTUnwrap(growth.radii())
        XCTAssertEqual([radii.first, radii.last], [50, 12])
        let outer = try XCTUnwrap(growth.radii(of: look(.blur).hairline))
        XCTAssertEqual([outer.first, outer.last], [50.5, 12.5])
    }

    func testGlassAndRoundPanelsKeepTheirCorners() {
        let size = CGSize(width: 200, height: 100)
        XCTAssertNil(LoomMenuGrowth(LoomMenuBubble(fromScale: 0.2, restingRadius: 12, size: size), about: .zero, look: look(.glass)).radii())
        XCTAssertNil(LoomMenuGrowth(LoomMenuBubble(fromScale: 0.2, restingRadius: 50, size: size), about: .zero, look: look(.blur)).radii())
        XCTAssertNotNil(LoomMenuGrowth(LoomMenuBubble(fromScale: 0.2, restingRadius: 12, size: size), about: .zero, look: look(.glass, hasGlass: false)).radii())
    }

    func testATopPanelGrowsFromTheCursor() {
        let menu = CGRect(x: 100, y: 100, width: 200, height: 300), panel = CGRect(x: 100, y: 408, width: 200, height: 40)
        func growth(cursor: CGFloat, flipped: Bool) -> LoomTopPanelGrowth {
            LoomTopPanelGrowth(menu: menu, frame: panel, cursor: CGPoint(x: cursor, y: 0), bounds: CGRect(origin: .zero, size: panel.size), anchorPoint: CGPoint(x: 0.5, y: 0.5), flipped: flipped)
        }
        XCTAssertEqual(growth(cursor: 150, flipped: false).from, .scale(0.2, about: CGPoint(x: -50, y: -20)))
        XCTAssertEqual(growth(cursor: 150, flipped: true).from, .scale(0.2, about: CGPoint(x: -50, y: 20)))
        XCTAssertEqual(growth(cursor: 900, flipped: false).to, .scale(1, about: CGPoint(x: 100, y: -20)))
    }
}
