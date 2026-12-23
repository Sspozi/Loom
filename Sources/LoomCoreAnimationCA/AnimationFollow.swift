import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry

package struct LoomFollowStamp {
    package static let none = LoomFollowStamp(serial: 0, at: 0)

    package let serial: UInt64
    package let at: CFTimeInterval

    package var isLate: Bool { CACurrentMediaTime() - at > LoomNativeFollow.lateAge }
}

package struct LoomFollowTarget {
    package let layer: CALayer
    package let space: CALayer

    package init(layer: CALayer, space: CALayer) {
        self.layer = layer
        self.space = space
    }
}

package struct LoomFollowedAnimations {
    fileprivate var tracks: [String: CAAnimation] = [:]

    package init() {}

    fileprivate init(_ tracks: [String: CAAnimation]) { self.tracks = tracks }

    package var isEmpty: Bool { tracks.isEmpty }

    package mutating func merge(_ other: LoomFollowedAnimations) {
        guard !tracks.isEmpty else {
            tracks = other.tracks
            return
        }
        for (key, animation) in other.tracks { tracks[key] = animation }
    }

    package func prefixed(_ prefix: String) -> LoomFollowedAnimations {
        var named: [String: CAAnimation] = [:]
        for (suffix, animation) in tracks { named[prefix + suffix] = animation }
        return LoomFollowedAnimations(named)
    }

    package func excluding(_ other: LoomFollowedAnimations) -> LoomFollowedAnimations {
        LoomFollowedAnimations(tracks.filter { other.tracks[$0.key] == nil })
    }

    package func countered(flipped: Bool) -> LoomFollowedAnimations {
        LoomFollowedAnimations(LoomNativeFollow.counterTranslations(tracks, flipped: flipped))
    }
}

package final class LoomFollowTargets {
    private let tracked = NSHashTable<CALayer>.weakObjects()

    package init() {}

    package func contains(_ layer: CALayer) -> Bool { tracked.contains(layer) }

    package func apply(_ animations: LoomFollowedAnimations, to layer: CALayer, ownsFilters: Bool) {
        LoomNativeFollow.apply(animations.tracks, to: layer, tracked: tracked, ownsFilters: ownsFilters)
    }

    package func release(_ layer: CALayer, ownsFilters: Bool) {
        apply(LoomFollowedAnimations(), to: layer, ownsFilters: ownsFilters)
        tracked.remove(layer)
    }
}

package protocol LoomFollowingView: AnyObject {
    var layer: CALayer? { get }
}

package final class LoomFollowedOpacity {
    private let values = NSMapTable<AnyObject, NSNumber>(keyOptions: .weakMemory, valueOptions: .strongMemory)

    package init() {}

    package func apply(_ value: Float, to view: LoomFollowingView) {
        guard let layer = view.layer else { return }
        var previous = values.object(forKey: view)?.floatValue
        Self.apply(value, to: layer, previous: &previous)
        if let previous { values.setObject(NSNumber(value: previous), forKey: view) } else { values.removeObject(forKey: view) }
    }

    package func reset(_ view: LoomFollowingView) {
        guard values.object(forKey: view) != nil else { return }
        apply(1, to: view)
        forget(view)
    }

    package func forget(_ view: LoomFollowingView) { values.removeObject(forKey: view) }

    package static func apply(_ value: Float, to layer: CALayer, previous: inout Float?) {
        guard let next = LoomOpacityFollow.next(value, shown: layer.opacity, held: &previous) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = next
        CATransaction.commit()
    }
}

package struct LoomFollowScale {
    private var transform = LoomTransform3D.identity

    package init() {}

    package mutating func add(x: CGFloat, y: CGFloat, geometry: LoomFollowGeometry) {
        transform = transform.concatenating(geometry.scaled(x: x, y: y))
    }

    package func apply(to layer: CALayer) {
        let scaled = CATransform3D(transform)
        guard !CATransform3DEqualToTransform(layer.transform, scaled) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.transform = scaled
        CATransaction.commit()
    }
}

package final class LoomFollowHub {
    package init() {}

    package var active = false
    package var dirty = Set<ObjectIdentifier>()
    package var pending = Set<ObjectIdentifier>()
    package var walks = 0
    package var dirtyWalks = 0

    package var hasWork: Bool { !dirty.isEmpty || !pending.isEmpty }

    package func deactivate() {
        active = false
        dirty.removeAll()
        pending.removeAll()
    }

    package func note(_ layer: CALayer, move: Bool = false) {
        guard active || move else { return }
        dirty.insert(ObjectIdentifier(layer))
    }
}

