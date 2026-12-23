import LoomCoreAnimationCA
import LoomCore

struct LoomGlassPlacementMotion {
    let interval: LoomGlassPlacementInterval
    var start: CFTimeInterval { interval.start }
    let timing: CAMediaTimingFunction

    static func recordInstallation(of animation: CAAnimation, at time: CFTimeInterval) {
        animation.setValue(time, forKey: LoomGlassPlacementScanPolicy.installationKey)
    }

    static func isGeometryPath(_ path: String) -> Bool {
        LoomGlassPlacementCurve.isGeometryPath(path)
    }

    static func geometry(_ animation: CAAnimation) -> CABasicAnimation? {
        LoomGlassPlacementScanPolicy.geometry(animation, children: (animation as? CAAnimationGroup).map { $0.animations ?? [] },
                                              basic: { $0 as? CABasicAnimation }, path: { $0.keyPath })
    }

    static func hasUnitLayerSpeed(from layer: CALayer) -> Bool {
        GlassInteractionPlan.hasUnitLayerSpeed(from: layer, speed: { $0.speed }, superlayer: { $0.superlayer })
    }

    static func installationTime(of animation: CAAnimation) -> CFTimeInterval? {
        animation.value(forKey: LoomGlassPlacementScanPolicy.installationKey) as? Double
    }

    func matches(_ animation: CAAnimation) -> Bool {
        guard let geometry = Self.geometry(animation), LoomGlassPlacementScanPolicy.matchesAnimation(
            isAdditive: geometry.isAdditive, outerSpeed: animation.speed, geometrySpeed: geometry.speed
        ) else { return false }
        return interval.matches(installed: Self.installationTime(of: animation), beginTime: animation.beginTime)
    }

    init?(_ outer: CAAnimation, geometry: CABasicAnimation, on layer: CALayer, now: CFTimeInterval, justInstalled: Bool) {
        guard LoomGlassPlacementScanPolicy.isEligibleBasicAnimation(
            isAdditive: geometry.isAdditive, outerSpeed: outer.speed, geometrySpeed: geometry.speed,
            outerAutoreverses: outer.autoreverses, geometryAutoreverses: geometry.autoreverses,
            outerRepeatCount: outer.repeatCount, geometryRepeatCount: geometry.repeatCount,
            outerRepeatDuration: outer.repeatDuration, geometryRepeatDuration: geometry.repeatDuration
        ) else { return nil }
        let spring = geometry as? CASpringAnimation
        guard let interval = LoomGlassPlacementInterval(
            now: now, localNow: layer.convertTime(now, from: nil), installed: Self.installationTime(of: outer),
            justInstalled: justInstalled, beginTime: outer.beginTime, offset: outer.timeOffset,
            child: outer is CAAnimationGroup ? (geometry.beginTime, geometry.timeOffset) : nil,
            duration: geometry.duration, spring: spring.map { (Double($0.mass), Double($0.stiffness)) },
            localTime: { layer.convertTime($0, from: nil) }
        ) else { return nil }
        self.interval = interval
        if spring != nil {
            let c = LoomGlassPlacementScanPolicy.springTimingControlPoints
            timing = CAMediaTimingFunction(controlPoints: c.0, c.1, c.2, c.3)
        } else {
            timing = geometry.timingFunction ?? CAMediaTimingFunction(name: .linear)
        }
    }

    func transition(at now: CFTimeInterval) -> LoomGlassTransition? {
        guard let remaining = interval.remaining(at: now) else { return nil }
        let curve = LoomGlassPlacementScanPolicy.remainingTiming(timing, progress: remaining.progress, adjusted: adjustedTiming(at: remaining.progress))
        return LoomGlassTransition(duration: remaining.duration, timingFunction: curve)
    }

    private func adjustedTiming(at time: Double) -> CAMediaTimingFunction {
        var a: [Float] = [0, 0], b: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &a)
        timing.getControlPoint(at: 2, values: &b)
        let p1 = CGPoint(x: CGFloat(a[0]), y: CGFloat(a[1]))
        let p2 = CGPoint(x: CGFloat(b[0]), y: CGFloat(b[1]))
        guard let next = LoomGlassPlacementCurve.remainingControlPoints(p1: p1, p2: p2, at: time) else { return timing }
        return CAMediaTimingFunction(controlPoints: Float(next.c1.x), Float(next.c1.y), Float(next.c2.x), Float(next.c2.y))
    }
}

struct LoomGlassPlacementGeometry {
    var frameValue: LoomGlassPlacementFrame
    var position: CGPoint { frameValue.position }
    var bounds: CGRect { frameValue.bounds }
    var origin: CGPoint { frameValue.origin }

    init(_ layer: CALayer) {
        frameValue = LoomGlassPlacementFrame(position: layer.position, bounds: layer.bounds, anchor: layer.anchorPoint)
    }

    static func frame(_ layer: CALayer) -> CGRect {
        guard !CATransform3DIsIdentity(layer.transform) else { return layer.frame }
        return Self(layer).frameValue.unrotatedFrame
    }

