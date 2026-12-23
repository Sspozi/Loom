import Foundation
import QuartzCore
import LoomCore

@objc private protocol EmitterBehaviorFactory {
    @objc(behaviorWithType:) func makeEmitterBehavior(_ type: NSString) -> NSObject?
}

public extension CAEmitterCell {
    func setColorsOverLife(_ colors: [CGColor]) {
        guard let behavior = SpoilerDust.behavior("colorOverLife") else { return }
        behavior.setValue(colors, forKey: "colors")
        setValue([behavior], forKey: "emitterBehaviors")
    }
}

public enum SpoilerDust {
    package static let hideDuration: Double = 0.2
    package static let revealDuration: Double = 0.2

    package static let speckle: CGImage? = {
        let data = SpoilerDustPlan.specklePixels()
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2), let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: 8, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    package static func behavior(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAEmitterBehavior") else { return nil }
        return (cls as AnyObject).makeEmitterBehavior?(type as NSString)
    }

    fileprivate static func cell(_ recipe: SpoilerDustRecipe) -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = speckle
        cell.contentsScale = 1.8
        cell.emissionRange = .pi * 2
        cell.lifetime = recipe.lifetime
        cell.scale = 0.5
        cell.velocityRange = recipe.velocityRange
        cell.name = "dustCell"
        cell.alphaRange = 1
        cell.setValue("point", forKey: "particleType")
        cell.setValue(recipe.mass, forKey: "mass")
        cell.setValue(recipe.massRange, forKey: "massRange")
        return cell
    }

    fileprivate static func fill(_ layer: CAEmitterLayer, with cell: CAEmitterCell, _ recipe: SpoilerDustRecipe) {
        layer.masksToBounds = true
        layer.allowsGroupOpacity = true
        layer.lifetime = 1
        layer.seed = arc4random()
        layer.emitterCells = [cell]
        let behaviors = recipe.behaviors.compactMap(native)
        guard behaviors.count == recipe.behaviors.count else { return }
        layer.setValue(behaviors, forKey: "emitterBehaviors")
        guard recipe.hasFinger else { return }
        layer.setValue(SpoilerDustRecipe.fingerStiffness, forKeyPath: "emitterBehaviors.fingerAttractor.stiffness")
        layer.setValue(false, forKeyPath: "emitterBehaviors.fingerAttractor.enabled")
    }

    private static func native(_ planned: SpoilerDustRecipe.Behavior) -> NSObject? {
        switch planned {
        case .finger:
            let finger = behavior("simpleAttractor")
            finger?.setValue("fingerAttractor", forKey: "name")
            return finger
        case let .wanderer(index):
            let wanderer = behavior("simpleAttractor")
            wanderer?.setValue("randomAttractor\(index)", forKey: "name")
            wanderer?.setValue(SpoilerDustRecipe.wandererFalloff, forKey: "falloff")
            wanderer?.setValue(SpoilerDustRecipe.wandererRadius, forKey: "radius")
            wanderer?.setValue(SpoilerDustRecipe.wandererStiffness, forKey: "stiffness")
            wanderer?.setValue(NSValue(point: .zero), forKey: "position")
            return wanderer
        case let .life(keyPath, values, locations, additive):
            let life = behavior("valueOverLife")
            life?.setValue(keyPath, forKey: "keyPath")
            life?.setValue(values, forKey: "values")
            if let locations { life?.setValue(locations, forKey: "locations") }
            if additive { life?.setValue(true, forKey: "additive") }
            return life
        }
    }

    public static func make() -> CAEmitterLayer {
        let layer = CAEmitterLayer()
        layer.anchorPoint = .zero
        fill(layer, with: cell(.text), .text)
        layer.emitterPosition = .zero
        layer.emitterSize = CGSize(width: 1, height: 1)
        layer.emitterShape = CAEmitterLayerEmitterShape(rawValue: "rectangles")
        return layer
    }

    public static func update(_ layer: CAEmitterLayer, rect: CGRect, color: CGColor) {
        let planned = SpoilerDustPlan.wordUpdate(for: rect)
        update(layer, rect: rect, color: color, wordRects: [planned.wordRect], birthRate: planned.birthRate)
    }

    public static func update(_ layer: CAEmitterLayer, rect: CGRect, color: CGColor, wordRects: [CGRect], birthRate: Float) {
        if layer.frame != rect { layer.frame = rect }
        layer.setValue(wordRects.map(NSValue.init(rect:)), forKey: "emitterRects")
        let attractor = SpoilerDustPlan.attractor(for: rect.size)
        if layer.value(forKey: "emitterBehaviors") != nil {
            layer.setValue(attractor.radius, forKeyPath: "emitterBehaviors.fingerAttractor.radius")
            layer.setValue(attractor.falloff, forKeyPath: "emitterBehaviors.fingerAttractor.falloff")
        }
        if let cell = layer.emitterCells?.first {
            cell.color = color
            cell.birthRate = birthRate
            layer.emitterCells = [cell]
        }
    }

    public static func freeze(_ layer: CALayer, _ frozen: Bool) {
        guard let step = SpoilerDustPlan.freezeStep(
            frozen: frozen,
            currentlyFrozen: layer.speed == 0,
            currentLocalTime: layer.convertTime(CACurrentMediaTime(), from: nil),
            currentOffset: layer.timeOffset
        ) else { return }
        switch step {
        case let .pause(speed, timeOffset):
            layer.speed = speed
            layer.timeOffset = timeOffset
        case let .resetBeforeResume(pausedOffset, speed, timeOffset, beginTime):
            layer.speed = speed
            layer.timeOffset = timeOffset
            layer.beginTime = beginTime
            layer.beginTime = SpoilerDustPlan.resumedBeginTime(
                localTimeAfterReset: layer.convertTime(CACurrentMediaTime(), from: nil),
                pausedOffset: pausedOffset
            )
        }
    }

    package static func fade(_ layer: CALayer, from: Float, to: Float, duration: Double, curve: CAMediaTimingFunctionName) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: curve)
        a.isRemovedOnCompletion = false
        a.fillMode = .forwards
        layer.opacity = to
        layer.add(a, forKey: "opacity")
    }
}

