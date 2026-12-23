import AppKit
import LoomCore
import LoomNavigation

public enum LoomModalMorphContext {
    public struct Snapshot {
        public let image: CGImage
        public let screenRect: CGRect

        public init(image: CGImage, screenRect: CGRect) {
            self.image = image
            self.screenRect = screenRect
        }
    }

    public static let snapshotMaxAge: CFAbsoluteTime = ModalMorphSource.snapshotMaxAge
    public static let ownerMaxAge: CFAbsoluteTime = ModalMorphSource.ownerMaxAge

    public static var acceptsOwner: (NSView) -> Bool = { view in
        view is LoomAttributedText || view is LoomPresentationHost
    }

    private static let sources = ModalContextPolicy<NSView>()
    private static let regions = ModalContextPolicy<InteractionContentAnchor.Region>()

    public static var current: (() -> NSView?)? { sources.current }
    public static var currentRegion: (() -> InteractionContentAnchor.Region?)? { regions.current }

    public static func withRegion<Result>(_ region: (() -> InteractionContentAnchor.Region?)?, perform action: () throws -> Result) rethrows -> Result {
        try regions.withSource(region, perform: action)
    }

    private static let handoff = ModalMorphHandoff<CGImage, NSView>()

    public static func withSource<Result>(_ source: (() -> AnyObject?)?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(source.map { source in { source() as? NSView } }, perform: action)
    }

    public static func withSource<Result>(host: AnyObject?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(host: host, perform: action)
    }

    public static func register(image: CGImage, screenRect: CGRect) {
        let registration = handoff.register(image: image, screenRect: screenRect, at: CFAbsoluteTimeGetCurrent())
        DispatchQueue.main.asyncAfter(deadline: .now() + snapshotMaxAge + 0.05) {
            handoff.expire(registration)
        }
    }

    public static func clear() {
        handoff.clear()
    }

    public static var hasSnapshot: Bool { handoff.hasSnapshot }

    public static func consumeSnapshot() -> Snapshot? {
        handoff.consumeSnapshot(at: CFAbsoluteTimeGetCurrent()).map { Snapshot(image: $0.image, screenRect: $0.screenRect) }
    }

    public static func registerOwner(_ host: LoomHost) {
        let view = (host as? NSView).flatMap { acceptsOwner($0) ? $0 : nil }
        handoff.registerOwner(view, at: CFAbsoluteTimeGetCurrent())
    }

    public static func clearOwner(_ host: LoomHost) {
        if let view = host as? NSView { handoff.clearOwner(view) }
    }

    public static func consumeOwner() -> NSView? {
        handoff.consumeOwner(at: CFAbsoluteTimeGetCurrent()) { $0.window == nil ? nil : $0.bounds }
    }
}

public final class LoomModalOverlayPresentation: ModalOverlayHost {
    final class OverlayWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private static let overlays = ModalOverlayRegistry<LoomModalOverlayPresentation>()

    public static var presentationParent: (NSWindow) -> NSWindow? = { _ in nil }

    public let window: NSWindow
    public private(set) weak var sourceWindow: NSWindow?
    public private(set) weak var mainWindow: NSWindow?
    let hostedPresentation: AnyObject?
    private var lifecycle: ModalOverlayLifecycle<NSObjectProtocol>?

    public static func resolve(for requested: NSWindow) -> LoomModalOverlayPresentation? {
        overlays.resolve(
            for: requested,
            keyWindow: { NSApp.keyWindow },
            parent: { presentationParent($0) },
            isVisible: { $0.isVisible },
            create: LoomModalOverlayPresentation.init(main:source:)
        )
    }

    public static func adopt(
        window: NSWindow,
        main: NSWindow?,
        source: NSWindow?,
        retaining host: AnyObject,
        observeClosing: (@escaping () -> Void) -> (() -> Void)
    ) -> LoomModalOverlayPresentation {
        overlays.adopt(window: window, host: host) {
            let presentation = LoomModalOverlayPresentation(window: window, main: main, source: source, host: host)
            let removeObserver = observeClosing { [weak presentation] in
                guard let presentation else { return }
                LoomModalView.dismissAll(in: presentation)
            }
            presentation.lifecycle = .hosted(removeCloseObserver: removeObserver)
            return presentation
        }
    }

    private init(window: NSWindow, main: NSWindow?, source: NSWindow?, host: AnyObject) {
        self.window = window
        mainWindow = main
        sourceWindow = source
        hostedPresentation = host
    }

