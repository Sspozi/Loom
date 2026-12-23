import AppKit
import LoomCore

private let loomDisabledLayerActions: NSDictionary = {
    let disabled = NSNull()
    return [
        "onOrderIn": disabled,
        "sublayers": disabled,
        "bounds": disabled,
        "frame": disabled,
        "background": disabled,
        "position": disabled,
        "contents": disabled,
        "backgroundColor": disabled,
        "border": disabled,
        "shadowOffset": disabled
    ] as NSDictionary
}()

public extension CAMediaTimingFunctionName {
    static let spring = Self(rawValue: "spring")
}

public extension CALayer {
    func disableActions() {
        setValue(loomDisabledLayerActions, forKey: "actions")
        removeAllAnimations()
    }

    func animateContents() {
        let animation = CABasicAnimation(keyPath: "contents")
        animation.duration = 0.2
        add(animation, forKey: animation.keyPath)
    }

    func apply(_ curve: LoomCurve, keyPath: String, from: Any, to: Any, key: String? = nil, removeOnCompletion: Bool = true, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let animation = curve.animation(keyPath: keyPath, from: from, to: to, additive: additive)
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = removeOnCompletion
        animation.delegate = completion.map(LoomAnimationCompletion.init)
        add(animation, forKey: key ?? keyPath)
    }

    package func animate(from: Any, to: Any, keyPath: String, timingFunction: CAMediaTimingFunctionName, duration: Double, removeOnCompletion: Bool = true, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let kind: LoomCurve.Kind = timingFunction == .spring ? .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5) : .timing(timingFunction.rawValue)
        apply(LoomCurve(kind: kind, duration: duration, delay: 0), keyPath: keyPath, from: from, to: to, removeOnCompletion: removeOnCompletion, additive: additive, completion: completion)
    }

    func animateAlpha(from: CGFloat, to: CGFloat, duration: Double, timingFunction: CAMediaTimingFunctionName = .easeOut, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        animate(from: Float(from), to: Float(to), keyPath: "opacity", timingFunction: timingFunction, duration: duration, removeOnCompletion: removeOnCompletion, completion: completion)
    }

    func animatePosition(from: CGPoint, to: CGPoint, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, removeOnCompletion: Bool = true, additive: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard from != to else { completion?(true); return }
        animate(from: NSValue(point: from), to: NSValue(point: to), keyPath: "position", timingFunction: timingFunction, duration: duration, removeOnCompletion: removeOnCompletion, additive: additive, completion: completion)
    }

    func animateBounds(from: CGRect, to: CGRect, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, removeOnCompletion: Bool = true, completion: ((Bool) -> Void)? = nil) {
        guard from != to else { completion?(true); return }
        animate(from: NSValue(rect: from), to: NSValue(rect: to), keyPath: "bounds", timingFunction: timingFunction, duration: duration, removeOnCompletion: removeOnCompletion, completion: completion)
    }

    package func shakeSideways() {
        shake(0.04, from: CGPoint(x: position.x - 3, y: position.y), to: CGPoint(x: position.x + 3, y: position.y))
    }

    package func shake(_ duration: Double, from: CGPoint, to: CGPoint) {
        let motion = CABasicAnimation(keyPath: "position")
        motion.duration = duration
        motion.repeatCount = 4
        motion.autoreverses = true
        motion.fromValue = NSValue(point: from)
        motion.toValue = NSValue(point: to)
        add(motion, forKey: motion.keyPath)
    }

    private func scaled(_ factor: CGFloat) -> NSValue {
        let scale = contentsScale > 0 ? contentsScale : 2
        let x = floor(frame.width / 2 * scale) / scale
        let y = floor(frame.height / 2 * scale) / scale
        let offset = CATransform3DMakeTranslation(x, y, 0)
        return NSValue(caTransform3D: CATransform3DTranslate(CATransform3DScale(offset, factor, factor, 1), -x, -y, 0))
    }

    package func animateScaleCenter(from: CGFloat, to: CGFloat, duration: Double, removeOnCompletion: Bool, timingFunction: CAMediaTimingFunctionName) {
        animate(from: scaled(from), to: scaled(to), keyPath: "transform", timingFunction: timingFunction, duration: duration, removeOnCompletion: removeOnCompletion)
    }
}

public func performSublayerRemoval(_ view: CALayer, animated: Bool, duration: Double = 0.2) {
    if animated {
        view.animateAlpha(from: CGFloat(view.opacity), to: 0, duration: duration, timingFunction: .easeOut, removeOnCompletion: false) { [weak view] _ in
            view?.removeFromSuperlayer()
        }
    } else {
        view.removeFromSuperlayer()
    }
}

public enum ContainedViewLayoutTransition {
    case immediate
    case animated(duration: Double, curve: CAMediaTimingFunctionName)

    public var isAnimated: Bool {
        if case .animated = self { return true }
        return false
    }

    public var duration: Double {
        if case let .animated(duration, _) = self { return duration }
        return 0
    }

    public var timingFunction: CAMediaTimingFunctionName {
        if case let .animated(_, curve) = self { return curve }
        return .linear
    }

