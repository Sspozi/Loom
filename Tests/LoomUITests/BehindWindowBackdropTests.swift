import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class BehindWindowBackdropTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func material(_ source: String) throws -> LoomMaterial {
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 320, height: 80))
        view.trust = .app
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        windows.append(window)
        view.updateNow()
        let layer = try XCTUnwrap(view.element(id: "m")?.renderObject as? LoomLayer)
        return try XCTUnwrap(layer.surface?.material)
    }

    private func backdropLayers(_ layer: CALayer?) -> [CALayer] {
        guard let layer else { return [] }
        let own = NSStringFromClass(type(of: layer)) == "CABackdropLayer" ? [layer] : []
        return own + (layer.sublayers ?? []).flatMap { backdropLayers($0) }
    }

    func testTheDefaultBlendingStaysWithinTheWindow() throws {
        let m = try material("ZStack { Rect().backdrop(material: \"menu\").frame(width: 300, height: 60).id(\"m\") }")
        XCTAssertEqual(m.key?.behindWindow, false)
    }

    func testBehindWindowBlendingClonesAWindowServerAwareBackdrop() throws {
        try XCTSkipIf(LoomMaterialTemplates.reduceTransparency())
        let m = try material("ZStack { Rect().backdrop(material: \"menu\", blending: \"behindWindow\").frame(width: 300, height: 60).id(\"m\") }")
        let key = try XCTUnwrap(m.key)
        XCTAssertTrue(key.behindWindow)
        XCTAssertNotEqual(key, LoomMaterialKey(material: key.material, dark: key.dark, reduced: key.reduced))
        let backdrops = backdropLayers(m.backdrop)
        XCTAssertFalse(backdrops.isEmpty)
        XCTAssertTrue(backdrops.contains { ($0.value(forKey: "windowServerAware") as? Bool) == true })
        XCTAssertGreaterThan(m.backdrop?.sublayers?.count ?? 0, 1)
        XCTAssertEqual(m.tint.backgroundColor?.alpha, 0)
        XCTAssertEqual(m.backdrop?.bounds.size, CGSize(width: 300, height: 60))
    }

    func testAnyMaterialKeepsTheWholeBehindWindowView() throws {
        try XCTSkipIf(LoomMaterialTemplates.reduceTransparency())
        let m = try material("ZStack { Rect().backdrop(material: \"window\", blending: \"behindWindow\").frame(width: 300, height: 60).id(\"m\") }")
        XCTAssertEqual(m.key?.keepsWholeView, true)
        XCTAssertTrue(backdropLayers(m.backdrop).contains { ($0.value(forKey: "windowServerAware") as? Bool) == true })
        XCTAssertEqual(m.tint.backgroundColor?.alpha, 0)
    }

    func testABehindWindowBackdropSitsUnderTheViewMask() throws {
        try XCTSkipIf(LoomMaterialTemplates.reduceTransparency())
        let m = try material("ZStack { Rect().backdrop(material: \"menu\", blending: \"behindWindow\").id(\"m\").mask { ZStack(alignment: .topLeading) { Rect().cornerRadius(18).frame(width: 260, height: 44); Circle().frame(width: 16, height: 16).offset(x: 270, y: 40) } }.shadow(8).frame(width: 300, height: 60) }")
        XCTAssertEqual(m.key?.behindWindow, true)
        XCTAssertTrue(backdropLayers(m.root).contains { ($0.value(forKey: "windowServerAware") as? Bool) == true })
        var masked = false
        var layer = m.root.superlayer
        while let current = layer, !masked {
            masked = current.mask != nil
            layer = current.superlayer
        }
        XCTAssertTrue(masked)
    }

    func testAnUncapturableBehindWindowTemplateFallsBackToTheWithinWindowOne() throws {
        try XCTSkipIf(LoomMaterialTemplates.reduceTransparency())
        let behind = LoomMaterialKey(material: LoomMaterialTemplates.menuRaw, dark: false, reduced: false, behindWindow: true)
        LoomMaterialTemplates.cache[behind] = nil
        LoomMaterialTemplates.missing.insert(behind)
        defer { LoomMaterialTemplates.missing.remove(behind) }
        let layer = try XCTUnwrap(LoomMaterialTemplates.clone(behind))
        let backdrops = backdropLayers(layer)
        XCTAssertFalse(backdrops.isEmpty)
        XCTAssertFalse(backdrops.contains { ($0.value(forKey: "windowServerAware") as? Bool) == true })
    }
}