    private init(main: NSWindow, source: NSWindow) {
        mainWindow = main
        sourceWindow = source
        hostedPresentation = nil
        let window = OverlayWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = false
        window.level = source.level
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.appearance = main.appearance
        window.colorSpace = main.colorSpace
        window.contentView?.wantsLayer = true
        self.window = window
        lifecycle = .startOwned(
            main: main,
            source: source,
            updateFrame: { [weak self] in
                self?.updateFrame()
            },
            attach: { source.addChildWindow(window, ordered: .above) },
            dismiss: { [weak self] in
                guard let self else { return }
                LoomModalView.dismissAll(in: self)
            },
            observe: { event, target, action in
                let name: Notification.Name
                switch event {
                case .resize: name = NSWindow.didResizeNotification
                case .move: name = NSWindow.didMoveNotification
                case .close: name = NSWindow.willCloseNotification
                }
                return NotificationCenter.default.addObserver(forName: name, object: target, queue: .main) { _ in action() }
            }
        )
    }

    deinit {
        lifecycle?.finish(
            isKey: { window.isKeyWindow },
            detach: { window.parent?.removeChildWindow(window) },
            hide: { window.orderOut(nil) },
            removeObserver: NotificationCenter.default.removeObserver,
            source: { sourceWindow },
            isVisible: { $0.isVisible },
            makeKey: { $0.makeKey() }
        )
    }

    public func contains(_ window: NSWindow) -> Bool {
        self.window === window || mainWindow === window || sourceWindow === window
    }

    private func updateFrame() {
        guard let mainWindow, let view = mainWindow.contentView else { return }
        window.setFrame(mainWindow.convertToScreen(view.convert(view.bounds, to: nil)), display: true)
    }
}

public protocol InteractionContentViewProtocol: AnyObject {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView?
    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor?
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable)
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView)
}

public extension InteractionContentViewProtocol {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? { nil }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {}

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        contentInteractionView(for: stableId, animateIn: animateIn).map(InteractionContentAnchor.init(view:))
    }
}

public struct InteractionContentAnchor {
    public struct Region {
        public let view: NSView
        public let rect: NSRect

        public init(view: NSView, rect: NSRect) {
            self.view = view
            self.rect = rect
        }

        public init(host: LoomHost, rect: CGRect) { self.init(view: host as! NSView, rect: rect) }
    }

    public struct Resolved {
        public let screenFrame: NSRect
        fileprivate let view: NSView
        fileprivate let region: NSRect?

        public func frame(in target: NSView) -> NSRect? {
            InteractionContentAnchor.frame(in: target.window) { window in
                target.convert(window.convertFromScreen(screenFrame), from: nil)
            }
        }

        public func snapshotView() -> NSView? {
            guard let region else { return view.copy() as? NSView }
            let snapshot = NSView(frame: NSRect(origin: .zero, size: region.size))
            snapshot.wantsLayer = true
            snapshot.layer?.contents = LoomModalMorph.controlImage(view, rect: region)
            return snapshot
        }

        public func transitionImage() -> LoomImage? {
            if let region {
                return LoomModalMorph.controlImage(view, rect: region).map { LoomImage($0, size: region.size) }
            }
            guard let snapshot = snapshotView(), let contents = snapshot.layer?.contents,
                  CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
            return LoomImage(contents as! CGImage, size: snapshot.frame.size)
        }
    }

    private let source: () -> (view: NSView, region: NSRect?)?

    public init(view: NSView) {
        source = { [weak view] in view.map { ($0, nil) } }
    }

    public init(host: LoomHost) { self.init(view: host as! NSView) }

    public func child(_ index: Int) -> InteractionContentAnchor? {
        source().flatMap { Self.child(index, in: $0.view.subviews) }.map(Self.init(view:))
    }

    public init(region: @escaping () -> Region?) {
        source = { region().map { ($0.view, $0.rect) } }
    }

    public var isAttached: Bool { source()?.view.window != nil }

    public func resolve() -> Resolved? {
        guard let source = source(),
              let screenFrame = Self.resolve(in: source.view.window, rect: source.region ?? source.view.bounds, convert: { window, rect in
                  window.convertToScreen(source.view.convert(rect, to: nil))
              }) else { return nil }
        return Resolved(screenFrame: screenFrame, view: source.view, region: source.region)
    }
}

extension LoomModalMorph {
    public static var roundedCornerRadius: ((NSView) -> CGFloat?)?

