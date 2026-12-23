import AppKit
import LoomCore
import LoomGeometry

public final class LoomMenuShadowLayer: CALayer {
    public static let inset = LoomMenuPlacement.shadowInset

    private let shadow = CALayer()
    private let cutout = CAShapeLayer()

    public init(radius: CGFloat, opacity: Float, drop: CGFloat = 0) {
        super.init()
        shadow.shadowColor = CGColor(gray: 0, alpha: 1)
        shadow.shadowOpacity = opacity
        shadow.shadowRadius = radius
        shadow.shadowOffset = CGSize(width: 0, height: drop)
        cutout.fillRule = .evenOdd
        mask = cutout
        addSublayer(shadow)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { nil }

    func animateOutline(_ frames: [CGRect], radius: CGFloat, times: [NSNumber], duration: Double) {
        let paths = frames.map { rect in
            let corner = LoomMenuPanelLayout.corner(radius, in: rect)
            return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        let masks = paths.map { shape -> CGPath in
            let path = CGMutablePath()
            path.addRect(cutout.bounds)
            path.addPath(shape, transform: CGAffineTransform(translationX: shadow.frame.minX, y: shadow.frame.minY))
            return path
        }
        shadow.add(LoomMenuPanel.keyframe("shadowPath", paths, times, duration), forKey: "unfold")
        cutout.add(LoomMenuPanel.keyframe("path", masks, times, duration), forKey: "unfold")
    }

    public func update(shape: CGPath, in bounds: CGRect) {
        let inset = LoomMenuShadowLayer.inset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds.insetBy(dx: -inset, dy: -inset)
        cutout.frame = self.bounds
        let path = CGMutablePath()
        path.addRect(self.bounds)
        path.addPath(shape, transform: CGAffineTransform(translationX: inset - bounds.minX, y: inset - bounds.minY))
        cutout.path = path
        shadow.frame = NSRect(x: inset, y: inset, width: bounds.width, height: bounds.height)
        shadow.shadowPath = shape.copy(using: [CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)])
        CATransaction.commit()
    }
}

public final class LoomMenuPanel: LoomPresentationSlot {
    public static let identifier = NSUserInterfaceItemIdentifier("loom.menu.panel")

    public enum Backdrop: Equatable {
        case glass
        case blur
        case veil
    }

    public static let cornerRadius: CGFloat = 12
    public static let appearScale: CGFloat = LoomMenuBubble.appearScale
    public static let submenuAppearScale: CGFloat = 0.55
    public static let fadeDuration: Double = LoomMenuBubble.fadeDuration
    public static var motion: LoomMenuMotion?

    package static var dismissDuration: Double { motion?.hide ?? fadeDuration }
    package static var dismissTiming: CAMediaTimingFunction? { motion?.hide == nil ? nil : CAMediaTimingFunction(name: .linear) }

    public struct Shadow: Equatable {
        public var radius: CGFloat
        public var opacity: Float
        public var drop: CGFloat

        public init(radius: CGFloat, opacity: Float, drop: CGFloat = 0) {
            self.radius = radius
            self.opacity = opacity
            self.drop = drop
        }

        public static let menu = Shadow(radius: 8, opacity: 0.2)
        public static let glassMenu = Shadow(radius: 8, opacity: 0.32, drop: 3)
    }

    public static var supportsGlass: Bool {
        glassClass != nil
    }

    private static var glassClass: NSView.Type? {
        #if arch(x86_64)
        return nil
        #else
        guard let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let setters = ["setStyle:", "setCornerRadius:", "setTintColor:", "setContentView:"]
        return setters.allSatisfy { cls.instancesRespond(to: NSSelectorFromString($0)) } ? cls : nil
        #endif
    }

    public let content: NSView
    public let backdrop: Backdrop
    public let radius: CGFloat
    private let effect: NSView?
    private let glassClip: NSView?
    private let fill = LoomLayerSlot(interactive: true).view
    private let contentHost: NSView?
    private let shadowLayer: LoomMenuShadowLayer?
    private let rimLayer = CALayer()
    private let hairlineLayer = CALayer()
    private let hasRim: Bool

    public var materialView: NSView? { effect }

    public var clipsContentHitsToReveal = false

    public var bodyRect: NSRect? {
        didSet {
            if oldValue != bodyRect { relayout() }
        }
    }

