import AppKit
import LoomCore

public protocol LoomMorphLiveLandingSource: AnyObject {
    var morphLandingLayer: CALayer? { get }
}

public protocol LoomMorphHoldObserving: AnyObject {
    func morphHoldDidChange(_ isHeld: Bool)
}

public protocol LoomMorphCornerProviding: AnyObject {
    var morphCornerRadius: CGFloat { get }
    var morphCorners: CACornerMask { get }
}

public protocol LoomFloatingAboveModals: AnyObject {}

public final class LoomModalView: LoomPresentationSlot, ModalDismissing {
    public struct Options: OptionSet {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let overlay = Options(rawValue: 1)
        public static let contentBelowBackground = Options(rawValue: 2)
        public static let redirectMouseAfterClosing = Options(rawValue: 4)
        public static let preserveFocus = Options(rawValue: 8)
    }

    public enum SheetEdge: String {
        case top, bottom, center
    }

    public struct Style {
        public var sheet: SheetEdge?
        var anchor: LoomPopoverAnchor?
        public var dim: CGColor?
        public var background: CGColor?
        public var border: CGColor?
        public var cornerRadius: CGFloat
        public var inset: CGFloat
        public var fullScreen: Bool
        public var visualEffect: Bool
        public var closable: Bool
        public var shadow: Bool

        public init(dim: CGColor? = CGColor(gray: 0, alpha: 0.6), background: CGColor? = nil, border: CGColor? = nil, cornerRadius: CGFloat = LoomModalViewPlan.defaultCornerRadius, inset: CGFloat = 0, fullScreen: Bool = false, visualEffect: Bool = false, closable: Bool = true, shadow: Bool = true, sheet: SheetEdge? = nil) {
            self.sheet = sheet
            self.dim = dim
            self.background = background
            self.border = border
            self.cornerRadius = cornerRadius
            self.inset = inset
            self.fullScreen = fullScreen
            self.visualEffect = visualEffect
            self.closable = closable
            self.shadow = shadow
        }
    }

    public struct WindowTarget {
        public let window: NSWindow
        public let parent: NSView?
        public let inset: CGFloat
        public let overlay: LoomModalOverlayPresentation?

        public init(window: NSWindow, parent: NSView?, inset: CGFloat, overlay: LoomModalOverlayPresentation?) {
            self.window = window
            self.parent = parent
            self.inset = inset
            self.overlay = overlay
        }
    }

    public typealias Appear = LoomModalAppear

    public enum Disappear: Equatable {
        case common
        case noneDelayed(CFTimeInterval)
        case noMorph
        case scaleToRect(NSRect, NSView)

        var request: ModalClosing.Request {
            switch self {
            case .common: return .common
            case .noMorph: return .withoutMorph
            case let .noneDelayed(delay): return .after(delay)
            case let .scaleToRect(rect, _): return .flight(to: rect)
            }
        }

        var flyingView: NSView? {
            guard case let .scaleToRect(_, view) = self else { return nil }
            return view
        }
    }

    final class Container {
        let view = LoomLayerSlot(interactive: true).view
        let clip = LoomLayerSlot(interactive: true).view
        let border: CALayer?

        init(frame: NSRect, style: Style, scale: CGFloat) {
            border = style.border.map { color in
                let layer = CALayer()
                layer.anchorPoint = .zero
                layer.borderWidth = LoomModalViewPlan.borderWidth(scale: scale)
                layer.borderColor = color
                layer.cornerRadius = style.cornerRadius
                if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
                return layer
            }
            view.frame = frame
            view.autoresizesSubviews = false
            view.layerContentsRedrawPolicy = .never
            guard let layer = view.layer else { return }
            layer.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { layer.cornerCurve = .continuous }
            layer.backgroundColor = style.background
            layer.masksToBounds = false
            layer.isOpaque = false
            layer.shouldRasterize = true
            layer.rasterizationScale = scale
            if style.shadow {
                let shadow = NSShadow()
                shadow.shadowBlurRadius = LoomModalViewPlan.shadowBlurRadius
                shadow.shadowColor = NSColor.black.withAlphaComponent(LoomModalViewPlan.shadowAlpha)
                shadow.shadowOffset = .zero
                view.shadow = shadow
            }
            if let border {
                border.frame = view.bounds
                layer.addSublayer(border)
            }
            clip.wantsLayer = true
            clip.layerContentsRedrawPolicy = .never
            clip.layer?.masksToBounds = true
            clip.layer?.cornerRadius = style.cornerRadius
            if #available(macOS 10.15, *) { clip.layer?.cornerCurve = .continuous }
            clip.frame = contentFrame(for: frame.size)
            view.addSubview(clip)
        }

