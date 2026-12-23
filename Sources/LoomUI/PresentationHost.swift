import AppKit
import LoomCore
import LoomNavigation
@_exported import struct LoomNavigation.LoomSwipeTracker

public final class LoomPresentationHost: NSView {
    public var followsElementFrame = false
    private(set) var loadedForeground: CALayer?
    weak var owner: LoomView?
    weak var element: Element?

    var foreground: CALayer {
        if let loadedForeground { return loadedForeground }
        let created = CALayer()
        created.zPosition = 1
        layer?.addSublayer(created)
        loadedForeground = created
        return created
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}
    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let owner, let element, element.rendered else { return nil }
        let local = convert(point, from: superview)
        guard let inParent = LoomPresentationHostPlan.hitTestParentPoint(local: local, bounds: bounds, elementFrame: element.frame, isHidden: isHidden, rendered: element.rendered) else { return nil }
        if LoomView.foregroundHit(element, inParent) { return owner }
        if let hit = owner.resolveNativeHit(super.hitTest(point), point: point, root: self, rootHit: nil), hit !== self { return hit.appKitView }
        return nil
    }
    public override func isAccessibilityElement() -> Bool { false }
}

final class LoomHostedPresentation {
    weak var element: Element?
    weak var host: LoomPresentationHost?
    weak var originalLayer: CALayer?
    var originalOffset: CGPoint = .zero

    init(element: Element, host: LoomPresentationHost) {
        self.element = element
        self.host = host
    }

    func originalFrame(in root: CALayer) -> CGRect? {
        guard let element, let originalLayer, Renderer.reaches(originalLayer, root) else { return nil }
        return originalLayer.convert(LoomPresentationHostPlan.originalFrame(elementFrame: element.frame, offset: originalOffset), to: root)
    }
}

extension LoomFlights {
    static var overlays: [ObjectIdentifier: LoomPresentationHost] = [:]
    static let dropKey = LoomPresentationHostPlan.dropKey

    static func contentView(of window: LoomHostWindow) -> NSView? {
        (window as? NSWindow)?.contentView
    }

    static func unclippedHost(frame: CGRect) -> LoomPresentationHost {
        let host = LoomPresentationHost(frame: frame)
        host.layer?.masksToBounds = false
        return host
    }

    static func overlay(in window: LoomHostWindow) -> LoomPresentationHost? {
        guard let content = contentView(of: window) else { return nil }
        let key = ObjectIdentifier(window)
        if let existing = overlays[key], existing.superview === content {
            if content.subviews.last !== existing { content.addSubview(existing, positioned: .above, relativeTo: nil) }
            return existing
        }
        overlays[key]?.removeFromSuperview()
        let created = unclippedHost(frame: content.bounds)
        created.autoresizingMask = [.width, .height]
        content.addSubview(created, positioned: .above, relativeTo: nil)
        overlays[key] = created
        return created
    }

    static func releaseOverlay(_ window: LoomHostWindow?) {
        guard let window else { return }
        let key = ObjectIdentifier(window)
        guard let overlay = overlays[key] else { return }
        guard LoomPresentationHostPlan.shouldReleaseOverlay(
            usesOverlay: registry.usesOverlay(of: window),
            hasDropAnimation: overlay.layer?.sublayers?.contains(where: { $0.animation(forKey: dropKey) != nil }) == true
        ) else { return }
        overlay.removeFromSuperview()
        overlays[key] = nil
    }

    static func park(_ launch: LoomFlightLaunch, in window: LoomHostWindow) -> CALayer? {
        guard let snapshot = launch.snapshot, let overlay = overlay(in: window), let layer = overlay.layer else { return nil }
        let parked = CALayer()
        parked.contents = snapshot
        parked.contentsGravity = .resize
        parked.cornerRadius = launch.cornerRadius
        parked.masksToBounds = LoomPresentationHostPlan.shouldMaskParked(cornerRadius: launch.cornerRadius)
        LoomLayerTransaction.still {
            parked.frame = overlay.convert(LoomPresentationHostPlan.parkedFrame(snapshotFrame: launch.snapshotFrame, launchFrame: launch.frame), from: nil)
            layer.addSublayer(parked)
        }
        return parked
    }

    static func fadeParked(_ parked: LoomHostLayer, _ drop: LoomFlightDrop, completion: @escaping () -> Void) {
        guard let parked = parked as? CALayer, parked.superlayer != nil else { return parked.removeFromSuperlayer() }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak parked] in
            parked?.removeFromSuperlayer()
            completion()
        }
        let group = CAAnimationGroup()
        group.animations = dropAnimations(drop)
        group.duration = drop.span
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        parked.add(group, forKey: dropKey)
        CATransaction.commit()
    }

    static func dropAnimations(_ drop: LoomFlightDrop) -> [CAAnimation] {
        drop.tracks.map { track in
            let animation = track.curve.animation(keyPath: track.keyPath, from: CGFloat(1), to: track.to)
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            return animation
        }
    }
}