    public var backdropRect: NSRect? {
        didSet {
            if oldValue != backdropRect { relayout() }
        }
    }

    public init(content: NSView, backdrop: Backdrop, dark: Bool, fill color: CGColor, glassTint: CGColor? = nil, scale: CGFloat = 2, cornerRadius: CGFloat = LoomMenuPanel.cornerRadius, rim: Bool = true, shadow: Shadow? = .menu, glassHostsContent: Bool = true, rasterizesVeil: Bool = true) {
        self.content = content
        self.radius = cornerRadius
        self.hasRim = rim
        self.shadowLayer = shadow.map { LoomMenuShadowLayer(radius: $0.radius, opacity: $0.opacity, drop: $0.drop) }
        var backdrop = backdrop
        var glass: NSView?
        if backdrop == .glass {
            glass = LoomMenuPanel.makeGlass(cornerRadius: cornerRadius)
            if glass == nil { backdrop = .blur }
            if let glassTint { glass?.setValue(glassTint.native, forKey: "tintColor") }
        }
        self.backdrop = backdrop
        let appearance = NSAppearance.loom(dark: dark)
        switch backdrop {
        case .glass:
            effect = glass
        case .blur:
            let visual = NSVisualEffectView(frame: .zero)
            visual.wantsLayer = true
            visual.state = .active
            visual.blendingMode = .behindWindow
            visual.material = .menu
            visual.autoresizingMask = []
            effect = visual
        case .veil:
            effect = nil
        }
        effect?.appearance = appearance
        glassClip = backdrop == .glass ? LoomLayerSlot(interactive: true).view : nil
        contentHost = backdrop == .glass && glassHostsContent ? LoomLayerSlot(interactive: true).view : nil
        super.init(frame: .zero)
        route = { [weak self] hit, point in
            guard let self else { return hit }
            guard self.clipsContentHitsToReveal, hit === self.content || hit.isDescendant(of: self.content) else { return hit }
            let local = self.view.convert(point, from: self.view.superview)
            switch LoomMenuPanelLayout.hit(at: local, body: self.bodyRect, backdrop: self.backdropRect, glass: self.backdrop == .glass,
                                           revealed: self.content.layer?.mask?.presentation()?.frame.contains(self.content.convert(local, from: self.view)) != false) {
            case .content:
                return hit
            case .panel:
                return self.view
            case .siblings:
                for sibling in self.view.subviews.reversed() where sibling !== self.content && !self.content.isDescendant(of: sibling) {
                    if let fallback = sibling.hitTest(local) { return fallback }
                }
                return self.view
            }
        }
        view.identifier = Self.identifier
        view.autoresizesSubviews = false
        fill.autoresizesSubviews = false
        glassClip?.autoresizesSubviews = false
        contentHost?.autoresizesSubviews = false
        fill.layer?.isOpaque = false
        fill.layer?.backgroundColor = color
        if let effect, let glassClip {
            glassClip.wantsLayer = true
            glassClip.layer?.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) { glassClip.layer?.cornerCurve = .continuous }
            glassClip.layer?.masksToBounds = true
            glassClip.addSubview(effect)
            view.addSubview(glassClip)
        } else if let effect {
            view.addSubview(effect)
        }
        if let contentHost, let effect {
            contentHost.wantsLayer = true
            contentHost.addSubview(fill)
            contentHost.addSubview(content)
            effect.setValue(contentHost, forKey: "contentView")
        } else {
            view.addSubview(fill)
            view.addSubview(content)
        }
        guard let layer else { return }
        if let shadowLayer { layer.insertSublayer(shadowLayer, at: 0) }
        if rim {
            rimLayer.borderWidth = 1
            hairlineLayer.borderWidth = 0.5
            rimLayer.borderColor = CGColor(gray: 1, alpha: dark ? 0.1 : 0.5)
            hairlineLayer.borderColor = CGColor(gray: 0, alpha: dark ? 0.85 : 0.2)
            for sub in [rimLayer, hairlineLayer] {
                sub.cornerRadius = cornerRadius
                if #available(macOS 10.15, *) { sub.cornerCurve = .continuous }
                sub.zPosition = 1
                layer.addSublayer(sub)
            }
        }
        layer.isOpaque = false
        layer.shouldRasterize = backdrop == .veil && rasterizesVeil
        if backdrop != .glass { layer.rasterizationScale = scale }
        for sub in [layer, effect is NSVisualEffectView ? effect?.layer : nil, fill.layer, content.layer] {
            sub?.cornerRadius = cornerRadius
            if #available(macOS 10.15, *) { sub?.cornerCurve = .continuous }
        }
        layer.masksToBounds = false
        if #available(macOS 14.0, *) { view.clipsToBounds = false }
        if effect is NSVisualEffectView { effect?.layer?.masksToBounds = true }
        if backdrop != .glass || contentHost == nil {
            for sub in [fill.layer, content.layer, rimLayer, hairlineLayer] { sub?.masksToBounds = true }
        }
        layer.backgroundColor = CGColor(gray: 0, alpha: 0.001)
    }

