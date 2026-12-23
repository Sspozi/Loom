import Foundation
import LoomGeometry

package struct LoomSnapshotComposition<Raised: AnyObject> {
    private var layers: [(view: Raised, origin: CGPoint, clip: CGRect?)] = []

    package init(raised: Raised?) {
        if let raised { layers.append((raised, .zero, nil)) }
    }

    package mutating func addMedia(_ view: Raised, container: CGRect, document: CGRect) {
        let origin = CGPoint(x: container.minX + document.minX, y: container.minY + document.minY)
        addScroll(view, origin: origin, clip: container)
    }

    package mutating func addScroll(_ view: Raised, origin: CGPoint, clip: CGRect) {
        layers.append((view, origin, clip))
    }

    package func render<Control: AnyObject>(
        controls: [Control], belongsTo: (Control, Raised) -> Bool,
        drawLayer: (Raised, CGPoint, CGRect?) -> Void, drawControl: (Control) -> Void
    ) {
        var seen = Set<ObjectIdentifier>()
        var groups = [[Control]](repeating: [], count: layers.count)
        for control in controls where seen.insert(ObjectIdentifier(control)).inserted {
            if let index = layers.firstIndex(where: { belongsTo(control, $0.view) }) {
                groups[index].append(control)
            } else {
                drawControl(control)
            }
        }
        for (index, layer) in layers.enumerated() {
            drawLayer(layer.view, layer.origin, layer.clip)
            groups[index].forEach(drawControl)
        }
    }
}

package struct LoomSnapshotCapture {
    package let source: CGRect
    package let width: Int
    package let height: Int
    package let frame: CGRect
    package let clip: CGRect
    package let alpha: CGFloat
    package let flipped: Bool

    package init?(bounds: CGRect, visible: CGRect, scale: CGFloat, alpha: CGFloat,
                  hostFlipped: Bool, spaceFlipped: Bool, viewFlipped: Bool, convert: (CGRect) -> CGRect) {
        guard scale.isNormal, scale > 0, alpha.isFinite, alpha > 0, Self.valid(bounds), Self.valid(visible) else { return nil }
        var region = bounds.intersection(visible)
        guard !region.isEmpty else { return nil }
        let fullFrame = convert(bounds)
        let resampled = scale.rounded() != scale || fullFrame.size != bounds.size
        if resampled, LoomRuntimeLimits.bitmap(width: bounds.width, height: bounds.height, scale: scale) != nil {
            region = bounds
        }
        guard let raster = Self.crop(region, in: bounds, scale: scale, interpolationMargin: 1)
            ?? Self.crop(region, in: bounds, scale: scale, interpolationMargin: 0) else { return nil }
        flipped = spaceFlipped == viewFlipped
        var capture = raster.rect
        if flipped != hostFlipped { capture.origin.y = bounds.minY + (bounds.maxY - raster.rect.maxY) }
        source = capture
        width = raster.width
        height = raster.height
        frame = raster.rect == bounds ? fullFrame : convert(raster.rect)
        clip = convert(visible)
        self.alpha = alpha
        guard Self.valid(source), Self.valid(frame), Self.valid(clip) else { return nil }
    }

    private static func valid(_ rect: CGRect) -> Bool {
        LoomRuntimeLimits.isSane(rect) && rect.size.width > 0 && rect.size.height > 0
    }

    private static func crop(_ region: CGRect, in bounds: CGRect, scale: CGFloat, interpolationMargin: CGFloat) -> (rect: CGRect, width: Int, height: Int)? {
        func slice(_ start: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> (origin: CGFloat, size: CGFloat, pixels: CGFloat)? {
            let pixels = (length * scale).rounded(.up)
            let density = pixels / length
            guard density.isFinite, density > 0 else { return nil }
            let first = max(0, ((low - start) * density).rounded(.down) - interpolationMargin)
            let last = min(pixels, ((high - start) * density).rounded(.up) + interpolationMargin)
            if first == 0, last == pixels { return (start, length, pixels) }
            return (start + first / density, (last - first) / density, last - first)
        }
        guard let x = slice(bounds.minX, bounds.width, region.minX, region.maxX),
              let y = slice(bounds.minY, bounds.height, region.minY, region.maxY),
              let pixels = LoomRuntimeLimits.bitmap(width: x.pixels, height: y.pixels, scale: 1) else { return nil }
        return (CGRect(x: x.origin, y: y.origin, width: x.size, height: y.size), pixels.width, pixels.height)
    }
}
