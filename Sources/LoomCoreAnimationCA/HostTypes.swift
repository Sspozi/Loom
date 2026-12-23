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
extension NSView: LoomFocusHost {}
extension NSWindow: LoomHostWindow {
    public var focusTarget: LoomFocusTarget? { firstResponder }
}
extension NSView: LoomFollowingView {}
package extension LoomHostWindow {
    var focusedHost: LoomFocusHost? {
        if let editor = focusTarget as? NSTextView, editor.isFieldEditor { return editor.delegate as? NSView }
        return focusTarget as? NSView
    }

    func focus(_ host: LoomFocusHost) -> Bool { (self as? NSWindow)?.makeFirstResponder(host.appKitView) ?? false }
}
extension CALayer: LoomHostLayer {}
extension CATransaction: LoomTransactionHost {}
public typealias LoomLayerTransaction = LoomLayerTransactions<CATransaction>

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

public protocol LoomStageDropTarget: AnyObject {
    func enter(_ sender: NSDraggingInfo)
    func updateDrop(at location: NSPoint)
    func performDrop(at location: NSPoint) -> Bool
    func endDrop()
}

open class LoomStageView: NSView {
    public weak var dropTarget: LoomStageDropTarget?

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizesSubviews = false
    }

    public required init?(coder: NSCoder) { nil }

    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { dropTarget != nil || super.acceptsFirstMouse(for: event) }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.enter(sender)
        return .copy
    }

    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let dropTarget else { return [] }
        dropTarget.updateDrop(at: sender.draggingLocation)
        return .copy
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { dropTarget?.performDrop(at: sender.draggingLocation) ?? false }
    public override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }
    public override func draggingEnded(_ sender: NSDraggingInfo?) { dropTarget?.endDrop() }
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

    internal var drawsSystemMaterial: Bool { self is NSVisualEffectView }

    func move(to frame: CGRect, duration: TimeInterval, timing: CAMediaTimingFunction, implicitly: Bool = false, completion: (() -> Void)? = nil) {
        guard duration > 0, let view = appKitView else {
            self.frame = frame
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = timing
            if implicitly { context.allowsImplicitAnimation = true }
            view.animator().frame = frame
        }, completionHandler: completion)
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

package enum LoomLayerHost {
    package static func make(frame: CGRect) -> (view: LoomHost, layer: CALayer)? {
        let view = NSView(frame: frame)
        view.wantsLayer = true
        return view.layer.map { (view, $0) }
    }
}

package extension LoomHost {
    var parentHost: LoomHost? { appKitView?.superview }
    var visibleBounds: CGRect { appKitView?.visibleRect ?? .null }

    func addHost(_ host: LoomHost) {
        if let view = host.appKitView { appKitView?.addSubview(view) }
    }

    func layoutNow() { appKitView?.layoutSubtreeIfNeeded() }

    func pinSize() -> () -> Void {
        guard let view = appKitView else { return {} }
        let mask = view.autoresizingMask
        view.autoresizingMask = []
        return { view.autoresizingMask = mask }
    }

    func rect(_ rect: CGRect, from host: LoomHost) -> CGRect { appKitView?.convert(rect, from: host.appKitView) ?? rect }
    func point(_ point: CGPoint, from host: LoomHost) -> CGPoint { appKitView?.convert(point, from: host.appKitView) ?? point }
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
    package var isHostDark: Bool { (delegate as? NSView)?.effectiveAppearance.loomIsDark == true }

    package var hostMaterial: LoomNativeMaterial? {
        if let blur = delegate as? NSVisualEffectView { return .blur(withinWindow: blur.blendingMode == .withinWindow) }
        if #available(macOS 26.0, *), let glass = delegate as? NSGlassEffectView { return .glass(cornerRadius: glass.cornerRadius) }
        return nil
    }

    package var hostWindowBackground: CGColor {
        var color = NSColor.windowBackgroundColor.cgColor
        if #available(macOS 11, *), let blur = delegate as? NSVisualEffectView {
            blur.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.windowBackgroundColor.cgColor }
        }
        return color
    }
}

extension LoomFont {
    package func width(of text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: self]).width }
}

