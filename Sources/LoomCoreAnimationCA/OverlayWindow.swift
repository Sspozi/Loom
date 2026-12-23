import AppKit
import LoomCore

private final class LoomOverlayHostWindow: NSWindow {
    var takesKey = false
    override var canBecomeKey: Bool { takesKey }
}

package enum LoomScreens {
    package static var frames: [CGRect] { NSScreen.screens.map(\.frame) }
}

open class LoomOverlayPanel {
    public typealias Level = NSWindow.Level
    public static let standardLevel = Level.normal

    public let window: NSWindow
    private let content: NSView
    private var borrowed = BorrowedViews<NSView, NSWindow>()

    package init(content: NSView, screenFrame: CGRect, level: Level) {
        self.content = content
        window = LoomOverlayHostWindow(contentRect: screenFrame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = level
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        content.autoresizingMask = [.width, .height]
        window.contentView = content
    }

    open func update() {}

    open func stopFollowing(_ hosted: LoomKeyframeTarget) {}

    public func show(above target: NSWindow?, takesKey: Bool = false) {
        window.disableScreenUpdatesUntilFlush()
        if let target {
            window.level = target.level
            window.order(.above, relativeTo: target.windowNumber)
        } else {
            window.orderFrontRegardless()
        }
        if takesKey {
            (window as? LoomOverlayHostWindow)?.takesKey = true
            window.makeKey()
        }
        update()
    }

    public func rect(fromScreen rect: CGRect) -> CGRect {
        content.convert(window.convertFromScreen(rect), from: nil)
    }

    package func borrow(_ hosted: LoomHost, at frame: CGRect) {
        if let view = hosted.appKitView { borrow(view, at: frame) }
    }

    public func borrow(_ hosted: NSView, at frame: CGRect) {
        if !borrowed.contains(hosted) {
            let contentWindow = hosted.window.flatMap { $0.contentView === hosted ? $0 : nil }
            borrowed.borrow(hosted, frame: hosted.frame, home: hosted.superview, siblings: hosted.superview?.subviews ?? [], window: contentWindow)
            if let contentWindow {
                let placeholder = NSView(frame: hosted.frame)
                placeholder.autoresizingMask = hosted.autoresizingMask
                contentWindow.contentView = placeholder
            }
        }
        if hosted.superview !== content { content.addSubview(hosted, positioned: .above, relativeTo: nil) }
        hosted.frame = frame
    }

    public func giveBack(_ hosted: NSView, to target: NSWindow) {
        target.disableScreenUpdatesUntilFlush()
        release(hosted)
        target.contentView = hosted
    }

    public func release(_ hosted: NSView) {
        stopFollowing(hosted)
        if borrowed.release(hosted) { hosted.removeFromSuperview() }
    }

    public func giveBack(_ hosted: NSView) {
        stopFollowing(hosted)
        guard let (place, frame) = borrowed.giveBack(hosted, siblings: \.subviews) else { return }
        switch place {
        case let .content(window):
            window.disableScreenUpdatesUntilFlush()
            hosted.removeFromSuperview()
            window.contentView = hosted
            return
        case .nowhere:
            hosted.removeFromSuperview()
            return
        case let .above(sibling, home): home.addSubview(hosted, positioned: .above, relativeTo: sibling)
        case let .bottom(home): home.addSubview(hosted, positioned: .below, relativeTo: nil)
        }
        hosted.frame = frame
    }

    package func giveBackAll() {
        for hosted in borrowed.lastFirst { giveBack(hosted) }
    }

    package func takeDown() {
        window.orderOut(nil)
        window.contentView = nil
    }
}

public enum LoomWindowPop {
    public static let scale = WindowPopScale.away
    package static let key = "loom.windowPop"
    package static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private static var pops = WindowPops<NSWindow>()

    public static func show(_ window: NSWindow, content: NSView?, fade: Double = 0.2, scaleDuration: Double = 0.3) {
        pops.show(window)
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if let content { scaleCenter(content, hiding: false, duration: scaleDuration) }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = fade
            window.animator().alphaValue = 1
        }, completionHandler: nil)
    }

    public static func hide(_ window: NSWindow, content: NSView?, duration: Double = 0.3, completion: (() -> Void)? = nil) {
        if let content { scaleCenter(content, hiding: true, duration: duration) }
        let hide = pops.hide(window)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            window.animator().alphaValue = 0
        }, completionHandler: {
            if pops.finish(hide, of: window) {
                window.orderOut(nil)
                window.alphaValue = 1
                content?.layer?.removeAnimation(forKey: key)
            }
            completion?()
        })
    }

    public static func fadeInTitlebar(of window: NSWindow, duration: Double = 0.2) {
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
        var views: [NSView] = buttons
        if window.titleVisibility == .visible, !window.title.isEmpty, let titlebar = buttons.first?.superview {
            views += titlebar.subviews.filter { $0 is NSTextField }
        }
        let alphas = views.map { ($0, $0.alphaValue) }
        alphas.forEach { $0.0.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            alphas.forEach { $0.0.animator().alphaValue = $0.1 }
        }, completionHandler: nil)
    }

    private static func scaleCenter(_ content: NSView, hiding: Bool, duration: Double) {
        guard let pop = WindowPopScale(hiding: hiding, reducesMotion: reducesMotion(), size: content.frame.size, scale: content.window?.loomRasterScale) else { return }
        if content.layer == nil { content.wantsLayer = true }
        guard let layer = content.layer else { return }
        let animation = CABasicAnimation(keyPath: "transform")
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        animation.fromValue = NSValue(caTransform3D: CATransform3D(pop.from))
        animation.toValue = NSValue(caTransform3D: CATransform3D(pop.to))
        animation.duration = duration
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = !pop.holds
        layer.add(animation, forKey: key)
    }
}

public extension LoomHostWindow {
    func cover(with overlay: LoomHost) {
        guard let overlay = overlay.appKitView else { return }
        (self as? NSWindow)?.contentView?.addSubview(overlay)
    }
}

package extension LoomHost {
    var hostLayer: CALayer? { appKitView?.layer }
    var hostScale: CGFloat? { appKitView?.window?.loomRasterScale }
    var isPlaced: Bool { appKitView?.superview != nil }

    func place(at origin: CGPoint) {
        if frame.origin != origin { appKitView?.setFrameOrigin(origin) }
    }

    var hostIsFlipped: Bool { appKitView?.isFlipped ?? false }

    func displayedImage() -> CGImage? {
        guard let view = appKitView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}