extension LoomFollowGeometry {
    package init?(source: CALayer, target: LoomFollowTarget) {
        self.init(source: source, target: target.layer, space: target.space)
    }

    init?(source: CALayer, target: CALayer, space: CALayer) {
        guard let from = source.superlayer else { return nil }
        let origin = space.convert(CGPoint.zero, from: from)
        let x = space.convert(CGPoint(x: 1, y: 0), from: from)
        let y = space.convert(CGPoint(x: 0, y: 1), from: from)
        let center = space.convert(source.position, from: from)
        self.init(origin: origin, unitX: x, unitY: y, source: center, follower: target.position)
    }
}

package enum LoomNativeFollow {
    package enum Role {
        case still
        case motion
        case move(follows: Bool)
    }

    private static var serial: UInt64 = 0
    package static let keyPrefix = "loom.follow."
    package static let transformPaths: Set<String> = ["transform", "transform.translation.x", "transform.translation.y", "transform.scale", "transform.scale.x", "transform.scale.y"]
    static let rotationPaths: Set<String> = ["transform.rotation.z", "transform.rotation"]
    package static let nativeMotionPaths: Set<String> = transformPaths.union(rotationPaths).union([LoomBlur.keyPath])
    package static let layerPaths: Set<String> = nativeMotionPaths.union(["opacity"])
    package static let opacityPaths: Set<String> = ["opacity"]
    package static let contentPaths: Set<String> = ["position", "position.x", "position.y"]
    package static let none: Set<String> = []
    package static let matchedPositionKey = "loom.matched.position"
    package static let moveKeys: Set<String> = ["position", "bounds"]
    package static let matchedSizeKey = "loom.matched.size"
    static let lateAge: CFTimeInterval = 0.02

    package static func stamp() -> LoomFollowStamp {
        serial &+= 1
        return LoomFollowStamp(serial: serial, at: CACurrentMediaTime())
    }

    package static func now() -> CFTimeInterval { CACurrentMediaTime() }

    package static func role(of animation: CAAnimation, forKey key: String) -> Role {
        if moveKeys.contains(key) { return .move(follows: animation.isRemovedOnCompletion && moveStep(animation) != nil) }
        return isFollowable(animation, paths: layerPaths, repeating: true) ? .motion : .still
    }

    package static func isFollowable(_ animation: CAAnimation, paths: Set<String>, repeating: Bool = false) -> Bool {
        if let group = animation as? CAAnimationGroup { return group.animations?.contains { isFollowable($0, paths: paths, repeating: repeating) } ?? false }
        guard let property = animation as? CAPropertyAnimation, let path = property.keyPath, paths.contains(path) else { return false }
        return repeating || (animation.repeatCount <= 1 && animation.isRemovedOnCompletion)
    }

    package static let clipMaskName = "loom.clip"

    fileprivate static func counterTranslations(_ animations: [String: CAAnimation], flipped: Bool) -> [String: CAAnimation] {
        let ySign: Double = flipped ? 1 : -1
        var result: [String: CAAnimation] = [:]
        for (key, animation) in animations {
            guard let property = animation as? CAPropertyAnimation, property.isAdditive, let keyPath = property.keyPath,
                  let basic = property.copy() as? CABasicAnimation else { continue }
            let countered: Bool
            switch keyPath {
            case "position.x": countered = negatePosition(basic, sign: -1)
            case "position.y": countered = negatePosition(basic, sign: ySign)
            case "transform": countered = negateTranslation(basic, flipped: flipped)
            default: countered = false
            }
            if countered { result[key] = basic }
        }
        return result
    }

    private static func negatePosition(_ animation: CABasicAnimation, sign: Double) -> Bool {
        guard let from = animation.fromValue as? NSNumber, let to = animation.toValue as? NSNumber else { return false }
        animation.fromValue = NSNumber(value: sign * from.doubleValue)
        animation.toValue = NSNumber(value: sign * to.doubleValue)
        return true
    }

    private static func negateTranslation(_ animation: CABasicAnimation, flipped: Bool) -> Bool {
        guard let from = (animation.fromValue as? NSValue)?.caTransform3DValue, let to = (animation.toValue as? NSValue)?.caTransform3DValue,
              let start = LoomTransform3D(from).countermove(flipped: flipped), let end = LoomTransform3D(to).countermove(flipped: flipped) else { return false }
        animation.fromValue = NSValue(caTransform3D: CATransform3D(start))
        animation.toValue = NSValue(caTransform3D: CATransform3D(end))
        return true
    }

    private static func blurs(_ animation: CAAnimation) -> Bool {
        if let group = animation as? CAAnimationGroup { return group.animations?.contains(where: blurs) ?? false }
        return (animation as? CAPropertyAnimation)?.keyPath == LoomBlur.keyPath
    }

    private static let followedBlurName = "loom.follow.blur"

    private static func followBlur(_ desired: [String: CAAnimation], on target: CALayer) {
        let wants = desired.values.contains(where: blurs)
        let installed = target.filters?.contains { ($0 as? NSObject)?.value(forKey: "name") as? String == "gaussianBlur" } ?? false
        if wants, !installed {
            target.filters = (target.filters ?? []) + [LoomBlur.filter(0)]
            target.setValue(true, forKey: followedBlurName)
        } else if !wants, installed, target.value(forKey: followedBlurName) as? Bool == true {
            target.filters = target.filters?.filter { ($0 as? NSObject)?.value(forKey: "name") as? String != "gaussianBlur" }
            target.setValue(nil, forKey: followedBlurName)
        }
    }

    fileprivate static func apply(_ desired: [String: CAAnimation], to target: CALayer, tracked: NSHashTable<CALayer>, ownsFilters: Bool) {
        if !ownsFilters, desired.isEmpty ? target.value(forKey: followedBlurName) != nil : true { followBlur(desired, on: target) }
        if desired.isEmpty {
            guard tracked.contains(target) else { return }
            tracked.remove(target)
        } else {
            tracked.add(target)
        }
        for key in target.animationKeys() ?? [] where key.hasPrefix(keyPrefix) && desired[key] == nil {
            target.removeAnimation(forKey: key)
        }
        for (key, animation) in desired where target.animation(forKey: key) == nil {
            target.add(animation, forKey: key)
        }
    }

    package static func matchedMirrors(position: CAAnimation, size: CAAnimation?, source: CALayer, target: LoomFollowTarget, stamp: LoomFollowStamp) -> LoomFollowedAnimations {
        LoomFollowedAnimations(matchedTracks(position: position, size: size, source: source, target: target.layer, space: target.space, stamp: stamp))
    }

    private static func matchedTracks(position: CAAnimation, size: CAAnimation?, source: CALayer, target: CALayer, space: CALayer, stamp: LoomFollowStamp) -> [String: CAAnimation] {
        guard let basic = position as? CABasicAnimation, !basic.isAdditive, let from = (basic.fromValue as? NSValue)?.pointValue,
              let g = LoomFollowGeometry(source: source, target: target, space: space) else { return [:] }
        let endSize = source.bounds.size
        let startSize = ((size as? CABasicAnimation)?.fromValue as? NSValue)?.sizeValue ?? endSize
        var move = LoomFollowedMove()
        move.add(position: from, to: source.position)
        move.add(bounds: CGRect(origin: .zero, size: startSize), to: CGRect(origin: .zero, size: endSize), anchor: source.anchorPoint)
        var result: [String: CAAnimation] = [:]
        for (axis, offset) in move.startOffsets(in: g) {
            guard let step = basic.copy() as? CABasicAnimation else { continue }
            step.keyPath = axis.keyPath
            step.fromValue = NSNumber(value: offset)
            step.toValue = NSNumber(value: 0)
            step.byValue = nil
            step.isAdditive = true
            result[axis.suffix] = retimed(step, original: basic, source: source, target: target, stamp: stamp)
        }
        return result
    }

    package static func moveStep(_ animation: CAAnimation?) -> CABasicAnimation? {
        if let group = animation as? CAAnimationGroup {
            guard let only = group.animations, only.count == 1 else { return nil }
            return moveStep(only[0])
        }
        guard let basic = animation as? CABasicAnimation, !basic.isAdditive, basic.fromValue != nil else { return nil }
        return basic
    }

    package static func moveMirrors(position: CAAnimation?, bounds: CAAnimation?, source: CALayer, target: LoomFollowTarget, stamp: LoomFollowStamp, aboutCenter: Bool) -> LoomFollowedAnimations {
        LoomFollowedAnimations(moveTracks(position: position, bounds: bounds, source: source, target: target.layer, space: target.space, stamp: stamp, aboutCenter: aboutCenter))
    }

    private static func moveTracks(position: CAAnimation?, bounds: CAAnimation?, source: CALayer, target: CALayer, space: CALayer, stamp: LoomFollowStamp, aboutCenter: Bool) -> [String: CAAnimation] {
        let moved = moveStep(position)
        let sized = moveStep(bounds)
        guard let original = moved != nil ? position : bounds, let step = moved ?? sized,
              let g = LoomFollowGeometry(source: source, target: target, space: space) else { return [:] }
        var move = LoomFollowedMove()
        if let moved {
            guard let from = (moved.fromValue as? NSValue)?.pointValue else { return [:] }
            move.add(position: from, to: (moved.toValue as? NSValue)?.pointValue ?? source.position)
        }
        if let sized, let from = (sized.fromValue as? NSValue)?.rectValue {
            move.add(bounds: from, to: (sized.toValue as? NSValue)?.rectValue ?? source.bounds, anchor: source.anchorPoint, aboutCenter: aboutCenter)
        }
        var result: [String: CAAnimation] = [:]
        for (axis, offset) in move.startOffsets(in: g) {
            guard let additive = step.copy() as? CABasicAnimation else { continue }
            additive.keyPath = axis.keyPath
            additive.fromValue = NSNumber(value: offset)
            additive.toValue = NSNumber(value: 0)
            additive.byValue = nil
            additive.isAdditive = true
            additive.delegate = nil
            var mirror: CAAnimation = additive
            if let group = original as? CAAnimationGroup, let wrapper = group.copy() as? CAAnimationGroup {
                wrapper.animations = [additive]
                mirror = wrapper
            }
            result[axis.suffix] = retimed(mirror, original: original, source: source, target: target, stamp: stamp)
        }
        return result
    }

    package static func followPress(_ key: String, from source: CALayer, on target: LoomFollowTarget, mirrorKey: String) {
        guard let animation = source.animation(forKey: key), let mirror = pressMirror(animation, source: source, target: target.layer, space: target.space) else { return }
        target.layer.add(mirror, forKey: mirrorKey)
    }

    private static func pressMirror(_ animation: CAAnimation, source: CALayer, target: CALayer, space: CALayer) -> CAAnimation? {
        guard let basic = animation as? CABasicAnimation, basic.keyPath == "transform.scale",
              let from = (basic.fromValue as? NSNumber).map({ CGFloat($0.doubleValue) }), let to = (basic.toValue as? NSNumber).map({ CGFloat($0.doubleValue) }),
              let geometry = LoomFollowGeometry(source: source, target: target, space: space), let copy = basic.copy() as? CABasicAnimation else { return nil }
        copy.keyPath = "transform"
        copy.fromValue = NSValue(caTransform3D: CATransform3D(geometry.scaled(x: from, y: from)))
        copy.toValue = NSValue(caTransform3D: CATransform3D(geometry.scaled(x: to, y: to)))
        copy.byValue = nil
        copy.isAdditive = true
        copy.delegate = nil
        return copy
    }

    package static func animatesOpacity(_ animation: CAAnimation) -> Bool {
        if let group = animation as? CAAnimationGroup { return group.animations?.contains(where: animatesOpacity) ?? false }
        return (animation as? CAPropertyAnimation)?.keyPath == "opacity"
    }

    package static func mirrors(of animation: CAAnimation, from source: CALayer, to target: LoomFollowTarget, stamp: LoomFollowStamp, paths: Set<String>, opacityFactor: Float, repeating: Bool = false) -> LoomFollowedAnimations {
        LoomFollowedAnimations(tracks(of: animation, from: source, to: target.layer, space: target.space, stamp: stamp, paths: paths, opacityFactor: opacityFactor, repeating: repeating))
    }

    private static func tracks(of animation: CAAnimation, from source: CALayer, to target: CALayer, space: CALayer, stamp: LoomFollowStamp, paths: Set<String>, opacityFactor: Float, repeating: Bool) -> [String: CAAnimation] {
        guard let geometry = LoomFollowGeometry(source: source, target: target, space: space) else { return [:] }
        var result: [String: CAAnimation] = [:]
        if let group = animation as? CAAnimationGroup {
            for child in group.animations ?? [] {
                for (suffix, converted) in single(child, source: source, target: target, geometry: geometry, paths: paths, factor: opacityFactor, repeating: repeating) {
                    guard let wrapper = group.copy() as? CAAnimationGroup else { continue }
                    wrapper.animations = [converted]
                    result[suffix] = retimed(wrapper, original: group, source: source, target: target, stamp: stamp)
                }
            }
            return result
        }
        for (suffix, converted) in single(animation, source: source, target: target, geometry: geometry, paths: paths, factor: opacityFactor, repeating: repeating) {
            result[suffix] = retimed(converted, original: animation, source: source, target: target, stamp: stamp)
        }
        return result
    }

    private static func retimed(_ converted: CAAnimation, original: CAAnimation, source: CALayer, target: CALayer, stamp: LoomFollowStamp) -> CAAnimation {
        converted.delegate = nil
        if original.beginTime != 0 {
            converted.beginTime = target.convertTime(source.convertTime(original.beginTime, to: nil), from: nil)
        } else if stamp.isLate {
            converted.beginTime = target.convertTime(stamp.at, from: nil)
        }
        return converted
    }

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    private static func single(_ animation: CAAnimation, source: CALayer, target: CALayer, geometry g: LoomFollowGeometry, paths: Set<String>, factor: Float, repeating: Bool) -> [(String, CAAnimation)] {
        guard isFollowable(animation, paths: paths, repeating: repeating), let property = animation as? CAPropertyAnimation, let path = property.keyPath,
              let copy = property.copy() as? CAPropertyAnimation else { return [] }
        switch path {
        case "opacity": return opacity(copy, source: source, factor: factor)
        case "transform": return transform(copy, source: source, geometry: g)
        case "transform.translation.x", "position.x": return translation(copy, path: path, source: source, geometry: g, axis: .x)
        case "transform.translation.y", "position.y": return translation(copy, path: path, source: source, geometry: g, axis: .y)
        case "position": return point(copy, source: source, geometry: g)
        case "transform.scale": return scale(copy, path: path, source: source, geometry: g, x: true, y: true)
        case "transform.scale.x": return scale(copy, path: path, source: source, geometry: g, x: true, y: false)
        case "transform.scale.y": return scale(copy, path: path, source: source, geometry: g, x: false, y: true)
        case "transform.rotation.z", "transform.rotation": return rotation(copy, path: path, source: source, geometry: g)
        case LoomBlur.keyPath: return [(".blur", copy)]
        default: return []
        }
    }

    private static func rotation(_ copy: CAPropertyAnimation, path: String, source: CALayer, geometry g: LoomFollowGeometry) -> [(String, CAAnimation)] {
        guard !(copy is CASpringAnimation) else { return [] }
        let rest = copy.isAdditive ? 0 : number(source.value(forKeyPath: path)) ?? 0
        let stops: [Double]
        var keys: [Double]?
        var functions: [CAMediaTimingFunction]?
        if let keyframes = copy as? CAKeyframeAnimation {
            stops = (keyframes.values ?? []).compactMap(number)
            guard stops.count == keyframes.values?.count else { return [] }
            keys = keyframes.keyTimes?.map { $0.doubleValue }
            functions = keyframes.timingFunctions
        } else if let basic = copy as? CABasicAnimation, let from = number(basic.fromValue) {
            stops = [from, number(basic.toValue) ?? rest]
            functions = basic.timingFunction.map { [$0] }
        } else {
            return []
        }
        guard let turn = LoomFollowedTurn(stops, times: keys, from: rest, curves: (functions ?? []).map(controls)) else { return [] }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = turn.angles.map { NSValue(caTransform3D: CATransform3D(g.turned(by: $0))) }
        a.keyTimes = turn.times.map { NSNumber(value: $0) }
        a.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .linear), count: turn.angles.count - 1)
        a.isAdditive = true
        a.duration = copy.duration
        a.beginTime = copy.beginTime
        a.repeatCount = copy.repeatCount
        a.autoreverses = copy.autoreverses
        a.fillMode = copy.fillMode
        a.speed = copy.speed
        a.timeOffset = copy.timeOffset
        a.isRemovedOnCompletion = copy.isRemovedOnCompletion
        return [(".rotation", a)]
    }

    private static func controls(_ function: CAMediaTimingFunction) -> LoomFollowedTurn.Controls {
        var first: [Float] = [0, 0], second: [Float] = [1, 1]
        function.getControlPoint(at: 1, values: &first)
        function.getControlPoint(at: 2, values: &second)
        return (Double(first[0]), Double(first[1]), Double(second[0]), Double(second[1]))
    }

    private static func opacity(_ copy: CAPropertyAnimation, source: CALayer, factor: Float) -> [(String, CAAnimation)] {
        if let basic = copy as? CABasicAnimation {
            guard let from = number(basic.fromValue) else { return [] }
            basic.fromValue = NSNumber(value: Float(from) * factor)
            basic.toValue = NSNumber(value: Float(number(basic.toValue) ?? Double(source.opacity)) * factor)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { NSNumber(value: Float(number($0) ?? 1) * factor) }
        } else {
            return []
        }
        return [("", copy)]
    }

    private static func translation(_ copy: CAPropertyAnimation, path: String, source: CALayer, geometry g: LoomFollowGeometry, axis: LoomFollowAxis) -> [(String, CAAnimation)] {
        let model = copy.isAdditive ? 0 : CGFloat(number(source.value(forKeyPath: path)) ?? 0)
        func delta(_ value: Any?) -> NSNumber? { number(value).map { NSNumber(value: g.offset(CGFloat($0), from: model, along: axis)) } }
        if let basic = copy as? CABasicAnimation {
            guard let from = delta(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = delta(basic.toValue) ?? NSNumber(value: 0)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { delta($0) ?? NSNumber(value: 0) }
        } else {
            return []
        }
        copy.keyPath = axis.keyPath
        copy.isAdditive = true
        return [(axis.suffix, copy)]
    }

    private static func point(_ copy: CAPropertyAnimation, source: CALayer, geometry g: LoomFollowGeometry) -> [(String, CAAnimation)] {
        guard let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.pointValue else { return [] }
        let model = basic.isAdditive ? CGPoint.zero : source.position
        let to = (basic.toValue as? NSValue)?.pointValue ?? model
        var result: [(String, CAAnimation)] = []
        for axis in [LoomFollowAxis.x, .y] {
            guard let step = basic.copy() as? CABasicAnimation else { continue }
            let rest = axis.value(of: model)
            step.keyPath = axis.keyPath
            step.fromValue = NSNumber(value: g.offset(axis.value(of: from), from: rest, along: axis))
            step.toValue = NSNumber(value: g.offset(axis.value(of: to), from: rest, along: axis))
            step.isAdditive = true
            result.append((axis.suffix, step))
        }
        return result
    }

    private static func transform(_ copy: CAPropertyAnimation, source: CALayer, geometry g: LoomFollowGeometry) -> [(String, CAAnimation)] {
        if let keyframes = copy as? CAKeyframeAnimation, keyframes.value(forKey: LoomKeyframeGeometry.marker) as? Bool == true {
            return LoomKeyframeGeometry.mirror(keyframes, source: source, scale: CGSize(width: g.scaleX, height: g.scaleY), pivot: g.pivot)
        }
        guard let basic = copy as? CABasicAnimation, let from = (basic.fromValue as? NSValue)?.caTransform3DValue else { return [] }
        let to = (basic.toValue as? NSValue)?.caTransform3DValue ?? source.transform
        guard LoomTransform3D(from).onlyScalesAndMoves, LoomTransform3D(to).onlyScalesAndMoves else { return [] }
        let delta = g.relative(LoomTransform3D(CATransform3DConcat(CATransform3DInvert(to), from)))
        guard !delta.isIdentity else { return [] }
        basic.fromValue = NSValue(caTransform3D: CATransform3D(delta))
        basic.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        basic.byValue = nil
        basic.isAdditive = true
        return [("", basic)]
    }

    private static func scale(_ copy: CAPropertyAnimation, path: String, source: CALayer, geometry g: LoomFollowGeometry, x: Bool, y: Bool) -> [(String, CAAnimation)] {
        let rest = number(source.value(forKeyPath: path)) ?? 1
        func matrix(_ value: Any?) -> NSValue? {
            number(value).map { NSValue(caTransform3D: CATransform3D(g.scaled(to: $0, from: rest, x: x, y: y))) }
        }
        if let basic = copy as? CABasicAnimation {
            guard let from = matrix(basic.fromValue) else { return [] }
            basic.fromValue = from
            basic.toValue = matrix(basic.toValue) ?? NSValue(caTransform3D: CATransform3DIdentity)
            basic.byValue = nil
        } else if let keyframes = copy as? CAKeyframeAnimation {
            keyframes.values = keyframes.values?.map { matrix($0) ?? NSValue(caTransform3D: CATransform3DIdentity) }
        } else {
            return []
        }
        copy.keyPath = "transform"
        copy.isAdditive = true
        return [("", copy)]
    }
}