public final class LoomShimmerCornerMask: LoomActionlessCALayer {
    public override init() {
        super.init()
        magnificationFilter = .nearest
        minificationFilter = .nearest
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }
}

public final class LoomShimmerOutsideLayer: LoomActionlessCALayer {
    public override init() {
        super.init()
        magnificationFilter = .nearest
        minificationFilter = .nearest
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }
}

public typealias LoomShimmerHostLayer = CALayer
public typealias LoomShimmerAnimation = CAAnimation

public enum LoomShimmerAnimations {
    public static func make(vertical: Bool, travel: CGFloat, duration: Double, isStatic: Bool, groupDuration: Double) -> CAAnimation {
        let a = CABasicAnimation(keyPath: vertical ? "position.y" : "position.x")
        a.fromValue = 0
        a.toValue = travel
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        a.isAdditive = true
        let made: CAAnimation
        if isStatic {
            let g = CAAnimationGroup()
            g.animations = [a]
            g.duration = groupDuration
            g.repeatCount = .infinity
            made = g
        } else {
            a.fillMode = .forwards
            a.repeatCount = .infinity
            a.beginTime = 1
            made = a
        }
        made.isRemovedOnCompletion = false
        return made
    }
}

package final class LoomShimmerMask: CAGradientLayer {
    package static let animationKey = "textShimmer"

    package override init() {
        super.init()
        colors = [CGColor.loomRGB(0, LoomTextShimmer.rest), CGColor.loomRGB(0), CGColor.loomRGB(0, LoomTextShimmer.rest)]
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
        locations = SpoilerDustPlan.shimmerInitialLocations.map(NSNumber.init(value:))
    }

    package override init(layer: Any) {
        super.init(layer: layer)
    }

    package required init?(coder: NSCoder) { fatalError() }

    package override func action(forKey event: String) -> CAAction? { NSNull() }

    package func startIfNeeded() {
        guard animation(forKey: LoomShimmerMask.animationKey) == nil else { return }
        let a = CABasicAnimation(keyPath: "locations")
        a.fromValue = SpoilerDustPlan.shimmerFromLocations
        a.toValue = SpoilerDustPlan.shimmerToLocations
        a.duration = LoomTextShimmer.duration
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(a, forKey: LoomShimmerMask.animationKey)
    }
}

final class LoomMediaDustMask: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

public final class LoomMediaDustLayer: LoomEmitterLayer {
    public enum Mode: Equatable {
        case moving
        case stationary
    }

    public static let outset = MediaDustLayout.outset

    private let cell: CAEmitterCell
    private let holes = LoomMediaDustMask()
    private var playback = MediaDustPlayback()
    public var revealed: Bool { playback.revealed }
    private var animatedFor: CGSize?
    private var cuts = MediaDustHoles()
    public let mode: Mode
    public var windowFrozen: Bool {
        get { playback.windowFrozen }
        set { if playback.freezeWindow(newValue) { updatePlayback() } }
    }

    public init(mode: Mode) {
        self.mode = mode
        let recipe: SpoilerDustRecipe = mode == .moving ? .movingMedia : .stationaryMedia
        cell = SpoilerDust.cell(recipe)
        super.init()
        cell.color = CGColor.loomRGB(0xFFFFFF, 0)
        SpoilerDust.fill(self, with: cell, recipe)
        emitterShape = .rectangle
        if mode == .moving {
            holes.fillRule = .evenOdd
            mask = holes
        }
    }