    public override func resize(from previous: CGSize) { relayout() }

    private func relayout() {
        let layout = LoomMenuPanelLayout(bounds: bounds, body: bodyRect, backdrop: backdropRect,
                                         clipsBackdrop: glassClip != nil, hostsContent: contentHost != nil)
        let shape = layout.shape
        glassClip?.frame = layout.backdrop
        effect?.frame = layout.effect
        contentHost?.frame = layout.contentHost
        fill.frame = layout.content
        content.frame = layout.content
        let outline = CGPath(roundedRect: shape, cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer?.update(shape: outline, in: shape)
        if hasRim {
            rimLayer.frame = shape
            hairlineLayer.frame = layout.hairline
            hairlineLayer.cornerRadius = radius + 0.5
        }
        CATransaction.commit()
    }

    package static func makeGlass(cornerRadius: CGFloat) -> NSView? {
        guard let cls = glassClass else { return nil }
        let glass = cls.init(frame: .zero)
        glass.setValue(0, forKey: "style")
        glass.setValue(cornerRadius, forKey: "cornerRadius")
        glass.wantsLayer = true
        return glass
    }

    public func animateAppearance(anchor: NSPoint, fromScale: CGFloat = LoomMenuPanel.appearScale) {
        guard let selfLayer = layer else { return }
        let duration = LoomMenuBubble.duration
        let restingRadius = selfLayer.cornerRadius
        let bubble = LoomMenuBubble(fromScale: fromScale, restingRadius: restingRadius, size: frame.size)
        let count = bubble.frames.count
        let morphsCorner = bubble.morphsCorner && backdrop != .glass
        var innerLayers: [CALayer] = []
        if effect is NSVisualEffectView, let l = effect?.layer { innerLayers.append(l) }
        if let l = fill.layer { innerLayers.append(l) }
        if let l = content.layer { innerLayers.append(l) }
        innerLayers.append(rimLayer)
        innerLayers.append(hairlineLayer)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        var keyTimes: [NSNumber] = []
        var transforms: [Any] = []
        var opacities: [Any] = []
        var radii: [Any] = []
        keyTimes.reserveCapacity(count)
        transforms.reserveCapacity(count)
        opacities.reserveCapacity(count)
        radii.reserveCapacity(count)
        let local = LoomMenuPlacement.appearanceOrigin(anchor: anchor, bounds: bounds, anchorPoint: selfLayer.anchorPoint, flipped: view.superview?.isFlipped ?? selfLayer.isGeometryFlipped)
        for frame in bubble.frames {
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, local.x, local.y, 0)
            transform = CATransform3DScale(transform, frame.scale, frame.scale, 1)
            transform = CATransform3DTranslate(transform, -local.x, -local.y, 0)
            keyTimes.append(NSNumber(value: frame.fraction))
            transforms.append(NSValue(caTransform3D: transform))
            opacities.append(NSNumber(value: Double(frame.opacity)))
            radii.append(NSNumber(value: Double(frame.radius)))
        }
        selfLayer.add(LoomMenuPanel.keyframe("transform", transforms, keyTimes, duration), forKey: "bubbleScale")
        selfLayer.add(LoomMenuPanel.keyframe("opacity", opacities, keyTimes, duration), forKey: "bubbleAlpha")
        if morphsCorner {
            let animation = LoomMenuPanel.keyframe("cornerRadius", radii, keyTimes, duration)
            let hairline = LoomMenuPanel.keyframe("cornerRadius", radii.map { NSNumber(value: (($0 as? NSNumber)?.doubleValue ?? 0) + 0.5) }, keyTimes, duration)
            for l in innerLayers + [selfLayer] {
                if l === hairlineLayer {
                    l.add(hairline, forKey: "bubbleCorner")
                } else {
                    l.cornerRadius = restingRadius
                    l.add(animation, forKey: "bubbleCorner")
                }
            }
        }
    }

