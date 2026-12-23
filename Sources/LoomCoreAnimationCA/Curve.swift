import LoomCore
import LoomCoreAnimation
import LoomGeometry
import QuartzCore

public final class LoomAnimationCompletion: NSObject, CAAnimationDelegate {
    private var completion: ((Bool) -> Void)?

    public init(_ completion: @escaping (Bool) -> Void) { self.completion = completion }

    public func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        let done = completion
        completion = nil
        done?(flag)
    }
}

private extension LoomAnimationTiming.Preset {
    var mediaName: CAMediaTimingFunctionName {
        switch self {
        case .linear: return .linear
        case .easeIn: return .easeIn
        case .easeOut: return .easeOut
        case .easeInOut: return .easeInEaseOut
        case .default: return .default
        }
    }
}

public extension LoomTiming {
    var function: CAMediaTimingFunction {
        switch self {
        case let .named(name):
            let preset = LoomAnimationTiming.Preset(rawValue: name) ?? .default
            return CAMediaTimingFunction(name: preset.mediaName)
        case let .bezier(a, b, c, d):
            return CAMediaTimingFunction(controlPoints: Float(a), Float(b), Float(c), Float(d))
        }
    }
}

public enum LoomWallpaperFrame {
    public static func set(_ layer: CALayer, _ frame: CGRect, curve: LoomCurve?) {
        guard layer.frame != frame else { return }
        guard let curve, layer.bounds.width > 0, layer.bounds.height > 0 else {
            layer.frame = frame
            return
        }
        let presented = layer.animation(forKey: "position") != nil || layer.animation(forKey: "bounds") != nil ? (layer.presentation() ?? layer) : layer
        let position = presented.position
        let bounds = presented.bounds
        layer.frame = frame
        if position != layer.position { layer.add(curve.animation(keyPath: "position", from: NSValue(point: position)), forKey: "position") }
        if bounds.size != layer.bounds.size { layer.add(curve.animation(keyPath: "bounds", from: NSValue(rect: bounds)), forKey: "bounds") }
    }
}

public struct LoomKeyframeTiming {
    private let plan: LoomSegmentCurves<CAMediaTimingFunction>

    public init(_ frames: LoomKeyframes) {
        plan = LoomSegmentCurves(frames) { $0.function }
    }

    public func functions(for track: String?, values: Int) -> [CAMediaTimingFunction] {
        plan.expanded(for: track, values: values)
    }
}

extension LoomCurve {
    public func timingFunction(_ name: String) -> CAMediaTimingFunction { LoomTiming.named(name).function }

    public static func timingFunction(_ t: LoomTiming) -> CAMediaTimingFunction { t.function }

    public func animation(keyPath: String, from: Any?, to: Any? = nil, additive: Bool = false) -> CAAnimation {
        let a: CABasicAnimation
        switch kind {
        case let .spring(mass, stiffness, damping, springDuration):
            let s = CASpringAnimation(keyPath: keyPath)
            s.mass = CGFloat(mass)
            s.stiffness = CGFloat(stiffness)
            s.damping = CGFloat(damping)
            if springDuration > 0 {
                s.duration = springDuration
                s.speed = Float(springDuration / duration)
                s.timingFunction = timingFunction("linear")
            } else {
                s.duration = s.settlingDuration
            }
            a = s
        case let .timing(name):
            a = CABasicAnimation(keyPath: keyPath)
            a.duration = duration
            a.timingFunction = timingFunction(name)
        case let .bezier(x1, y1, x2, y2):
            a = CABasicAnimation(keyPath: keyPath)
            a.duration = duration
            a.timingFunction = LoomTiming.bezier(x1, y1, x2, y2).function
        }
        a.fromValue = from
        if let to = to { a.toValue = to }
        if additive { a.isAdditive = true }
        return delay > 0 ? LoomCurve.afterCommit(a, delay: delay) : a
    }

    public static func afterCommit(_ a: CAAnimation, delay: Double, layer: CALayer? = nil) -> CAAnimation {
        let total = delay + a.duration * (a.autoreverses ? 2 : 1) * Double(max(1, a.repeatCount)) / Double(a.speed)
        guard total.isFinite, total < 86_400 else {
            a.beginTime = (layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime()) + delay
            a.fillMode = .backwards
            return a
        }
        a.beginTime = delay
        a.fillMode = .backwards
        let group = CAAnimationGroup()
        group.animations = [a]
        group.duration = total
        return group
    }
}

