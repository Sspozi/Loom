import AppKit
import LoomCore
import LoomCoreAnimation
import LoomGeometry
@_exported import QuartzCore

extension NSResponder: LoomFocusTarget {}
extension NSView: LoomHost {
    public var childHosts: [LoomHost] { subviews }
}
extension NSView: LoomKeyframeTarget {
    public func applyKeyframes(_ k: LoomKeyframes, _ options: LoomKeyframeMirrorOptions, completion: (() -> Void)?) {
        if layer == nil { wantsLayer = true }
        guard let layer else { return }
        LoomKeyframeMirroring.apply(k, to: layer, flippedParent: superview?.isFlipped ?? false, flipped: isFlipped, options, completion: completion)
    }

    public func removeKeyframes() {
        if let layer { LoomKeyframeMirroring.remove(from: layer) }
    }
}
extension NSWindow: LoomHostWindow {
    public var focusTarget: LoomFocusTarget? { firstResponder }
}
extension NSView: LoomFollowingView {}
extension CALayer: LoomHostLayer {}

package protocol LoomSlotField: AnyObject {
    var onScroll: ((NSEvent) -> Void)? { get }
    func mouseDown(at point: CGPoint)
    func mouseUp(at point: CGPoint)
    func accessibilityChildren(parent: Any) -> [Any]
}

package final class LoomNativeContainerView: NSView {
    let content: NSView?
    var resized: ((CGSize) -> Void)?
    var moved: ((Bool) -> Void)?
    package fileprivate(set) weak var surface: LoomPresentationSlot?
    private var mounted: LoomPresentationSlot?

    package override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        mounted = LoomSlotMount.kept(inParent: superview != nil, surface, retained: surface?.retainWhilePresented == true)
    }

    package override func mouseMoved(with event: NSEvent) {
        if let surface { surface.moved?(event) } else { super.mouseMoved(with: event) }
    }

    package override func mouseEntered(with event: NSEvent) {
        if let surface { surface.moved?(event) } else { super.mouseEntered(with: event) }
    }

    package override func mouseExited(with event: NSEvent) {
        if let surface { surface.exited?(event) } else { super.mouseExited(with: event) }
    }

    package override func cursorUpdate(with event: NSEvent) {
        if let cursor = surface?.cursor { cursor() } else { super.cursorUpdate(with: event) }
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        mounted = LoomSlotMount.kept(mounted, inWindow: window != nil, surface, retained: surface?.retainWhilePresented == true)
        moved?(true)
    }
    package override func setFrameOrigin(_ point: NSPoint) {
        let changed = point != frame.origin
        super.setFrameOrigin(point)
        if changed { moved?(false) }
    }
    var passThroughBackground = false
    var ignoreHits = false
    let takesHits: Bool
    var usesFlippedCoordinates = true
    var accepts: ((CGPoint) -> Bool)?
    package weak var field: LoomSlotField?
    var press: ((NSEvent) -> Void)?
    var zoom: ((NSEvent) -> Bool)?
    private var pointer: LoomSlotPointer {
        LoomSlotPointer(field: field != nil, fieldScrolls: field?.onScroll != nil, presses: press != nil, releases: surface?.release != nil, blocksScroll: surface?.blocksScroll == true)
    }
    package override func mouseDown(with event: NSEvent) {
        switch pointer.press {
        case .field: field?.mouseDown(at: convert(event.locationInWindow, from: nil))
        case .slot: press?(event)
        case .next: super.mouseDown(with: event)
        case .nobody: break
        }
    }
    package override func mouseUp(with event: NSEvent) {
        switch pointer.release {
        case .field: field?.mouseUp(at: convert(event.locationInWindow, from: nil))
        case .slot: surface?.release?(event)
        case .next: super.mouseUp(with: event)
        case .nobody: break
        }
    }
    package override func scrollWheel(with event: NSEvent) {
        switch pointer.scroll {
        case .field: field?.onScroll?(event)
        case .next: super.scrollWheel(with: event)
        case .slot, .nobody: break
        }
    }
    package override func accessibilityChildren() -> [Any]? {
        field?.accessibilityChildren(parent: self) ?? super.accessibilityChildren()
    }
    package override func magnify(with event: NSEvent) {
        if zoom?(event) != true { super.magnify(with: event) }
    }
    private var mirror = LoomSlotMirror.none

    init(_ content: NSView?, takesHits: Bool) {
        self.content = content
        self.takesHits = takesHits
        super.init(frame: content?.frame ?? .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        if let content {
            content.frame = bounds
            addSubview(content)
        }
    }

    package required init?(coder: NSCoder) { fatalError() }

    package override var isFlipped: Bool { usesFlippedCoordinates }
    package override var wantsUpdateLayer: Bool { true }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        LoomSlotHit<NSView>(ignored: ignoreHits || surface?.passive == true, takesHits: takesHits, passesBackground: passThroughBackground, accepts: accepts, route: surface?.route)
            .target(in: self, at: point) { super.hitTest($0) }
    }

    package override func setFrameSize(_ newSize: NSSize) {
        let previous = frame.size
        super.setFrameSize(newSize)
        if previous != newSize { surface?.resize(from: previous) }
        resized?(newSize)
        if let content, content.frame != bounds { content.frame = bounds }
        applyMirror()
    }

    package override func updateLayer() {
        super.updateLayer()
        applyMirror()
    }

    package func setMirror(_ value: CGPoint) {
        let value = LoomSlotMirror(x: value.x, y: value.y)
        guard value != mirror else { return }
        mirror = value
        applyMirror()
    }

    private func applyMirror() {
        guard let layer else { return }
        let transform = CATransform3D(mirror.transform(size: bounds.size, anchor: layer.anchorPoint))
        guard !CATransform3DEqualToTransform(layer.sublayerTransform, transform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = transform
        CATransaction.commit()
    }
}