    public func animateUnfold(anchor: NSPoint, duration: Double) {
        let shape = backdropRect ?? bounds
        let reveal = LoomMenuPanel.motion?.reveal ?? LoomMenuReveal(nil)
        let anchor = CGPoint(x: anchor.x, y: bounds.height - anchor.y)
        guard let selfLayer = layer, let plan = reveal.plan(anchor: anchor, shape: shape, duration: duration) else { return }
        let keyTimes = plan.fractions.map { NSNumber(value: $0) }
        let rects = plan.rects
        let opacities = plan.opacities.map { NSNumber(value: $0) }
        let views: [NSView] = [fill, content, effect is NSVisualEffectView ? effect : nil].compactMap { $0 }
        var targets: [(layer: CALayer, size: CGSize, local: (CGRect) -> CGRect)] = views.compactMap { view in
            view.layer.map { ($0, view.bounds.size, { rect in view.convert(rect, from: self.view) }) }
        }
        if hasRim {
            targets += [rimLayer, hairlineLayer].map { sublayer in
                let frame = sublayer.frame
                return (sublayer, frame.size, { rect in rect.offsetBy(dx: -frame.minX, dy: -frame.minY) })
            }
        }
        var masks: [(CALayer, CAShapeLayer)] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var veil: CAGradientLayer?
        if let fade = plan.fade, let color = fill.layer?.backgroundColor {
            let gradient = CAGradientLayer()
            gradient.frame = shape
            gradient.colors = [color.copy(alpha: 0) ?? color, color]
            let points = fade.starts.map { NSValue(point: $0) }
            let ends = fade.ends.map { NSValue(point: $0) }
            gradient.startPoint = fade.starts[fade.starts.count - 1]
            gradient.endPoint = fade.ends[fade.ends.count - 1]
            gradient.add(LoomMenuPanel.keyframe("startPoint", points, keyTimes, duration), forKey: "unfoldFade")
            gradient.add(LoomMenuPanel.keyframe("endPoint", ends, keyTimes, duration), forKey: "unfoldFadeEnd")
            selfLayer.addSublayer(gradient)
            targets.append((gradient, shape.size, { $0.offsetBy(dx: -shape.minX, dy: -shape.minY) }))
            veil = gradient
        }
        CATransaction.setCompletionBlock {
            veil?.removeFromSuperlayer()
            for (target, mask) in masks where target.mask === mask { target.mask = nil }
        }
        for (target, size, convert) in targets where target.mask == nil {
            let mask = CAShapeLayer()
            mask.frame = CGRect(origin: .zero, size: size)
            mask.fillColor = CGColor(gray: 0, alpha: 1)
            let paths = rects.map { rect -> CGPath in
                let local = convert(rect)
                let corner = LoomMenuPanelLayout.corner(radius, in: local)
                return CGPath(roundedRect: local, cornerWidth: corner, cornerHeight: corner, transform: nil)
            }
            mask.path = paths.last
            mask.add(LoomMenuPanel.keyframe("path", paths, keyTimes, duration), forKey: "unfold")
            target.mask = mask
            masks.append((target, mask))
        }
        selfLayer.add(LoomMenuPanel.keyframe("opacity", opacities, keyTimes, duration), forKey: "bubbleAlpha")
        if let shadowLayer {
            let local = rects.map { $0.offsetBy(dx: -shape.minX, dy: -shape.minY) }
            shadowLayer.animateOutline(local, radius: radius, times: keyTimes, duration: duration)
        }
        CATransaction.commit()
    }

    public static func unfold(_ fraction: Double, within share: Double) -> Double {
        LoomMenuReveal.unfold(fraction, within: share)
    }

    public func animateShow(anchor: NSPoint, fromScale: CGFloat = LoomMenuPanel.appearScale) {
        if let show = LoomMenuPanel.motion?.show {
            animateUnfold(anchor: anchor, duration: show)
        } else {
            animateAppearance(anchor: anchor, fromScale: fromScale)
        }
    }

    fileprivate static func keyframe(_ keyPath: String, _ values: [Any], _ keyTimes: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = true
        animation.fillMode = .forwards
        return animation
    }
}