public extension CATransform3D {
    init(_ t: LoomTransform3D) {
        self.init(m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14, m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
                  m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34, m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44)
    }

    init?(loom v: Value) {
        guard let transform = LoomTransform3D(loom: v) else { return nil }
        self.init(transform)
    }
}

public enum LoomBlobLayers {
    private static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "transform": NSNull(), "fillColor": NSNull(), "hidden": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull(), "sublayers": NSNull()]
    private static let easeOut = CAMediaTimingFunction(name: .easeOut)
    private static let linear = CAMediaTimingFunction(name: .linear)

    public static func prepareContainer(_ layer: CALayer) {
        layer.anchorPoint = .zero
        layer.actions = noActions
    }

    public static func makeShape() -> CAShapeLayer {
        let shape = CAShapeLayer()
        shape.actions = noActions
        shape.strokeColor = nil
        return shape
    }

    public static func setScale(_ scale: CGFloat, on shape: CAShapeLayer) {
        shape.transform = CATransform3DMakeScale(scale, scale, 1)
    }

    public static func morph(on shape: CAShapeLayer, paths: [CGPath], begin: Double?, duration: Double) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: "path")
        a.values = paths
        a.calculationMode = .linear
        a.timingFunction = easeOut
        a.duration = duration
        if let begin { a.beginTime = shape.convertTime(begin, from: nil) }
        a.fillMode = .both
        a.isRemovedOnCompletion = true
        return a
    }

    public static func animateLevel(
        on shape: CAShapeLayer,
        key: String,
        scales: [CGFloat],
        timings: [CAMediaTimingFunction],
        duration: Double,
        target: CGFloat
    ) {
        let anim = CAKeyframeAnimation(keyPath: "transform.scale")
        anim.values = scales.map { NSNumber(value: Double($0)) }
        anim.timingFunctions = timings
        anim.calculationMode = .linear
        anim.duration = duration
        anim.fillMode = .both
        anim.isRemovedOnCompletion = true
        setScale(target, on: shape)
        shape.add(anim, forKey: key)
    }

    public static func settlingDuration(mass: CGFloat, stiffness: CGFloat, damping: CGFloat) -> Double {
        let a = CASpringAnimation()
        a.mass = mass
        a.stiffness = stiffness
        a.damping = damping
        return a.settlingDuration
    }

    public static func animateSpring(
        on layer: CALayer,
        mass: CGFloat,
        stiffness: CGFloat,
        damping: CGFloat,
        duration: Double,
        playback: Double,
        from: LoomTransform3D,
        to: LoomTransform3D,
        removeOnCompletion: Bool
    ) {
        let a = CASpringAnimation(keyPath: "transform")
        a.mass = mass
        a.stiffness = stiffness
        a.damping = damping
        a.duration = duration
        a.initialVelocity = 0
        a.timingFunction = linear
        a.fromValue = NSValue(caTransform3D: CATransform3D(from))
        a.toValue = NSValue(caTransform3D: CATransform3D(to))
        a.isRemovedOnCompletion = removeOnCompletion
        a.fillMode = .forwards
        a.speed = Float(a.duration / playback)
        layer.add(a, forKey: "transform")
    }
}