enum LoomFlightStandIns {
    static let fadeKey = LoomPresentationHostPlan.standInFadeKey
    static var queue = LoomFlightStandInQueue<CALayer, ImageLayer>()

    static func watch(_ poster: CALayer, image: ImageLayer, until: CFTimeInterval) {
        queue.add(poster, over: image, until: until)
        check()
    }

    static func check() {
        let pass = queue.check(at: CACurrentMediaTime(), covers: { $0.superlayer === $1 }, isDrawn: { hasVisiblePixels($0.contents) })
        for poster in pass.dropped { poster.removeFromSuperlayer() }
        for poster in pass.fading { fade(poster) }
        guard pass.schedulesNext else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomPresentationHostPlan.standInPollInterval) {
            queue.pollFired()
            check()
        }
    }

    static func fade(_ poster: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak poster] in poster?.removeFromSuperlayer() }
        poster.opacity = 0
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = LoomPresentationHostPlan.standInFadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        poster.add(fade, forKey: fadeKey)
        CATransaction.commit()
    }

    static func hasVisiblePixels(_ contents: Any?) -> Bool {
        guard let contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return false }
        let image = contents as! CGImage
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return true
        default:
            let size = LoomPictureSample.side
            let format = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let sample = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format) else { return false }
            sample.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return (sample.makeImage()?.dataProvider?.data as Data?).map(LoomPictureSample.isVisible(rgba:)) ?? false
        }
    }
}

extension LoomView {
    public func attachImagePlaceholder(_ layer: CALayer, to element: Element, clip options: LoomImageOptions) -> Bool {
        guard let image = element.renderObject as? ImageLayer, image.owner === element else { return false }
        image.sublayers?.first(where: { $0.name == ImageLayer.placeholderName })?.removeFromSuperlayer()
        if options.hasCorners {
            let mask = CAShapeLayer()
            mask.frame = layer.bounds
            mask.path = LoomCornerRadii(options).path(mask.bounds)
            layer.mask = mask
        }
        layer.name = ImageLayer.placeholderName
        image.addSublayer(layer)
        return true
    }

    func standIn(_ snapshot: LoomPixelImage, inside target: Element, of arrival: LoomFlightArrival, until: CFTimeInterval) {
        let placed = layoutFrame(of: target).origin
        let shown = rect(of: target).origin
        let shift = CGPoint(x: placed.x - shown.x, y: placed.y - shown.y)
        target.forEachDescendant { child in
            guard child.kind == .image, let image = child.renderObject as? ImageLayer, image.owner === child, image.isSourceBacked, image.superlayer != nil,
                  let crop = arrival.crop(rect(of: child).offsetBy(dx: shift.x, dy: shift.y)) else { return }
            let poster = CALayer()
            poster.contents = snapshot
            poster.contentsGravity = .resize
            poster.contentsRect = crop
            poster.frame = image.bounds
            guard attachImagePlaceholder(poster, to: child, clip: image.sourceKey?.options ?? LoomImageOptions()) else { return }
            LoomFlightStandIns.watch(poster, image: image, until: until)
        }
    }

    public func setPresentationHosts(_ hosts: [(element: Element, host: LoomPresentationHost)]) {
        for (element, host) in hosts {
            host.owner = self
            host.element = element
        }
        let (routes, changed) = LoomPresentationPlan.routes(hosts, previous: renderer.presentations, shown: { ($0.element, $0.host) }, make: LoomHostedPresentation.init)
        renderer.presentations = routes
        guard !changed.isEmpty else { return }
        renderer.presentationRoutesChanged = true
        LoomLayer.geometryGeneration &+= 1
        for value in changed {
            if let element = value.element { LoomPresentationPlan.markForRender(element) }
        }
        updateForReorder(animation: 0, curve: nil)
    }

    func syncPresentationHostFrames(animation: Double, curve: LoomCurve?) {
        for presentation in renderer.presentations.values {
            guard let element = presentation.element, let host = presentation.host, host.followsElementFrame, host.superview === self else { continue }
            let frame = frameInRoot(element)
            switch LoomPresentationPlan.move(from: host.frame, to: frame, animation: host.layer == nil ? 0 : animation, curve: curve) {
            case .none: continue
            case .jump: host.frame = frame
            case let .animate(curve):
                guard let layer = host.layer else { continue }
                LoomCurve.update(layer, properties: [.position, .bounds], curve: curve) { host.frame = frame }
            }
        }
    }

    public func layoutFrame(of element: Element) -> CGRect {
        frameInRoot(element)
    }