    static func systemReducesMotion() -> Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static func systemScreenHeight() -> CGFloat? { NSScreen.screens.first?.frame.height }
    static func systemBeep() { NSSound.beep() }

    private static let settings = LoomModalTransition.Settings(
        reduceMotion: { LoomModalMorph.reduceMotion() },
        durationScale: { LoomModalMorph.durationScale() },
        snapshot: snapshotImage,
        configureMask: { $0.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull()] },
        prepareViews: LoomModalView.prepare,
        makeDelegate: LoomAnimationCompletion.init
    )

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, from controlRect: NSRect, to modalRect: NSRect, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.open(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 from: controlRect, to: modalRect, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalMorph.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, completion: @escaping () -> Void) -> LoomModalMorph? {
        LoomModalTransition.close(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent,
                                 controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor,
                                 borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius,
                                 controlCornerRadius: controlCornerRadius, controlCorners: controlCorners,
                                 to: controlRect, from: modalRect, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion).map(LoomModalMorph.init)
    }

    static func displayedBounds(_ view: NSView) -> NSRect {
        LoomModalTransition.displayedBounds(view)
    }

    public static func controlImage(_ view: NSView) -> CGImage? {
        ModalMorphCapture.controlImage(isAttached: view.window != nil, size: view.bounds.size, hasChildren: !view.subviews.isEmpty, contents: {
            guard let contents = view.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
            return (contents as! CGImage)
        }, capture: { controlImage(view, rect: displayedBounds(view)) })
    }

    public static func controlImage(_ view: NSView, rect: NSRect) -> CGImage? {
        ModalMorphCapture.request(rect: rect, windowNumber: view.window?.windowNumber) { rect in
            view.window?.convertToScreen(view.convert(rect, to: nil)) ?? rect
        }.flatMap(image)
    }

    public static func snapshotImage(_ view: NSView) -> CGImage? {
        ModalMorphCapture.snapshot(size: view.bounds.size, cached: {
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.cgImage
        }, isBlank: isMostlyBlank, rendered: { renderToImage(view) })
    }

    private static func renderToImage(_ view: NSView) -> CGImage? {
        guard let layer = view.layer else {
            return nil
        }
        let scale = view.window?.loomRasterScale ?? 2
        guard let (width, height) = LoomModalMorphGeometry.snapshotPixelSize(boundsSize: view.bounds.size, scale: scale),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        forceLayerDisplay(view)
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    private static func forceLayerDisplay(_ view: NSView) {
        view.layer?.setNeedsDisplay()
        view.layer?.displayIfNeeded()
        for subview in view.subviews {
            forceLayerDisplay(subview)
        }
    }

    public static func controlShape(_ view: NSView, coverageRatio: CGFloat = 0.7) -> (radius: CGFloat, corners: CACornerMask) {
        LoomModalMorphGeometry.controlShape(
            root: view,
            allCorners: allCorners,
            coverageRatio: coverageRatio,
            boundsSize: { $0.bounds.size },
            overrideRadius: { roundedCornerRadius?($0) },
            providedShape: { ($0 as? LoomMorphCornerProviding).map { ($0.morphCornerRadius, $0.morphCorners) } },
            layerCornerRadius: { $0.layer?.cornerRadius ?? 0 },
            children: { $0.subviews }
        )
    }
}

extension ModalMorphOrigin.Control where Image == CGImage, Corners == CACornerMask, Live == (layer: CALayer, host: NSView) {
    init(view: NSView, isHeld: Bool, in target: NSView, shape: @escaping (NSView) -> (radius: CGFloat, corners: CACornerMask)) {
        let source = view as? LoomMorphLiveLandingSource
        self.init(isHeld: isHeld, landsLive: source != nil, live: {
            guard let layer = source?.morphLandingLayer, let host = view.superview else { return nil }
            return (layer, host)
        }, shape: {
            let rect = target.convert(view.bounds, from: view)
            let outline = shape(view)
            return .init(rect: rect, radius: outline.radius, corners: outline.corners)
        })
    }

    init(region: LoomDocumentModal.Region, isHeld: Bool, in target: NSView) {
        self.init(isHeld: isHeld, landsLive: region.landingLayer != nil, live: {
            region.landingLayer?().map { ($0, region.view) }
        }, shape: {
            .init(rect: target.convert(region.rect, from: region.view), radius: region.cornerRadius, corners: LoomModalMorph.allCorners)
        })
    }
}
