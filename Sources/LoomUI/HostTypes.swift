import AppKit
@_exported import struct LoomGlassHosting.System
import LoomCore
@_exported import LoomCoreAnimationCA
@_exported import LoomGeometry
@_exported import protocol LoomCore.LoomFocusTarget
@_exported import protocol LoomCore.LoomHost
@_exported import protocol LoomCore.LoomHostLayer
@_exported import protocol LoomCore.LoomHostWindow
@_exported import enum LoomCore.LoomEventKind
@_exported import struct LoomCore.LoomEventPhase
@_exported import protocol LoomCore.LoomInputEvent
@_exported import struct LoomCore.LoomModifierFlags

final class LoomRendererHost {
    weak var view: NSView?
    weak var mediaView: NSView?
}

extension Renderer {
    var hostView: NSView? {
        get { nativeHost.view }
        set { nativeHost.view = newValue }
    }

    var mediaVisibilityView: NSView? {
        get { nativeHost.mediaView }
        set { nativeHost.mediaView = newValue }
    }

    var mediaOwnerView: NSView? { mediaVisibilityView ?? hostView }
}

extension CALayer {
    var isHostFlipped: Bool? { (delegate as? NSView)?.isFlipped }
}

extension LoomFont {
    func width(of text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: self]).width }
}

public extension LoomDrawerMotion {
    func move(_ host: LoomHost, to frame: CGRect) {
        guard duration > 0, let view = host as? NSView else { host.frame = frame; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = enter
            view.animator().frame = frame
        }
    }
}

extension LoomHost {
    var displayScopeAnchor: AnyObject? {
        guard let view = self as? NSView, let window = view.window else { return nil }
        var anchor: AnyObject = window
        var current: NSView? = view
        while let candidate = current {
            if candidate is NSScrollView {
                anchor = candidate
            }
            current = candidate.superview
        }
        return anchor
    }
}

public extension LoomView {
    @_spi(LoomTools) static var input: LoomInputHost = LoomAppKitInput()

    static var scrollInverted: () -> Bool = { System.isScrollInverted }
    static var isScrollInverted: Bool { scrollInverted() }

    var pressTapEvent: NSEvent? { LoomOpeningPress.event(for: self) as? NSEvent }

    static func keyModifiers(_ flags: NSEvent.ModifierFlags) -> Value { keyModifiers(LoomModifierFlags(flags)) }

    internal static func fieldKeyName(_ selector: Selector, event: LoomInputEvent?) -> String? {
        switch selector {
        case #selector(NSResponder.moveUp(_:)): return "up"
        case #selector(NSResponder.moveDown(_:)): return "down"
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): return "tab"
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): return "pageUp"
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): return "pageDown"
        case #selector(NSResponder.cancelOperation(_:)): return "escape"
        default: return event.flatMap { $0.keyCode == 53 ? "escape" : shortcutKeyName($0) }
        }
    }

    func announceLayoutChange(focusingFirst: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard focusingFirst else { return NSAccessibility.post(element: self, notification: .layoutChanged) }
            guard self.window?.isVisible == true, let first = self.accessibilityChildren()?.first else { return }
            NSAccessibility.post(element: self, notification: .layoutChanged, userInfo: [.uiElements: [first]])
        }
    }
}

public extension LoomDocumentModal.Region {
    init(host: LoomHost, rect: CGRect, cornerRadius: CGFloat = 0, onHold: ((Bool) -> Void)? = nil, landing: (() -> LoomHostLayer?)? = nil) {
        self.init(view: host as! NSView, rect: rect, cornerRadius: cornerRadius, onHold: onHold, landingLayer: landing.map { layer in { layer() as? CALayer } })
    }
}

public enum LoomFieldCommand: Equatable {
    case cancel, deleteBackward, submit

    init?(_ selector: Selector) {
        switch selector {
        case #selector(NSResponder.cancelOperation(_:)): self = .cancel
        case #selector(NSResponder.deleteBackward(_:)): self = .deleteBackward
        case #selector(NSResponder.insertNewline(_:)): self = .submit
        default: return nil
        }
    }
}

extension LoomView {
    func makeChildDocumentHost(drawsOutsideFrame: Bool) -> LoomHost {
        let view = NSView()
        frame = view.bounds
        autoresizingMask = [.width, .height]
        view.addSubview(self)
        if drawsOutsideFrame, #available(macOS 14.0, *) {
            view.clipsToBounds = false
            clipsToBounds = false
        }
        return view
    }
}