open class LoomLayerSlot {
    package let slotView: LoomNativeContainerView
    public var view: NSView { slotView }
    package var passThroughBackground: Bool {
        get { slotView.passThroughBackground }
        set { slotView.passThroughBackground = newValue }
    }
    package var ignoreHits: Bool {
        get { slotView.ignoreHits }
        set { slotView.ignoreHits = newValue }
    }

    package func bind(_ field: LoomSlotField) {
        slotView.field = field
        slotView.setAccessibilityElement(false)
    }

    public func interaction(accepts: @escaping (CGPoint) -> Bool, press: @escaping (NSEvent) -> Void, zoom: @escaping (NSEvent) -> Bool) {
        slotView.accepts = accepts
        slotView.press = press
        slotView.zoom = zoom
    }

    public var onResize: ((CGSize) -> Void)? {
        get { slotView.resized }
        set { slotView.resized = newValue }
    }
    public var onMove: ((Bool) -> Void)? {
        get { slotView.moved }
        set { slotView.moved = newValue }
    }

    public init(content: NSView? = nil, flipped: Bool = true, interactive: Bool = false) {
        slotView = LoomNativeContainerView(content, takesHits: interactive)
        slotView.usesFlippedCoordinates = flipped
    }
}

private final class LoomExitMonitor: LoomEventMonitor {
    private weak var target: NSView?
    private let area: NSTrackingArea

    init(_ target: NSView, owner: NSView) {
        self.target = target
        area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow], owner: owner, userInfo: nil)
        target.addTrackingArea(area)
    }

    func cancel() { target?.removeTrackingArea(area) }
}

open class LoomPresentationSlot: LoomLayerSlot {
    open var retainWhilePresented: Bool { false }
    open var passive: Bool { false }
    open var blocksScroll: Bool { false }
    public var moved: ((NSEvent) -> Void)?
    public var exited: ((NSEvent) -> Void)?
    public var cursor: (() -> Void)?
    public var release: ((NSEvent) -> Void)?
    public var press: ((NSEvent) -> Void)? {
        get { slotView.press }
        set { slotView.press = newValue }
    }
    public var frame: CGRect {
        get { view.frame }
        set { view.frame = newValue }
    }
    public var bounds: CGRect { view.bounds }
    public var layer: CALayer? { view.layer }
    public var window: NSWindow? { view.window }