package enum LoomFireTimerLayers {
    package typealias Emitter = CAEmitterLayer

    package static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "transform": NSNull(), "backgroundColor": NSNull(), "cornerRadius": NSNull(), "hidden": NSNull(), "frame": NSNull(), "anchorPoint": NSNull(), "emitterPosition": NSNull(), "emitterCells": NSNull(), "birthRate": NSNull(), "contents": NSNull(), "contentsScale": NSNull(), "sublayers": NSNull(), "speed": NSNull(), "timeOffset": NSNull(), "beginTime": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]

    package static func makeEmitter() -> Emitter {
        let emitter = CAEmitterLayer()
        emitter.actions = noActions
        emitter.emitterShape = .point
        emitter.emitterSize = .zero
        emitter.renderMode = .unordered
        emitter.birthRate = 0
        return emitter
    }

    package static func configure(_ emitter: Emitter, spark: CGImage?, color: CGColor, scale: CGFloat) {
        let cell = CAEmitterCell()
        cell.name = "spark"
        cell.birthRate = Float(FireTimerEmitter.rate)
        cell.lifetime = Float(FireTimerEmitter.lifetime)
        cell.lifetimeRange = Float(FireTimerEmitter.lifetimeRange)
        cell.velocity = FireTimerEmitter.velocity
        cell.velocityRange = FireTimerEmitter.velocityRange
        cell.emissionRange = FireTimerEmitter.spread
        cell.alphaSpeed = Float(-FireTimerEmitter.fade)
        cell.contents = spark
        cell.color = color
        cell.scale = scale
        emitter.emitterCells = [cell]
    }

    package static func follow(_ em: Emitter, geometry g: FireTimerGeometry, from: CGFloat, duration: Double) {
        let begin = em.convertTime(CACurrentMediaTime(), from: nil)
        let to = FireTimerTiming.angle(0)
        let path = CGMutablePath()
        path.addArc(center: g.center, radius: g.radius, startAngle: from, endAngle: to, clockwise: false)
        let follow = CAKeyframeAnimation(keyPath: "emitterPosition")
        follow.path = path
        follow.calculationMode = .paced
        let turn = CABasicAnimation(keyPath: "emitterCells.spark.emissionLongitude")
        turn.fromValue = FireTimerTiming.longitude(from)
        turn.toValue = FireTimerTiming.longitude(to)
        let births = CABasicAnimation(keyPath: "birthRate")
        births.fromValue = 1
        births.toValue = 1
        for a in [follow, turn, births] as [CAPropertyAnimation] {
            a.beginTime = begin
            a.duration = duration
            a.fillMode = a === births ? .removed : .both
            a.isRemovedOnCompletion = a === births
            em.add(a, forKey: a.keyPath)
        }
    }

    package static func stop(_ emitter: Emitter?) {
        guard let em = emitter else { return }
        em.removeAllAnimations()
        em.birthRate = 0
        em.speed = 1
        em.timeOffset = 0
        em.beginTime = 0
        em.isHidden = true
    }

    package static func tint(_ emitter: Emitter?, color: CGColor) {
        emitter?.setValue(color, forKeyPath: "emitterCells.spark.color")
    }
}

extension LoomRowMotion {
    package static func installVerticalKeyframes(on object: AnyObject?, values: [CGFloat], progress: [CGFloat], duration: Double, timing: CAMediaTimingFunction, key: @autoclosure () -> String) {
        guard let layer = object as? CALayer else { return }
        let animation = verticalKeyframes(values: values.map { NSValue(point: CGPoint(x: 0, y: $0)) },
                                          keyTimes: progress.map { NSNumber(value: Double($0)) }, duration: duration)
        animation.timingFunction = timing
        layer.add(animation, forKey: key())
    }

    package static func verticalFlight<Result>(on layer: CALayer, key: String, sample: (CGFloat, TimeInterval, (TimeInterval) -> Double) -> Result) -> Result? {
        guard let animation = layer.animation(forKey: key) as? CABasicAnimation,
              let from = (animation.fromValue as? NSValue)?.pointValue.y else { return nil }
        return sample(from, animation.beginTime) { LoomResidualCurve.progress(animation, elapsed: $0) }
    }
}

public typealias LoomPluginLayer = CALayer
public typealias LoomPluginTransform = CATransform3D

public enum LoomPluginLayerPose {
    public static let identity: CATransform3D = CATransform3DIdentity

    public static func scale(x: CGFloat, y: CGFloat, movedBy offset: CGPoint = .zero) -> CATransform3D {
        CATransform3DConcat(CATransform3DMakeScale(x, y, 1), CATransform3DMakeTranslation(offset.x, offset.y, 0))
    }

    public static func isIdentity(_ transform: CATransform3D) -> Bool {
        CATransform3DIsIdentity(transform)
    }

    public static func apply(_ transform: CATransform3D, to object: AnyObject?) {
        guard let layer = object as? CALayer else { return }
        if !CATransform3DEqualToTransform(layer.transform, transform) {
            layer.transform = transform
        }
    }
}

