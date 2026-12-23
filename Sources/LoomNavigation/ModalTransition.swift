import AppKit
import LoomCore
import LoomCoreAnimation
import LoomGeometry

public final class LoomModalTransition {
    public static let allCorners: CACornerMask = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]

    public struct Settings {
        let reduceMotion: () -> Bool
        let durationScale: () -> Double
        let snapshot: (NSView) -> CGImage?
        let configureMask: (CAShapeLayer) -> Void
        let prepareViews: ([NSView], () -> Void) -> () -> Void
        let makeDelegate: (@escaping (Bool) -> Void) -> CAAnimationDelegate

        public init(reduceMotion: @escaping () -> Bool, durationScale: @escaping () -> Double,
                    snapshot: @escaping (NSView) -> CGImage?, configureMask: @escaping (CAShapeLayer) -> Void,
                    prepareViews: @escaping ([NSView], () -> Void) -> () -> Void,
                    makeDelegate: @escaping (@escaping (Bool) -> Void) -> CAAnimationDelegate) {
            self.reduceMotion = reduceMotion
            self.durationScale = durationScale
            self.snapshot = snapshot
            self.configureMask = configureMask
            self.prepareViews = prepareViews
            self.makeDelegate = makeDelegate
        }
    }

    static let sampleRate = ModalMotion.sampleRate
    public static let maximumDuration = ModalMotion.maximumDuration
    public static let geometryTolerance = ModalMotion.geometryTolerance
    static var shadowRadius: CGFloat { NavigationLayout.metrics.dimension("radius") }

    public struct Spring {
        let omega: Double
        let damping: Double

        public init(omega: Double, damping: Double) {
            self.omega = omega
            self.damping = damping
        }

        private static func preset(_ name: String) -> Spring {
            let pair = NavigationLayout.metrics[name]!.asList!
            return Spring(omega: pair[0].asFiniteDouble!, damping: pair[1].asFiniteDouble!)
        }

        public static var openPosition: Spring { preset("openPosition") }
        public static var openWidth: Spring { preset("openWidth") }
        public static var openHeight: Spring { preset("openHeight") }
        public static var closePosition: Spring { preset("closePosition") }
        public static var closeWidth: Spring { preset("closeWidth") }
        public static var closeHeight: Spring { preset("closeHeight") }

        fileprivate var motion: ModalMotion.Spring {
            ModalMotion.Spring(omega: omega, damping: damping)
        }

        public func remaining(at time: Double) -> CGFloat { motion.remaining(at: time) }
        func remainingVelocity(at time: Double) -> CGFloat { motion.remainingVelocity(at: time) }
        func impulse(at time: Double) -> CGFloat { motion.impulse(at: time) }
        func impulseVelocity(at time: Double) -> CGFloat { motion.impulseVelocity(at: time) }
    }

    public struct Channel {
        let from: CGFloat
        let to: CGFloat
        let spring: Spring
        let tolerance: CGFloat
        let initialVelocity: CGFloat

        public init(from: CGFloat, to: CGFloat, spring: Spring, tolerance: CGFloat, initialVelocity: CGFloat = 0) {
            self.from = from
            self.to = to
            self.spring = spring
            self.tolerance = tolerance
            self.initialVelocity = initialVelocity
        }

        private var motion: ModalMotion.Channel {
            ModalMotion.Channel(from: from, to: to, spring: spring.motion, tolerance: tolerance, initialVelocity: initialVelocity)
        }

        public func value(at time: Double) -> CGFloat { motion.value(at: time) }
        func velocity(at time: Double) -> CGFloat { motion.velocity(at: time) }
        public var settlingTime: Double { motion.settlingTime }
    }

    private static func springs(opening: Bool) -> ModalMotion.Springs {
        if opening {
            return (Spring.openPosition.motion, Spring.openWidth.motion, Spring.openHeight.motion)
        }
        return (Spring.closePosition.motion, Spring.closeWidth.motion, Spring.closeHeight.motion)
    }

    public static func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        ModalMotion.smoothstep(edge0, edge1, x)
    }

    private let host: NSView
    private let bubbleView: NSView
    private let maskLayer: CAShapeLayer
    private let controlLayer: CALayer
    private weak var realView: NSView?
    private let control: NSRect
    private let style: ModalMorphStyle
    private let liveControl: (layer: CALayer, host: NSView)?
    private let backgroundColor: CGColor?
    private let contentAnchor: CGPoint
    private let settings: Settings
    private let completion: () -> Void
    private var state: ModalMorphRun

    public var isOpening: Bool { state.isOpening }

    public var presentedOpeningFrame: NSRect? {
        guard isOpening else { return nil }
        return bubbleView.layer?.presentation()?.frame ?? control
    }

    private init(host: NSView, bubbleView: NSView, shadowView: NSView, maskLayer: CAShapeLayer, controlLayer: CALayer, realView: NSView?, state: ModalMorphRun, control: NSRect, style: ModalMorphStyle, liveControl: (layer: CALayer, host: NSView)?, backgroundColor: CGColor?, contentAnchor: CGPoint, settings: Settings, completion: @escaping () -> Void) {
        self.host = host
        self.bubbleView = bubbleView
        self.extraView = shadowView
        self.maskLayer = maskLayer
        self.controlLayer = controlLayer
        self.realView = realView
        self.state = state
        self.control = control
        self.style = style
        self.liveControl = liveControl
        self.backgroundColor = backgroundColor
        self.contentAnchor = contentAnchor
        self.settings = settings
        self.completion = completion
    }

    @discardableResult
    public static func open(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, from controlRect: NSRect, to modalRect: NSRect, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        return run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: true, settings: settings, completion: completion)
    }

    @discardableResult
    public static func close(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)? = nil, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat = 0, borderColor: CGColor? = nil, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask = LoomModalTransition.allCorners, to controlRect: NSRect, from modalRect: NSRect, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        return run(host: host, realView: realView, liveContent: liveContent, restoreLiveContent: restoreLiveContent, controlImage: controlImage, modalImage: modalImage, backgroundColor: backgroundColor, borderWidth: borderWidth, borderColor: borderColor, cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: controlCorners, control: controlRect, modal: modalRect, opening: false, liveControl: liveControl, startingFrame: startingFrame, settings: settings, completion: completion)
    }

    private static func run(host: NSView, realView: NSView?, liveContent: NSView?, restoreLiveContent: ((NSView) -> Void)?, controlImage: CGImage?, modalImage: CGImage?, backgroundColor: CGColor?, borderWidth: CGFloat, borderColor: CGColor?, cornerRadius: CGFloat, controlCornerRadius: CGFloat, controlCorners: CACornerMask, control: NSRect, modal: NSRect, opening: Bool, liveControl: (layer: CALayer, host: NSView)? = nil, startingFrame: NSRect? = nil, settings: Settings, completion: @escaping () -> Void) -> LoomModalTransition? {
        let liveView: NSView? = (liveContent?.frame.width ?? 0) >= 1 && (liveContent?.frame.height ?? 0) >= 1 ? liveContent : nil
        let modalImg = liveView != nil ? nil : (modalImage ?? realView.flatMap(settings.snapshot))
        guard ModalMorphRun.canStart(reducesMotion: settings.reduceMotion(), hasContent: liveView != nil || modalImg != nil, control: control, modal: modal) else {
            completion()
            return nil
        }
        let scale = host.window?.backingScaleFactor ?? 2

        let bubbleView = NSView(frame: modal)
        bubbleView.wantsLayer = true
        guard let bubble = bubbleView.layer else {
            completion()
            return nil
        }
        bubble.masksToBounds = true
        bubble.backgroundColor = backgroundColor
        bubble.borderWidth = borderWidth
        bubble.borderColor = borderColor
        bubble.contents = modalImg
        bubble.contentsGravity = .resizeAspectFill
        bubble.contentsScale = scale
        if #available(macOS 10.15, *) {
            bubble.cornerCurve = .continuous
        }

        let maskLayer = CAShapeLayer()
        maskLayer.anchorPoint = .zero
        maskLayer.position = .zero
        maskLayer.contentsScale = scale
        settings.configureMask(maskLayer)

        let shadowView = NSView(frame: modal)
        shadowView.wantsLayer = true
        guard let shadow = shadowView.layer else {
            completion()
            return nil
        }
        shadow.shadowColor = NSColor.black.cgColor
        shadow.shadowRadius = shadowRadius
        shadow.shadowOffset = .zero

        let controlLayer = CALayer()
        controlLayer.contents = controlImage
        controlLayer.contentsGravity = .resize
        controlLayer.contentsScale = scale
        controlLayer.masksToBounds = true
        controlLayer.zPosition = 1

        let contentSize = ModalMotion.contentSize(liveView?.frame.size ?? modal.size)
        let contentAnchor = liveView?.layer?.anchorPoint ?? .zero
        let style = ModalMorphStyle(cornerRadius: cornerRadius, controlCornerRadius: controlCornerRadius, controlCorners: ModalMorphCorners(controlCorners),
                                    borderWidth: borderWidth, backgroundAlpha: backgroundColor?.alpha, hasControl: controlImage != nil)
        let transition = LoomModalTransition(host: host, bubbleView: bubbleView, shadowView: shadowView, maskLayer: maskLayer, controlLayer: controlLayer, realView: realView, state: ModalMorphRun(opening: opening, landsLive: liveControl != nil), control: control, style: style, liveControl: liveControl, backgroundColor: backgroundColor, contentAnchor: contentAnchor, settings: settings, completion: completion)

        let attachBubble = {
            host.addSubview(shadowView)
            host.addSubview(bubbleView)
            bubble.addSublayer(controlLayer)
        }
        let revealBubble: () -> Void
        if liveControl != nil {
            attachBubble()
            revealBubble = {}
        } else {
            revealBubble = settings.prepareViews([shadowView, bubbleView], attachBubble)
        }

        if let liveView = liveView {
            transition.liveContent = liveView
            transition.restoreLiveContent = restoreLiveContent
            transition.liveContentSuperview = liveView.superview
            transition.liveContentFrame = liveView.frame
            transition.liveContentAutoresizing = liveView.autoresizingMask
            liveView.autoresizingMask = []
            liveView.frame = CGRect(origin: .zero, size: contentSize)
            bubbleView.addSubview(liveView)
        }

        let segment = ModalMotion(control: control, modal: modal, opening: opening, startingFrame: startingFrame, springs: springs(opening: opening))
        transition.animate(segment, contentSize: contentSize)
        revealBubble()
        realView?.isHidden = true
        return transition
    }

    public func retarget(to modal: NSRect, contentSize: CGSize) {
        guard let next = state.retargeted(to: modal, springs: Self.springs(opening: true), elapsed: segmentElapsed) else { return }
        self.bubbleView.frame = modal
        self.extraView?.frame = modal
        let size = ModalMotion.contentSize(liveContent == nil ? modal.size : contentSize)
        if let liveView = self.liveContent {
            liveView.frame = CGRect(origin: .zero, size: size)
            self.liveContentFrame.size = size
            liveView.layoutSubtreeIfNeeded()
        }
        self.animate(next, contentSize: size)
    }

    private func segmentElapsed() -> Double {
        guard let bubble = self.bubbleView.layer, let move = bubble.animation(forKey: "modalMorph.position"), move.beginTime > 0 else {
            return 0
        }
        let now = bubble.convertTime(CACurrentMediaTime(), from: nil)
        return ModalMotion.elapsed(now: now, beginTime: move.beginTime, durationScale: settings.durationScale())
    }

    private func animate(_ segment: ModalMotion, contentSize: CGSize) {
        guard let bubble = self.bubbleView.layer, let shadow = self.extraView?.layer else {
            return
        }
        let generation = state.play(segment)
        let dimLayer = liveControl != nil ? self.host.layer : nil
        let dimColor = dimLayer?.presentation()?.backgroundColor ?? dimLayer?.backgroundColor
        let landing = liveControl.map { ModalMorphLanding(frame: $0.host.convert(control, from: self.host), viewport: $0.host.visibleRect) }
        let (play, count) = segment.playback(durationScale: settings.durationScale())
        let frames = segment.morph(from: control, count: count, style: style, contentSize: contentSize, contentAnchor: contentAnchor, landing: landing) { center in
            self.liveControl?.host.convert(center, from: self.host) ?? center
        }
        guard let last = frames.last else { return }
        let perCorner = style.controlCorners != .all
        let anchor = bubble.anchorPoint
        let paths = frames.map { frame in
            perCorner ? Self.cornerPath(frame.bounds, frame.radii)
                : CGPath(roundedRect: frame.bounds, cornerWidth: frame.radius, cornerHeight: frame.radius, transform: nil)
        }
        let backgroundColors = backgroundColor.map { color in frames.map { Self.faded(color, $0.backgroundOpacity) } }
        let keyTimes = frames.map { NSNumber(value: $0.fraction) }
        func track(_ keyPath: String, _ values: [Any]) -> CAKeyframeAnimation {
            Self.keyframe(keyPath, values, keyTimes, play)
        }
        func points(_ value: (ModalMorphFrame) -> CGPoint) -> [Any] { frames.map { NSValue(point: value($0)) } }
        func rects(_ value: (ModalMorphFrame) -> CGRect) -> [Any] { frames.map { NSValue(rect: value($0)) } }
        func numbers(_ value: (ModalMorphFrame) -> CGFloat) -> [Any] { frames.map { NSNumber(value: Double(value($0))) } }

        let contentLayer = self.liveContent?.layer
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bubble.position = last.position(anchor: anchor)
        bubble.bounds = last.bounds
        if perCorner {
            bubble.cornerRadius = 0
            maskLayer.bounds = last.bounds
            maskLayer.path = paths.last
            bubble.mask = maskLayer
        } else {
            bubble.cornerRadius = last.radius
        }
        bubble.borderWidth = last.borderWidth
        bubble.backgroundColor = backgroundColors?.last
        shadow.position = bubble.position
        shadow.bounds = bubble.bounds
        shadow.shadowPath = paths.last
        shadow.shadowOpacity = Float(last.shadowOpacity)
        controlLayer.position = last.controlPosition
        controlLayer.bounds = last.controlBounds
        controlLayer.opacity = Float(last.controlOpacity)
        if let contentLayer {
            contentLayer.position = last.contentPosition
            contentLayer.transform = CATransform3DMakeScale(last.contentScale, last.contentScale, 1)
            contentLayer.opacity = Float(last.contentOpacity)
        }
        CATransaction.commit()

        if let liveControl {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let travel = track("position", points { $0.landingOffset ?? .zero })
            travel.isAdditive = true
            liveControl.layer.add(travel, forKey: "modalMorph.liveControl")
            liveControl.layer.isHidden = false
            if let dimLayer, let dimColor {
                let colors = frames.map { Self.faded(dimColor, $0.dimOpacity) }
                dimLayer.backgroundColor = colors.last
                dimLayer.add(track("backgroundColor", colors), forKey: "modalMorph.dim")
            }
            CATransaction.commit()
        }

        let completion = self.completion
        let positions = points { $0.position(anchor: anchor) }
        let bounds = rects { $0.bounds }
        let move = track("position", positions)
        move.delegate = settings.makeDelegate({ [weak self] _ in
            switch self?.state.stopped(generation) {
            case .outdated: return
            case .finishes: self?.finish()
            case .waits, nil: break
            }
            completion()
        })
        bubble.add(move, forKey: "modalMorph.position")
        bubble.add(track("bounds", bounds), forKey: "modalMorph.bounds")
        if perCorner {
            maskLayer.add(track("path", paths), forKey: "modalMorph.maskPath")
            maskLayer.add(track("bounds", bounds), forKey: "modalMorph.bounds")
        } else {
            bubble.add(track("cornerRadius", numbers { $0.radius }), forKey: "modalMorph.cornerRadius")
        }
        bubble.add(track("borderWidth", numbers { $0.borderWidth }), forKey: "modalMorph.borderWidth")
        if let backgroundColors {
            bubble.add(track("backgroundColor", backgroundColors), forKey: "modalMorph.backgroundColor")
        }
        shadow.add(track("position", positions), forKey: "modalMorph.position")
        shadow.add(track("bounds", bounds), forKey: "modalMorph.bounds")
        shadow.add(track("shadowPath", paths), forKey: "modalMorph.shadowPath")
        shadow.add(track("shadowOpacity", numbers { $0.shadowOpacity }), forKey: "modalMorph.shadowOpacity")
        if style.hasControl {
            controlLayer.add(track("position", points { $0.controlPosition }), forKey: "modalMorph.position")
            controlLayer.add(track("bounds", rects { $0.controlBounds }), forKey: "modalMorph.bounds")
            controlLayer.add(track("opacity", numbers { $0.controlOpacity }), forKey: "modalMorph.opacity")
        }
        if let contentLayer {
            let transforms = frames.map { NSValue(caTransform3D: CATransform3DMakeScale($0.contentScale, $0.contentScale, 1)) }
            contentLayer.add(track("position", points { $0.contentPosition }), forKey: "modalMorph.position")
            contentLayer.add(track("transform", transforms), forKey: "modalMorph.transform")
            contentLayer.add(track("opacity", numbers { $0.contentOpacity }), forKey: "modalMorph.opacity")
        }
    }

    private var extraView: NSView?
    private var liveContent: NSView?
    private var restoreLiveContent: ((NSView) -> Void)?
    private var liveContentSuperview: NSView?
    private var liveContentFrame: NSRect = .zero
    private var liveContentAutoresizing: NSView.AutoresizingMask = []

    public static func displayedBounds(_ view: NSView) -> NSRect {
        let bounds = view.bounds
        guard let layer = view.layer else {
            return bounds
        }
        let transform = (layer.presentation() ?? layer).transform
        guard CATransform3DIsAffine(transform) else {
            return bounds
        }
        return ModalMotion.displayedBounds(bounds, layerSize: layer.bounds.size, anchor: layer.anchorPoint, transform: CATransform3DGetAffineTransform(transform))
    }

    private static func faded(_ color: CGColor, _ opacity: CGFloat) -> CGColor {
        color.copy(alpha: color.alpha * opacity) ?? color
    }

    private static func cornerPath(_ rect: CGRect, _ radii: ModalMorphCorners<CGFloat>) -> CGPath {
        let path = CGMutablePath()
        let minx = rect.minX, midx = rect.midX, maxx = rect.maxX
        let miny = rect.minY, midy = rect.midY, maxy = rect.maxY
        path.move(to: CGPoint(x: minx, y: midy))
        path.addArc(tangent1End: CGPoint(x: minx, y: miny), tangent2End: CGPoint(x: midx, y: miny), radius: radii.bottomLeft)
        path.addArc(tangent1End: CGPoint(x: maxx, y: miny), tangent2End: CGPoint(x: maxx, y: midy), radius: radii.bottomRight)
        path.addArc(tangent1End: CGPoint(x: maxx, y: maxy), tangent2End: CGPoint(x: midx, y: maxy), radius: radii.topRight)
        path.addArc(tangent1End: CGPoint(x: minx, y: maxy), tangent2End: CGPoint(x: minx, y: midy), radius: radii.topLeft)
        path.closeSubpath()
        return path
    }

    private static func keyframe(_ keyPath: String, _ values: [Any], _ keyTimes: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        return animation
    }

    private func finish() {
        complete(state.finish())
    }

    private func complete(_ finish: ModalMorphRun.Finish?) {
        guard let finish else { return }
        self.liveControl?.layer.removeAnimation(forKey: "modalMorph.liveControl")
        if finish.showsModal {
            self.realView?.isHidden = false
        }
        if let content = self.liveContent {
            content.layer?.removeAnimation(forKey: "modalMorph.position")
            content.layer?.removeAnimation(forKey: "modalMorph.transform")
            content.layer?.removeAnimation(forKey: "modalMorph.opacity")
            content.layer?.transform = CATransform3DIdentity
            content.layer?.opacity = 1
            content.autoresizingMask = self.liveContentAutoresizing
            content.frame = self.liveContentFrame
            if let restore = self.restoreLiveContent {
                restore(content)
            } else {
                self.liveContentSuperview?.addSubview(content)
            }
            self.liveContent = nil
            self.restoreLiveContent = nil
            self.liveContentSuperview = nil
        }
        if finish.removesBubble {
            self.bubbleView.removeFromSuperview()
            self.extraView?.removeFromSuperview()
            self.extraView = nil
        }
    }

    public func cancel() {
        let finish = state.cancel()
        self.bubbleView.layer?.removeAnimation(forKey: "modalMorph.position")
        complete(finish)
    }
}