    public init(frame: CGRect) {
        super.init(interactive: true)
        view.frame = frame
        view.setAccessibilityElement(false)
        slotView.surface = self
    }

    package func trackExit(of target: NSView) -> LoomEventMonitor { LoomExitMonitor(target, owner: view) }
    open func resize(from previous: CGSize) {}
    public var route: ((NSView, CGPoint) -> NSView?)?
}

public enum LoomColorPickerPalette {
    private static func deviceColor(_ value: UInt32, alpha: CGFloat) -> NSColor {
        NSColor(deviceRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255, blue: CGFloat(value & 0xff) / 255, alpha: alpha)
    }

    public static func components(_ value: UInt32) -> (hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        let color = deviceColor(value, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &v, alpha: nil)
        return (h, s, v)
    }

    public static func rgb(_ value: UInt32, alpha: CGFloat) -> CGColor {
        deviceColor(value, alpha: alpha).cgColor
    }

    public static func background(_ brightness: CGFloat) -> CGColor {
        NSColor(white: brightness, alpha: 1).cgColor
    }

    package static let cardShade = NSColor(red: 0, green: 0x3a / 255.0, blue: 0x80 / 255.0, alpha: 1).cgColor

    package static func darkened(_ color: CGColor, by factor: CGFloat) -> CGColor {
        let color = (NSColor(cgColor: color) ?? .black).usingColorSpace(.deviceRGB) ?? .black
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s, brightness: max(0, min(1, b * factor)), alpha: a).cgColor
    }

    public static var white: CGColor { NSColor.white.cgColor }
    public static var black: CGColor { NSColor.black.cgColor }
    public static var clear: CGColor { NSColor.clear.cgColor }
}

public enum LoomMainScreen {
    public static var scale: CGFloat? { NSScreen.main?.backingScaleFactor }
}

public enum LoomMotionPreferences {
    public static var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

public extension LoomHost {
    var appKitView: NSView? { self as? NSView }

    func move(to frame: CGRect, duration: TimeInterval, timing: CAMediaTimingFunction) {
        guard duration > 0, let view = appKitView else { self.frame = frame; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            view.animator().frame = frame
        }
    }

    func postLayoutChange(focusing element: Any? = nil) {
        guard let element else { return NSAccessibility.post(element: self, notification: .layoutChanged) }
        NSAccessibility.post(element: self, notification: .layoutChanged, userInfo: [.uiElements: [element]])
    }

    var displayScopeAnchor: AnyObject? {
        guard let view = appKitView, let window = view.window else { return nil }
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

public extension LoomInputEvent {
    var appKitEvent: NSEvent? { self as? NSEvent }
}

package extension LoomAccessibilityAction {
    var appKitAction: NSAccessibilityCustomAction { NSAccessibilityCustomAction(name: name, handler: handler) }
}

package extension NSView {
    func embeddedInHost(drawsOutsideFrame: Bool) -> LoomHost {
        let host = NSView()
        frame = host.bounds
        autoresizingMask = [.width, .height]
        host.addSubview(self)
        if drawsOutsideFrame, #available(macOS 14.0, *) {
            host.clipsToBounds = false
            clipsToBounds = false
        }
        return host
    }
}

public extension LoomHostLayer {
    var appKitLayer: CALayer? { self as? CALayer }
}

public extension Element {
    var appKitLayer: CALayer? { renderObject as? CALayer }
}

public extension NSWindow {
    @_disfavoredOverload @discardableResult
    func makeFirstResponder(_ target: LoomFocusTarget?) -> Bool { makeFirstResponder(target as? NSResponder) }
}

public final class LoomOffscreenWindow {
    private let window: NSWindow