    mutating func sample(_ geometry: CABasicAnimation, on layer: CALayer, startsLater: Bool) {
        let from = startsLater ? geometry.fromValue as? NSValue : nil
        let presentation = layer.presentation()
        let scalar = (from as? NSNumber).map { CGFloat($0.doubleValue) }
        frameValue.sample(path: geometry.keyPath, point: from?.pointValue, rect: from?.rectValue,
                          size: from?.sizeValue, scalar: scalar, presentedPosition: presentation?.position,
                          presentedBounds: presentation?.bounds)
    }
}

extension CALayer: LoomGlassMemberLayer {
    var unpressedShift: CGPoint? {
        guard let pressed = self as? LoomLayer, pressed.pressTransform != nil else { return nil }
        let geometry = LoomGlassPlacementGeometry(pressed)
        let style = pressed.owner.flatMap { Renderer.localTransform($0, $0.style, pose: true) } ?? CATransform3DIdentity
        return CGPoint(x: geometry.origin.x - geometry.bounds.minX + style.m41, y: geometry.origin.y - geometry.bounds.minY + style.m42)
    }
}

extension Renderer {
    func blendingGlassMotion(from member: CALayer, to group: CALayer, joining: Bool, now: CFTimeInterval)
        -> (motion: LoomGlassPlacementMotion, initialFrame: CGRect, layer: CALayer, key: String)? {
        guard LoomGlassPlacementMotion.hasUnitLayerSpeed(from: member) else { return nil }
        var initialFrame = joining ? Self.unpressedGlassFrame(member, in: group) : .zero
        var best: (motion: LoomGlassPlacementMotion, layer: CALayer, key: String)?
        var current: CALayer? = member
        while let layer = current, layer !== group {
            var sampled: LoomGlassPlacementGeometry?
            for key in layer.animationKeys() ?? [] {
                guard let outer = layer.animation(forKey: key), let geometry = LoomGlassPlacementMotion.geometry(outer) else { continue }
                let installed = LoomGlassPlacementMotion.installationTime(of: outer)
                let fresh: Bool
                switch LoomGlassPlacementScanPolicy.scanCandidate(
                    isAdditive: geometry.isAdditive, installed: installed, mayMove: (layer as? LoomLayer)?.mayMove == true,
                    passStart: glassMotionPassStart, joining: joining, outerSpeed: outer.speed, geometrySpeed: geometry.speed
                ) {
                case .abort: return nil
                case .skip: continue
                case let .evaluate(justInstalled): fresh = justInstalled
                }
                guard let motion = LoomGlassPlacementMotion(outer, geometry: geometry, on: layer, now: now, justInstalled: fresh) else { continue }
                if GlassInteractionPlan.picksLongestEnding(currentEnd: best.map { $0.motion.interval.start + $0.motion.interval.duration }, candidateStart: motion.interval.start, candidateDuration: motion.interval.duration) {
                    best = (motion, layer, key)
                }
                if joining {
                    var start = sampled ?? LoomGlassPlacementGeometry(layer)
                    start.sample(geometry, on: layer, startsLater: LoomGlassPlacementScanPolicy.shouldSampleFromRest(
                        justInstalled: fresh, now: now, motionStart: motion.start
                    ))
                    sampled = start
                }
            }
            if let sampled {
                initialFrame = LoomGlassPlacementFrame.adjustedInitialFrame(
                    initialFrame,
                    sampled: sampled.frameValue,
                    model: LoomGlassPlacementGeometry(layer).frameValue,
                    isMember: layer === member
                )
            }
            current = layer.superlayer
        }
        guard current === group, let best else { return nil }
        return (best.motion, joining ? snap(initialFrame) : .zero, best.layer, best.key)
    }
}

extension LoomSpring {
    private init(_ parameters: LoomGlassPressSpringParameters) {
        self.init(mass: parameters.mass, stiffness: parameters.stiffness, damping: parameters.damping)
    }

    static let liftOn = LoomSpring(LoomGlassPressSpringParameters.liftOn)
    static let liftOff = LoomSpring(LoomGlassPressSpringParameters.liftOff)

    static let pressScale: LoomSpring = {
        let spring = LoomView.pressSpring(keyPath: "transform", on: true)
        let scaled = GlassInteractionPlan.scaledPressSpring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping,
                                                             settlingDuration: spring.duration, targetDuration: GlassPressDispatchPolicy.duration)
        return LoomSpring(mass: scaled.mass, stiffness: scaled.stiffness, damping: scaled.damping)
    }()
}

