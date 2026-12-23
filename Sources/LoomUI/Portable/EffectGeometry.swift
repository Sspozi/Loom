import Foundation
import LoomCore
import LoomGeometry

enum LoomEffectGeometry {
    static func drawnBoxContentsRect(size: CGSize, scale: CGFloat) -> CGRect {
        guard let (pw, ph) = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let w = CGFloat(pw + 2), h = CGFloat(ph + 2)
        return CGRect(x: 1 / w, y: 1 / h, width: CGFloat(pw) / w, height: CGFloat(ph) / h)
    }

    static func fit(_ box: CGRect, in bounds: CGRect) -> CGAffineTransform {
        guard box.width > 0 || box.height > 0, bounds.width > 0, bounds.height > 0 else { return .identity }
        let k = min(box.width > 0 ? bounds.width / box.width : .infinity, box.height > 0 ? bounds.height / box.height : .infinity)
        return CGAffineTransform(translationX: (bounds.width - box.width * k) / 2, y: (bounds.height - box.height * k) / 2)
            .scaledBy(x: k, y: k)
            .translatedBy(x: -box.minX, y: -box.minY)
    }

    static func pathTransform(boundingBox: CGRect, in bounds: CGRect, contentMode: String) -> CGAffineTransform {
        contentMode == "original" ? .identity : fit(boundingBox, in: bounds)
    }

    static func borderSideRects(_ sides: Value, in size: CGSize) -> [CGRect] {
        let w = size.width, h = size.height
        func side(_ name: String) -> CGFloat {
            max(0, LoomSurfaceValues.field(sides, name)?.asDouble.map { CGFloat($0) } ?? 0)
        }
        let top = side("top"), bottom = side("bottom"), leading = side("leading"), trailing = side("trailing")
        var rects: [CGRect] = []
        if top > 0 { rects.append(CGRect(x: 0, y: 0, width: w, height: top)) }
        if bottom > 0 { rects.append(CGRect(x: 0, y: h - bottom, width: w, height: bottom)) }
        if leading > 0 { rects.append(CGRect(x: 0, y: top, width: leading, height: max(0, h - top - bottom))) }
        if trailing > 0 { rects.append(CGRect(x: w - trailing, y: top, width: trailing, height: max(0, h - top - bottom))) }
        return rects
    }

    static func captureMaskBounds(bounds: CGRect, presentedBounds: CGRect?, animating: Bool) -> (frame: CGRect, local: CGRect) {
        let frame = animating ? bounds.union(presentedBounds ?? bounds) : bounds
        let local = CGRect(origin: CGPoint(x: bounds.minX - frame.minX, y: bounds.minY - frame.minY), size: bounds.size)
        return (frame, local)
    }

    static func isBoundsKeyPath(_ keyPath: String?) -> Bool {
        guard let keyPath else { return false }
        return keyPath == "bounds" || keyPath == "bounds.size" || keyPath.hasPrefix("bounds.size.")
    }

    static func clampedStrokeRange(start: CGFloat, end: CGFloat) -> (start: CGFloat, end: CGFloat) {
        (max(0, min(1, start)), max(0, min(1, end)))
    }
}
