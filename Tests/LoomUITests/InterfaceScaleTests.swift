import AppKit
import XCTest
import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class InterfaceScaleTests: XCTestCase {
    func testLogicalViewportAndDevicePixels() {
        for backing: CGFloat in [1, 2] {
            for percent in stride(from: 50, through: 200, by: 5) {
                let scale = LoomInterfaceScale(percent: percent, backing: backing)
                XCTAssertEqual(scale.viewport(CGSize(width: 800, height: 600)).width * scale.factor, 800, accuracy: 0.0001)
                XCTAssertEqual(scale.pixel * scale.density, 1, accuracy: 0.0001)
                XCTAssertEqual(scale.points(13) * backing, (13 * backing * CGFloat(percent) / 100).rounded())
                XCTAssertEqual(scale.stroke(1 / backing) * scale.density, 1, accuracy: 0.0001)
                XCTAssertEqual(scale.points(-7.5), -scale.points(7.5))
            }
        }
    }

    func testAutomaticUsesDisplayPoints() {
        XCTAssertEqual(LoomInterfaceScale(percent: 0, backing: 2, display: CGSize(width: 1440, height: 900)).factor, 1)
        XCTAssertEqual(LoomInterfaceScale(percent: 0, backing: 1, display: CGSize(width: 1920, height: 1200)).factor, 1.25)
    }

    func testLiveRelayoutPreservesStateAndScroll() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = try XCTUnwrap(window.contentView)
        root.wantsLayer = true
        root.autoresizesSubviews = true
        let source = FakeImageSource()
        let view = LoomView(document: try LoomCompiler.compile("""
        state label = "Initial"
        ScrollView {
            VStack(spacing: 0) {
                Image("peer:photo").frame(width: 100, height: 100).id("photo")
                Text(label).font(size: 13).id("label")
                Divider().id("separator")
                Divider().frame(height: 0.5).id("hairline")
                for i in range(60) { Text("Row \\(i)").frame(height: 40).fillWidth() }
            }.fillWidth()
        }.id("scroll")
        """), frame: root.bounds, images: source)
        view.autoresizingMask = [.width, .height]
        root.addSubview(view)
        let controller = LoomWindowScale()
        controller.install(on: window, percent: 100) { _ in .zero }
        controller.attach(view, to: window)
        view.runtime.set("label", .string("Retained"))
        view.updateNow()
        let scroll = try XCTUnwrap(view.element(id: "scroll"))
        let photo = try XCTUnwrap(view.element(id: "photo")?.renderObject as? CALayer)
        let scrollLayer = try XCTUnwrap(scroll.renderObject as? CALayer)
        source.synchronous = false
        view.scroll(scroll, toOffset: 140, animated: true, duration: 1)
        XCTAssertNotNil(view.scrollFlight(of: scroll))
        let label = try XCTUnwrap(view.element(id: "label"))
        for percent in [125, 200, 110, 100] {
            photo.add(CABasicAnimation(keyPath: "bounds"), forKey: LoomRowMotion.boundsKey)
            let before = view.renderPasses
            controller.setPercent(percent)
            let metrics = controller.metrics(for: window)
            XCTAssertEqual(view.frame.width, 800 / metrics.factor, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.width, view.bounds.width, accuracy: 0.01)
            XCTAssertTrue(scroll.renderObject === scrollLayer)
            XCTAssertTrue(view.element(id: "photo")?.renderObject === photo)
            XCTAssertEqual(photo.contentsScale, metrics.density)
            XCTAssertEqual(source.loads.last?.scale, metrics.density)
            source.loads.last?.update(nil, false)
            XCTAssertNotNil(photo.contents)
            let replacement = FakeImageSource.image("photo-\(percent)")
            source.loads.last?.update(replacement, true)
            XCTAssertTrue(photo.contents as AnyObject? === replacement)
            XCTAssertEqual(photo.animationKeys() ?? [], [])
            XCTAssertEqual(view.layoutEngine.scale, metrics.density)
            XCTAssertEqual(view.textSystem.scale, metrics.density)
            XCTAssertEqual(view.renderer.grid.stroke(0.5) * metrics.density, 1, accuracy: 0.001)
            let hairline = try XCTUnwrap(view.element(id: "hairline"))
            XCTAssertEqual(view.element(id: "separator")?.frame.height, 1)
            XCTAssertEqual(hairline.frame.height, 0.5)
            let ink = try XCTUnwrap(hairline.renderObject as? CALayer)
            XCTAssertEqual(ink.bounds.height * metrics.density, 1, accuracy: 0.001)
            XCTAssertNil(view.scrollFlight(of: scroll))
            XCTAssertEqual(scroll.scrollOffset.y, 140, accuracy: 0.01)
            XCTAssertEqual(label.style.text, "Retained")
            XCTAssertGreaterThan(view.renderPasses, before)
            let point = view.convert(CGPoint(x: 40, y: 30), to: nil)
            XCTAssertEqual(point.x, 40 * metrics.factor, accuracy: 0.01)
            controller.setPercent(percent)
            XCTAssertEqual(view.renderPasses, before + 1)
            window.setContentSize(CGSize(width: 960, height: 720))
            XCTAssertEqual(view.frame.width, 960 / metrics.factor, accuracy: 0.01)
            XCTAssertEqual(view.frame.height, 720 / metrics.factor, accuracy: 0.01)
            window.setContentSize(CGSize(width: 800, height: 600))
        }
    }

    func testScaleCommitsNewLayoutWithoutReplayingTransitions() throws {
        final class VisibleWindow: NSWindow {
            override var isVisible: Bool { true }
        }
        let window = VisibleWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        root.wantsLayer = true
        let view = LoomView(document: try LoomCompiler.compile("""
        Rect().fill(.accent).fillWidth().frame(height: 40).transition("fade").animation(duration: 0.3).keyframes(opacity: [0, 1], duration: 0.2).id("bar")
        """), frame: root.bounds)
        view.autoresizingMask = [.width, .height]
        root.addSubview(view)
        let controller = LoomWindowScale()
        var display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        controller.install(on: window, percent: 0) { _ in display }
        controller.attach(view, to: window)
        view.updateNow()
        let token = NotificationCenter.default.addObserver(forName: LoomWindowScale.didChange, object: window, queue: nil) { _ in
            XCTAssertTrue(CATransaction.disableActions())
            XCTAssertEqual(CATransaction.animationDuration(), 0)
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let frame = window.frame
        let bar = try XCTUnwrap(view.element(id: "bar"))
        for percent in [200, 100, 150, 0] {
            let before = view.renderPasses
            if percent == 200 {
                display.size = CGSize(width: 2880, height: 1800)
                NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: window)
            } else {
                controller.setPercent(percent)
            }
            XCTAssertEqual(window.frame, frame)
            XCTAssertEqual(view.renderPasses, before + 1)
            XCTAssertEqual(bar.frame.width, 800 / (percent == 0 ? 2 : CGFloat(percent) / 100), accuracy: 1)
            XCTAssertNil(root.layer?.animation(forKey: "interfaceScale"))
            let layer = try XCTUnwrap(bar.renderObject as? CALayer)
            XCTAssertEqual(layer.animationKeys() ?? [], [])
            XCTAssertEqual(layer.bounds.width, bar.frame.width, accuracy: 1)
        }
    }

    func testSliderTracksTheOriginalDragAcrossRelayout() throws {
        for rtl in [false, true] {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            let root = try XCTUnwrap(window.contentView)
            let controller = LoomWindowScale()
            controller.install(on: window, percent: 100) { _ in .zero }
            let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Scale", functions: [
                LoomFunction("apply", ["index"], kind: .action, access: .app, summary: "Set the scale")
            ])])
            libraries.implementAction("probe.apply") { args, _ in
                controller.setPercent([100, 100, 110, 125, 150, 175, 200][args[0].asInt ?? 0])
            }
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            let document = try LoomCompiler.compile("""
            import probe
            state value = 0
            ScrollView {
                VStack(spacing: 0) {
                    Spacer().frame(height: 340)
                    Slider(value, min: 0, max: 6, lineWidth: 5, step: 1).onChange { value = round(newValue); probe.apply(value) }.frame(width: 240, height: 22).id("scale")
                    Spacer().frame(height: 240)
                }.fillWidth()
            }.id("scroll")
            """, libraries: libraries, trust: .app)
            let view = LoomView(document: document, context: context, frame: root.bounds)
            view.trust = .app
            if rtl { view.userInterfaceLayoutDirection = .rightToLeft }
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
            controller.attach(view, to: window)
            view.updateNow()
            let rect = view.rect(of: try XCTUnwrap(view.element(id: "scale")))
            func event(_ type: NSEvent.EventType, _ fraction: CGFloat) throws -> NSEvent {
                let location = CGPoint(x: rect.minX + rect.width * (rtl ? 1 - fraction : fraction), y: root.frame.height - rect.midY)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown, 0.1))
            view.mouseDragged(with: try event(.leftMouseDragged, 0.5))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "value")?.asDouble, 3)
            XCTAssertEqual(controller.percent, 125)
            view.mouseDragged(with: try event(.leftMouseDragged, 0.99))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "value")?.asDouble, 6)
            XCTAssertEqual(controller.percent, 200)
            let scroll = try XCTUnwrap(view.element(id: "scroll"))
            XCTAssertGreaterThan(scroll.scrollOffset.y, 0)
            let slider = try XCTUnwrap(view.element(id: "scale"))
            XCTAssertEqual(view.rect(of: slider).midY * 2, rect.midY, accuracy: 1)
            let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer)
            XCTAssertEqual(layer.content.animationKeys() ?? [], [])
            view.mouseDragged(with: try event(.leftMouseDragged, 0.15))
            view.mouseUp(with: try event(.leftMouseUp, 0.15))
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "value")?.asDouble, 1)
            XCTAssertEqual(controller.percent, 100)
        }
    }

    func testScalingKeepsTheFrameAndAllowsResizingInBothDirections() throws {
        let window = NSWindow(contentRect: CGRect(x: 40, y: 35, width: 760, height: 660), styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = try XCTUnwrap(window.contentView)
        let split = LoomSplit(frame: root.bounds)
        split.collapseToSingle = true
        split.setProportion(LoomSplitProportion(min: 650, max: 1250), state: .dual)
        root.addSubview(split.view)
        split.layout()
        let original = window.frame
        let maximum = CGSize(width: 1200, height: 900)
        window.maxSize = maximum
        let controller = LoomWindowScale()
        controller.install(on: window, percent: 100) { _ in CGRect(origin: .zero, size: maximum) }
        controller.attach(split.view, to: window)
        let token = NotificationCenter.default.addObserver(forName: LoomWindowScale.didLayout, object: window, queue: nil) { _ in
            let frame = window.frame
            if split.state == .single {
                window.styleMask.remove(.fullSizeContentView)
            } else {
                window.styleMask.insert(.fullSizeContentView)
            }
            if window.frame != frame { window.setFrame(frame, display: false) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        let minimum = CGSize(width: 380, height: 550)
        controller.setMinimum(minimum, for: window)
        for percent in [100, 200, 100, 150, 200, 100] {
            controller.setPercent(percent)
            XCTAssertEqual(window.frame, original)
            controller.setMinimum(minimum, for: window)
            controller.refresh()
            XCTAssertEqual(window.frame, original)
            XCTAssertTrue(window.styleMask.contains(.resizable))
            XCTAssertEqual(window.maxSize, maximum)
            let metrics = controller.metrics(for: window)
            for delta: CGFloat in [0, -60, 60, 0] {
                var target = original
                target.size.width += delta
                target.size.height += delta
                XCTAssertLessThanOrEqual(window.minSize.width, target.width)
                XCTAssertLessThanOrEqual(window.minSize.height, target.height)
                window.setFrame(target, display: false)
                XCTAssertEqual(window.frame, target)
                let viewport = metrics.viewport(root.frame.size)
                XCTAssertEqual(root.bounds.width, viewport.width, accuracy: 0.001)
                XCTAssertEqual(root.bounds.height, viewport.height, accuracy: 0.001)
                XCTAssertEqual(split.frame.width, viewport.width, accuracy: 0.001)
                XCTAssertEqual(split.frame.height, viewport.height, accuracy: 0.001)
                XCTAssertEqual(split.state, percent == 100 ? .dual : .single)
            }
        }
        XCTAssertEqual(window.minSize, minimum)
    }

    func testScreenHeightWindowCanShrinkVerticallyAtEveryScale() {
        let frame = CGRect(x: 43, y: 33, width: 1145, height: 867)
        let display = CGRect(x: 0, y: 33, width: 1512, height: 867)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.toolbar = NSToolbar(identifier: "scale")
        window.setFrame(frame, display: false)
        let controller = LoomWindowScale()
        controller.install(on: window, percent: 100) { _ in display }
        let minimum = CGSize(width: 380, height: 550)
        controller.setMinimum(minimum, for: window)
        let initial = (window.minSize, window.contentMinSize, window.maxSize)
        for percent in [100, 150, 100, 200, 100, 110, 125, 175, 100] {
            controller.setPercent(percent)
            controller.refresh()
            XCTAssertEqual(window.frame, frame)
            for height: CGFloat in [600, 770, 620, frame.height] {
                XCTAssertEqual(window.minSize, initial.0)
                XCTAssertEqual(window.contentMinSize, initial.1)
                XCTAssertEqual(window.maxSize, initial.2)
                XCTAssertLessThan(window.minSize.height, height)
                let target = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
                window.setFrame(target, display: false)
                NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
                XCTAssertEqual(window.frame, target)
            }
        }
    }

    func testTwoWindowsScaleNativeFieldsAndRestoreMinimums() throws {
        let frame = CGRect(x: 10, y: 20, width: 540, height: 420)
        let windows = (0..<2).map { _ in NSWindow(contentRect: frame, styleMask: [.resizable, .borderless], backing: .buffered, defer: false) }
        let controller = LoomWindowScale()
        let available = CGRect(x: 0, y: 0, width: 1440, height: 900)
        controller.install(on: windows[0], percent: 100) { _ in available }
        let doc = try LoomCompiler.compile("""
        state draft = "Retained"
        VStack {
            TextField("Type", text: $draft).lineLimit(4).fillWidth().id("editor")
            Spacer()
        }
        """)
        let fields = try windows.map { window in
            window.isReleasedWhenClosed = false
            let root = try XCTUnwrap(window.contentView)
            root.autoresizesSubviews = true
            let view = LoomView(document: doc, frame: root.bounds)
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
            controller.attach(view, to: window)
            controller.setMinimum(CGSize(width: 380, height: 400), for: window)
            view.updateNow()
            let field = try XCTUnwrap(view.textField(for: XCTUnwrap(view.element(id: "editor"))))
            return (field, field.convert(field.bounds, to: nil).height)
        }
        controller.setPercent(200)
        for (field, height) in fields {
            XCTAssertEqual(field.stringValue, "Retained")
            XCTAssertEqual(field.convert(field.bounds, to: nil).height, height * 2, accuracy: 1)
            XCTAssertEqual(field.window?.minSize, CGSize(width: 380, height: 400))
            XCTAssertEqual(field.window?.frame, frame)
        }
        controller.setPercent(100)
        for window in windows {
            XCTAssertEqual(window.minSize, CGSize(width: 380, height: 400))
            window.close()
        }
    }
}
