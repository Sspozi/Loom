import LoomCore
@testable import LoomUI
import XCTest

final class MaterialPolicyTests: XCTestCase {
    private func key(_ material: Int, inactive: Bool = false, behindWindow: Bool = false) -> LoomMaterialKey {
        LoomMaterialKey(material: material, dark: false, reduced: false, inactive: inactive, behindWindow: behindWindow)
    }

    func testNamesResolveToSystemMaterials() {
        let names = ["window", "light", "dark", "titlebar", "selection", "menu", "popover", "ultraDark", "hudWindow"]
        XCTAssertEqual(names.map { LoomMaterialTemplates.material($0) }, [0, 1, 2, 3, 4, 5, 6, 9, 13])
        XCTAssertNil(LoomMaterialTemplates.material("glass"))
    }

    func testAppearanceFallsBackToTheTheme() {
        XCTAssertTrue(LoomMaterialTemplates.isDark("dark", themeDark: false))
        XCTAssertFalse(LoomMaterialTemplates.isDark("light", themeDark: true))
        XCTAssertTrue(LoomMaterialTemplates.isDark(nil, themeDark: true))
        XCTAssertFalse(LoomMaterialTemplates.isDark("auto", themeDark: false))
    }

    func testCaptureKeepsTheWholeViewOnlyWhenNeeded() {
        let titlebar = key(LoomMaterialTemplates.titlebarRaw)
        XCTAssertEqual(titlebar.captured(hasBackdrop: true), .filteredBackdrop)
        XCTAssertNil(titlebar.captured(hasBackdrop: false))
        let menu = key(LoomMaterialTemplates.menuRaw)
        XCTAssertEqual(menu.captured(hasBackdrop: true), .wholeGroup)
        XCTAssertEqual(menu.captured(hasBackdrop: false), .firstSublayer)
        XCTAssertEqual(key(LoomMaterialTemplates.titlebarRaw, inactive: true).captured(hasBackdrop: false), .flatSublayers)
    }

    func testMissingTemplatesFallBackToActiveThenWithinTheWindow() {
        let wanted = key(3, inactive: true, behindWindow: true)
        var asked: [LoomMaterialKey] = []
        let found: Int? = wanted.firstAvailable { asked.append($0); return nil }
        XCTAssertNil(found)
        XCTAssertEqual(asked, [wanted, key(3, behindWindow: true), key(3, inactive: true), key(3)])
        XCTAssertEqual(wanted.firstAvailable { $0 == self.key(3, inactive: true) ? 1 : nil }, 1)
    }

    func testTintDependsOnValueBlendingAndMaterial() {
        XCTAssertEqual(LoomMaterialTint(hasValue: true, behindWindow: true, material: LoomMaterialTemplates.menuRaw), .themed)
        XCTAssertEqual(LoomMaterialTint(hasValue: false, behindWindow: true, material: LoomMaterialTemplates.titlebarRaw), .clear)
        XCTAssertEqual(LoomMaterialTint(hasValue: false, behindWindow: false, material: LoomMaterialTemplates.menuRaw), .clear)
        XCTAssertEqual(LoomMaterialTint(hasValue: false, behindWindow: false, material: LoomMaterialTemplates.titlebarRaw), .standard)
    }

    func testAWindowIsInactiveOnlyWhenItCouldBeKeyAndIsNeitherKeyNorActiveMain() {
        XCTAssertTrue(LoomMaterialTemplates.isInactiveWindow(isKey: false, isMain: true, appActive: false, canBecomeKey: true))
        XCTAssertTrue(LoomMaterialTemplates.isInactiveWindow(isKey: false, isMain: false, appActive: true, canBecomeKey: true))
        XCTAssertFalse(LoomMaterialTemplates.isInactiveWindow(isKey: true, isMain: false, appActive: false, canBecomeKey: true))
        XCTAssertFalse(LoomMaterialTemplates.isInactiveWindow(isKey: false, isMain: true, appActive: true, canBecomeKey: true))
        XCTAssertFalse(LoomMaterialTemplates.isInactiveWindow(isKey: false, isMain: false, appActive: false, canBecomeKey: false))
    }

    func testTheEdgeFieldSelectsWhatMasksTheLayer() {
        XCTAssertEqual(LoomMaterialEdge(.null), .template)
        XCTAssertFalse(LoomMaterialEdge.masksLayer(.null))
        XCTAssertEqual(LoomMaterialEdge(.record(["edge": .string("material")])), .material)
        XCTAssertFalse(LoomMaterialEdge.masksLayer(.record(["edge": .string("material")])))
        XCTAssertEqual(LoomMaterialEdge(.record(["edge": .string("layer")])), .layer)
        XCTAssertTrue(LoomMaterialEdge.masksLayer(.record(["edge": .string("layer")])))
    }
}