extension LoomNativeControl {
    func removeHostedView() { view.removeFromSuperview() }
}

public protocol LoomHostProvider: LoomNativeControl {
    var nativeHost: LoomHost { get }
}

public extension LoomHostProvider {
    var view: NSView { nativeHost as! NSView }
}

public protocol LoomFocusProvider: LoomNativeTextInput {
    var focusTarget: LoomFocusTarget? { get }
}

public extension LoomFocusProvider {
    var responder: NSResponder? { focusTarget as? NSResponder }
}

public protocol LoomLayerProvider: LoomHostedLayer {
    var nativeContent: LoomHostLayer { get }
    func attached(to host: LoomHost?)
}

public extension LoomLayerProvider {
    var layer: CALayer { nativeContent as! CALayer }
    func hosted(in view: NSView?) { attached(to: view) }
    func attached(to host: LoomHost?) {}
}

public extension LoomInlineMedia where Self: LoomLayerProvider {
    func hosted(in view: NSView?) { attached(to: view) }
}

extension LoomSpinnerBinding {
    public static var presentToast: ((NSWindow, Bool, @escaping () -> Void) -> (() -> Void)?)?
}

public extension LoomHostedArtwork {
    var host: NSView? { attachedHost?.appKitView }
}

public extension LoomHostedControl {
    var view: NSView {
        get { nativeHost as! NSView }
        set { nativeHost = newValue }
    }
}

extension NSWindow {
    var loomRasterScale: CGFloat { LoomWindowScale.shared.metrics(for: self).density }
}

extension LoomRasterSpace {
    static func of(_ window: NSWindow?) -> CGColorSpace {
        guard let window else { return sRGB }
        return canonical(window.colorSpace?.cgColorSpace ?? (window.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace)
    }
}

extension LoomShaderState {
    var displaySpace: CGColorSpace {
        let w = window
        return w?.colorSpace?.cgColorSpace ?? (w?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? LoomRasterSpace.sRGB
    }

    var window: NSWindow? {
        var l: CALayer? = owner
        while let x = l {
            if let v = x.delegate as? NSView { return v.window }
            l = x.superlayer
        }
        return nil
    }
}

public final class LoomWindowScale: NSObject {
    public static let shared = LoomWindowScale()
    public static let didChange = Notification.Name("LoomWindowScaleDidChange")
    public static let didLayout = Notification.Name("LoomWindowScaleDidLayout")
    private final class State {
        let documents = NSHashTable<LoomView>.weakObjects()
        var metrics: LoomInterfaceScale
        var minimum: CGSize?
        var appliedMinimum: CGSize?
        var applying = false
        var viewport: CGSize = .zero

        init(_ window: NSWindow) {
            metrics = LoomInterfaceScale(percent: 100, backing: window.backingScaleFactor)
        }
    }