open class LoomSearchEditor: NSObject, NSTextViewDelegate, LoomSlotField {
    package struct Setup {
        let frame: CGRect
        let font: LoomFont
        let ink: CGColor
        let title: String
        let hidden: Bool

        package init(frame: CGRect, font: LoomFont, ink: CGColor, title: String, hidden: Bool) {
            self.frame = frame
            self.font = font
            self.ink = ink
            self.title = title
            self.hidden = hidden
        }
    }

    public var onScroll: ((NSEvent) -> Void)?
    public var onCommand: ((Selector) -> Bool)?
    public var clearAccessibilityLabel: String?
    public let layer = CALayer()
    public private(set) weak var host: NSView?
    public private(set) lazy var holder = CALayer()
    public private(set) lazy var icon = CALayer()
    public private(set) lazy var placeholder = CALayer()
    public private(set) lazy var clear = CALayer()
    public private(set) lazy var spinner = CALayer()
    public private(set) var scroll: NSClipView?
    public private(set) var input: NSTextView?
    package private(set) lazy var accessibilityField = LoomSearchAccessibility(field: self)
    package private(set) lazy var clearElement = LoomSearchClearElement(field: self)

    package let editorOnly: Bool
    package weak var presentation: NSView?
    package var setup: (() -> Setup)?
    package var bidi: ((NSTextStorage, NSRange) -> (rightToLeft: Bool, neighbor: (_ index: Int, _ right: Bool) -> Int?)?)?
    package var pressedClear: Bool?
    package var selectionAnchor: Int?
    private var installed = false
    private let editor = LoomSingleLineEditor()
    private var measured: (string: String, size: CGSize)?

    public var frame: CGRect {
        didSet { if frame != oldValue { frameChanged(from: oldValue) } }
    }

    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var window: NSWindow? { presentation?.window ?? host?.window ?? scroll?.window }
    public var textInput: NSTextView { makeInput() }
    public var text: String { input?.string ?? "" }

