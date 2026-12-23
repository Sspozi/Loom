import Foundation
import LoomCore

private final class LoomSlotMask: CAGradientLayer {}

public enum LoomSlotSurface {
    public static func apply(_ element: Element, to view: LoomHost) {
        guard let layer = view.hostLayer else { return }
        let plan = LoomSlotSurfacePlan(element.style)
        let selected = maskedCorners(for: plan.corners)
        if layer.maskedCorners != selected { layer.maskedCorners = selected }
        if layer.cornerRadius != plan.cornerRadius { layer.cornerRadius = plan.cornerRadius }
        if layer.masksToBounds != plan.masksToBounds { layer.masksToBounds = plan.masksToBounds }
        layer.loomContinuousCorners = plan.continuousCorners
        guard let content = view.childHosts.first?.hostLayer else { return }
        guard let fade = plan.fade else {
            if content.mask is LoomSlotMask { content.mask = nil }
            return
        }
        LoomLayerTransaction.still { apply(fade, to: content) }
    }

    private static func maskedCorners(for corners: LoomCornerGeometry?) -> CACornerMask {
        guard let corners else { return LoomCornerRadii.all }
        var mask: CACornerMask = []
        if corners.topLeading > 0 { mask.insert(.layerMinXMinYCorner) }
        if corners.topTrailing > 0 { mask.insert(.layerMaxXMinYCorner) }
        if corners.bottomLeading > 0 { mask.insert(.layerMinXMaxYCorner) }
        if corners.bottomTrailing > 0 { mask.insert(.layerMaxXMaxYCorner) }
        return mask
    }

    private static func apply(_ fade: LoomSlotFade, to content: CALayer) {
        let locations = fade.locations.map { NSNumber(value: $0) }
        let gradient: LoomSlotMask
        if let current = content.mask as? LoomSlotMask {
            gradient = current
        } else {
            gradient = LoomSlotMask()
            let clear = CGColor(gray: 0, alpha: 0)
            let opaque = CGColor(gray: 0, alpha: 1)
            gradient.colors = [clear, opaque, opaque, clear]
            content.mask = gradient
        }
        let frame = CGRect(origin: .zero, size: content.bounds.size)
        if gradient.frame != frame { gradient.frame = frame }
        guard gradient.locations != locations else { return }
        if let curve = fade.curve, let from = gradient.presentation()?.locations ?? gradient.locations {
            gradient.add(curve.animation(keyPath: "locations", from: from, to: locations), forKey: "locations")
        }
        gradient.locations = locations
    }
}