    private let states = NSMapTable<NSWindow, State>.weakToStrongObjects()
    private var display: ((NSWindow) -> CGRect?)?
    public private(set) var percent = LoomWindowScalePlan.defaultPercent

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(activated), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSWindow.didResizeNotification, object: nil)
        for event in [NSWindow.didChangeScreenNotification, NSWindow.didChangeBackingPropertiesNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshWindow), name: event, object: nil)
        }
    }

    public func install(on window: NSWindow, percent: Int, display: @escaping (NSWindow) -> CGRect?) {
        self.display = display
        self.percent = percent
        register(window)
    }

    public func setPercent(_ value: Int) {
        guard value != percent else { return }
        percent = value
        refresh()
    }

    public func refresh() {
        apply(states.keyEnumerator().allObjects.compactMap { $0 as? NSWindow })
    }

    public func metrics(for window: NSWindow) -> LoomInterfaceScale {
        states.object(forKey: window)?.metrics ?? LoomInterfaceScale(percent: 100, backing: window.backingScaleFactor)
    }

    public func setMinimum(_ size: CGSize, for window: NSWindow) {
        guard let state = states.object(forKey: window) else { window.minSize = size; return }
        state.minimum = size
        updateMinimum(window, state: state, available: display?(window)?.size ?? .zero)
    }

    private func updateMinimum(_ window: NSWindow, state: State, available: CGSize) {
        guard let minimum = state.minimum else { return }
        let size = LoomWindowScalePlan.clampedMinimum(minimum: minimum, frame: window.frame.size, maximum: window.maxSize, available: available)
        guard state.appliedMinimum != size else { return }
        state.appliedMinimum = size
        window.minSize = size
    }

    @objc private func activated(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) == nil, display?(window) != nil else { return }
        register(window)
    }

    @objc private func resized(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, let state = states.object(forKey: window),
              !state.applying, state.metrics.factor != 1 else { return }
        resizeContent(window, state: state, from: state.viewport)
    }

    private func resizeContent(_ window: NSWindow, state: State, from old: CGSize) {
        guard let root = window.contentView else { return }
        let size = state.metrics.viewport(root.frame.size)
        state.viewport = size
        if root.bounds.size != size { root.setBoundsSize(size) }
        if LoomWindowScalePlan.shouldResizeSubviews(autoresizesSubviews: root.autoresizesSubviews, previous: old, next: size) {
            root.resizeSubviews(withOldSize: LoomWindowScalePlan.resizeOldSize(frame: root.frame.size, previous: old, next: size))
        }
        root.needsLayout = true
    }

    @objc private func refreshWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, states.object(forKey: window) != nil else { return }
        apply([window])
    }

    private func register(_ window: NSWindow) {
        if states.object(forKey: window) == nil { states.setObject(State(window), forKey: window) }
        apply([window])
    }

    func attach(_ view: LoomView, to window: NSWindow) {
        guard display != nil else { return }
        if states.object(forKey: window) == nil {
            guard display?(window) != nil else { return }
            register(window)
        }
        guard let state = states.object(forKey: window) else { return }
        view.scaleController = self
        state.documents.add(view)
        if view.prepareScale(state.metrics), view.committed { view.update(force: true) }
    }

    private func apply(_ windows: [NSWindow]) {
        LoomLayerTransaction.joinRunLoopCommit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setAnimationDuration(0)
        for window in windows { apply(window) }
        CATransaction.commit()
    }

    private func apply(_ window: NSWindow) {
        guard let state = states.object(forKey: window), !state.applying, let root = window.contentView else { return }
        let available = display?(window) ?? .zero
        let next = LoomInterfaceScale(percent: percent, backing: window.backingScaleFactor, display: available.size)
        let previous = state.metrics
        state.applying = true
        defer { state.applying = false }
        state.metrics = next
        updateMinimum(window, state: state, available: available.size)
        guard previous != next else { return }
        let documents = state.documents.allObjects.filter { $0.window === window }
        for view in documents { view.renderer.rescaling = true }
        defer { for view in documents { view.renderer.rescaling = false } }
        NotificationCenter.default.post(name: Self.didChange, object: window)
        let pending = documents.compactMap { view -> (LoomView, Int)? in
            view.prepareScale(next) ? (view, view.renderPasses) : nil
        }
        if previous.factor != next.factor {
            resizeContent(window, state: state, from: root.bounds.size)
            root.layoutSubtreeIfNeeded()
            NotificationCenter.default.post(name: Self.didLayout, object: window)
            if next.factor != 1, state.viewport != next.viewport(root.frame.size) {
                resizeContent(window, state: state, from: state.viewport)
                root.layoutSubtreeIfNeeded()
            }
        }
        for (view, passes) in pending where view.window === window {
            if view.committed && passes == view.renderPasses { view.update(force: true) }
            view.notifyThemeListeners()
        }
    }
}

public extension NSView {
    func _change(pos position: NSPoint, animated: Bool, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, forceAnimateIfHasAnimation: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard position != frame.origin else {
            completion?(true)
            return
        }
        func animate(_ layer: CALayer) {
            let moving = layer.animation(forKey: "position") != nil
            guard animated || (forceAnimateIfHasAnimation && moving) else {
                layer.removeAnimation(forKey: "position")
                return
            }
            let origin = moving ? layer.presentation()?.frame.origin ?? frame.origin : frame.origin
            layer.animatePosition(from: origin, to: position, duration: duration, timingFunction: timingFunction, removeOnCompletion: removeOnCompletion, completion: completion)
        }
        if self is NSVisualEffectView { layer?.sublayers?.forEach(animate) }
        if let layer { animate(layer) }
        setFrameOrigin(position)
        if !animated || layer == nil { completion?(true) }
    }

    func shake(beep: Bool = true) {
        if let layer {
            let p = layer.position
            layer.shake(0.04, from: CGPoint(x: p.x - 3, y: p.y), to: CGPoint(x: p.x + 3, y: p.y))
        }
        if beep { LoomModalMorph.beep() }
    }