        func contentFrame(for size: NSSize) -> NSRect {
            ModalContainerLayout.clip(in: size, bordered: border != nil)
        }
    }

    private static var stack = ModalStack<LoomModalView>()

    public static var reduceMotion: () -> Bool = { false }
    public static var windowRedirect: ((NSWindow) -> NSWindow)?
    public static var parentViewRedirect: ((NSWindow) -> NSView?)?
    public static var installWindowEscapeHandler: ((NSWindow, @escaping () -> Void) -> (() -> Void)?)?
    public static var resolveWindowTarget: ((NSWindow) -> WindowTarget?)?
    public static var isExternalOverlayRoot: ((NSView) -> Bool)?
    public static var floatsAboveModals: (NSView) -> Bool = { $0 is LoomFloatingAboveModals }

    public let content: NSView
    public let style: Style
    public let options: Options
    public private(set) var key: String?
    public private(set) var overlayPresentation: LoomModalOverlayPresentation?
    public var onBackgroundClick: (() -> Void)?
    public var onPopoverKey: ((UInt16) -> Bool)?
    private var footer: LoomView?
    private var footerHeight: CGFloat = 0
    public var onEscape: (() -> Bool)?
    public var onAppear: (() -> Void)?
    public var onDisappear: (() -> Void)?
    public var onParentResize: ((NSSize) -> Void)?

    let container: Container
    private let effect: NSVisualEffectView?
    private var contentSize: NSSize
    private var outsidePress = ModalOutsidePress()
    private var monitor: Any?
    private var removeWindowEscapeHandler: (() -> Void)?
    private var windowCloseObserver: NSObjectProtocol?
    private var morphSource: (() -> NSView?)?
    private var morph: LoomModalMorph?
    private let sourceHold = ModalSourceHold<NSView>()
    private var morphOrigin = ModalMorphOrigin<CGImage, CACornerMask, (layer: CALayer, host: NSView)>()
    private weak var preparedSource: NSView?
    private var preparedImage: CGImage?
    private var presentedAnimated = false
    private var morphSnapshot: (image: CGImage, screenRect: CGRect)?
    private(set) public var isClosing = false

    var isClosable: Bool { style.closable }
    public var isPresented: Bool { LoomModalViewPlan.isPresented(hasSuperview: view.superview != nil, isClosing: isClosing) }
    public var containerFrame: NSRect { containerView.frame }
    public var containerView: NSView { container.view }

    private var root: NSView { effect ?? view }