    public var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            input?.isEditable = isEnabled
            input?.isSelectable = isEnabled
            if !isEnabled {
                pressedClear = nil
                resignInput()
            }
        }
    }

    package init(frame: CGRect, editorOnly: Bool) {
        self.frame = frame
        self.editorOnly = editorOnly
        super.init()
        guard !editorOnly else { return }
        layer.actions = Self.layerActions
        layer.anchorPoint = .zero
        layer.bounds = bounds
        layer.masksToBounds = true
        layer.edgeAntialiasingMask = []
        layer.loomContinuousCorners = true
        for l in [holder, icon, placeholder, clear, spinner] {
            l.actions = Self.noActions
            l.anchorPoint = .zero
            l.edgeAntialiasingMask = []
            l.masksToBounds = true
        }
        holder.addSublayer(placeholder)
        holder.addSublayer(icon)
        layer.addSublayer(holder)
        layer.addSublayer(clear)
        layer.addSublayer(spinner)
        spinner.isHidden = true
        clear.isHidden = true
        clear.opacity = 0
    }

    private static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
    private static let layerActions: [String: CAAction] = noActions.merging(["cornerRadius": NSNull(), "borderWidth": NSNull(), "borderColor": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]) { $1 }

    open var inputFrame: CGRect { .zero }
    open var accessibilityShowsField: Bool { scroll?.isHidden != false }
    open var showsClearForAccessibility: Bool { false }
    open var clearScreenFrame: CGRect { .zero }
    open var screenFrame: CGRect { .zero }
    open var accessibleText: String { text }
    open var accessibleTitle: String { "" }
    open func frameChanged(from old: CGRect) {}
    open func backingPropertiesChanged() {}
    open func editorFocused(_ focused: Bool) {}
    open func editorEditing(_ began: Bool) {}
    open func editorChanged() {}
    open func editorMoved() {}
    open func editorCancelled() {}
    open func editorHandles(_ command: Selector) -> Bool { false }
    open func editorAccepts(_ replacement: String?, in range: NSRange, isEmpty: Bool) -> Bool { true }
    open func editorLeaves(for window: LoomHostWindow?) {}
    open func requestCancel() {}
    open func mouseDown(at p: CGPoint) {}
    open func mouseUp(at p: CGPoint) {}
    open func accessibilityPress() -> Bool { false }
    open func accessibilityFocusChanged(_ focused: Bool) {}
    open func accessibilitySetValue(_ value: Any?) {}

    public lazy var slot: LoomLayerSlot = {
        let slot = LoomLayerSlot(interactive: true)
        slot.view.frame = frame
        frame.origin = .zero
        slot.view.layerContentsRedrawPolicy = .never
        slot.onResize = { [weak self] size in self?.frame.size = size }
        slot.bind(self)
        install(in: slot.view)
        return slot
    }()

    public func install(in view: NSView) {
        precondition(!editorOnly)
        host = view
        installed = true
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        clearElement.setAccessibilityParent(view)
        _ = makeInput()
        placeParts()
    }

    package func attach(to superlayer: CALayer, in view: NSView) {
        guard host !== view || installed || layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer else { return }
        host = view
        installed = false
        if layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer { superlayer.addSublayer(layer) }
        placeParts()
    }

    public func detach() {
        layer.removeFromSuperlayer()
        if installed { scroll?.removeFromSuperview() }
        host = nil
    }

    package func placeParts() {
        guard !editorOnly else { return }
        let origin = installed ? frame.origin : .zero
        if layer.position != origin {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = origin
            CATransaction.commit()
        }
        layoutInput()
    }

    public func hostRect(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    package func makeInput() -> NSTextView {
        if let input { return input }
        guard let setup = setup?() else { preconditionFailure("search field has no setup") }
        let scroll = NSClipView(frame: setup.frame)
        scroll.drawsBackground = false
        let input = LoomSingleLineEditor.make()
        input.frame = CGRect(origin: .zero, size: scroll.frame.size)
        input.wantsLayer = true
        input.font = setup.font
        scroll.documentView = input
        color(input, setup.ink)
        input.delegate = self
        editor.onBecome = { [weak self] in self?.editorFocused(true) }
        editor.onResign = { [weak self] in self?.editorFocused(false) }
        input.setAccessibilityRole(.textField)
        input.setAccessibilitySubrole(.searchField)
        title(input, setup.title)
        scroll.isHidden = setup.hidden
        if !editorOnly {
            editor.onBackingChange = { [weak self] in self?.backingPropertiesChanged() }
            editor.onWindowWillChange = { [weak self] next in self?.editorLeaves(for: next) }
            if installed { host?.addSubview(scroll) }
        }
        editor.bind(input)
        self.scroll = scroll
        self.input = input
        layoutInput()
        return input
    }

    private func color(_ input: NSTextView, _ ink: CGColor) {
        input.textColor = ink.native
        input.insertionPointColor = ink.native
    }

    private func title(_ input: NSTextView, _ title: String) {
        input.setAccessibilityLabel(accessibleTitle)
        input.setAccessibilityPlaceholderValue(title)
    }

    package func styleInput(ink: CGColor, title: String) {
        guard let input else { return }
        color(input, ink)
        self.title(input, title)
    }

    package func releaseScroll() -> NSView? {
        scroll?.removeFromSuperview()
        scroll?.isHidden = false
        return scroll
    }

    package func focusInput() {
        window?.makeFirstResponder(makeInput())
    }

    package func resignInput() {
        if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
    }

    package func layoutInput() {
        guard let scroll else { return }
        if !editorOnly {
            let frame = hostRect(inputFrame)
            if scroll.frame != frame { scroll.frame = frame }
        }
        sizeEditor(for: scroll.frame.size)
    }

    package func sizeEditor(for size: CGSize) {
        guard let input else { return }
        let used = usedSize(input)
        let target = CGRect(origin: .zero, size: LoomSingleLine.editorSize(text: used, viewport: size))
        if input.frame != target { input.frame = target }
    }

    private func usedSize(_ input: NSTextView) -> CGSize {
        let string = input.string
        if let measured, measured.string == string { return measured.size }
        let size = input.textStorage?.size() ?? .zero
        measured = (string, size)
        return size
    }

    package func fillInput(_ string: String) {
        makeInput().string = string
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    package func animateResize(_ resize: () -> Void) {
        let bounds = layer.presentation()?.bounds ?? layer.bounds
        let position = clear.presentation()?.position ?? clear.position
        resize()
        for (target, keyPath, from, to) in [(layer, "bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds)), (clear, "position", NSValue(point: position), NSValue(point: clear.position))] {
            let a = CABasicAnimation(keyPath: keyPath)
            a.fromValue = from
            a.toValue = to
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.add(a, forKey: "search.resize." + keyPath)
        }
    }

    package func slideHolder(by distance: CGFloat, editor: Bool) {
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = distance
        slide.toValue = 0
        slide.duration = 0.2
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        holder.add(slide, forKey: "search.slide")
        if editor { input?.layer?.add(slide, forKey: "search.slide") }
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        editorAccepts(replacementString, in: affectedCharRange, isEmpty: textView.textStorage.map { $0.length == 0 } ?? textView.string.isEmpty)
    }

    public func textDidChange(_ notification: Notification) {
        guard let input else { return }
        selectionAnchor = nil
        LoomSingleLineEditor.normalize(input)
        editorChanged()
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        selectionAnchor = nil
        if input?.hasMarkedText() == true { editorMoved() }
    }

    private func moveVisually(_ input: NSTextView, command: Selector) -> Bool {
        guard let step = LoomSearchFieldCaretMove.step(of: NSStringFromSelector(command)),
              !input.hasMarkedText(), input.selectedRanges.count == 1, let storage = input.textStorage else { return false }
        guard let line = bidi?(storage, NSRange(location: 0, length: storage.length)) else { return false }
        let move = LoomSearchFieldCaretMove(from: input.selectedRange(), anchor: selectionAnchor, forward: step.right != line.rightToLeft, extending: step.extending) {
            line.neighbor($0, step.right)
        }
        input.setSelectedRange(move.selection)
        selectionAnchor = move.anchor
        input.scrollRangeToVisible(NSRange(location: move.head, length: 0))
        return true
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isEnabled else { return true }
        if let onCommand, onCommand(commandSelector) { return true }
        if editorHandles(commandSelector) { return true }
        if #available(macOS 27.0, *), moveVisually(textView, command: commandSelector) { return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            editorCancelled()
            return true
        }
        return false
    }

    public func textDidBeginEditing(_ notification: Notification) { editorEditing(true) }
    public func textDidEndEditing(_ notification: Notification) { editorEditing(false) }

    public func accessibilityClearChildren(parent: Any) -> [Any] {
        guard showsClearForAccessibility else { return [] }
        if (clearElement.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { clearElement.setAccessibilityParent(parent) }
        return [clearElement]
    }

    package func accessibilityFieldChildren(parent: Any) -> [Any] {
        if (accessibilityField.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { accessibilityField.setAccessibilityParent(parent) }
        return [accessibilityField]
    }

    package func accessibilityChildren(parent: Any) -> [Any] {
        if !isEnabled || accessibilityShowsField { return accessibilityFieldChildren(parent: parent) }
        return (scroll.map { [$0] } ?? []) + accessibilityClearChildren(parent: parent)
    }
}

extension LoomHost {
    private var searchMotionKey: String { "loom.search.editor.slide" }

    package func slideDocument(to frame: CGRect, curve: LoomCurve?) {
        guard let clip = self as? NSClipView else { return }
        let previousX = clip.frame.minX
        clip.frame = frame
        guard previousX != frame.minX, let layer = clip.documentView?.layer else { return }
        let renderedOffset = layer.presentation()?.transform.m41 ?? 0
        layer.removeAnimation(forKey: searchMotionKey)
        guard let curve else { return }
        layer.add(curve.animation(keyPath: "transform.translation.x", from: previousX + renderedOffset - frame.minX, to: 0), forKey: searchMotionKey)
    }
}

extension CGColor {
    package var inSRGB: CGColor { native.usingColorSpace(.sRGB)?.cgColor ?? self }
}

extension CGContext {
    package func drawPlaceholder(_ line: CTLine, at point: CGPoint, height: Int, scale: CGFloat) {
        translateBy(x: 0, y: CGFloat(height))
        scaleBy(x: scale, y: -scale)
        setAllowsFontSubpixelPositioning(true)
        setShouldSubpixelPositionFonts(true)
        setAllowsAntialiasing(true)
        setShouldAntialias(true)
        setAllowsFontSmoothing(scale == 1)
        setShouldSmoothFonts(scale == 1)
        textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        textPosition = point
        CTLineDraw(line, self)
    }
}

package final class LoomSearchClearElement: NSAccessibilityElement {
    weak var field: LoomSearchEditor?

    init(field: LoomSearchEditor) {
        self.field = field
        super.init()
    }

    package override func accessibilityRole() -> NSAccessibility.Role? { .button }
    package override func accessibilityLabel() -> String? { field?.clearAccessibilityLabel }
    package override func accessibilityFrame() -> NSRect { field?.clearScreenFrame ?? .zero }
    package override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    package override func accessibilityPerformPress() -> Bool {
        guard let field, field.isEnabled else { return false }
        field.requestCancel()
        return true
    }
}

package final class LoomSearchAccessibility: NSAccessibilityElement {
    weak var field: LoomSearchEditor?

    init(field: LoomSearchEditor) {
        self.field = field
        super.init()
    }

    package override func isAccessibilityElement() -> Bool { true }
    package override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    package override func accessibilitySubrole() -> NSAccessibility.Subrole? { .searchField }
    package override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    package override func accessibilityValue() -> Any? { field?.accessibleText }
    package override func accessibilityLabel() -> String? { field?.accessibleTitle }
    package override func accessibilityFrame() -> NSRect { field?.screenFrame ?? .zero }
    package override func accessibilityChildren() -> [Any]? { field?.accessibilityClearChildren(parent: self) ?? [] }
    package override func accessibilityPerformPress() -> Bool { field?.accessibilityPress() ?? false }

    package override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        super.setAccessibilityFocused(accessibilityFocused)
        field?.accessibilityFocusChanged(accessibilityFocused)
    }

    package override func setAccessibilityValue(_ accessibilityValue: Any?) {
        field?.accessibilitySetValue(accessibilityValue)
    }

    package override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) { return isAccessibilityEnabled() }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}

package final class LoomSingleLineEditor {
    package init() {}

    package var onBecome: (() -> Void)?
    package var onResign: (() -> Void)?
    package var onBackingChange: (() -> Void)?
    package var onWindowWillChange: ((NSWindow?) -> Void)?
    private var attachment: NSKeyValueObservation?
    private var focus: NSKeyValueObservation?
    private var scale: NSKeyValueObservation?
    private var active = false

    package func bind(_ input: NSTextView) {
        attachment = input.observe(\.window, options: [.initial, .old]) { [weak self] editor, change in
            guard let self else { return }
            if let old = change.oldValue ?? nil, old !== editor.window { onWindowWillChange?(editor.window) }
            focus = editor.window?.observe(\.firstResponder, options: [.initial]) { [weak self, weak editor] window, _ in
                self?.setActive(window.firstResponder === editor)
            }
            scale = editor.window?.observe(\.backingScaleFactor, options: [.initial]) { [weak self] _, _ in self?.onBackingChange?() }
            if editor.window == nil { setActive(false) }
        }
    }

    private func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if value { onBecome?() } else { onResign?() }
    }

    package static func normalize(_ input: NSTextView) {
        guard !input.hasMarkedText(), let line = LoomSingleLineText(input.string, selection: input.selectedRange()) else { return }
        input.string = line.text
        input.setSelectedRange(line.selection)
    }

    package static func make() -> NSTextView {
        let input: NSTextView
        if #available(macOS 13.0, *) {
            input = NSTextView(usingTextLayoutManager: false)
        } else {
            input = NSTextView(frame: .zero)
        }
        input.focusRingType = .none
        input.backgroundColor = .clear
        input.drawsBackground = false
        input.isRichText = false
        input.allowsUndo = false
        input.isAutomaticTextCompletionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        if #available(macOS 14.0, *) {
            input.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            input.writingToolsBehavior = .none
        }
        input.textContainer?.maximumNumberOfLines = 1
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.heightTracksTextView = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = false
        return input
    }
}
