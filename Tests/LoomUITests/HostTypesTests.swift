import AppKit
import LoomCore
import XCTest
@testable import LoomUI

private final class HostedBox: LoomHostProvider {
    let box = NSView(frame: NSRect(x: 0, y: 0, width: 20, height: 10))
    var nativeHost: LoomHost { box }
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

private final class HostedDot: LoomLayerProvider {
    let dot = CALayer()
    weak var attachedHost: LoomHost?
    var nativeContent: LoomHostLayer { dot }
    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {}
    func attached(to host: LoomHost?) { attachedHost = host }
}

private final class FocusController: LoomController {
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 20))
    override func firstResponder() -> LoomFocusTarget? { field }
}

final class HostTypesTests: XCTestCase {
    func testPortableProvidersFillTheAppKitRequirements() {
        let box = HostedBox(), dot = HostedDot(), host = NSView()
        let control: LoomNativeControl = box, hosted: LoomHostedLayer = dot
        XCTAssertTrue(control.view === box.box)
        XCTAssertTrue(hosted.layer === dot.dot)
        hosted.hosted(in: host)
        XCTAssertTrue(dot.attachedHost === host)
        hosted.hosted(in: nil)
        XCTAssertNil(dot.attachedHost)
    }

    func testWindowTakesAPortableFocusTarget() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let controller = FocusController()
        window.contentView?.addSubview(controller.field)
        XCTAssertFalse(window.hasTextResponder)
        XCTAssertTrue(window.makeFirstResponder(controller.firstResponder()))
        XCTAssertTrue(window.hasTextResponder)
    }

    func testAnEditableDocumentEditorCountsAsATextResponder() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 40), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app)
        let editor = LoomTextKitEditor()
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        XCTAssertFalse(window.hasTextResponder)
        editor.attach(to: view)
        window.makeFirstResponder(view)
        XCTAssertTrue(window.hasTextResponder)
        editor.isEditable = false
        XCTAssertFalse(window.hasTextResponder)
    }

    func testChangesOfAViewWithoutALayerCallTheirCompletion() {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        var completed: [Bool] = []
        view._change(size: NSSize(width: 20, height: 30), animated: false) { completed.append($0) }
        view._change(size: NSSize(width: 40, height: 30), animated: true) { completed.append($0) }
        view._change(pos: NSPoint(x: 5, y: 6), animated: true) { completed.append($0) }
        XCTAssertNil(view.layer)
        XCTAssertEqual(completed, [true, true, true])
        XCTAssertEqual(view.frame.origin, NSPoint(x: 5, y: 6))
        XCTAssertEqual(view.frame.size, NSSize(width: 40, height: 30))
    }

    func testChangesOfALayerAnimateOnlyWhatChanges() throws {
        let view = NSView(frame: NSRect(x: 4, y: 6, width: 101, height: 40))
        view.wantsLayer = true
        let layer = try XCTUnwrap(view.layer)
        func values(_ key: String) -> (from: NSValue?, to: NSValue?) {
            let animation = layer.animation(forKey: key) as? CABasicAnimation
            return (animation?.fromValue as? NSValue, animation?.toValue as? NSValue)
        }
        view._change(size: NSSize(width: 101, height: 60), animated: true)
        XCTAssertEqual(values("bounds.size.height").from, NSNumber(value: 40))
        XCTAssertEqual(values("bounds.size.height").to, NSNumber(value: 60))
        XCTAssertNil(layer.animation(forKey: "bounds"))
        view._change(size: NSSize(width: 80, height: 60), animated: true)
        XCTAssertNil(layer.animation(forKey: "bounds.size.height"))
        XCTAssertEqual(values("bounds").to?.rectValue, NSRect(x: 0, y: 0, width: 80, height: 60))
        view._change(pos: NSPoint(x: 9, y: 6), animated: true)
        XCTAssertEqual(values("position").from?.pointValue, NSPoint(x: 4, y: 6))
        XCTAssertEqual(values("position").to?.pointValue, NSPoint(x: 9, y: 6))
        view._change(pos: NSPoint(x: 1, y: 6), animated: false)
        XCTAssertNil(layer.animation(forKey: "position"))
        layer.contentsScale = 2
        view.frame.size = NSSize(width: 101.5, height: 33)
        layer.animateScaleCenter(from: 1, to: 0.25, duration: 0.2, removeOnCompletion: true, timingFunction: .easeOut)
        let pivot = CATransform3DScale(CATransform3DMakeTranslation(50.5, 16.5, 0), 0.25, 0.25, 1)
        let shrunk = try XCTUnwrap(values("transform").to?.caTransform3DValue)
        XCTAssertTrue(CATransform3DEqualToTransform(shrunk, CATransform3DTranslate(pivot, -50.5, -16.5, 0)))
    }

    func testAMaterialMovesAsAWhole() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 50, height: 40))
        view.wantsLayer = true
        window.contentView?.addSubview(view)
        let target = NSRect(x: 10, y: 20, width: 80, height: 60)
        let finished = expectation(description: "the frame has arrived")
        ContainedViewLayoutTransition.animated(duration: 0.05, curve: .spring).updateFrame(view: view, frame: target) { done in
            XCTAssertTrue(done)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
        XCTAssertEqual(view.frame, target)
        XCTAssertNil(view.layer?.animation(forKey: "bounds.size.height"))
    }

    func testAHostThatIsNotAViewTakesEveryChangeAtOnce() {
        final class Host: LoomHost {
            var frame = CGRect(x: 1, y: 2, width: 30, height: 40)
            var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
            var isHidden = false
            var childHosts: [LoomHost] { [] }
            var isRemoved = false
            func removeFromSuperview() { isRemoved = true }
        }
        let host = Host()
        var completed = 0
        host._change(pos: CGPoint(x: 5, y: 6), animated: true) { _ in completed += 1 }
        XCTAssertEqual(host.frame, CGRect(x: 5, y: 6, width: 30, height: 40))
        let target = CGRect(x: 7, y: 8, width: 50, height: 60)
        ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut).updateFrame(view: host, frame: target) { _ in completed += 1 }
        XCTAssertEqual(host.frame, target)
        host._change(opacity: 0, animated: true) { _ in completed += 1 }
        XCTAssertEqual(completed, 3)
        performSubviewRemoval(host, animated: false)
        XCTAssertTrue(host.isRemoved)
    }

    func testRemovingAViewWithoutALayerRemovesIt() {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 50)), view = NSView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
        parent.addSubview(view)
        var completed: [Bool] = []
        performSubviewRemoval(view, animated: true) { completed.append($0) }
        XCTAssertNil(view.layer)
        XCTAssertNil(view.superview)
        XCTAssertEqual(completed, [true])
    }

    func testAMoveCallsItsCompletionOnce() throws {
        let effect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        effect.wantsLayer = true
        let layer = try XCTUnwrap(effect.layer)
        for _ in 0..<2 { layer.addSublayer(CALayer()) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(effect)
        var moved = 0, forced = 0
        effect._change(pos: NSPoint(x: 5, y: 0), animated: true, duration: 0.01) { _ in moved += 1 }
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(moved, 1)
        effect._change(pos: NSPoint(x: 10, y: 0), animated: true, removeOnCompletion: false, duration: 0.01)
        effect._change(pos: NSPoint(x: 15, y: 0), animated: false, duration: 0.01, forceAnimateIfHasAnimation: true) { _ in forced += 1 }
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(forced, 1)
    }

    func testNamedTransitions() {
        XCTAssertFalse(ContainedViewLayoutTransition.named("linear", duration: nil).isAnimated)
        for (name, curve) in ["easeInOut": CAMediaTimingFunctionName.easeInEaseOut, "linear": .linear, "spring": .spring, "other": .easeOut] {
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).timingFunction, curve)
            XCTAssertEqual(ContainedViewLayoutTransition.named(name, duration: 0.3).duration, 0.3)
        }
    }
}
