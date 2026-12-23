import Foundation
import LoomCore

struct MaskStrip {
    static let steps = 12

    let area: Area
    let alpha: Double

    static func cut(_ mask: LoomMovingMask, _ area: Area, scale: Double, x: (Double) -> Double, place: (Double) -> Double) -> [MaskStrip] {
        guard !area.isEmpty else { return [] }
        let center = Double(mask.center), reach = Double(mask.reach)
        var edges = [area.left]
        for i in 0...2 * steps {
            let edge = (place(center + reach * (Double(i) / Double(steps) - 1)) * scale).rounded() / scale
            if edge > edges[edges.count - 1], edge < area.right { edges.append(edge) }
        }
        edges.append(area.right)
        return zip(edges, edges.dropFirst()).map { left, right in
            MaskStrip(area: Area(left: left, top: area.top, right: right, bottom: area.bottom), alpha: Double(mask.alpha(at: CGFloat(x((left + right) / 2)))))
        }
    }
}

extension Painter {
    func maskStrips(_ e: Element, _ c: Canvas, _ bounds: CGRect) -> [MaskStrip]? {
        guard c.t.isStraight else { return nil }
        let value = e.style.mask, shimmers = LoomMovingMask.isShimmer(value)
        let frame = shimmers && e.kind == .text ? bounds.insetBy(dx: -2, dy: -3) : bounds
        guard let mask = LoomMovingMask(value, width: frame.width, at: time) else { return nil }
        let origin = Double(frame.minX), t = c.t
        var area = t.area(frame)
        if !shimmers { (area.left, area.right) = (min(area.left, 0), max(area.right, Double(screen.width))) }
        return MaskStrip.cut(mask, area, scale: Double(max(1, scale)), x: { ($0 - t.tx) / t.a - origin }, place: { ($0 + origin) * t.a + t.tx })
    }
}
