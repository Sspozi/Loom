import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class GlassOutlineTests: XCTestCase {
    private func render(_ source: String) throws -> (LoomView, NSWindow) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, theme: LoomTheme.light, frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func layer(_ view: LoomView, id: String) throws -> LoomLayer {
        var found: Element? = view.runtime.root.style.id == id ? view.runtime.root : nil
        view.runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found?.renderObject as? LoomLayer)
    }

    func testScaleKeepsGlassMountedAndResizesItWithContent() throws {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        let surface = try LoomCompiler.compile("Rect().fill(.accent).fillWidth().fillHeight()")
        context.makeGlass = { _ in LoomDocumentModalView.HostedControl(view: LoomView(document: surface)) }
        let frame = CGRect(x: 0, y: 0, width: 800, height: 640)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let controller = LoomWindowScale()
        controller.install(on: window, percent: 100) { _ in .zero }
        let view = LoomView(document: try LoomCompiler.compile("""
        HStack(spacing: 20) {
            Text("Previous Tip").fillWidth().frame(height: 32).glass(radius: 16, interactive: true).id("previous")
            Text("Next Tip").fillWidth().frame(height: 32).glass(radius: 16, interactive: true).id("next")
        }.fillWidth().keyframes(opacity: [0, 1], duration: 0.2).id("navigation")
        """), context: context, frame: frame)
        view.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(view)
        controller.attach(view, to: window)
        view.updateNow()
        let buttons = try ["previous", "next"].map { id in
            let owner = try layer(view, id: id)
            return (id, owner, try XCTUnwrap(owner.surface?.hostedGlass))
        }
        let detaches = view.layerDetaches
        let navigation = try layer(view, id: "navigation")
        func checkButtons() throws {
            XCTAssertTrue(try layer(view, id: "navigation") === navigation)
            XCTAssertEqual(navigation.animationKeys() ?? [], [])
            XCTAssertEqual(navigation.opacity, 1)
            XCTAssertEqual(view.layerDetaches, detaches)
            for (id, owner, slot) in buttons {
                XCTAssertTrue(try layer(view, id: id) === owner)
                XCTAssertTrue(owner.surface?.hostedGlass === slot)
                XCTAssertTrue(slot.layer?.superlayer === owner)
                XCTAssertEqual(slot.glass.view.frame.size, owner.bounds.size)
                XCTAssertEqual(owner.contentsScale, controller.metrics(for: window).density)
                XCTAssertEqual(owner.bounds.width, (view.bounds.width - 20) / 2, accuracy: 1)
                XCTAssertEqual(slot.layer?.animationKeys() ?? [], [])
            }
        }
        for percent in [110, 125, 150, 175, 200, 100] {
            controller.setPercent(percent)
            try checkButtons()
            var theme = view.theme
            theme.imageScale = controller.metrics(for: window).density
            view.theme = theme
            view.updateNow()
            try checkButtons()
        }
    }

    func testGlassOnAPathTakesThePathShapeAndARoundedRectDoesNot() throws {
        let (view, window) = try render("""
        VStack(spacing: 10) {
            Path("M0 0 L100 0 L100 30 L60 30 L50 40 L40 30 L0 30 Z").frame(width: 100, height: 40).glass(radius: 10, tint: "card", tintAlpha: 0.9).id("bubble")
            Rect().frame(width: 100, height: 40).glass(radius: 10).id("plain")
        }
        """)
        defer { window.close() }
        let bubble = try XCTUnwrap(try layer(view, id: "bubble").surface?.glass)
        let mask = try XCTUnwrap(bubble.root.mask as? CAShapeLayer)
        let box = try XCTUnwrap(mask.path?.boundingBoxOfPath)
        XCTAssertEqual(box.width, 100, accuracy: 0.01)
        XCTAssertEqual(box.height, 40, accuracy: 0.01)
        let flipped = bubble.root.isGeometryFlipped
        let tip = flipped ? CGPoint(x: 50, y: 1) : CGPoint(x: 50, y: 39)
        let corner = flipped ? CGPoint(x: 10, y: 5) : CGPoint(x: 10, y: 35)
        XCTAssertTrue(mask.path?.contains(tip) == true)
        XCTAssertFalse(mask.path?.contains(corner) == true)
        XCTAssertNil(bubble.root.backgroundColor)
        let plain = try XCTUnwrap(try layer(view, id: "plain").surface?.glass)
        XCTAssertNil(plain.root.mask)
    }

    func testParsedPathsAreSharedForTheSameDataAndLongDataIsNotKept() throws {
        let data = "M0 0 L100 0 L100 30 L60 30 L50 40 L40 30 L0 30 Z"
        let first = try XCTUnwrap(LoomPathData.path(data))
        let second = try XCTUnwrap(LoomPathData.path(data))
        XCTAssertTrue(first === second)
        XCTAssertEqual(first.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 100, height: 40))
        let other = try XCTUnwrap(LoomPathData.path("M0 0 L10 0 L10 10 Z"))
        XCTAssertFalse(other === first)
        let long = "M0 0" + String(repeating: " L1 1", count: LoomPathData.parsedPathMaxBytes / 5 + 1)
        let longFirst = try XCTUnwrap(LoomPathData.path(long))
        let longSecond = try XCTUnwrap(LoomPathData.path(long))
        XCTAssertFalse(longFirst === longSecond)
        XCTAssertNil(LoomPathData.path("M0 0 X"))
    }
}