private extension ModalMorphCorners where T == Bool {
    init(_ mask: CACornerMask) {
        self.init(bottomLeft: mask.contains(.layerMinXMinYCorner), bottomRight: mask.contains(.layerMaxXMinYCorner),
                  topRight: mask.contains(.layerMaxXMaxYCorner), topLeft: mask.contains(.layerMinXMaxYCorner))
    }
}

public final class LoomGlassLensLayerStack {
    private typealias Policy = LoomGlassLensStackPolicy

    public static let renderOutset = LoomGlassLensFilterConfiguration.renderOutset

    public let backdrop: CALayer
    public let surface = CALayer()
    public let unlensedContent = CALayer()
    private let background: CALayer
    public let content = CALayer()
    private let foreground: CALayer
    private let highlight: CALayer
    private let contentMask = CAShapeLayer()
    private let backdropField: CALayer
    private let backgroundField: CALayer
    private let contentField: CALayer
    private let foregroundField: CALayer

    public init?(
        makeLayer: (String) -> CALayer,
        makeEffect: (String) -> NSObject,
        makeFilter: (String, Set<String>) -> NSObject?,
        hasSetter: (NSObject, String) -> Bool,
        highlightMatrix: () -> NSValue,
        white: CGColor,
        clear: CGColor,
        black: CGColor
    ) {
        guard let backgroundFilter = makeFilter(Policy.backgroundFilter, LoomGlassLensFilterConfiguration.requiredBackgroundInputs),
              let foregroundFilter = makeFilter(Policy.foregroundFilter, LoomGlassLensFilterConfiguration.foregroundInputs),
              let highlightFilter = makeFilter(Policy.highlightFilter, Policy.highlightInputs),
              let backdropDisplacement = makeFilter(Policy.displacementFilter, Policy.displacementInputs),
              let contentDisplacement = makeFilter(Policy.displacementFilter, Policy.displacementInputs) else {
            return nil
        }
        backdrop = makeLayer(Policy.backdropLayer)
        background = makeLayer(Policy.backdropLayer)
        foreground = makeLayer(Policy.backdropLayer)
        let backdropEffect = makeEffect(Policy.displacementEffect)
        let contentEffect = makeEffect(Policy.displacementEffect)
        for effect in [backdropEffect, contentEffect] {
            for (key, value) in Policy.displacementDefaults { effect.setValue(value, forKey: key) }
        }
        func shape(effect: NSObject, name: String) -> CALayer {
            let field = makeLayer(Policy.fieldLayer)
            field.name = name
            field.frame = .zero
            field.setValue(effect, forKey: "effect")
            field.setValue(0.0, forKey: "smoothness")
            let element = makeLayer(Policy.elementLayer)
            element.frame = field.bounds
            element.cornerRadius = 0
            element.setValue(Policy.elementMode, forKey: "mode")
            element.setValue(Policy.elementOperation, forKey: "operation")
            field.addSublayer(element)
            return field
        }
        backdropField = shape(effect: backdropEffect, name: Policy.backdrop.field)
        contentField = shape(effect: contentEffect, name: Policy.content.field)
        func output() -> NSObject {
            let effect = makeEffect(Policy.outputEffect)
            for (key, value) in Policy.outputDefaults(renderOutset: Self.renderOutset) {
                effect.setValue(value, forKey: key)
            }
            return effect
        }
        backgroundField = shape(effect: output(), name: Policy.background.field)
        foregroundField = shape(effect: output(), name: Policy.foreground.field)
        let highlightEffect = makeEffect(Policy.highlightEffect)
        highlightEffect.setValue(white, forKey: "keyColor")
        highlightEffect.setValue(white, forKey: "fillColor")
        for (key, value) in LoomGlassLensFilterConfiguration.highlightDefaults {
            if hasSetter(highlightEffect, key) { highlightEffect.setValue(value, forKey: key) }
        }
        highlight = shape(effect: highlightEffect, name: Policy.highlightName)
        highlightFilter.setValue(highlightMatrix(), forKey: "inputColorMatrix")
        highlightFilter.setValue(Policy.inputClamp, forKey: "inputClamp")
        highlight.filters = [highlightFilter]
        for (filter, binding, field) in [
            (backgroundFilter, Policy.background, backgroundField),
            (foregroundFilter, Policy.foreground, foregroundField),
            (backdropDisplacement, Policy.backdrop, backdropField),
            (contentDisplacement, Policy.content, contentField),
        ] {
            filter.setValue(binding.name, forKey: "name")
            filter.setValue(field.name!, forKey: Policy.sourceInput)
        }
        let backgroundKeys = Set(backgroundFilter.value(forKey: "inputKeys") as? [String] ?? [])
        func setBackground(_ value: Any, forKey key: String) {
            if backgroundKeys.contains(key) { backgroundFilter.setValue(value, forKey: key) }
        }
        for key in LoomGlassLensFilterConfiguration.backgroundZeroInputs {
            setBackground(0.0, forKey: key)
        }
        for key in LoomGlassLensFilterConfiguration.backgroundUnitInputs {
            setBackground(1.0, forKey: key)
        }
        setBackground(clear, forKey: "inputFaceColorMatrixFillColor")
        setBackground(black, forKey: "inputShadowColorMatrixFillColor")
        setBackground(NSValue(size: Policy.shadowOffset), forKey: "inputShadowOffset")
        for (key, value) in LoomGlassLensFilterConfiguration.backgroundDefaults {
            setBackground(value, forKey: key)
        }
        for (key, value) in LoomGlassLensFilterConfiguration.foregroundDefaults {
            foregroundFilter.setValue(value, forKey: key)
        }
        backdropDisplacement.setValue(Policy.initialAmount, forKey: Policy.amountInput)
        contentDisplacement.setValue(Policy.initialAmount, forKey: Policy.amountInput)
        backdrop.filters = [backdropDisplacement]
        background.filters = [backgroundFilter]
        content.filters = [contentDisplacement]
        foreground.filters = [foregroundFilter]
        backdrop.addSublayer(backdropField)
        background.addSublayer(backgroundField)
        content.addSublayer(contentField)
        foreground.addSublayer(foregroundField)
        contentField.zPosition = Policy.contentFieldZPosition
        unlensedContent.name = Policy.unlensedContentName
        for layer in [surface, content, contentMask, unlensedContent] {
            layer.anchorPoint = .zero
            layer.masksToBounds = false
        }
        content.mask = contentMask
        contentMask.fillColor = black
        for layer in [background, content, foreground, highlight] { surface.addSublayer(layer) }
    }