    private static func scale(_ view: NSView) -> CGFloat {
        view.window?.loomRasterScale ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private var contentBelow: Bool { options.contains(.contentBelowBackground) }

    private init(content: NSView, size: NSSize, parent: NSView, style: Style, options: Options) {
        self.content = content
        self.style = style
        self.options = options
        contentSize = ModalContainerLayout.contentSize(size)
        let scale = LoomModalView.scale(parent)
        var style = style
        if LoomModalViewPlan.shouldStripBorder(fullScreen: style.fullScreen, contentBelowBackground: options.contains(.contentBelowBackground)) { style.border = nil }
        let bounds = parent.bounds.insetBy(dx: style.inset, dy: style.inset)
        let containerSize = style.fullScreen ? bounds.size : ModalContainerLayout.containerSize(contentSize, bordered: style.border != nil)
        container = Container(frame: NSRect(origin: .zero, size: containerSize), style: style, scale: scale)
        effect = style.visualEffect ? NSVisualEffectView(frame: bounds) : nil
        super.init(frame: bounds)
        route = { [weak self] hit, _ in
            guard let self else { return hit }
            let hitIsChrome = hit === self.view || hit === self.containerView || hit === self.container.clip
            return LoomModalViewPlan.shouldPassThroughHit(blocksScroll: self.blocksScroll, hitIsChrome: hitIsChrome) ? hit : nil
        }
        view.layerContentsRedrawPolicy = .never
        view.layer?.masksToBounds = false
        view.autoresizesSubviews = false
        cursor = { LoomDocumentModal.host.arrowCursor() }
        press = { [weak self] in self?.mouseDown(with: $0) }
        release = { [weak self] in self?.mouseUp(with: $0) }
        exited = { [weak self] _ in
            if let self, self.style.anchor?.exitArea != nil, self.isTop { self.close() }
        }
        layer?.backgroundColor = style.fullScreen ? style.background : style.dim
        layer?.cornerRadius = style.inset
        view.autoresizingMask = [.width, .height]
        if let effect {
            effect.material = NSVisualEffectView.Material(rawValue: LoomMaterialTemplates.ultraDarkRaw) ?? .titlebar
            effect.blendingMode = .withinWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.autoresizingMask = [.width, .height]
            frame = effect.bounds
            effect.addSubview(view)
        }
        if options.contains(.contentBelowBackground) {
            content.frame = NSRect(origin: .zero, size: contentSize)
            content.wantsLayer = true
        } else {
            content.frame = NSRect(origin: .zero, size: style.fullScreen ? container.clip.bounds.size : contentSize)
            container.clip.addSubview(content)
        }
        view.addSubview(containerView)
        center()
    }

    deinit {
        removeEventHandlers()
        sourceHold.release()
    }

    public override var retainWhilePresented: Bool { true }
    public override var passive: Bool { ModalInteractionPolicy.passive(preserveFocus: options.contains(.preserveFocus)) }
    public override var blocksScroll: Bool { ModalInteractionPolicy.blocksScroll(redirectsMouse: options.contains(.redirectMouseAfterClosing)) }

    private func centerContentBelow() {
        guard contentBelow, let parent = content.superview else { return }
        content.setFrameOrigin(ModalContainerLayout.centered(content.frame.size, in: parent.bounds.size).origin)
    }

    private func center() {
        centerContentBelow()
        switch ModalInteractionPolicy.centerBranch(fullScreen: style.fullScreen, contentBelow: contentBelow, hasSheet: style.sheet != nil, hasAnchor: style.anchor != nil) {
        case .anchored:
            if view.superview != nil { resize(contentSize, animated: false) }
        case .fullScreen:
            containerView.frame = bounds
            container.clip.frame = container.contentFrame(for: bounds.size)
            content.frame = container.clip.bounds
            place(ModalContainerLayout.footer(footerHeight, in: container.clip.bounds.size), duration: nil)
        case .centered:
            containerView.setFrameOrigin(ModalContainerLayout.centered(containerView.frame.size, in: bounds.size).origin)
        }
    }

    public override func resize(from oldSize: CGSize) {
        if ModalInteractionPolicy.resizeBranch(hasAnchor: style.anchor != nil) { refreshAnchor(settled: false) } else { center() }
        if bounds.size != oldSize { onParentResize?(bounds.size) }
    }

    var dimColor: CGColor? {
        guard let dim = style.dim, ModalInteractionPolicy.showsDim(fullScreen: style.fullScreen, hasEffect: effect != nil, hasSuperview: view.superview != nil, alpha: Double(dim.alpha)) else { return nil }
        return dim
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView {
        present(content, size: size, in: parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: nil)
    }

    @discardableResult
    public static func present(_ content: NSView, size: NSSize, for window: NSWindow, style: Style = Style(), appear: Appear = .bottomToCenter, animated: Bool = true, key: String? = nil, morphFrom source: (() -> NSView?)? = nil, morphSnapshot: (image: CGImage, screenRect: CGRect)? = nil, options: Options = []) -> LoomModalView? {
        guard let target = ModalWindowRoute(window, preserveFocus: options.contains(.preserveFocus), inset: style.inset,
            custom: { resolveWindowTarget?($0).map { ($0.window, $0.parent, $0.inset, $0.overlay) } },
            redirect: { windowRedirect?($0) }, resolveOverlay: { LoomModalOverlayPresentation.resolve(for: $0) },
            overlayWindow: \.window, redirectParent: { parentViewRedirect?($0) }, content: \.contentView) else { return nil }
        var style = style
        style.inset = target.inset
        if target.activate { target.window.makeKeyAndOrderFront(nil) }
        return present(content, size: size, in: target.parent, style: style, appear: appear, animated: animated, key: key, morphFrom: source, morphSnapshot: morphSnapshot, options: options, overlay: target.overlay)
    }

    private static func present(_ content: NSView, size: NSSize, in parent: NSView, style: Style, appear: Appear, animated: Bool, key: String?, morphFrom source: (() -> NSView?)?, morphSnapshot: (image: CGImage, screenRect: CGRect)?, options: Options, overlay: LoomModalOverlayPresentation?) -> LoomModalView {
        let passive = ModalInteractionPolicy.passive(preserveFocus: options.contains(.preserveFocus))
        let normalized = ModalInteractionPolicy.normalizedPresentation(visualEffect: style.visualEffect, contentBelow: options.contains(.contentBelowBackground), redirectsMouse: options.contains(.redirectMouseAfterClosing), preserveFocus: passive)
        var style = style
        var options = options
        style.visualEffect = normalized.visualEffect
        if !normalized.contentBelow { options.remove(.contentBelowBackground) }
        if !normalized.redirectsMouse { options.remove(.redirectMouseAfterClosing) }
        if normalized.releasesPointerLock { LoomView.releaseActivePointerLock() }
        for modal in stack.replaced(by: key, in: parent.window, overlay: overlay) { modal.close() }
        let start = ModalMorphStart(
            source: source,
            snapshot: morphSnapshot,
            searches: !passive && style.anchor == nil,
            current: LoomModalMorphContext.current,
            owner: LoomModalMorphContext.consumeOwner().map { owner in { [weak owner] in owner } },
            pending: growsFromSnapshot(appear, animated: animated, style: style, options: options) ? LoomModalMorphContext.consumeSnapshot().map { ($0.image, $0.screenRect) } : nil
        )
        let prepared = options.contains(.contentBelowBackground) ? nil : start.source.flatMap { LoomModalView.prepareMorphImage($0, parent: parent, animated: animated, style: style) }
        let modal = LoomModalView(content: content, size: size, parent: parent, style: style, options: options)
        modal.key = key
        modal.overlayPresentation = overlay
        modal.morphSource = start.source
        modal.preparedSource = prepared?.view
        modal.preparedImage = prepared?.image
        modal.morphSnapshot = start.snapshot
        modal.show(in: parent, appear: appear, animated: animated)
        return modal
    }

    private static func growsFromSnapshot(_ appear: Appear, animated: Bool, style: Style, options: Options) -> Bool {
        ModalOpening.growsFromSnapshot(rises: appear == .bottomToCenter, animated: animated, fullScreen: style.fullScreen,
                                       contentBelow: options.contains(.contentBelowBackground), reducesMotion: reduceMotion() || LoomModalMorph.reduceMotion())
    }

    public func isPresented(in window: NSWindow) -> Bool {
        self.window === window || overlayPresentation?.contains(window) == true
    }

    public static func hasModals(in window: NSWindow) -> Bool {
        stack.blocksInput(in: window)
    }

    public static func closeAll(in window: NSWindow? = nil) {
        for modal in stack.closable(in: window) { modal.close() }
    }

    static func dismissAll(in presentation: LoomModalOverlayPresentation) {
        for modal in stack.presented(over: presentation) { modal.close(.noneDelayed(0)) }
    }

    public static func isOverlayRoot(_ view: NSView) -> Bool {
        stack.contains { $0.options.contains(.overlay) && $0.root === view }
    }

    private func show(in parent: NSView, appear: Appear, animated: Bool) {
        let window = parent.window
        let dimmedBelow = LoomModalView.stack.dimOwner(in: window, except: self)
        LoomModalView.stack.push(self)
        let root = self.root
        presentedAnimated = animated
        root.layer?.opacity = 0
        let below = modalInsertionAnchor(
            isOverlay: options.contains(.overlay), subviews: { parent.subviews },
            isOverlayRoot: Self.isOverlayRoot, isExternalOverlayRoot: { Self.isExternalOverlayRoot?($0) == true },
            floatsAbove: Self.floatsAboveModals
        )
        if contentBelow {
            content.layer?.opacity = 0
            if options.contains(.overlay) {
                parent.addSubview(root)
                parent.addSubview(content)
            } else {
                if let below { parent.addSubview(content, positioned: .below, relativeTo: below) } else { parent.addSubview(content) }
                parent.addSubview(root, positioned: .above, relativeTo: content)
            }
            centerContentBelow()
        } else if let below {
            parent.addSubview(root, positioned: .below, relativeTo: below)
        } else {
            parent.addSubview(root)
        }
        if style.anchor != nil || style.sheet != nil {
            center()
            guard !isClosing else { return }
        }
        CATransaction.flush()
        let source = morphCandidate()
        if let source {
            startOpenMorph(from: source)
        } else if let snapshot = morphSnapshot, LoomModalView.growsFromSnapshot(appear, animated: animated, style: style, options: options), let window {
            startSnapshotMorph(snapshot, in: window)
        } else if animated, !LoomModalView.reduceMotion() {
            let entrance = ModalEntrance(appear, to: containerView.frame, fullScreen: style.fullScreen)
            for animation in entrance.container { LoomModalView.play(animation, on: containerView.layer) }
            if let animation = entrance.effect { LoomModalView.play(animation, on: effect?.layer) }
            if entrance.grows, let layer = containerView.layer {
                LoomModalView.grow(layer, size: containerView.frame.size, scale: LoomModalView.scale(view))
            }
        }
        if dimColor != nil {
            dimmedBelow?.setDim(visible: false, against: self, duration: animated ? 0.15 : 0)
        }
        if animated, let layer {
            LoomModalView.play(ModalEntrance.backdrop, on: layer, completion: { [weak self] _ in self?.onAppear?() })
        } else {
            onAppear?()
        }
        if contentBelow {
            if animated, !LoomModalView.reduceMotion() {
                LoomModalView.play(ModalEntrance.contentBelow, on: content.layer)
            }
            content.layer?.opacity = 1
        }
        root.layer?.opacity = 1
        if morph != nil, let source { sourceHold.hold(source) }
        installEventHandlers()
    }

    private static func prepareMorphImage(_ source: () -> NSView?, parent: NSView, animated: Bool, style: Style) -> (view: NSView, image: CGImage)? {
        guard animated, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen, let window = parent.window else { return nil }
        guard let view = source(),
              ModalMorphSource.accepts(inWindow: view.window === window, hidden: view.isHiddenOrHasHiddenAncestor, bounds: view.bounds) else { return nil }
        CATransaction.flush()
        guard let image = LoomModalMorph.controlImage(view) else { return nil }
        return (view, image)
    }

    private func morphCandidate() -> NSView? {
        guard presentedAnimated, let morphSource, !contentBelow, !LoomModalView.reduceMotion(), !LoomModalMorph.reduceMotion(), !style.fullScreen else { return nil }
        guard let source = morphSource(),
              ModalMorphSource.accepts(inWindow: source.window === window, held: source === sourceHold.source,
                                       hidden: source.isHiddenOrHasHiddenAncestor, bounds: source.bounds) else { return nil }
        return source
    }

    private var morphBorder: (CGFloat, CGColor?) {
        guard let border = container.border else { return (0, nil) }
        return (border.borderWidth, border.borderColor)
    }

    private func startOpenMorph(from source: NSView) {
        let sourceRect = self.view.convert(source.bounds, from: source)
        let displayed = self.view.convert(LoomModalMorph.displayedBounds(source), from: source)
        let sourceImage = source === preparedSource ? preparedImage : LoomModalMorph.controlImage(source)
        preparedSource = nil
        preparedImage = nil
        let shape = LoomModalView.controlShape(source)
        morphOrigin.opened(from: .init(rect: sourceRect, radius: shape.radius, corners: shape.corners), image: sourceImage, landsLive: source is LoomMorphLiveLandingSource)
        let border = morphBorder
        let clip = container.clip
        morph = LoomModalMorph.open(host: view, realView: containerView, liveContent: clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: sourceImage, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: shape.radius, controlCorners: shape.corners, from: displayed, to: containerView.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func startSnapshotMorph(_ snapshot: (image: CGImage, screenRect: CGRect), in window: NSWindow) {
        morphSnapshot = nil
        let rect = self.view.convert(window.convertFromScreen(snapshot.screenRect), from: nil)
        let border = morphBorder
        morph = LoomModalMorph.open(host: view, realView: containerView, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: snapshot.image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: 0, from: rect, to: containerView.frame, completion: { [weak self] in
            self?.morph = nil
        })
    }

    private func reattach(_ view: NSView) {
        view.frame = container.contentFrame(for: containerView.bounds.size)
        containerView.addSubview(view)
    }

    static func controlShape(_ view: NSView) -> (radius: CGFloat, corners: CACornerMask) {
        let smallestSide = min(view.bounds.width, view.bounds.height) * 0.7
        return LoomModalMorphGeometry.controlShape(
            root: view,
            allCorners: LoomModalMorph.allCorners,
            boundsSize: { $0.bounds.size },
            overrideRadius: { _ in nil },
            providedShape: { ($0 as? LoomMorphCornerProviding).map { ($0.morphCornerRadius, $0.morphCorners) } },
            layerCornerRadius: { node in
                guard let layer = node.layer else { return 0 }
                return LoomModalMorphGeometry.largestCornerRadius(in: layer, smallestSide: smallestSide, cornerRadius: { $0.cornerRadius },
                                                                  boundsSize: { $0.bounds.size }, sublayers: { $0.sublayers ?? [] })
            },
            children: { $0.subviews }
        )
    }

    private func installEventHandlers() {
        let plan = ModalInteractionPolicy.eventBindingPlan(monitorInstalled: monitor != nil, escapeHandlerInstalled: removeWindowEscapeHandler != nil, hasOverlayPresentation: overlayPresentation != nil, hasWindow: window != nil, passive: passive, redirectsMouse: options.contains(.redirectMouseAfterClosing), anchored: style.anchor != nil)
        if plan.installWindowCloseObserver, let window {
            windowCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                self?.close(.noneDelayed(0))
            }
        }
        guard let mask = plan.localMonitorMask else { return }
        if plan.tryWindowEscapeHandler, let window, let removeHandler = Self.installWindowEscapeHandler?(window, { [weak self] in
            self?.handleEscape()
        }) {
            removeWindowEscapeHandler = removeHandler
            return
        }
        let events: NSEvent.EventTypeMask
        switch mask {
        case .keyDown: events = .keyDown
        case .keyDownAndLeftMouseDown: events = [.keyDown, .leftMouseDown]
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            if event.type == .leftMouseDown { self.close(); return event }
            return self.routeKey(event.keyCode) ? nil : event
        }
    }

    func routeKey(_ code: UInt16) -> Bool {
        let response = ModalKeyResponse(code, receives: isTop, dismissesOnAnyKey: options.contains(.redirectMouseAfterClosing),
                                        composing: window?.isComposingText == true, handledByPopover: style.anchor != nil && onPopoverKey?(code) == true)
        switch response {
        case .dismiss: close()
        case .escape: handleEscape()
        case .pass, .handled: break
        }
        return response.consumesKey
    }

    private func handleEscape() {
        guard onEscape?() != true, style.closable else { return }
        close()
    }

    private func removeEventHandlers() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        removeWindowEscapeHandler?()
        removeWindowEscapeHandler = nil
        if let windowCloseObserver {
            NotificationCenter.default.removeObserver(windowCloseObserver)
            self.windowCloseObserver = nil
        }
    }

    var blocksInput: Bool { ModalInteractionPolicy.blocksInput(isClosing: isClosing, preserveFocus: options.contains(.preserveFocus)) }
    var dimAlpha: CGFloat? { dimColor?.alpha }

    private var isTop: Bool { LoomModalView.stack.receivesInput(self) }

    func setDim(visible: Bool, against other: LoomModalView, duration: CFTimeInterval) {
        guard let color = dimColor, let layer else { return }
        layer.backgroundColor = visible ? color : CGColor(gray: 0, alpha: 0)
        guard duration > 0, let otherAlpha = other.dimAlpha else { return }
        let handover = ModalDimHandover(of: color.alpha, against: otherAlpha, showing: visible)
        let animation = CAKeyframeAnimation(keyPath: "backgroundColor")
        animation.values = handover.alphas.map { alpha -> CGColor in color.copy(alpha: alpha) ?? color }
        animation.keyTimes = handover.times.map { NSNumber(value: $0) }
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "backgroundColor")
    }

    func refreshAnchor(settled: Bool = true) {
        guard isPresented, let anchor = style.anchor else { return }
        if settled || anchor.frame(in: self, size: ModalContainerLayout.containerSize(contentSize, bordered: container.border != nil)) != nil {
            resize(contentSize, animated: false)
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshAnchor() }
        }
    }

