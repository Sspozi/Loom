import Foundation
import LoomCore
import LoomGeometry

enum LoomPressAnswer<Layer> {
    case none
    case scaleHost(Layer)
    case scale(Layer)
    case dim
}

enum LoomPressScaling {
    case none
    case switchedOff
    case animated
}

enum LoomPressFeedback {
    private static let shareInside: Float = 0.6

    static func applies(to e: Element) -> Bool {
        e.kind != .toggle && e.kind != .slider
    }

    static func recolors(_ e: Element, byDefault: @autoclosure () -> Bool) -> Bool {
        e.style.pressColor != nil || e.style.hoverColor != nil || byDefault()
    }

    static func scaling(of e: Element, pressed: Bool, allowed: Bool) -> LoomPressScaling {
        guard e.style.pressScale != 1 else { return .none }
        return pressed && !allowed ? .switchedOff : .animated
    }

    static func answer<Layer: AnyObject>(to e: Element, pressed: Bool, recolored: Bool, hasDefaultFeedback: @autoclosure () -> Bool,
                                         allowsScaling: Bool, host: @autoclosure () -> Layer?) -> LoomPressAnswer<Layer> {
        guard LoomGlassTouchPlan.target(e) == nil else { return .none }
        switch scaling(of: e, pressed: pressed, allowed: allowsScaling) {
        case .none:
            break
        case .switchedOff:
            return .none
        case .animated:
            if let host = host() { return .scaleHost(host) }
            if let layer = e.renderObject as? Layer { return .scale(layer) }
        }
        if recolored || hasDefaultFeedback() || e.style.ripple != nil || e.style.pressOpacity >= 1 { return .none }
        return .dim
    }

    static func dim<Layer: AnyObject>(_ e: Element, pressed: Bool, fade: (Layer, Float, Double) -> Void) {
        dim(e, to: Float(e.style.pressOpacity), pressed: pressed, fade: fade)
    }

    private static func dim<Layer: AnyObject>(_ e: Element, to share: Float, pressed: Bool, fade: (Layer, Float, Double) -> Void) {
        guard let layer = e.renderObject as? Layer else {
            for child in e.children { dim(child, to: shareInside, pressed: pressed, fade: fade) }
            return
        }
        let opacity = Float(e.style.opacity)
        fade(layer, pressed ? opacity * share : opacity, pressed ? 0.05 : 0.2)
    }
}

struct LoomPressScale {
    let from: CGFloat
    let to: CGFloat

    init?(_ scale: CGFloat, pressed: Bool, isDown: Bool) {
        guard pressed != isDown else { return nil }
        from = pressed ? 1 : scale
        to = pressed ? scale : 1
    }

    func transforms(size: CGSize, anchor: CGPoint, backingScale: CGFloat) -> (from: LoomTransform3D, to: LoomTransform3D) {
        let pivot = PixelPivot(size: size, scale: backingScale).point
        let x = pivot.x - size.width * anchor.x, y = pivot.y - size.height * anchor.y
        func transform(_ scale: CGFloat) -> LoomTransform3D {
            LoomTransform3D(affine: LoomTransform(a: scale, b: 0, c: 0, d: scale, tx: x * (1 - scale), ty: y * (1 - scale)))
        }
        return (transform(from), transform(to))
    }
}