    public func update(frame: CGRect, progress: CGFloat, canvasSize: CGSize, scale: CGFloat, animation: LoomGlassLensAnimation) {
        let layout = LoomGlassLensLayout(frame: LoomRect(frame), progress: progress, canvasSize: LoomSize(canvasSize),
                                         scale: scale, renderOutset: Self.renderOutset)
        let bounds = layout.contentBounds.cgRect
        let fieldBounds = layout.fieldBounds.cgRect
        unlensedContent.frame = layout.unlensedContentFrame.cgRect
        animation.frame(backdrop, layout.backdropFrame.cgRect, boundsOrigin: fieldBounds.origin)
        animation.frame(surface, layout.surfaceFrame.cgRect)
        for layer in [backdrop, background, foreground, highlight] {
            animation.update(layer, key: "opacity", value: layout.opacity)
        }
        for layer in [content, contentMask] {
            animation.frame(layer, bounds)
            layer.contentsScale = layout.scale
        }
        for layer in [background, foreground] {
            animation.frame(layer, fieldBounds, boundsOrigin: fieldBounds.origin)
            layer.contentsScale = layout.scale
        }
        for field in [backdropField, backgroundField, contentField, foregroundField, highlight] {
            animation.frame(field, fieldBounds, boundsOrigin: fieldBounds.origin)
            field.contentsScale = layout.scale
            if let shape = field.sublayers?.first {
                animation.frame(shape, bounds)
                animation.update(shape, key: "cornerRadius", value: layout.cornerRadius)
                shape.contentsScale = layout.scale
            }
        }
        for layer in [backdrop, background, foreground] { layer.setValue(layout.scale, forKey: "scale") }
        animation.update(contentMask, key: "path", value: CGPath(roundedRect: bounds, cornerWidth: layout.cornerRadius,
                                                               cornerHeight: layout.cornerRadius, transform: nil))
        for update in Policy.apply(layout: layout) {
            let layer: CALayer
            switch update.target {
            case .backdrop: layer = backdrop
            case .backdropField: layer = backdropField
            case .background: layer = background
            case .content: layer = content
            case .contentField: layer = contentField
            case .foreground: layer = foreground
            }
            animation.update(layer, key: update.keyPath, value: update.value)
        }
    }
}

