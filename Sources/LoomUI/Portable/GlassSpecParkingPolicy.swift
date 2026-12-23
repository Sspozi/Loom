import Foundation
import LoomCore

struct LoomGlassSpecPolicy {
    let radius: CGFloat
    let tint: Value?
    let tintAlpha: CGFloat
    let colorAlpha: CGFloat?
    let customTint: Bool
    let appearance: String?
    let shadow: Bool
    let border: Bool
    let forceBlur: Bool

    init(_ value: Value, cornerRadius: CGFloat, backgroundLightness: @autoclosure () -> CGFloat) {
        let fields: LoomRecord?
        if case let .record(r) = value { fields = r } else { fields = nil }
        radius = Self.radius(fields, cornerRadius: cornerRadius)
        let alpha = fields?["tintAlpha"]?.asDouble.map { CGFloat($0) }
        tint = fields?["tint"].flatMap { $0 == .null ? nil : $0 }
        customTint = tint != nil && fields?["customTint"]?.isTruthy == true
        colorAlpha = tint != nil && !customTint ? alpha : nil
        tintAlpha = colorAlpha == nil ? alpha ?? 0.3 : 0.3
        switch fields?["appearance"]?.text {
        case "dark": appearance = "dark"
        case "light": appearance = "light"
        case "chrome": appearance = backgroundLightness() < 0.5 ? "dark" : "light"
        default: appearance = nil
        }
        func enabled(_ key: String) -> Bool {
            guard let field = fields?[key], field != .null else { return true }
            return field.isTruthy
        }
        shadow = enabled("shadow")
        border = enabled("border")
        forceBlur = fields?["forceBlur"]?.isTruthy == true
    }

    static func radius(_ fields: LoomRecord?, cornerRadius: CGFloat) -> CGFloat {
        let explicit = fields?["radius"]?.asDouble ?? fields?["cornerRadius"]?.asDouble
        return explicit.map { CGFloat($0) } ?? (cornerRadius > 0 ? cornerRadius : 16)
    }

    enum Tint: Equatable {
        case srgb(CGFloat, CGFloat, CGFloat, CGFloat)
        case themed(ColorRef?, defaultToken: String)
    }

    static func glassTint(_ value: Value) -> Tint {
        if let list = value.asList, list.count == 3 || list.count == 4 {
            let c = list.map { CGFloat(max(0, min(1, $0.asDouble ?? 0))) }
            return .srgb(c[0], c[1], c[2], c.count == 4 ? c[3] : 1)
        }
        return .themed(ColorRef(value), defaultToken: "card")
    }

    static func lightness(_ rgb: [CGFloat]) -> CGFloat {
        let weights = MetalGlassTintRule.lumaWeights
        return CGFloat(weights[0]) * rgb[0] + CGFloat(weights[1]) * rgb[1] + CGFloat(weights[2]) * rgb[2]
    }
}

enum LoomHostedGlassParkingPolicy {
    static func hostedGlassParkable(lazy: Bool, blendingGlassGroupCount: Int) -> Bool {
        lazy && blendingGlassGroupCount == 0
    }

    static func parksHostedGlass(frame: CGRect, visible: CGRect, hosted: Bool, keep: CGFloat, attach: CGFloat) -> Bool {
        let margin = hosted ? keep : attach
        return !frame.intersects(visible.insetBy(dx: -margin, dy: -margin))
    }

    static func hostedGlassNear(_ e: Element, margin: CGFloat) -> Bool? {
        var rect = CGRect(origin: .zero, size: e.frame.size)
        var x = e
        while let p = x.layoutParent {
            rect.origin.x += x.frame.minX
            rect.origin.y += x.frame.minY
            if p.kind == .scroll {
                let viewport = CGRect(origin: p.scrollOffset, size: p.frame.size)
                return rect.intersects(viewport.insetBy(dx: -margin, dy: -margin))
            }
            x = p
        }
        return nil
    }

    static func noteHostedGlassScroll(_ e: Element, scrolls: inout [ObjectIdentifier: CGPoint], travel: inout CGFloat) {
        let id = ObjectIdentifier(e)
        let o = e.scrollOffset
        if let last = scrolls[id] {
            travel += abs(o.x - last.x) + abs(o.y - last.y)
        } else {
            travel = .greatestFiniteMagnitude
            if scrolls.count >= 32 { scrolls.removeAll() }
        }
        scrolls[id] = o
    }

    static func shouldUpdate(visible: CGRect, lastChecked: CGRect?, travel: CGFloat, step: CGFloat) -> Bool {
        if let last = lastChecked, last.size == visible.size, travel < step,
           abs(last.minY - visible.minY) < step, abs(last.minX - visible.minX) < step { return false }
        return true
    }

    static func shouldRecycle(poolCount: Int) -> Bool { poolCount < 16 }
}