    public static func named(_ curve: String, duration: Double?) -> ContainedViewLayoutTransition {
        guard let duration else { return .immediate }
        switch curve {
        case "easeInOut": return .animated(duration: duration, curve: .easeInEaseOut)
        case "linear": return .animated(duration: duration, curve: .linear)
        case "spring": return .animated(duration: duration, curve: .spring)
        default: return .animated(duration: duration, curve: .easeOut)
        }
    }
}

public extension NSView {
    func _change(pos position: NSPoint, animated: Bool, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, forceAnimateIfHasAnimation: Bool = false, completion: ((Bool) -> Void)? = nil) {
        guard position != frame.origin else {
            completion?(true)
            return
        }
        func animate(_ layer: CALayer) {
            let moving = layer.animation(forKey: "position") != nil
            guard animated || (forceAnimateIfHasAnimation && moving) else {
                layer.removeAnimation(forKey: "position")
                return
            }
            let origin = moving ? layer.presentation()?.frame.origin ?? frame.origin : frame.origin
            layer.animatePosition(from: origin, to: position, duration: duration, timingFunction: timingFunction, removeOnCompletion: removeOnCompletion, completion: completion)
        }
        if self is NSVisualEffectView { layer?.sublayers?.forEach(animate) }
        if let layer { animate(layer) }
        setFrameOrigin(position)
        if !animated || layer == nil { completion?(true) }
    }

    func _change(size: NSSize, animated: Bool, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, completion: ((Bool) -> Void)? = nil) {
        guard size != frame.size else {
            completion?(true)
            return
        }
        if let layer, animated {
            let resizing = layer.animation(forKey: "bounds") != nil || layer.animation(forKey: "bounds.size.height") != nil
            var start = layer.bounds
            if resizing, let presentation = layer.presentation() { start.size = presentation.bounds.size }
            if start.width == size.width {
                layer.removeAnimation(forKey: "bounds")
                layer.animate(from: NSNumber(value: Double(start.height)), to: NSNumber(value: Double(size.height)), keyPath: "bounds.size.height", timingFunction: timingFunction, duration: duration, removeOnCompletion: true, completion: completion)
            } else {
                layer.removeAnimation(forKey: "bounds.size.height")
                layer.animateBounds(from: start, to: CGRect(origin: .zero, size: size), duration: duration, timingFunction: timingFunction, removeOnCompletion: true, completion: completion)
            }
        } else {
            layer?.removeAnimation(forKey: "bounds")
            layer?.removeAnimation(forKey: "bounds.size.height")
        }
        frame.size = size
        if !animated || layer == nil { completion?(true) }
    }

    func _change(opacity to: CGFloat, animated: Bool = true, removeOnCompletion: Bool = true, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion: ((Bool) -> Void)? = nil) {
        guard let layer, layer.opacity != Float(to) else {
            completion?(true)
            return
        }
        if animated {
            let start = layer.animation(forKey: "opacity") == nil ? layer.opacity : layer.presentation()?.opacity ?? layer.opacity
            layer.animateAlpha(from: CGFloat(start), to: to, duration: duration, timingFunction: timingFunction, removeOnCompletion: removeOnCompletion, completion: completion)
        } else {
            layer.removeAnimation(forKey: "opacity")
        }
        layer.opacity = Float(to)
        if !animated { completion?(true) }
    }
}

public func performSubviewRemoval(_ view: NSView, animated: Bool, duration: Double = 0.2, timingFunction: CAMediaTimingFunctionName = .easeOut, scale: Bool = false, completed: ((Bool) -> Void)? = nil) {
    if animated {
        let from = view.layer?.presentation()?.opacity ?? view.layer?.opacity ?? 1
        view.layer?.animateAlpha(from: CGFloat(from), to: 0, duration: duration, timingFunction: timingFunction, removeOnCompletion: false, completion: { [weak view] finish in
            completed?(finish)
            view?.removeFromSuperview()
        })
        if scale {
            view.layer?.animateScaleCenter(from: 1, to: 0.01, duration: duration, removeOnCompletion: false, timingFunction: timingFunction)
        }
    } else {
        view.removeFromSuperview()
    }
}

public extension ContainedViewLayoutTransition {
    func updateFrame(view: NSView, frame: CGRect, completion: ((Bool) -> Void)? = nil) {
        guard view.frame != frame else { completion?(true); return }
        guard case let .animated(duration, _) = self else {
            view.frame = frame
            completion?(true)
            return
        }
        if view is NSVisualEffectView {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = duration
                context.timingFunction = timingFunction == .spring
                    ? CAMediaTimingFunction(controlPoints: 0.5, 1.0 + 0.4 / 3.0, 1.0, 1.0)
                    : CAMediaTimingFunction(name: timingFunction)
                context.allowsImplicitAnimation = view is NSVisualEffectView
                view.animator().frame = frame
            }, completionHandler: { completion?(true) })
            return
        }
        let resizing = view.frame.size != frame.size
        view._change(size: frame.size, animated: true, duration: duration, timingFunction: timingFunction, completion: resizing ? completion : nil)
        view._change(pos: frame.origin, animated: true, duration: duration, timingFunction: timingFunction, completion: resizing ? nil : completion)
    }
}