public enum LoomGlassLensAnimation {
    case immediate
    case animated(duration: TimeInterval, timingFunction: CAMediaTimingFunctionName)
    case spring(duration: TimeInterval)

    private typealias Plan = LoomGlassLensAnimationUpdatePlan

    private var animationDuration: TimeInterval? {
        switch self {
        case .immediate: return nil
        case let .animated(duration, _), let .spring(duration): return Plan.duration(duration)
        }
    }

    public var duration: TimeInterval { animationDuration ?? 0 }

    public func update(_ layer: CALayer, key: String, value: Any) {
        let plan = Plan.update(current: layer.value(forKeyPath: key), next: value, duration: animationDuration) {
            let existing = layer.animation(forKey: key) as? CABasicAnimation
            return Plan.previous(hasExistingAnimation: existing != nil,
                                 presentation: layer.presentation()?.value(forKeyPath: key),
                                 existingFromValue: existing?.fromValue, current: layer.value(forKeyPath: key))
        }
        switch plan.action {
        case .noOp:
            return
        case .clearAnimationAndStop:
            layer.removeAnimation(forKey: key)
            return
        case .setImmediateWithoutAnimation, .animate:
            layer.setValue(value, forKeyPath: key)
            layer.removeAnimation(forKey: key)
        }
        guard case .animate = plan.action else { return }
        let animation: CABasicAnimation
        switch self {
        case .immediate:
            return
        case let .animated(duration, timingFunction):
            animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timingFunction)
        case let .spring(duration):
            animation = CASpringAnimation.navigation(keyPath: key, duration: duration)
        }
        animation.fromValue = plan.previous
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    public func frame(_ layer: CALayer, _ frame: CGRect, boundsOrigin: CGPoint = .zero) {
        update(layer, key: "position", value: NSValue(point: frame.origin))
        update(layer, key: "bounds", value: NSValue(rect: CGRect(origin: boundsOrigin, size: frame.size)))
    }
}