public final class LoomMenuSurface {
    public static let inset = LoomMenuPlacement.inset
    public let panel: LoomMenuPanel
    package let slot = LoomLayerSlot(interactive: true)

    public init(panel: LoomMenuPanel) {
        self.panel = panel
        slot.view.layer?.isOpaque = false
        slot.view.layer?.masksToBounds = false
        slot.view.autoresizesSubviews = false
        slot.view.addSubview(panel.view)
        slot.onResize = { [weak panel] size in
            panel?.frame = LoomMenuPlacement.panelFrame(in: size)
        }
        slot.passThroughBackground = true
    }

    public var frame: CGRect {
        get { slot.view.frame }
        set { slot.view.frame = newValue }
    }

    package func dismiss(completion: @escaping () -> Void) {
        slot.ignoreHits = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = LoomMenuPanel.dismissDuration
            if let timing = LoomMenuPanel.dismissTiming { context.timingFunction = timing }
            slot.view.animator().alphaValue = 0
        }, completionHandler: {
            self.slot.view.removeFromSuperview()
            completion()
        })
    }
}

extension LoomMenuSurface {
    package convenience init(content: NSView, style: (backdrop: LoomMenuPanel.Backdrop, dark: Bool, fill: CGColor, radius: CGFloat, rim: Bool), size: CGSize, scale: CGFloat) {
        content.setAccessibilityRole(.menu)
        let panel = LoomMenuPanel(content: content, backdrop: style.backdrop, dark: style.dark, fill: style.fill, scale: scale, cornerRadius: style.radius, rim: style.rim,
                                  shadow: style.backdrop == .glass && LoomMenuPanel.supportsGlass ? .glassMenu : .menu)
        self.init(panel: panel)
        frame = CGRect(origin: .zero, size: LoomMenuPlacement.surfaceSize(content: size))
        panel.view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: panel.view, userInfo: nil))
    }

    package func contains(_ screenPoint: CGPoint) -> Bool {
        panel.bounds.contains(panel.view.point(fromScreen: screenPoint))
    }

    package func fadeIn() {
        panel.layer?.add(Self.fade(), forKey: "opacity")
    }

    fileprivate static func fade() -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.1
        fade.toValue = 1
        fade.duration = LoomMenuPanel.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return fade
    }

    static func appear(_ container: NSView, menu: CGRect, frame: CGRect, cursor: CGPoint) {
        guard let layer = container.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.add(fade(), forKey: "opacity")
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        spring.speed = Float(spring.duration / 0.28)
        let rawAnchor = LoomMenuPlacement.topPanelAnchor(menu: menu, frame: frame, cursor: cursor)
        let anchor = LoomMenuPlacement.appearanceOrigin(anchor: rawAnchor, bounds: container.bounds, anchorPoint: layer.anchorPoint, flipped: container.superview?.isFlipped ?? false)
        func scaled(_ scale: CGFloat) -> NSValue {
            var t = CATransform3DTranslate(CATransform3DIdentity, anchor.x, anchor.y, 0)
            t = CATransform3DScale(t, scale, scale, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -anchor.x, -anchor.y, 0))
        }
        spring.fromValue = scaled(0.2)
        spring.toValue = scaled(1)
        spring.isRemovedOnCompletion = true
        spring.fillMode = .forwards
        layer.add(spring, forKey: "transform")
        CATransaction.commit()
    }
}

public final class LoomMenuWindow: NSPanel {
    private weak var previousMain: NSWindow?
    private var tookMain = false
    private weak var dismissalOwner: NSWindow?
    private weak var topPanel: NSView?

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { true }

    package func show(asMain: Bool, currentMain: NSWindow? = NSApp.mainWindow) {
        if asMain { previousMain = currentMain }
        orderFront(nil)
        if asMain {
            tookMain = true
            makeMain()
        }
    }

