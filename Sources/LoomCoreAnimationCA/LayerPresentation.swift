import LoomCoreAnimation

public enum LoomLayerPresentation {
    public struct Geometry: Equatable {
        public var position: CGPoint
        public var bounds: CGRect
    }

    public static func geometry(of layer: CALayer, at time: CFTimeInterval = CACurrentMediaTime()) -> Geometry {
        var geometry = Geometry(position: layer.position, bounds: layer.bounds)
        let model = geometry
        guard let keys = layer.animationKeys(), !keys.isEmpty else { return geometry }
        let local = layer.convertTime(time, from: nil)
        for key in keys {
            guard let animation = layer.animation(forKey: key) else { continue }
            apply(animation, parentTime: local, model: model, to: &geometry)
        }
        return geometry
    }

    public static var evaluatesAnimations = false

    public static func shownBounds(of layer: CALayer, at time: CFTimeInterval = CACurrentMediaTime()) -> CGRect? {
        evaluatesAnimations ? geometry(of: layer, at: time).bounds : layer.presentation()?.bounds
    }

    public static func frame(of layer: CALayer, in root: CALayer, through stop: CALayer? = nil, at time: CFTimeInterval = CACurrentMediaTime()) -> CGRect? {
        guard let superlayer = layer.superlayer else { return nil }
        let own = geometry(of: layer, at: time)
        var local = layer.frame
        local.origin.x += own.position.x - layer.position.x - layer.anchorPoint.x * (own.bounds.width - layer.bounds.width)
        local.origin.y += own.position.y - layer.position.y - layer.anchorPoint.y * (own.bounds.height - layer.bounds.height)
        local.size.width += own.bounds.width - layer.bounds.width
        local.size.height += own.bounds.height - layer.bounds.height
        var rect = root.convert(local, from: superlayer)
        var current = superlayer
        while current !== root, current !== stop, let parent = current.superlayer {
            let presented = geometry(of: current, at: time)
            let moved = CGPoint(x: presented.position.x - current.position.x, y: presented.position.y - current.position.y)
            let scrolled = CGPoint(x: current.bounds.minX - presented.bounds.minX, y: current.bounds.minY - presented.bounds.minY)
            if moved != .zero {
                let delta = vector(moved, from: parent, to: root)
                rect.origin.x += delta.x
                rect.origin.y += delta.y
            }
            if scrolled != .zero {
                let delta = vector(scrolled, from: current, to: root)
                rect.origin.x += delta.x
                rect.origin.y += delta.y
            }
            current = parent
        }
        return rect
    }

    private static func vector(_ v: CGPoint, from layer: CALayer, to root: CALayer) -> CGPoint {
        let a = root.convert(CGPoint.zero, from: layer)
        let b = root.convert(v, from: layer)
        return CGPoint(x: b.x - a.x, y: b.y - a.y)
    }

    private static func activeTime(_ animation: CAAnimation, parentTime: CFTimeInterval, inGroup: Bool, inherited: CFTimeInterval) -> (time: CFTimeInterval, duration: CFTimeInterval)? {
        let speed = Double(animation.speed)
        let elapsed = animation.beginTime == 0 && !inGroup ? 0 : parentTime - animation.beginTime
        var t = elapsed * speed + animation.timeOffset
        let duration = animation.duration > 0 ? animation.duration : inherited
        guard duration > 0 else { return nil }
        let cycle = duration * (animation.autoreverses ? 2 : 1)
        let repeats = animation.repeatDuration > 0 ? animation.repeatDuration / cycle : Double(max(1, animation.repeatCount))
        let total = cycle * repeats
        let fill = animation.fillMode
        if t < 0 {
            guard fill == .backwards || fill == .both else { return nil }
            t = 0
        }
        if t >= total {
            guard inGroup || !animation.isRemovedOnCompletion, fill == .forwards || fill == .both || (inGroup && t <= total) else { return nil }
            return (animation.autoreverses ? 0 : duration, duration)
        }
        var within = t.truncatingRemainder(dividingBy: cycle)
        if animation.autoreverses, within > duration { within = cycle - within }
        return (min(within, duration), duration)
    }