    public func setFooter(_ view: LoomView?, height: CGFloat = 0) {
        guard let validatedHeight = ModalInteractionPolicy.footerHeight(contentBelow: contentBelow, isClosing: isClosing, height: Double(height), sameAsContent: view === content, isSameOrDetached: view === footer || view?.superview == nil) else { return }
        if footer !== view {
            footer?.removeFromSuperview()
            footer = view
            if let view { container.clip.addSubview(view, positioned: .above, relativeTo: content) }
        }
        footerHeight = view == nil ? 0 : CGFloat(validatedHeight)
        place(ModalContainerLayout.footer(footerHeight, in: container.clip.bounds.size), duration: nil)
    }

    private func place(_ footerFrame: CGRect, duration: CFTimeInterval?) {
        if let footer { Self.change(footer, to: footerFrame, duration: duration) }
        (content as? LoomView)?.footerInset = footerFrame.size.height
    }

    public func resize(_ size: NSSize, animated: Bool = true) {
        guard !style.fullScreen else { return }
        contentSize = ModalContainerLayout.contentSize(size)
        if contentBelow {
            content.setFrameSize(contentSize)
            centerContentBelow()
            return
        }
        let morphing = morph?.isOpening == true
        let anchor = style.anchor
        let resize = ModalResize(content: contentSize, bordered: container.border != nil, footerHeight: footerHeight,
                                 place: anchor != nil ? .anchored : style.sheet.map { .sheet(edge: $0.rawValue) } ?? .centered)
        let layout: ModalContainerLayout
        let duration: Double?
        switch resize.outcome(from: containerView.frame, in: bounds.size, animated: animated, morphing: morphing, anchor: { anchor?.frame(in: self, size: $0) }) {
        case .dismiss:
            close(.noneDelayed(0))
            return
        case .keep:
            return
        case let .move(target, time):
            layout = target
            duration = time
        }
        LoomModalView.change(containerView, to: layout.container, duration: duration)
        LoomModalView.change(container.clip, to: layout.clip, duration: duration)
        if let border = container.border {
            LoomModalView.change(border, size: layout.container.size, duration: duration)
        }
        LoomModalView.change(content, to: layout.content, duration: duration)
        place(layout.footer, duration: duration)
        if morphing {
            morph?.retarget(to: layout.container, contentSize: layout.clip.size)
        }
    }