    public func unprojectedFrame(of element: Element) -> CGRect? {
        renderer.presentations[ObjectIdentifier(element)]?.originalFrame(in: renderer.root)
    }
}

public final class LoomPreviewWindow {
    private static var open: [NSWindow] = []

    @discardableResult
    public static func present(_ bytes: Data, fileName: String, dark: Bool, onEmit: ((String, [Value]) -> Void)? = nil) -> NSWindow {
        present(bytes, fileName: fileName, context: LoomUIContext(theme: dark ? .dark : .light, localize: { $0 }), prelude: nil, onEmit: onEmit)
    }

    @discardableResult
    public static func present(_ bytes: Data, fileName: String, context: LoomUIContext, prelude: String?, onEmit: ((String, [Value]) -> Void)? = nil) -> NSWindow {
        let content: NSView
        let title: String
        do {
            let doc = try LoomFile.load(bytes, fileName: fileName, prelude: prelude)
            let view = LoomView(document: doc, theme: context.theme, frame: NSRect(x: 0, y: 0, width: 440, height: 720))
            view.onEmit = { name, args in onEmit?(name, args) }
            view.onUpdate = { [weak view] _ in
                guard let view = view, let limit = view.runtime.exceeded else { return }
                view.onUpdate = nil
                DispatchQueue.main.async { [weak view] in
                    guard let window = view?.window else { return }
                    let label = NSTextField(wrappingLabelWithString: "\(fileName)\n\n\(limit)")
                    label.frame = view?.frame ?? .zero
                    label.autoresizingMask = [.width, .height]
                    window.contentView = label
                }
            }
            content = view
            title = doc.title.isEmpty ? fileName : doc.title
        } catch {
            let label = NSTextField(wrappingLabelWithString: "\(fileName)\n\n\(error)")
            label.frame = NSRect(x: 0, y: 0, width: 440, height: 200)
            content = label
            title = fileName
        }
        let window = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Loom · \(title)"
        window.isReleasedWhenClosed = false
        content.autoresizingMask = [.width, .height]
        window.contentView = content
        window.center()
        window.makeKeyAndOrderFront(nil)
        if let v = content as? LoomView { window.makeFirstResponder(v) }
        open.removeAll { !$0.isVisible }
        open.append(window)
        return window
    }
}

public extension LoomLayerSlot {
    convenience init(_ control: LoomNativeControl, flipped: Bool = true) {
        self.init(content: control.view, flipped: flipped, interactive: control.hitPolicy != .none)
    }
}

public class LoomNativeContainer: LoomNativeMotionControl {
    public let control: LoomNativeControl
    private let slot: LoomLayerSlot
    private var container: LoomNativeContainerView { slot.slotView }

    public static func wrapping(_ control: LoomNativeControl) -> LoomNativeContainer {
        control is LoomNativePlaybackControl ? LoomNativePlaybackContainer(control) : LoomNativeContainer(control)
    }

    fileprivate init(_ control: LoomNativeControl) {
        self.control = control
        slot = LoomLayerSlot(control)
    }

    public var view: NSView { container }
    public var hitPolicy: LoomNativeHitPolicy { control.hitPolicy }
    public var followsAncestorOpacity: Bool { control.followsAncestorOpacity }
    public var followsAncestorMotion: Bool { control.followsAncestorMotion }
    public var clipsToScrollViewport: Bool { control.clipsToScrollViewport }
    public func frame(for rect: CGRect) -> CGRect { control.frame(for: rect) }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        control.update(element, theme: theme, animated: animated)
        let style = element.style
        container.setMirror(LoomNativeContainerPlan.mirrorScale(scaleX: style.scaleX, scaleY: style.scaleY))
        round(style, animated: animated)
    }

    public func move(to frame: CGRect, curve: LoomCurve?) {
        guard let layer = container.layer else {
            container.frame = frame
            return
        }
        var targets: [(CALayer, [LoomLayerProperty])] = [(layer, [.position, .bounds, .sublayerTransform])]
        if let inner = control.view.layer { targets.append((inner, [.position, .bounds])) }
        LoomCurve.update(targets, curve: curve) { container.frame = frame }
    }

    private func round(_ style: ElementStyle, animated: Bool) {
        guard let layer = container.layer else { return }
        let corners = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
        let maxCorner = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) }
        let radius = LoomNativeContainerPlan.resolvedCornerRadius(maxCornerRadius: maxCorner, fallback: style.cornerRadius)
        let mask = corners?.maskedCorners ?? LoomCornerRadii.all
        if layer.maskedCorners != mask { layer.maskedCorners = mask }
        layer.loomContinuousCorners = corners?.continuous ?? false
        let current = layer.cornerRadius
        guard current != radius else { return }
        let from = (layer.presentation() ?? layer).cornerRadius
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.cornerRadius = radius
        CATransaction.commit()
        guard LoomNativeContainerPlan.shouldAnimateCornerRadius(current: current, next: radius, animated: animated, animationDuration: style.animation) else { return }
        let curve = style.animationCurve ?? LoomCurve(kind: .timing("default"), duration: style.animation, delay: 0)
        layer.add(curve.animation(keyPath: "cornerRadius", from: from, to: radius), forKey: "cornerRadius")
    }
}