    private static func eased(_ function: CAMediaTimingFunction?, _ fraction: Double) -> Double {
        guard let function else { return fraction }
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        function.getControlPoint(at: 1, values: &c1)
        function.getControlPoint(at: 2, values: &c2)
        return LoomResidualCurve.bezier(fraction, Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1]))
    }

    private static func apply(_ animation: CAAnimation, parentTime: CFTimeInterval, inGroup: Bool = false, inherited: CFTimeInterval = 0.25, model: Geometry, to geometry: inout Geometry) {
        guard let (t, duration) = activeTime(animation, parentTime: parentTime, inGroup: inGroup, inherited: inherited) else { return }
        if let group = animation as? CAAnimationGroup {
            let local = group.timingFunction == nil ? t : eased(group.timingFunction, min(1, max(0, t / duration))) * duration
            for child in group.animations ?? [] {
                apply(child, parentTime: local, inGroup: true, inherited: duration, model: model, to: &geometry)
            }
            return
        }
        guard let property = animation as? CAPropertyAnimation, let path = property.keyPath else { return }
        let fraction = min(1, max(0, t / duration))
        if let spring = animation as? CASpringAnimation {
            let progress = LoomResidualCurve.spring(spring, t)
            blend(spring.fromValue, spring.toValue, progress, path: path, additive: spring.isAdditive, model: model, into: &geometry)
        } else if let basic = animation as? CABasicAnimation {
            blend(basic.fromValue, basic.toValue, eased(basic.timingFunction, fraction), path: path, additive: basic.isAdditive, model: model, into: &geometry)
        } else if let keyframes = animation as? CAKeyframeAnimation, let values = keyframes.values, !values.isEmpty {
            let progress = eased(keyframes.timingFunction, fraction)
            let times = keyframes.keyTimes?.map(\.doubleValue) ?? (0 ..< values.count).map { values.count > 1 ? Double($0) / Double(values.count - 1) : 0 }
            guard times.count == values.count else { return }
            var segment = 0
            while segment + 1 < times.count - 1, progress >= times[segment + 1] { segment += 1 }
            if values.count == 1 || progress <= times[0] {
                blend(values[0], values[0], 0, path: path, additive: keyframes.isAdditive, model: model, into: &geometry)
                return
            }
            if progress >= times[times.count - 1] {
                blend(values[values.count - 1], values[values.count - 1], 0, path: path, additive: keyframes.isAdditive, model: model, into: &geometry)
                return
            }
            let span = times[segment + 1] - times[segment]
            var local = span > 0 ? (progress - times[segment]) / span : 1
            if keyframes.calculationMode == .discrete { local = 0 }
            if let functions = keyframes.timingFunctions, segment < functions.count { local = eased(functions[segment], local) }
            blend(values[segment], values[segment + 1], local, path: path, additive: keyframes.isAdditive, model: model, into: &geometry)
        }
    }

    private static func number(_ value: Any?) -> CGFloat? {
        (value as? NSNumber).map { CGFloat($0.doubleValue) }
    }

    private static func point(_ value: Any?) -> CGPoint? {
        (value as? NSValue).map { $0.pointValue }
    }

    private static func rect(_ value: Any?) -> CGRect? {
        (value as? NSValue).map { $0.rectValue }
    }

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat {
        a + (b - a) * CGFloat(p)
    }

    private static func blend(_ from: Any?, _ to: Any?, _ p: Double, path: String, additive: Bool, model: Geometry, into geometry: inout Geometry) {
        func scalar(_ current: CGFloat, _ base: CGFloat) -> CGFloat? {
            let start = number(from) ?? (additive ? 0 : base)
            let end = number(to) ?? (additive ? 0 : base)
            let value = mix(start, end, p)
            return additive ? current + value : value
        }
        switch path {
        case "position":
            let start = point(from) ?? (additive ? .zero : model.position)
            let end = point(to) ?? (additive ? .zero : model.position)
            let value = CGPoint(x: mix(start.x, end.x, p), y: mix(start.y, end.y, p))
            geometry.position = additive ? CGPoint(x: geometry.position.x + value.x, y: geometry.position.y + value.y) : value
        case "position.x":
            if let x = scalar(geometry.position.x, model.position.x) { geometry.position.x = x }
        case "position.y":
            if let y = scalar(geometry.position.y, model.position.y) { geometry.position.y = y }
        case "bounds":
            let start = rect(from) ?? (additive ? .zero : model.bounds)
            let end = rect(to) ?? (additive ? .zero : model.bounds)
            let value = CGRect(x: mix(start.minX, end.minX, p), y: mix(start.minY, end.minY, p), width: mix(start.width, end.width, p), height: mix(start.height, end.height, p))
            geometry.bounds = additive ? CGRect(x: geometry.bounds.minX + value.minX, y: geometry.bounds.minY + value.minY,
                                                width: geometry.bounds.width + value.width, height: geometry.bounds.height + value.height) : value
        case "bounds.origin":
            let start = point(from) ?? (additive ? .zero : model.bounds.origin)
            let end = point(to) ?? (additive ? .zero : model.bounds.origin)
            let value = CGPoint(x: mix(start.x, end.x, p), y: mix(start.y, end.y, p))
            geometry.bounds.origin = additive ? CGPoint(x: geometry.bounds.minX + value.x, y: geometry.bounds.minY + value.y) : value
        case "bounds.origin.x":
            if let x = scalar(geometry.bounds.origin.x, model.bounds.origin.x) { geometry.bounds.origin.x = x }
        case "bounds.origin.y":
            if let y = scalar(geometry.bounds.origin.y, model.bounds.origin.y) { geometry.bounds.origin.y = y }
        case "bounds.size.width":
            if let width = scalar(geometry.bounds.width, model.bounds.width) { geometry.bounds.size.width = width }
        case "bounds.size.height":
            if let height = scalar(geometry.bounds.height, model.bounds.height) { geometry.bounds.size.height = height }
        default:
            break
        }
    }
}

extension LoomResidualCurve {
    package static func progress(_ a: CAAnimation, elapsed: Double) -> Double {
        let speed = a.speed == 0 ? 1 : Double(a.speed)
        let t = max(0, elapsed * speed)
        if let s = a as? CASpringAnimation { return t >= s.duration ? 1 : spring(s, t) }
        guard let b = a as? CABasicAnimation, b.duration > 0 else { return 1 }
        let x = min(max(t / b.duration, 0), 1)
        guard let f = b.timingFunction else { return x }
        var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
        f.getControlPoint(at: 1, values: &c1)
        f.getControlPoint(at: 2, values: &c2)
        return min(max(bezier(x, Double(c1[0]), Double(c1[1]), Double(c2[0]), Double(c2[1])), 0), 1)
    }

    package static func spring(_ s: CASpringAnimation, _ t: Double) -> Double {
        spring(mass: Double(s.mass), stiffness: Double(s.stiffness), damping: Double(s.damping), velocity: Double(s.initialVelocity), at: t)
    }
}