public extension LoomTransform3D {
    init(_ t: CATransform3D) {
        self.init(m11: t.m11, m12: t.m12, m13: t.m13, m14: t.m14, m21: t.m21, m22: t.m22, m23: t.m23, m24: t.m24,
                  m31: t.m31, m32: t.m32, m33: t.m33, m34: t.m34, m41: t.m41, m42: t.m42, m43: t.m43, m44: t.m44)
    }
}

package enum LoomCubeTurn {
    package static let key = "loom.cube"
    package static let fadeKey = "loom.cubeFade"
    package static let samples = LoomCubeTurnPlan.samples
    package static let duration = LoomCubeTurnPlan.duration

    package static func place(_ layer: CALayer, transform: LoomTransform3D, opacity: Float) {
        let transform = CATransform3D(transform)
        LoomLayerTransaction.still {
            if !CATransform3DEqualToTransform(layer.transform, transform) { layer.transform = transform }
            if layer.opacity != opacity { layer.opacity = opacity }
        }
    }

    package static func settle(_ layer: CALayer, from: CGFloat, to: CGFloat, fade: (from: Float, to: Float), pose: (CGFloat) -> LoomTransform3D) {
        layer.add(turn(from: from, to: to, pose: pose), forKey: key)
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = fade.from
        opacity.toValue = fade.to
        opacity.duration = duration
        opacity.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(opacity, forKey: fadeKey)
    }

    package static func cancel(_ layer: CALayer) {
        layer.removeAnimation(forKey: key)
        layer.removeAnimation(forKey: fadeKey)
    }

    package static func end(_ layer: CALayer) {
        LoomLayerTransaction.still {
            cancel(layer)
            layer.transform = CATransform3DIdentity
            layer.opacity = 1
        }
    }

    private static func turn(from: CGFloat, to: CGFloat, pose: (CGFloat) -> LoomTransform3D) -> CAKeyframeAnimation {
        let turn = CAKeyframeAnimation(keyPath: "transform")
        turn.values = LoomCubeTurnPlan.frames(from: from, to: to) { progress in
            NSValue(caTransform3D: CATransform3D(pose(progress)))
        }
        turn.keyTimes = LoomCubeTurnPlan.keyTimes.map { NSNumber(value: $0) }
        turn.calculationMode = .discrete
        turn.duration = duration
        return turn
    }
}

public extension LoomRevealMotion {
    static func spring(_ keyPath: String) -> CASpringAnimation {
        let a = CASpringAnimation(keyPath: keyPath)
        a.mass = LoomSlideMotion.mass
        a.stiffness = LoomSlideMotion.stiffness
        a.damping = LoomSlideMotion.damping
        a.initialVelocity = 0
        a.duration = LoomSlideMotion.springDuration
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        return a
    }

    static func position(near: Bool) -> CABasicAnimation {
        guard near else {
            let a = CABasicAnimation(keyPath: "position")
            a.duration = duration
            a.timingFunction = far.function
            return a
        }
        let a = spring("position")
        a.speed = Float(a.duration / duration)
        return a
    }

    static func flash(frame: CGRect, color: CGColor?, delay: Double, in host: CALayer) -> CALayer {
        let flash = CALayer()
        flash.actions = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "backgroundColor": NSNull()]
        flash.frame = frame
        flash.backgroundColor = color
        flash.opacity = 0
        flash.zPosition = 999
        flash.name = flashName
        host.addSublayer(flash)
        let a = spring("opacity")
        a.fromValue = 0
        a.toValue = flashOpacity
        a.autoreverses = true
        a.isRemovedOnCompletion = true
        a.fillMode = .forwards
        if delay > 0 {
            a.beginTime = flash.convertTime(CACurrentMediaTime(), from: nil) + delay
            a.fillMode = .both
        }
        a.delegate = LoomAnimationCompletion { [weak flash] _ in flash?.removeFromSuperlayer() }
        flash.add(a, forKey: "opacity")
        return flash
    }

    static func pulse(_ layer: CALayer, since: TimeInterval) {
        let a = spring("opacity")
        a.fromValue = layer.presentation()?.opacity ?? layer.opacity
        a.toValue = flashOpacity
        a.autoreverses = true
        a.beginTime = layer.convertTime(since, from: nil)
        layer.add(a, forKey: flashName)
    }

    static func removeFlashes(in layer: CALayer) {
        layer.sublayers?.filter { $0.name == flashName }.forEach { $0.removeFromSuperlayer() }
    }
}