final class LoomNativePlaybackContainer: LoomNativeContainer, LoomNativePlaybackControl {
    var playsInBackgroundWindow: Bool { (control as? LoomNativePlaybackControl)?.playsInBackgroundWindow ?? false }
    func setPlayable(_ playable: Bool) { (control as? LoomNativePlaybackControl)?.setPlayable(playable) }
}

public protocol LoomEventTransparentView: AnyObject {
    var isEventLess: Bool { get }
}

public struct LoomWindowBridge {
    public var inLiveSwiping: (NSWindow) -> Bool = { _ in false }
    public var navigationSwipeBlocked: (NSWindow) -> Bool = { _ in false }
    public var blocksNavigationSwipe: (NSWindow) -> Bool = { _ in false }
    public var abortSwiping: (NSWindow) -> Void = { _ in }
    public var ensureSwipeBlocker: (NSWindow, @escaping (NSWindow) -> Bool) -> Void = { _, _ in }
    public var setScrollWheelHandler: (NSWindow, AnyObject, @escaping (NSEvent) -> Bool) -> Void = { _, _, _ in }
    public var trackSwipe: (NSWindow, NSView, @escaping (NSEvent?) -> Void) -> Void = { _, _, _ in }
    public var acceptsFirstMouse: (NSWindow) -> Bool = { _ in true }
    public var removeAllHandlers: (NSWindow, AnyObject) -> Void = { _, _ in }
    public var removeObserver: (NSWindow, AnyObject) -> Void = { _, _ in }
    public var removeKeyHandler: (NSWindow, AnyObject, UInt16) -> Void = { _, _, _ in }
    public var setKeyHandler: (NSWindow, AnyObject, UInt16, HandlerPriority, NSEvent.ModifierFlags?, @escaping (NSEvent) -> KeyHandlerResult) -> Void = { _, _, _, _, _, _ in }
    public var setResponder: (NSWindow, AnyObject, HandlerPriority, @escaping () -> NSResponder?) -> Void = { _, _, _, _ in }
    public var applyResponderIfNeeded: (NSWindow) -> Void = { _ in }

    public init() {}
}

public extension LoomView {
    static var accessibilityTreeEnabled: () -> Bool = { true }
    static var readingOrder: ([Any], (items: [Any], frame: CGRect)?) -> [Any] = { items, header in (header?.items ?? []) + items }
    static var defaultBackgroundColor: () -> CGColor = { NSColor.clear.cgColor }
    static var defaultListBackgroundColor: () -> CGColor = { NSColor.clear.cgColor }
    static var windowBridge = LoomWindowBridge()
    static var isWindowLiveSwiping: (NSWindow) -> Bool { { windowBridge.inLiveSwiping($0) } }
}

public extension NSView {
    func _mouseInside() -> Bool {
        guard let window else { return false }
        let point = window.mouseLocationOutsideOfEventStream
        guard let hit = window.contentView?.hitTest(point) else { return false }
        let transparent = (hit as? LoomEventTransparentView)?.isEventLess == true
        return (transparent || hit === self || hit.isDescendant(of: self)) && NSPointInRect(convert(point, from: nil), bounds)
    }

    func onHorizontalSwipe(in window: NSWindow?, _ handler: @escaping (inout LoomSwipeTracker, Bool) -> Bool) {
        guard let window else { return }
        let bridge = LoomView.windowBridge
        bridge.ensureSwipeBlocker(window) { !$0.sheets.isEmpty || LoomMenuPresenter.isShown }
        bridge.setScrollWheelHandler(window, self) { [weak self, weak window] event in
            guard event.phase == .began, let self, let window, !bridge.inLiveSwiping(window),
                  !(self is LoomNavigationStage && bridge.navigationSwipeBlocked(window)),
                  var tracker = LoomSwipeTracker(event, inverted: System.isScrollInverted), self._mouseInside(),
                  handler(&tracker, true) else { return false }
            bridge.trackSwipe(window, self) { [weak self] event in
                guard let self else { return }
                if let event, event.type == .scrollWheel, event.phase == .changed, !self._mouseInside() { return }
                let flings = (self as? LoomNavigationStage)?.swipeBackUsesDistanceThreshold == false
                guard var next = tracker.advanced(by: event, inverted: System.isScrollInverted, width: self.bounds.width, flings: flings) else { return }
                _ = handler(&next, event != nil)
                tracker = next
            }
            return false
        }
    }
}
