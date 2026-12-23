import AppKit
import LoomCore

package enum LoomNativeMaterial {
    case visual(NSVisualEffectView)
    case glass(NSView, cornerRadius: CGFloat)

    package init?(_ layer: CALayer) {
        if let visual = layer.delegate as? NSVisualEffectView {
            self = .visual(visual)
        } else if #available(macOS 26.0, *), let glass = layer.delegate as? NSGlassEffectView {
            self = .glass(glass, cornerRadius: glass.cornerRadius)
        } else {
            return nil
        }
    }

    package static var windowBackground: CGColor { NSColor.windowBackgroundColor.cgColor }

    package var windowBackground: CGColor? {
        guard case let .visual(view) = self, #available(macOS 11, *) else { return nil }
        var color: CGColor?
        view.effectiveAppearance.performAsCurrentDrawingAppearance { color = Self.windowBackground }
        return color
    }

    package var isGlass: Bool {
        if case .glass = self { return true }
        return false
    }

    package var isWithinWindow: Bool {
        guard case let .visual(view) = self else { return true }
        return view.blendingMode == .withinWindow
    }

    package var isDark: Bool {
        guard #available(macOS 10.14, *) else { return false }
        let appearance: NSAppearance
        switch self {
        case let .visual(view): appearance = view.effectiveAppearance
        case let .glass(view, _): appearance = view.effectiveAppearance
        }
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}

package struct LoomBackdropFilters {
    package var blur: Float?
    package var chroma: Float?
    package var level: Float?

    package init?(_ layer: CALayer) {
        guard let filters = layer.backgroundFilters, !filters.isEmpty else { return nil }
        for case let filter as CIFilter in filters {
            func value(_ key: String) -> Float { (filter.value(forKey: key) as? NSNumber)?.floatValue ?? 0 }
            if filter.name == "CIGaussianBlur" { blur = value(kCIInputRadiusKey) }
            if filter.name == "CIColorControls" {
                chroma = value(kCIInputSaturationKey)
                level = value(kCIInputBrightnessKey)
            }
        }
    }
}