    package func dismiss(over owner: LoomHostWindow?, animated: Bool) {
        ignoresMouseEvents = true
        dismissalOwner = owner as? NSWindow
        guard animated else {
            finishDismissal()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = LoomMenuPanel.dismissDuration
            if let timing = LoomMenuPanel.dismissTiming { context.timingFunction = timing }
            animator().alphaValue = 0
        }, completionHandler: {
            self.finishDismissal()
        })
    }

    package func finishDismissal(active: Bool = NSApp.isActive, currentMain: NSWindow? = NSApp.mainWindow, key: NSWindow? = NSApp.keyWindow) {
        let candidate: (NSWindow?) -> LoomMenuWindowDismissalPolicy.Candidate? = { window in
            window.map { .init(isSelf: $0 === self, isVisible: $0.isVisible, canBecomeMain: $0.canBecomeMain) }
        }
        switch LoomMenuWindowDismissalPolicy.restoration(
            tookMain: tookMain,
            appActive: active,
            currentMainIsSelf: currentMain === self,
            currentMainVisible: currentMain?.isVisible == true,
            previousMain: candidate(previousMain),
            keyWindow: candidate(key)
        ) {
        case .previousMain: previousMain?.makeMain()
        case .keyWindow: key?.makeMain()
        case .none: break
        }
        tookMain = false
        previousMain = nil
        dismissalOwner = nil
        orderOut(nil)
        contentView = nil
    }

    package static func finishDismissals(over owner: LoomHostWindow) {
        for case let window as LoomMenuWindow in NSApp.windows where window.dismissalOwner === owner {
            window.finishDismissal()
        }
    }

    package convenience init(over parent: LoomHostWindow?, dark: Bool) {
        self.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        animationBehavior = .none
        colorSpace = (parent as? NSWindow)?.colorSpace ?? .sRGB
        appearance = NSAppearance.loom(dark: dark)
        let content = NSView(frame: .zero)
        content.autoresizesSubviews = false
        content.wantsLayer = true
        content.layer?.isOpaque = false
        contentView = content
    }

    package func add(_ surface: LoomMenuSurface) {
        contentView?.addSubview(surface.slot.view)
    }

    package func fit() {
        guard let content = contentView else { return }
        let views = content.subviews.map { (view: $0, frame: convertToScreen($0.frame)) }
        guard let fitted = LoomMenuPlacement.hostFrame(containing: views.map { $0.frame }), frame != fitted else { return }
        setFrame(fitted, display: false)
        for (view, rect) in views {
            view.frame = convertFromScreen(rect)
        }
    }

    package func addTopPanel(_ panel: LoomHost, frame: CGRect, inset: CGFloat, below surface: LoomMenuSurface) {
        guard let view = panel as? NSView else { return }
        let container = NSView(frame: convertFromScreen(frame))
        container.wantsLayer = true
        container.layer?.isOpaque = false
        let size = view.frame.size
        view.removeFromSuperview()
        view.frame = LoomMenuPlacement.topPanelContentFrame(in: frame, content: size, extra: inset)
        container.addSubview(view)
        contentView?.addSubview(container, positioned: .below, relativeTo: surface.slot.view)
        topPanel = container
    }

    package func moveTopPanel(to frame: CGRect) {
        topPanel?.frame = convertFromScreen(frame)
    }

    package func showTopPanel(menu: CGRect, frame: CGRect, cursor: CGPoint) {
        if let topPanel { LoomMenuSurface.appear(topPanel, menu: menu, frame: frame, cursor: cursor) }
    }

    package func isTopPanel(_ event: LoomInputEvent, view: LoomHost?) -> Bool {
        guard let view = view as? NSView, event.eventWindow === self else { return false }
        return contentView?.hitTest(event.locationInWindow)?.isDescendant(of: view) ?? false
    }

    package func route(_ event: LoomInputEvent) -> LoomInputEvent? {
        guard let event = event as? NSEvent, event.window === self, let content = contentView else { return event }
        switch event.type {
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .scrollWheel, .mouseMoved:
            if let hit = content.hitTest(event.locationInWindow), hit !== content, hit !== topPanel { return event }
        default:
            return event
        }
        let point = convertPoint(toScreen: event.locationInWindow)
        let number = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: windowNumber)
        guard let window = NSApp.window(withWindowNumber: number) else { return nil }
        let wheel = event.type == .scrollWheel
        let moved = wheel || event.type == .mouseMoved
        let mouse = NSEvent.mouseEvent(with: wheel ? .mouseMoved : event.type, location: window.convertPoint(fromScreen: point),
            modifierFlags: event.modifierFlags, timestamp: event.timestamp, windowNumber: number, context: nil,
            eventNumber: moved ? 0 : event.eventNumber, clickCount: moved ? 0 : event.clickCount, pressure: moved ? 0 : event.pressure)
        guard wheel else { return mouse }
        guard let source = event.cgEvent, let target = mouse?.cgEvent else { return nil }
        target.type = .scrollWheel
        for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventDeltaAxis3,
                                    .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventPointDeltaAxis3,
                                    .scrollWheelEventIsContinuous, .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase, .scrollWheelEventScrollCount] {
            target.setIntegerValueField(field, value: source.getIntegerValueField(field))
        }
        for field: CGEventField in [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis3] {
            target.setDoubleValueField(field, value: source.getDoubleValueField(field))
        }
        return NSEvent(cgEvent: target)
    }
}