extension LoomDocumentModalView.HostedControl: LoomHostedGlass {
    public func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {
        view.frame = CGRect(origin: .zero, size: size)
    }
}

final class HostedGlassSlotTests: XCTestCase {
    private final class Surface: LoomLayerSlot, LoomHostedGlass {
        var providesHost = false
        func update(_ spec: LoomGlassSpec, size: CGSize, transition: LoomGlassTransition?) {}
    }

    @MainActor func testMissingOrIncompatibleRootDoesNotAttachGlass() {
        let surface = Surface(), owner = LoomLayer()
        let renderer = Renderer(theme: .light, root: CALayer())
        let slot = LoomHostedGlassSlot(surface, poolKey: "test")
        XCTAssertNil(slot.mount(in: renderer, owner: owner))
        let container = LoomLayerSlot()
        renderer.hostView = container.view
        XCTAssertNil(slot.mount(in: renderer, owner: owner))
        XCTAssertTrue(container.view.subviews.isEmpty)
        XCTAssertNil(surface.view.superview)
        XCTAssertNil(slot.layer)
    }

    @MainActor func testProvidedHostRestoresLayerOrderAndClearsClippingOnUnmount() throws {
        let view = LoomView(document: try LoomCompiler.compile("Rect()"), rendersInitially: false)
        let root = try XCTUnwrap(view.layer as? LoomRootLayer)
        let surface = Surface()
        surface.providesHost = true
        let slot = LoomHostedGlassSlot(surface, poolKey: "test")
        let first = LoomLayer(), second = LoomLayer()
        let layer = try XCTUnwrap(slot.mount(in: view.renderer, owner: first))
        XCTAssertTrue(layer === surface.view.layer)
        XCTAssertTrue(surface.view.superview === view)
        XCTAssertTrue(root.isPinned(layer))
        let frame = surface.view.frame
        slot.resizeWrapper(CGSize(width: 120, height: 48))
        XCTAssertEqual(surface.view.frame, frame)
        first.insertSublayer(CALayer(), at: 0)
        XCTAssertTrue(slot.mount(in: view.renderer, owner: first) === layer)
        XCTAssertTrue(first.sublayers?.first === layer)
        XCTAssertTrue(slot.mount(in: view.renderer, owner: second) === layer)
        XCTAssertTrue(second.sublayers?.first === layer)
        XCTAssertEqual(view.subviews.filter { $0 === surface.view }.count, 1)
        layer.mask = CALayer()
        layer.cornerRadius = 9
        layer.masksToBounds = true
        slot.unmount(from: root)
        slot.unmount(from: root)
        XCTAssertFalse(root.isPinned(layer))
        XCTAssertNil(slot.layer)
        XCTAssertNil(surface.view.superview)
        XCTAssertNil(layer.superlayer)
        XCTAssertNil(layer.mask)
        XCTAssertEqual(layer.cornerRadius, 0)
        XCTAssertFalse(layer.masksToBounds)
    }

    @MainActor func testWrapperIsReusedAndDoesNotInterceptHitsOrExposeAccessibilityChildren() throws {
        let view = LoomView(document: try LoomCompiler.compile("Rect()"), rendersInitially: false)
        let root = try XCTUnwrap(view.layer as? LoomRootLayer)
        let surface = Surface(), owner = LoomLayer()
        let slot = LoomHostedGlassSlot(surface, poolKey: "test")
        let layer = try XCTUnwrap(slot.mount(in: view.renderer, owner: owner))
        let wrapper = try XCTUnwrap(surface.view.superview)
        XCTAssertTrue(wrapper.superview === view)
        XCTAssertTrue(wrapper.layer === layer)
        let size = CGSize(width: 120, height: 48)
        slot.resizeWrapper(size)
        XCTAssertEqual(wrapper.frame, CGRect(origin: .zero, size: size))
        XCTAssertNil(wrapper.hitTest(CGPoint(x: 10, y: 10)))
        XCTAssertFalse(wrapper.isAccessibilityElement())
        XCTAssertNil(wrapper.accessibilityChildren())
        let mask = CALayer()
        surface.view.layer?.mask = mask
        slot.unmount(from: root)
        XCTAssertFalse(root.isPinned(layer))
        XCTAssertNil(wrapper.superview)
        XCTAssertTrue(surface.view.layer?.mask === mask)
        let remounted = try XCTUnwrap(slot.mount(in: view.renderer, owner: owner))
        XCTAssertTrue(surface.view.superview === wrapper)
        XCTAssertTrue(root.isPinned(remounted))
        slot.unmount(from: root)
    }
}
