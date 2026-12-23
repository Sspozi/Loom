import AppKit
import LoomCore

private final class LoomSlotMask: CAGradientLayer {}

public enum LoomSlotSurface {
    public static func apply(_ element: Element, to view: NSView) {
        guard let layer = view.layer else { return }
        let style = element.style
        let corners = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
        let radius = corners.map { max($0.topLeading, $0.topTrailing, $0.bottomLeading, $0.bottomTrailing) } ?? style.cornerRadius
        let selected = corners?.maskedCorners ?? LoomCornerRadii.all
        if layer.maskedCorners != selected { layer.maskedCorners = selected }
        if layer.cornerRadius != radius { layer.cornerRadius = radius }
        if layer.masksToBounds != (radius > 0) { layer.masksToBounds = radius > 0 }
        layer.loomContinuousCorners = corners?.continuous ?? false
        guard let content = view.subviews.first?.layer else { return }
        guard let fade = LoomSlotFade(style.mask) else {
            if content.mask is LoomSlotMask { content.mask = nil }
            return
        }
        LoomLayerTransaction.still { apply(fade, to: content) }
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