    func _change(size: NSSize, animated: Bool, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, completion: ((Bool) -> Void)? = nil) {
        guard size != frame.size else {
            completion?(true)
            return
        }
        if let layer, animated {
            let resizing = layer.animation(forKey: "bounds") != nil || layer.animation(forKey: "bounds.size.height") != nil
            var start = layer.bounds
            if resizing, let presentation = layer.presentation() { start.size = presentation.bounds.size }
            if start.width == size.width {
                layer.removeAnimation(forKey: "bounds")
                layer.animate(from: NSNumber(value: Double(start.height)), to: NSNumber(value: Double(size.height)), keyPath: "bounds.size.height", timingFunction: timingFunction, duration: duration, removeOnCompletion: true, completion: completion)
            } else {
                layer.removeAnimation(forKey: "bounds.size.height")
                layer.animateBounds(from: start, to: CGRect(origin: .zero, size: size), duration: duration, timingFunction: timingFunction, removeOnCompletion: true, completion: completion)
            }
        } else {
            layer?.removeAnimation(forKey: "bounds")
            layer?.removeAnimation(forKey: "bounds.size.height")
        }
        frame.size = size
        if !animated || layer == nil { completion?(true) }
    }

    func _change(opacity to: CGFloat, animated: Bool = true, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion: ((Bool) -> Void)? = nil) {
        guard let layer, layer.opacity != Float(to) else {
            completion?(true)
            return
        }
        if animated {
            let start = layer.animation(forKey: "opacity") == nil ? layer.opacity : layer.presentation()?.opacity ?? layer.opacity
            layer.animateAlpha(from: CGFloat(start), to: to, duration: duration, timingFunction: timingFunction, removeOnCompletion: removeOnCompletion, completion: completion)
        } else {
            layer.removeAnimation(forKey: "opacity")
        }
        layer.opacity = Float(to)
        if !animated { completion?(true) }
    }
}

public func performSubviewRemoval(_ view: NSView, animated: Bool, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, scale: Bool = false, completed: ((Bool) -> Void)? = nil) {
    if animated {
        let from = view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 1
        view.layer?.animateAlpha(from: CGFloat(from), to: 0, duration: duration, timingFunction: timingFunction, removeOnCompletion: false, completion: { [weak view] finish in
            completed?(finish)
            view?.removeFromSuperview()
        })
        if scale {
            view.layer?.animateScaleCenter(from: 1, to: 0.01, duration: duration, removeOnCompletion: false, timingFunction: timingFunction)
        }
    } else {
        view.removeFromSuperview()
    }
}

public extension ContainedViewLayoutTransition {
    func updateFrame(view: NSView, frame: CGRect, completion: ((Bool) -> Void)? = nil) {
        guard view.frame != frame else { completion?(true); return }
        guard case let .animated(duration, _) = self else {
            view.frame = frame
            completion?(true)
            return
        }
        if view is NSVisualEffectView {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = duration
                context.timingFunction = timingFunction == .spring
                    ? CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
                    : CAMediaTimingFunction(name: timingFunction)
                context.allowsImplicitAnimation = view is NSVisualEffectView
                view.animator().frame = frame
            }, completionHandler: { completion?(true) })
            return
        }
        let resizing = view.frame.size != frame.size
        view._change(size: frame.size, animated: true, duration: duration, timingFunction: timingFunction, completion: resizing ? completion : nil)
        view._change(pos: frame.origin, animated: true, duration: duration, timingFunction: timingFunction, completion: resizing ? nil : completion)
    }
}

public func floorToScreenPixels(_ value: CGFloat) -> CGFloat {
    floorToScreenPixels(System.backingScale, value)
}

public extension CGSize {
    func multipliedByScreenScale() -> CGSize {
        let scale = System.backingScale
        return CGSize(width: width * scale, height: height * scale)
    }
}

public extension CGPoint {
    var toScreenPixel: CGPoint {
        CGPoint(x: floorToScreenPixels(x), y: floorToScreenPixels(y))
    }
}

public extension CGRect {
    var toScreenPixel: CGRect {
        CGRect(x: floorToScreenPixels(origin.x), y: floorToScreenPixels(origin.y), width: floorToScreenPixels(width), height: floorToScreenPixels(height))
    }
}