    public func close(_ disappear: Disappear = .common, completion: (() -> Void)? = nil) {
        guard ModalInteractionPolicy.canStartClose(isClosing: isClosing) else { return }
        let window = self.window
        let wasDimOwner = LoomModalView.stack.dimOwner(in: window) === self
        isClosing = true
        style.anchor?.detach()
        if let source = style.anchor?.source, source.anchoredPopover === self { source.anchoredPopover = nil }
        removeEventHandlers()
        LoomModalView.stack.remove(self)
        let isNoneDelayed: Bool
        if case .noneDelayed = disappear { isNoneDelayed = true } else { isNoneDelayed = false }
        if wasDimOwner, let below = LoomModalView.stack.dimOwner(in: window, except: self) {
            below.setDim(visible: true, against: self, duration: ModalInteractionPolicy.dimReturnDuration(isNoneDelayed: isNoneDelayed))
        }
        let root = self.root
        let below = contentBelow ? content : nil
        let finish: () -> Void = { [weak self, weak root, weak below] in
            defer { completion?() }
            guard let self else { return }
            root?.removeFromSuperview()
            below?.removeFromSuperview()
            self.sourceHold.release()
            if ModalClosing.dropsContent(anchored: self.style.anchor != nil, preservesFocus: self.options.contains(.preserveFocus), isInside: self.content.superview === self.container.clip) {
                self.content.removeFromSuperview()
            }
            if let footer = self.footer {
                footer.removeFromSuperview()
                self.footer = nil
                (self.content as? LoomView)?.footerInset = 0
            }
            self.overlayPresentation = nil
            self.onDisappear?()
        }
        if ModalInteractionPolicy.shouldTryCloseMorph(isCommon: disappear == .common), closeMorph(finish: finish) {
            return
        }
        if sourceHold.source is LoomMorphLiveLandingSource {
            morph?.cancel()
            morph = nil
        }
        sourceHold.release()
        switch ModalClosing(disappear.request, hasLayer: root.layer != nil) {
        case .now:
            finish()
        case let .later(delay):
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: finish)
        case let .fade(flight):
            if let below { LoomModalView.play(ModalExit.fade, on: below.layer, removeOnCompletion: false) }
            LoomModalView.play(ModalExit.fade, on: root.layer, removeOnCompletion: false, completion: { _ in finish() })
            guard let flight, let view = disappear.flyingView else { return }
            let old = view.convert(view.bounds, to: root)
            root.addSubview(view)
            for animation in ModalExit.flight(from: old, to: flight) { LoomModalView.play(animation, on: view.layer, removeOnCompletion: false) }
        }
    }

    private func closeMorph(finish: @escaping () -> Void) -> Bool {
        let control = morphCandidate().map { source in
            ModalMorphOrigin.Control(view: source, isHeld: source === sourceHold.source, in: view, shape: LoomModalView.controlShape)
        }
        guard let landing = morphOrigin.landing(on: control, container: container.clip.frame), let layer else { return false }
        let live = landing.live
        let closing = ModalMorphClosing(landsLive: live != nil)
        if let duration = closing.dimDuration {
            let from = layer.backgroundColor
            layer.backgroundColor = CGColor(gray: 0, alpha: 0)
            let dim = CABasicAnimation(keyPath: "backgroundColor")
            dim.fromValue = from
            dim.toValue = CGColor(gray: 0, alpha: 0)
            dim.duration = duration
            dim.timingFunction = CAMediaTimingFunction(name: .easeOut)
            dim.isRemovedOnCompletion = false
            dim.fillMode = .forwards
            layer.add(dim, forKey: "modalMorph.dim")
        }
        let border = morphBorder
        let starting = closing.startsWhereOpeningIs ? morph?.presentedOpeningFrame : nil
        morph?.cancel()
        let root = self.root
        morph = LoomModalMorph.close(host: view, realView: containerView, liveContent: container.clip, restoreLiveContent: { [weak self] view in self?.reattach(view) }, controlImage: landing.image, modalImage: nil, backgroundColor: style.background, borderWidth: border.0, borderColor: border.1, cornerRadius: style.cornerRadius, controlCornerRadius: landing.shape.radius, controlCorners: landing.shape.corners, to: landing.shape.rect, from: containerView.frame, liveControl: live, startingFrame: starting, completion: { [weak self, weak root] in
            guard let duration = closing.fadeDuration else {
                self?.morph?.cancel()
                self?.morph = nil
                finish()
                return
            }
            self?.morph = nil
            self?.sourceHold.release()
            guard let rootLayer = root?.layer else { return finish() }
            LoomModalView.add(rootLayer, "opacity", from: 1, to: 0, duration: duration, removeOnCompletion: false, completion: { _ in finish() })
        })
        return true
    }

    private func point(of event: NSEvent) -> CGPoint { view.convert(event.locationInWindow, from: nil) }

    public func mouseDown(with event: NSEvent) {
        outsidePress.begin(!isClosing && style.anchor?.transient != false, at: point(of: event), bounds: bounds, container: containerView.frame)
    }

    public func mouseUp(with event: NSEvent) {
        guard outsidePress.end(at: point(of: event), bounds: bounds, container: containerView.frame) else { return }
        if let onBackgroundClick {
            onBackgroundClick()
        } else if style.closable {
            close()
        }
    }

    static func prepare(_ views: [NSView], attach: () -> Void) -> () -> Void {
        let layers = views.compactMap(\.layer).filter { $0.superlayer == nil }
        let opacities = layers.map(\.opacity)
        layers.forEach { $0.opacity = 0 }
        attach()
        if !layers.isEmpty { CATransaction.flush() }
        return {
            for (layer, opacity) in zip(layers, opacities) { layer.opacity = opacity }
        }
    }

    static func add(_ layer: CALayer?, _ keyPath: String, from: Any, to: Any, duration: CFTimeInterval, spring: Bool = false, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard let layer else { return }
        let animation = ModalLayerAnimation.curve(duration: duration, springs: spring).animation(keyPath: keyPath, from: from, to: to)
        animation.isRemovedOnCompletion = removeOnCompletion
        animation.fillMode = .forwards
        if let completion { animation.delegate = LoomAnimationCompletion(completion) }
        layer.add(animation, forKey: keyPath)
    }

    fileprivate static func add(_ layer: CALayer?, _ track: ModalLayerTrack, duration: CFTimeInterval, spring: Bool = false, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        add(layer, track.keyPath, from: track.from.layerValue, to: track.to.layerValue, duration: duration, spring: spring, removeOnCompletion: removeOnCompletion, completion: completion)
    }

    private static func play(_ animation: ModalLayerAnimation, on layer: CALayer?, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        add(layer, animation.change.track, duration: animation.duration, spring: animation.springs, removeOnCompletion: removeOnCompletion, completion: completion)
    }

    static func grow(_ layer: CALayer, size: CGSize, scale: CGFloat) {
        let growth = ModalGrowth(size: size, scale: scale), spring = ModalGrowth.spring
        LoomBlobLayers.animateSpring(on: layer, mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping,
                                     duration: LoomBlobLayers.settlingDuration(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping),
                                     playback: ModalGrowth.duration, from: growth.from, to: growth.to, removeOnCompletion: true)
    }

    static func change(_ view: NSView, to frame: NSRect, duration: CFTimeInterval?) {
        if let layer = view.layer { ModalLayer(layer: layer).move(from: view.frame, to: frame, duration: duration) }
        view.frame = frame
    }

    static func change(_ layer: CALayer, size: NSSize, duration: CFTimeInterval?) {
        if let duration, layer.bounds.size != size { ModalLayer(layer: layer).resize(to: size, duration: duration) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.bounds = NSRect(origin: .zero, size: size)
        CATransaction.commit()
    }
}

