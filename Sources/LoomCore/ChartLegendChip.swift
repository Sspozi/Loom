import Foundation
import LoomGeometry

public struct ChartLegendChip: Equatable {
    public enum Ink: Equatable {
        case white(Double)
        case series(Double)
    }

    public struct Sheen: Equatable {
        public static let stops: [(at: Double, alpha: Double)] = [(0, 0.24), (0.6, 0), (1, 0)]

        public let frame: CGRect
        public let cornerRadius: CGFloat
    }

    public let title: String
    public let frame: CGRect
    public let cornerRadius: CGFloat
    public let isFilled: Bool
    public let borderWidth: CGFloat
    public let border: Ink
    public let text: Ink
    public let sheen: Sheen?

    package static let glassBorderLightAlpha = 0.38
    package static let glassBorderDarkAlpha = 0.22
    package static let inactiveGlassBorderAlpha = 0.55

    package static func shouldRender(seriesCount: Int, width: CGFloat) -> Bool {
        seriesCount > 1 && width > 1
    }

    package static func displayTitle(_ title: String, active: Bool) -> String {
        active ? "✓ " + title : title
    }

    package static func glassActiveBorderAlpha(isDark: Bool) -> Double {
        isDark ? glassBorderDarkAlpha : glassBorderLightAlpha
    }

    package static func geometry(width: CGFloat, height: CGFloat, glass: Bool, active: Bool)
        -> (cornerRadius: CGFloat, borderWidth: CGFloat, showsSheen: Bool, sheen: Sheen) {
        let frame = CGRect(x: 1, y: 1, width: max(0, width - 2), height: max(0, height - 2))
        return (glass ? height * 0.5 : 6, glass || !active ? 1 : 0, glass && active,
                Sheen(frame: frame, cornerRadius: (height - 2) / 2))
    }

    public init(title: String, frame: CGRect, isOn: Bool, glass: Bool, dark: Bool) {
        let geometry = Self.geometry(width: frame.width, height: frame.height, glass: glass, active: isOn)
        self.title = Self.displayTitle(title, active: isOn)
        self.frame = frame
        cornerRadius = geometry.cornerRadius
        isFilled = isOn
        borderWidth = geometry.borderWidth
        if glass {
            border = isOn ? .white(Self.glassActiveBorderAlpha(isDark: dark)) : .series(Self.inactiveGlassBorderAlpha)
        } else {
            border = .series(1)
        }
        text = isOn ? .white(1) : .series(1)
        sheen = geometry.showsSheen ? geometry.sheen : nil
    }

    public static func all(for series: [ChartSeries], visible: [Bool], width: CGFloat, glass: Bool, dark: Bool,
                           measureTextWidth: (String) -> CGFloat) -> [ChartLegendChip] {
        guard shouldRender(seriesCount: series.count, width: width) else { return [] }
        return ChartLegendLayout.arrange(series, width: width, title: \.name, measureTextWidth: measureTextWidth) { index, frame, title in
            ChartLegendChip(title: title, frame: frame, isOn: index < visible.count ? visible[index] : true, glass: glass, dark: dark)
        }.items
    }
}
