import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

struct Backdrop {
    static let levels: [Float] = (0..<32).map { i in
        let stops = LoomVariableBlurMask.gradientStops, at = CGFloat(i) / 31
        guard let next = stops.firstIndex(where: { $0.location >= at }), next > 0 else { return Float(stops.first?.alpha ?? 1) }
        let low = stops[next - 1], high = stops[next]
        return Float(low.alpha + (high.alpha - low.alpha) * (at - low.location) / max(high.location - low.location, 1e-6))
    }

    let blur: Double
    let saturation: Double
    let brightness: Double
    let edge: Double?
    let fadesUp: Bool
    let tone: Ink
    let darken: Ink
    let tint: Ink

    init?(_ value: Value, _ palette: Palette) {
        guard value != .null, value.asString != "glass" else { return nil }
        let fields = value.fields ?? [:]
        func number(_ name: String) -> Double? { fields[name]?.asDouble.flatMap { $0.isFinite ? $0 : nil } }
        guard let material = fields["material"]?.text, !material.isEmpty else {
            blur = min(200, max(0, number("blur") ?? number("value") ?? value.asDouble ?? 20))
            (saturation, brightness) = (number("saturation") ?? 1, number("brightness") ?? 0)
            (edge, fadesUp, tone, darken, tint) = (nil, false, .clear, .clear, .clear)
            return
        }
        if material == "variableBlur" {
            blur = min(200, max(0, number("blur") ?? 1))
            edge = number("edgeSize") ?? .infinity
            fadesUp = fields["fade"]?.text == "top"
            (saturation, brightness, tone, darken, tint) = (1, 0, .clear, .clear, .clear)
            return
        }
        let look = fields["appearance"]?.text, dark = look == "dark" || (look != "light" && palette.isDark)
        let plain: Ink
        switch material {
        case "window", "hudWindow", "titlebar", "popover": (tone, darken, plain) = (.clear, .clear, Ink(0, 0, 0, 0.2))
        case "light": (tone, darken, plain) = (Ink(1, 1, 1, 0.3), Ink(rgb: 0xf0f0f0), .clear)
        case "dark": (tone, darken, plain) = (Ink(rgb: 0x1e1e1e, 0.6), .clear, .clear)
        case "ultraDark": (tone, darken, plain) = (Ink(rgb: 0x0d0d0d, 0.7), .clear, .clear)
        case "menu", "selection": (tone, darken, plain) = (dark ? Ink(rgb: 0x282828, 0.6) : Ink(rgb: 0xf6f6f6, 0.6), .clear, .clear)
        default: return nil
        }
        blur = 30
        saturation = dark || material == "dark" || material == "ultraDark" ? 2.4 : 2.2
        (brightness, edge, fadesUp) = (0, nil, false)
        tint = fields["tint"].flatMap { $0 == .null ? nil : palette.ink(ColorRef($0), "clear") } ?? plain
    }
}

extension Canvas {
    func backdrop(_ look: Backdrop, _ rect: CGRect, _ radii: Radii) -> Bool {
        guard t.isStraight, frame == nil else { return false }
        let (r, c) = shaped(rect, radii), size = Double(rect.height)
        guard r.width > 0, r.height > 0, alpha > 0 else { return true }
        let edge = look.edge.map { min(size, max(1, $0)) * t.magnitude * (look.fadesUp ? -1 : 1) } ?? 0
        let shape = LoomBackdrop(blur: Float(look.blur * t.magnitude), saturation: Float(look.saturation), brightness: Float(look.brightness), edge: Float(edge),
                                 opacity: Float(alpha), tone: look.tone.packed, darken: look.darken.packed, tint: look.tint.packed)
        return loom_backdrop_paint(Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl),
                                   shape, Backdrop.levels, Backdrop.levels.count)
    }
}
