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
    static let hideDuration: Double = 0.2
    static let revealDuration: Double = 0.2

    static let speckle: CGImage? = {
        let alpha: [UInt8] = [73, 230, 230, 73, 230, 255, 255, 230, 230, 255, 255, 231, 74, 231, 228, 74]
        let gray: [UInt8] = [255, 254, 254, 255, 254, 255, 255, 254, 254, 255, 255, 254, 255, 254, 255, 255]
        var data = [UInt8](repeating: 0, count: 32)
        for i in 0..<16 {
            data[i * 2] = gray[i]
            data[i * 2 + 1] = alpha[i]
        }
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2), let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 16, bytesPerRow: 8, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    static func behavior(_ type: String) -> NSObject? {
        guard let cls = NSClassFromString("CAEmitterBehavior") else { return nil }
        return (cls as AnyObject).makeEmitterBehavior?(type as NSString)
    }

    public static func make() -> CAEmitterLayer {
        let cell = CAEmitterCell()
        cell.contents = speckle
        cell.contentsScale = 1.8
        cell.emissionRange = .pi * 2
        cell.lifetime = 1
        cell.scale = 0.5
        cell.velocityRange = 20
        cell.name = "dustCell"
        cell.alphaRange = 1
        cell.setValue("point", forKey: "particleType")
        cell.setValue(3.0, forKey: "mass")
        cell.setValue(2.0, forKey: "massRange")
        let layer = CAEmitterLayer()
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        layer.allowsGroupOpacity = true
        layer.lifetime = 1
        layer.emitterCells = [cell]
        layer.emitterPosition = .zero
        layer.seed = arc4random()
        layer.emitterSize = CGSize(width: 1, height: 1)
        layer.emitterShape = CAEmitterLayerEmitterShape(rawValue: "rectangles")
        var behaviors: [NSObject] = []
        if let finger = behavior("simpleAttractor") {
            finger.setValue("fingerAttractor", forKey: "name")
            behaviors.append(finger)
        }
        if let alpha = behavior("valueOverLife") {
            alpha.setValue("color.alpha", forKey: "keyPath")
            alpha.setValue([0.0, 0.0, 1.0, 0.0, -1.0], forKey: "values")
            alpha.setValue(true, forKey: "additive")
            behaviors.append(alpha)
        }
        if behaviors.count == 2 {
            layer.setValue(behaviors, forKey: "emitterBehaviors")
            layer.setValue(4.0, forKeyPath: "emitterBehaviors.fingerAttractor.stiffness")
            layer.setValue(false, forKeyPath: "emitterBehaviors.fingerAttractor.enabled")
        }
        return layer
    }

    public static func update(_ layer: CAEmitterLayer, rect: CGRect, color: CGColor) {
        let word = CGRect(origin: .zero, size: rect.size).insetBy(dx: 2, dy: 2)
        let area = word.isNull ? 0 : Float(word.width * word.height)
        update(layer, rect: rect, color: color, wordRects: [word.isNull ? .zero : word], birthRate: min(100000, area * 0.35))
    }

    public static func update(_ layer: CAEmitterLayer, rect: CGRect, color: CGColor, wordRects: [CGRect], birthRate: Float) {
        if layer.frame != rect { layer.frame = rect }
        layer.setValue(wordRects.map(NSValue.init(rect:)), forKey: "emitterRects")
        let radius = max(rect.width, rect.height)
        if layer.value(forKey: "emitterBehaviors") != nil {
            layer.setValue(radius, forKeyPath: "emitterBehaviors.fingerAttractor.radius")
            layer.setValue(radius * -0.5, forKeyPath: "emitterBehaviors.fingerAttractor.falloff")
        }
        if let cell = layer.emitterCells?.first {
            cell.color = color
            cell.birthRate = birthRate
            layer.emitterCells = [cell]
        }
    }

    public static func freeze(_ layer: CALayer, _ frozen: Bool) {
        guard frozen != (layer.speed == 0) else { return }
        if frozen {
            let paused = layer.convertTime(CACurrentMediaTime(), from: nil)
            layer.speed = 0
            layer.timeOffset = paused
        } else {
            let paused = layer.timeOffset
            layer.speed = 1
            layer.timeOffset = 0
            layer.beginTime = 0
            layer.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - paused
        }
    }

    static func fade(_ layer: CALayer, from: Float, to: Float, duration: Double, curve: CAMediaTimingFunctionName) {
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

final class LoomShimmerMask: CAGradientLayer {
    static let animationKey = "textShimmer"

    override init() {
        super.init()
        colors = [LoomTheme.rgb(0, LoomTextShimmer.rest), LoomTheme.rgb(0), LoomTheme.rgb(0, LoomTextShimmer.rest)]
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
        locations = [0, 0.15, 0.3]
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    func startIfNeeded() {
        guard animation(forKey: LoomShimmerMask.animationKey) == nil else { return }
        let a = CABasicAnimation(keyPath: "locations")
        a.fromValue = [-0.6, -0.3, 0.0]
        a.toValue = [1.0, 1.3, 1.6]
        a.duration = LoomTextShimmer.duration
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(a, forKey: LoomShimmerMask.animationKey)
    }
}

public extension LoomView {
    func setTextShimmering(_ enabled: Bool) {
        guard let layer else { return }
        if enabled {
            let mask = (layer.mask as? LoomShimmerMask) ?? LoomShimmerMask()
            let bounds = layer.bounds.insetBy(dx: -TextLayer.outset.width, dy: -TextLayer.outset.height)
            if mask.frame != bounds { mask.frame = bounds }
            if layer.mask !== mask { layer.mask = mask }
            mask.startIfNeeded()
        } else if layer.mask is LoomShimmerMask {
            layer.mask = nil
        }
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

    public static let outset: CGFloat = 20
    static let revealDuration: Double = 0.3
    static let hideDuration: Double = 0.4

    private let cell = CAEmitterCell()
    private let holes = LoomMediaDustMask()
    public private(set) var revealed = false
    private var fadedOut = false
    private var generation: UInt64 = 0
    private var animatedFor: CGSize?
    private var holeSignature: [CGFloat] = [0]
    public let mode: Mode
    public var windowFrozen = false {
        didSet { if windowFrozen != oldValue { updatePlayback() } }
    }

    public init(mode: Mode) {
        self.mode = mode
        super.init()
        cell.color = LoomTheme.rgb(0xFFFFFF, 0)
        cell.contents = SpoilerDust.speckle
        cell.contentsScale = 1.8
        cell.emissionRange = .pi * 2
        cell.lifetime = 8
        cell.scale = 0.5
        cell.velocityRange = 0
        cell.name = "dustCell"
        cell.alphaRange = 1
        cell.setValue("point", forKey: "particleType")
        cell.setValue(1.0, forKey: "mass")
        cell.setValue(0.01, forKey: "massRange")
        var behaviors: [NSObject] = []
        if mode == .moving {
            for name in ["randomAttractor0", "randomAttractor1"] {
                guard let b = SpoilerDust.behavior("simpleAttractor") else { continue }
                b.setValue(name, forKey: "name")
                b.setValue(20, forKey: "falloff")
                b.setValue(35, forKey: "radius")
                b.setValue(5, forKey: "stiffness")
                b.setValue(NSValue(point: .zero), forKey: "position")
                behaviors.append(b)
            }
            if let finger = SpoilerDust.behavior("simpleAttractor") {
                finger.setValue("fingerAttractor", forKey: "name")
                behaviors.append(finger)
            }
        }
        if let alpha = SpoilerDust.behavior("valueOverLife") {
            alpha.setValue("color.alpha", forKey: "keyPath")
            alpha.setValue(Array(repeating: [0, 0, 1, 0, -1] as [Double], count: 8).flatMap { $0 }, forKey: "values")
            alpha.setValue(true, forKey: "additive")
            behaviors.append(alpha)
        }
        if let grow = SpoilerDust.behavior("valueOverLife") {
            grow.setValue("scale", forKey: "keyPath")
            grow.setValue([0.0, 0.5], forKey: "values")
            grow.setValue([0.0, 0.05], forKey: "locations")
            behaviors.append(grow)
        }
        masksToBounds = true
        allowsGroupOpacity = true
        lifetime = 1
        seed = arc4random()
        emitterShape = .rectangle
        emitterCells = [cell]
        if behaviors.count == (mode == .stationary ? 2 : 5) {
            setValue(behaviors, forKey: "emitterBehaviors")
        }
        if mode == .moving {
            if behaviors.count == 5 {
                setValue(4.0, forKeyPath: "emitterBehaviors.fingerAttractor.stiffness")
                setValue(false, forKeyPath: "emitterBehaviors.fingerAttractor.enabled")
            }
            holes.fillRule = .evenOdd
            mask = holes
        }
    }

    public override init(layer: Any) {
        self.mode = (layer as? LoomMediaDustLayer)?.mode ?? .moving
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { fatalError() }

    public func layout(in bounds: CGRect, particles cap: Float?) {
        let outset = mode == .stationary ? 0 : Self.outset
        let frame = bounds.insetBy(dx: -outset, dy: -outset)
        guard self.frame != frame else { return }
        self.frame = frame
        let size = frame.size
        emitterSize = size
        emitterPosition = CGPoint(x: size.width / 2, y: size.height / 2)
        let density: Float = mode == .stationary ? 0.016 : 0.02
        cell.birthRate = min(100000, Float(size.width * size.height) * density, cap.map { $0 / cell.lifetime } ?? .infinity)
        emitterCells = [cell]
        if mode == .moving {
            holes.frame = CGRect(origin: .zero, size: size)
            let radius = max(size.width, size.height)
            setValue(radius, forKeyPath: "emitterBehaviors.fingerAttractor.radius")
            setValue(radius * -0.5, forKeyPath: "emitterBehaviors.fingerAttractor.falloff")
            holeSignature = []
            if animatedFor == nil, size.width > 0 { wander(size) }
        }
    }

    public func cut(_ rects: [(CGRect, CGFloat)]) {
        var signature: [CGFloat] = [bounds.width, bounds.height]
        for (r, c) in rects { signature += [r.minX, r.minY, r.width, r.height, c] }
        guard signature != holeSignature else { return }
        holeSignature = signature
        let o = LoomMediaDustLayer.outset
        let path = CGMutablePath()
        path.addRect(CGRect(origin: .zero, size: bounds.size))
        for (r, c) in rects where r.width > 0 && r.height > 0 {
            let radius = min(c, r.width / 2, r.height / 2)
            path.addRoundedRect(in: r.offsetBy(dx: o, dy: o), cornerWidth: radius, cornerHeight: radius)
        }
        holes.path = path
    }

    public func setRevealed(_ revealed: Bool, animated: Bool) {
        guard self.revealed != revealed else { return }
        self.revealed = revealed
        generation &+= 1
        let current = generation
        removeAnimation(forKey: "opacity")
        if !animated {
            opacity = revealed ? 0 : 1
            fadedOut = revealed
            updatePlayback()
            return
        }
        if revealed {
            SpoilerDust.fade(self, from: (presentation() ?? self).opacity, to: 0, duration: LoomMediaDustLayer.revealDuration, curve: .linear)
            LoomMediaDustLayer.scheduleRevealFreeze(LoomMediaDustLayer.revealDuration + 0.05) { [weak self] in
                guard let self, self.revealed, self.generation == current else { return }
                self.fadedOut = true
                self.updatePlayback()
            }
        } else {
            fadedOut = false
            updatePlayback()
            SpoilerDust.fade(self, from: (presentation() ?? self).opacity, to: 1, duration: LoomMediaDustLayer.hideDuration, curve: .linear)
        }
    }

    static var scheduleRevealFreeze: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updatePlayback() {
        SpoilerDust.freeze(self, fadedOut || windowFrozen)
    }

    private func wander(_ size: CGSize) {
        animatedFor = size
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
            let dx = size.width * share
            let dy = size.height * share
            position.values = (0..<35).map { _ in
                NSValue(point: CGPoint(x: dx < size.width - dx ? CGFloat.random(in: dx..<(size.width - dx)) : size.width / 2,
                                       y: dy < size.height - dy ? CGFloat.random(in: dy..<(size.height - dy)) : size.height / 2))
            }
            add(position, forKey: "\(key).position")
        }
    }
}

final class LoomPendingMask: CAGradientLayer {
    static let animationKey = "pendingShimmer"

    override init() {
        super.init()
        colors = [LoomTheme.rgb(0), LoomTheme.rgb(0, 0.3), LoomTheme.rgb(0)]
        startPoint = CGPoint(x: 0, y: 0.5)
        endPoint = CGPoint(x: 1, y: 0.5)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func action(forKey event: String) -> CAAction? { NSNull() }

    private static func timing(_ curve: LoomPendingSweep.Curve) -> CAMediaTimingFunctionName {
        switch curve {
        case .linear: return .linear
        case .easeOut: return .easeOut
        case .easeInOut: return .easeInEaseOut
        }
    }

    private var sweep: LoomPendingSweep?

    func update(_ host: CGRect, sweep: LoomPendingSweep = LoomPendingSweep()) {
        let band = max(1, sweep.band)
        let travel = host.width + band
        let width = host.width + 2 * travel
        let bounds = CGRect(x: 0, y: 0, width: width, height: host.height)
        let position = CGPoint(x: host.minX - band / 2, y: host.minY + host.height / 2)
        guard self.bounds != bounds || self.position != position || self.sweep != sweep || animation(forKey: LoomPendingMask.animationKey) == nil else { return }
        self.sweep = sweep
        colors = [LoomTheme.rgb(0), LoomTheme.rgb(0, sweep.middle), LoomTheme.rgb(0)]
        let dip = width > 0 ? band / 2 / width : 0
        locations = [NSNumber(value: Double(0.5 - dip)), 0.5, NSNumber(value: Double(0.5 + dip))]
        self.bounds = bounds
        self.position = position
        removeAnimation(forKey: LoomPendingMask.animationKey)
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = 0.0
        a.toValue = host.width + band
        a.isAdditive = true
        a.duration = sweep.duration
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.timingFunction = CAMediaTimingFunction(name: Self.timing(sweep.curve))
        add(a, forKey: LoomPendingMask.animationKey)
    }
}