    public override init(layer: Any) {
        self.mode = (layer as? LoomMediaDustLayer)?.mode ?? .moving
        cell = CAEmitterCell()
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public func layout(in bounds: CGRect, particles cap: Float?) {
        let layout = MediaDustLayout(bounds, moving: mode == .moving)
        guard frame != layout.frame else { return }
        frame = layout.frame
        let size = layout.frame.size
        emitterSize = size
        emitterPosition = layout.center
        cell.birthRate = SpoilerDustPlan.mediaBirthRate(size: size, density: layout.density, cap: cap, lifetime: cell.lifetime)
        emitterCells = [cell]
        if mode == .moving {
            holes.frame = CGRect(origin: .zero, size: size)
            let attractor = SpoilerDustPlan.attractor(for: size)
            setValue(attractor.radius, forKeyPath: "emitterBehaviors.fingerAttractor.radius")
            setValue(attractor.falloff, forKeyPath: "emitterBehaviors.fingerAttractor.falloff")
            cuts.invalidate()
            if animatedFor != size, size.width > 0 { wander(size) }
        }
    }

    public func cut(_ rects: [(CGRect, CGFloat)]) {
        guard let cut = cuts.cut(rects.map { MediaDustHoles.Hole($0, radius: $1) }, in: bounds.size) else { return }
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: bounds.size))
        for hole in cut { path.addRoundedRect(in: hole.rect, cornerWidth: hole.radius, cornerHeight: hole.radius) }
        holes.path = path
    }

    public func setRevealed(_ revealed: Bool, animated: Bool) {
        let change = playback.setRevealed(revealed, animated: animated)
        if change != .none { removeAnimation(forKey: "opacity") }
        switch change {
        case .none:
            break
        case let .cut(opacity):
            self.opacity = opacity
            updatePlayback()
        case let .fadeOut(duration, stopsAfter):
            let generation = playback.generation
            SpoilerDust.fade(self, from: (presentation() ?? self).opacity, to: 0, duration: duration, curve: .linear)
            LoomMediaDustLayer.scheduleRevealFreeze(stopsAfter) { [weak self] in
                guard let self, self.playback.fadeEnded(generation) else { return }
                self.updatePlayback()
            }
        case let .fadeIn(duration):
            updatePlayback()
            SpoilerDust.fade(self, from: (presentation() ?? self).opacity, to: 1, duration: duration, curve: .linear)
        }
    }

    public static var scheduleRevealFreeze: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updatePlayback() {
        SpoilerDust.freeze(self, playback.frozen)
    }

    private func wander(_ size: CGSize) {
        animatedFor = size
        var random = SystemRandomNumberGenerator()
        for (index, share) in [(0, 0.2), (1, 0.1)] as [(Int, CGFloat)] {
            let key = "emitterBehaviors.randomAttractor\(index)"
            let falloff = CABasicAnimation(keyPath: "\(key).falloff")
            falloff.beginTime = 0
            falloff.fillMode = .both
            falloff.isRemovedOnCompletion = false
            falloff.autoreverses = true
            falloff.repeatCount = .infinity
            falloff.duration = 2
            falloff.fromValue = -20.0 as NSNumber
            falloff.toValue = 60.0 as NSNumber
            falloff.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            add(falloff, forKey: "\(key).falloff")
            let position = CAKeyframeAnimation(keyPath: "\(key).position")
            position.beginTime = 0
            position.fillMode = .both
            position.isRemovedOnCompletion = false
            position.autoreverses = true
            position.repeatCount = .infinity
            position.duration = 3
            position.calculationMode = .discrete
            position.values = MediaDustWander.positions(in: size, share: share, using: &random).map { NSValue(point: $0) }
            add(position, forKey: "\(key).position")
        }
    }
}

package final class LoomPendingMask: CAGradientLayer {
    package static let animationKey = "pendingShimmer"

    package override init() {
        super.init()
        colors = [CGColor.loomRGB(0), CGColor.loomRGB(0, 0.3), CGColor.loomRGB(0)]
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
    }

    package override init(layer: Any) {
        super.init(layer: layer)
    }

    package required init?(coder: NSCoder) { fatalError() }

    package override func action(forKey event: String) -> CAAction? { NSNull() }

    private static func timing(_ curve: LoomPendingSweep.Curve) -> CAMediaTimingFunctionName {
        switch curve {
        case .linear: return .linear
        case .easeOut: return .easeOut
        case .easeInOut: return .easeInEaseOut
        }
    }

    private var sweep: LoomPendingSweep?

    package func update(_ host: CGRect, sweep: LoomPendingSweep = LoomPendingSweep()) {
        let track = sweep.track(over: host)
        guard bounds != track.bounds || position != track.position || self.sweep != sweep || animation(forKey: LoomPendingMask.animationKey) == nil else { return }
        self.sweep = sweep
        colors = [CGColor.loomRGB(0), CGColor.loomRGB(0, sweep.middle), CGColor.loomRGB(0)]
        locations = track.stops.map(NSNumber.init(value:))
        bounds = track.bounds
        position = track.position
        removeAnimation(forKey: LoomPendingMask.animationKey)
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = 0.0
        a.toValue = track.travel
        a.isAdditive = true
        a.duration = sweep.duration
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.timingFunction = CAMediaTimingFunction(name: Self.timing(sweep.curve))
        add(a, forKey: LoomPendingMask.animationKey)
    }
}
