import Foundation
import LoomCore

enum LoomGlassAppearance {
    static func isDark(_ backdrop: Value, theme: @autoclosure () -> Bool) -> Bool {
        guard case let .record(fields) = backdrop else { return theme() }
        switch fields["appearance"]?.text {
        case "dark": return true
        case "light": return false
        default: return theme()
        }
    }
}

struct LoomLegacyGlassMaterial: Equatable {
    static let defaultTintAlpha = 0.3

    let dark: Bool
    let tint: Value?
    let tintAlpha: CGFloat?
    let radius: CGFloat

    init(_ backdrop: Value, cornerRadius: CGFloat, themeIsDark: Bool) {
        let fields: LoomRecord?
        if case let .record(record) = backdrop { fields = record } else { fields = nil }
        dark = LoomGlassAppearance.isDark(backdrop, theme: themeIsDark)
        tint = fields?["tint"].flatMap { $0 == .null ? nil : $0 }
        let alpha = fields?["tintAlpha"]?.asDouble
        tintAlpha = (alpha ?? (tint == nil ? Self.defaultTintAlpha : nil)).map { CGFloat($0) }
        radius = LoomGlassSpecPolicy.radius(fields, cornerRadius: cornerRadius)
    }

    var border: (rgb: UInt32, alpha: Double) {
        dark ? (0xFFFFFF, 0.10) : (0x000000, 0.04)
    }

    func key(tintComponents: [CGFloat], shaped: Bool) -> LoomGlassKey {
        let rounded = tintComponents.map { ($0 * 1000).rounded() / 1000 }
        let rgba = rounded.count == 2 ? [rounded[0], rounded[0], rounded[0], rounded[1]] : rounded
        return LoomGlassKey(dark: dark, tint: rgba, shaped: shaped)
    }
}