private struct ModalLayer: ModalMotionLayer {
    let layer: CALayer

    var bounds: CGRect { layer.bounds }
    var presentedOrigin: CGPoint? { layer.presentation()?.frame.origin }
    var presentedSize: CGSize? { layer.presentation()?.bounds.size }
    func isAnimating(_ key: ModalMotionKey) -> Bool { layer.animation(forKey: key.rawValue) != nil }
    func stop(_ key: ModalMotionKey) { layer.removeAnimation(forKey: key.rawValue) }

    func animate(_ track: ModalMotionTrack, duration: Double) {
        LoomModalView.add(layer, track.layerTrack, duration: duration)
    }
}

private extension ModalTrackValue {
    var layerValue: Any {
        switch self {
        case let .number(value): return value
        case let .point(value): return NSValue(point: value)
        case let .rect(value): return NSValue(rect: value)
        }
    }
}

extension NSView: ModalHeldSource {
    var heldOpacity: Float? {
        get { layer?.opacity }
        set { if let newValue { layer?.opacity = newValue } }
    }

    var hostsVisualEffect: Bool { self is NSVisualEffectView || subviews.contains(where: \.hostsVisualEffect) }

    func holdDidChange(_ isHeld: Bool) { (self as? LoomMorphHoldObserving)?.morphHoldDidChange(isHeld) }
}

extension NSWindow {
    var isComposingText: Bool { (firstResponder as? NSTextInputClient)?.hasMarkedText() == true }
}