package struct LoomMenuScreen {
    package let visibleFrame: CGRect
    package let scale: CGFloat

    init(_ screen: NSScreen) {
        visibleFrame = screen.visibleFrame
        scale = screen.backingScaleFactor
    }

    package static var main: LoomMenuScreen? { NSScreen.main.map(LoomMenuScreen.init) }
    package static var pointer: CGPoint { NSEvent.mouseLocation }
}

extension LoomHostWindow {
    package var menuScreen: LoomMenuScreen? { (self as? NSWindow)?.screen.map(LoomMenuScreen.init) }
    package var fillsScreen: Bool { (self as? NSWindow)?.styleMask.contains(.fullScreen) == true }
}

extension LoomHost {
    package var owningWindow: LoomHostWindow? { (self as? NSView)?.window }

    package var screenFrame: CGRect? {
        guard let view = self as? NSView, let window = view.window, let superview = view.superview else { return nil }
        return window.convertToScreen(superview.convert(view.frame, to: nil))
    }

    package func screenRect(_ rect: CGRect) -> CGRect {
        guard let view = self as? NSView, let window = view.window else { return rect }
        return window.convertToScreen(view.convert(rect, to: nil))
    }

    package func point(fromScreen point: CGPoint) -> CGPoint {
        guard let view = self as? NSView, let window = view.window else { return point }
        return view.convert(window.convertPoint(fromScreen: point), from: nil)
    }

    package func isInside(_ host: LoomHost) -> Bool {
        guard let view = self as? NSView, let other = host as? NSView else { return false }
        return view.isDescendant(of: other)
    }

    package func postLayoutChange() {
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }
}

package final class LoomMenuMonitor: LoomEventMonitor {
    private var events: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var parent: NSWindow?
    private let enablesMoves: Bool

    package init(over parent: LoomHostWindow?, crossings: Bool, owns: @escaping (LoomHostWindow) -> Bool, handle: @escaping (LoomInputEvent) -> LoomInputEvent?,
                 closeAll: @escaping () -> Void, close: @escaping () -> Void) {
        let parent = parent as? NSWindow
        self.parent = parent
        enablesMoves = parent?.acceptsMouseMovedEvents == false
        if enablesMoves { parent?.acceptsMouseMovedEvents = true }
        var mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .mouseMoved, .scrollWheel]
        if crossings { mask.formUnion([.mouseEntered, .mouseExited]) }
        events = NSEvent.addLocalMonitorForEvents(matching: mask) { handle($0) as? NSEvent }
        let center = NotificationCenter.default
        if let parent {
            let origin = parent.frame.origin
            observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: parent, queue: .main) { [weak parent] _ in
                if let parent, parent.frame.origin != origin { closeAll() }
            })
            observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: parent, queue: .main) { _ in
                if NSApp.keyWindow.map(owns) != true { closeAll() }
            })
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: parent, queue: .main) { _ in close() })
        }
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in closeAll() })
    }

    package func cancel() {
        if let events { NSEvent.removeMonitor(events) }
        events = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if enablesMoves { parent?.acceptsMouseMovedEvents = false }
        parent = nil
    }

    deinit { cancel() }

    package static func followPress(_ event: LoomInputEvent, _ decide: @escaping (_ sameButton: Bool, _ drag: Bool, _ up: Bool) -> (swallows: Bool, ends: Bool)) {
        guard let button = (event as? NSEvent)?.buttonNumber else { return }
        var monitor: Any?
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]) { next in
            let decision = decide(next.buttonNumber == button,
                                  [.leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(next.type),
                                  [.leftMouseUp, .rightMouseUp, .otherMouseUp].contains(next.type))
            if decision.ends {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
            return decision.swallows ? nil : next
        }
    }
}