    public init(size: CGSize) {
        NSApplication.shared.setActivationPolicy(.accessory)
        window = NSWindow(contentRect: CGRect(x: -12000, y: -12000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    public func show() { window.orderFrontRegardless() }
    public func close() { window.close() }

    public func host(_ view: LoomHost?, size: CGSize? = nil) {
        if let size { window.setContentSize(size) }
        window.contentView = view?.appKitView
    }
}

public enum LoomGrabCursor {
    public static func push() { NSCursor.closedHand.push() }
    public static func pop() { NSCursor.pop() }
}

public enum LoomApplicationFocus {
    public static let gained = [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification]
    public static let lost = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification]
    public static let activityChanges = [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification]
    public static var isActive: Bool { NSApp?.isActive == true }
}

public enum LoomPhysicsColor {
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    public static func components(of color: CGColor) -> [CGFloat]? {
        guard let parts = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, parts.count >= 3 else { return nil }
        return Array(parts.prefix(3))
    }
}

public final class LoomRopeShape {
    public let layer = CAShapeLayer()

    public init(width: CGFloat, color: CGColor?, in host: CALayer) {
        layer.fillColor = nil
        layer.lineWidth = width
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.strokeColor = color ?? CGColor(gray: 0.5, alpha: 1)
        layer.frame = host.bounds
        layer.zPosition = -1
        LoomLayerTransaction.still { host.insertSublayer(layer, at: 0) }
    }

    public var isDrawn: Bool { layer.path != nil }

    public func draw(_ points: [CGPoint]) {
        let path = CGMutablePath()
        path.addLines(between: points)
        if let host = layer.superlayer, layer.frame != host.bounds { layer.frame = host.bounds }
        layer.path = path
    }

    public func remove() { layer.removeFromSuperlayer() }
}

public final class LoomDeformableShape {
    private weak var maskedLayer: CALayer?
    private var priorMask: CALayer?
    private weak var hiddenLayer: CALayer?
    public let clipping = CAShapeLayer()
    public let drawing = CAShapeLayer()

    public init() {}

    public func contains(_ point: CGPoint) -> Bool { drawing.path?.contains(point) == true }

    public func intersects(_ rect: CGRect) -> Bool { drawing.path?.boundingBox.intersects(rect) == true }

    public func remove(opacity: Float?) {
        if let layer = maskedLayer, layer.mask === clipping { layer.mask = priorMask }
        maskedLayer = nil
        priorMask = nil
        if let opacity, let layer = hiddenLayer { layer.opacity = opacity }
        hiddenLayer = nil
        drawing.removeFromSuperlayer()
    }

    public func drawBody(_ outline: [CGPoint], clip: [CGPoint], transform: CATransform3D, of layer: CALayer) {
        if layer.mask !== clipping {
            priorMask = layer.mask
            layer.mask = clipping
            maskedLayer = layer
        }
        clipping.path = Self.closed(clip)
        layer.transform = transform
        drawing.fillColor = layer.backgroundColor
        drawing.path = Self.closed(outline)
    }

    public func drawEdges(_ edges: [(CGPoint, CGPoint)], width: CGFloat, of layer: CALayer) {
        let path = CGMutablePath()
        for (from, to) in edges {
            path.move(to: from)
            path.addLine(to: to)
        }
        drawing.strokeColor = color(of: layer)
        drawing.fillColor = nil
        drawing.lineCap = .round
        drawing.lineWidth = width
        hide(layer)
        drawing.path = path
    }

    public func drawParticles(_ centers: [CGPoint], radius: CGFloat, of layer: CALayer) {
        let path = CGMutablePath()
        for p in centers { path.addEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)) }
        drawing.fillColor = color(of: layer)
        hide(layer)
        drawing.path = path
    }

    public func show(in host: CALayer, opacity: Float) {
        if drawing.superlayer !== host { host.insertSublayer(drawing, at: 0) }
        drawing.opacity = opacity
    }

    private func color(of layer: CALayer) -> CGColor {
        layer.backgroundColor ?? drawing.fillColor ?? NSColor.systemTeal.cgColor
    }

    private func hide(_ layer: CALayer) {
        layer.opacity = 0
        hiddenLayer = layer
    }

    private static func closed(_ points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }
}

extension CALayer {
    package var isHostFlipped: Bool? { (delegate as? NSView)?.isFlipped }
}

extension LoomFont {
    package func width(of text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: self]).width }
}