final class LoomGlassTouch {
    weak var element: Element?
    weak var view: LoomView?
    let start: CGPoint
    let external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)?
    static let key = LoomGlassTouchPolicy.animationKey

    init(element: Element, start: CGPoint, external: ((Element, CATransform3D?, LoomGlassPressMotion) -> Bool)? = nil) {
        self.element = element
        self.start = start
        self.external = external
    }

    static func isInteractive(_ e: Element) -> Bool {
        LoomGlassTouchPlan.isInteractive(e)
    }

    static func target(_ e: Element) -> Element? {
        LoomGlassTouchPlan.target(e)
    }

    static func ancestorPressed(_ e: Element) -> Element? {
        LoomGlassTouchPlan.ancestorPressed(e)
    }

    static func transform(size: CGSize, tracking: Bool, stretch: CGPoint) -> CATransform3D {
        let s = LoomGlassTouchPlan.stretch(size: size, tracking: tracking, delta: stretch)
        return transform(s)
    }

    private static func transform(_ s: LoomGlassStretch) -> CATransform3D {
        var m = CATransform3DIdentity
        m.m11 = CGFloat(s.scaleX)
        m.m22 = CGFloat(s.scaleY)
        m.m41 = CGFloat(s.tx)
        m.m42 = CGFloat(s.ty)
        return m
    }

    static func apply(_ l: LoomLayer, _ press: CATransform3D?, spring: LoomSpring?) {
        l.pressTransform = press
        let style = l.owner.flatMap { Renderer.localTransform($0, $0.style, pose: true) } ?? CATransform3DIdentity
        let target = press.map { CATransform3DConcat(style, $0) } ?? style
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let from = l.presentation()?.transform ?? l.transform
        l.removeAnimation(forKey: key)
        l.transform = target
        if LoomGlassTouchPolicy.shouldAnimatePress(hasSpring: spring != nil, transformsEqual: CATransform3DEqualToTransform(from, target)), let spring {
            let curve = LoomCurve(kind: .spring(mass: Double(spring.mass), stiffness: Double(spring.stiffness), damping: Double(spring.damping)), duration: 0, delay: 0)
            let a = curve.animation(keyPath: "transform", from: NSValue(caTransform3D: from), to: NSValue(caTransform3D: target))
            a.fillMode = .both
            l.add(a, forKey: key)
        }
        CATransaction.commit()
        if let tier = l.surface?.hostedGlass?.group {
            Renderer.pressGlassMembers(of: l, in: tier, transform: press ?? CATransform3DIdentity, spring: spring)
        }
    }

    @discardableResult
    func update(_ p: CGPoint, tracking: Bool, animated: Bool) -> Bool {
        guard let e = element else { return false }
        let layer = e.renderObject as? LoomLayer
        let action = LoomGlassTouchPolicy.decide(
            start: start, point: p, tracking: tracking, animated: animated, hasExternal: external != nil,
            hasLayer: layer != nil, metalUsable: LoomMetalGlass.usable, hasMetalGlass: view != nil && layer?.surface?.metalGlass != nil,
            isInteractive: Self.isInteractive(e), elementSize: e.frame.size, layerSize: layer?.bounds.size ?? .zero
        )
        switch action {
        case let .external(stretch, motion):
            return external!(e, stretch.map(Self.transform), motion)
        case let .missingLayer(release):
            if release { view?.followGlassPress(e, press: nil, spring: nil) }
        case .metal:
            if let view, let layer {
                view.renderer.metalPress(layer, local: layer.convert(p, from: view.content), tracking: tracking)
            }
        case let .apply(stretch, motion):
            let press = stretch.map(Self.transform)
            if let layer { Self.apply(layer, press, spring: motion.spring) }
            view?.followGlassPress(e, press: press, spring: motion.spring)
        }
        return true
    }
}

extension LoomView {
    @discardableResult
    public func pressGlass(id: String, transform: CATransform3D, spring: LoomSpring?) -> Bool {
        guard let element = glassElement(id: id), let layer = element.renderObject as? LoomLayer, let glass = layer.surface?.hostedGlass else { return false }
        GlassPressDispatchPolicy.dispatch(transform, identity: CATransform3DIsIdentity(transform), tier: glass.group,
            members: { Renderer.pressGlassMembers(of: layer, in: $0, transform: $1, spring: spring) },
            apply: { LoomGlassTouch.apply(layer, $0, spring: spring) },
            follow: { followGlassPress(element, press: $0, spring: spring) })
        return true
    }
}

extension LoomView {
    static func pressSpring(keyPath: String, on: Bool) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        let parameters = GlassPressDispatchPolicy.spring
        spring.mass = parameters.mass
        spring.stiffness = parameters.stiffness
        spring.damping = parameters.damping
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        let playback = GlassPressDispatchPolicy.playback(settlingDuration: spring.duration, pressed: on)
        spring.speed = playback.speed
        spring.isRemovedOnCompletion = playback.remove
        spring.fillMode = .forwards
        return spring
    }

    public static func glassPressTransform(size: CGSize, stretch: CGPoint) -> CATransform3D {
        LoomGlassTouch.transform(size: size, tracking: true, stretch: stretch)
    }

    @discardableResult
    public func pressGlass(id: String, transform: CATransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard let e = glassElement(id: id), let l = e.renderObject as? LoomLayer else { return false }
        GlassPressDispatchPolicy.dispatchMotion(transform, hasPress: l.pressTransform != nil) {
            LoomGlassTouch.apply(l, $0, spring: motion.spring)
        }
        return true
    }
}
