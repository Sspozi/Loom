import Foundation

public enum ChartPreviewChrome {
    public struct HandleAppearance: Equatable {
        public let cornerRadius: CGFloat
        public let borderWidth: CGFloat
        public let borderAlpha: CGFloat
        public let shadowOpacity: Float
        public let usesLightBorder: Bool

        public init(cornerRadius: CGFloat, borderWidth: CGFloat, borderAlpha: CGFloat, shadowOpacity: Float, usesLightBorder: Bool) {
            self.cornerRadius = cornerRadius
            self.borderWidth = borderWidth
            self.borderAlpha = borderAlpha
            self.shadowOpacity = shadowOpacity
            self.usesLightBorder = usesLightBorder
        }
    }

    public static let glassTintAlpha: CGFloat = 0.64
    public static let shadowOffsetY: CGFloat = -0.5
    public static let shadowRadius: CGFloat = 1.5

    public static func handleAppearance(isGlass: Bool, isDark: Bool) -> HandleAppearance {
        HandleAppearance(
            cornerRadius: isGlass ? 4 : 1,
            borderWidth: isGlass ? 0.5 : 0,
            borderAlpha: isDark ? 0.2 : 0.1,
            shadowOpacity: isGlass ? (isDark ? 0.35 : 0.18) : 0,
            usesLightBorder: isDark
        )
    }

    public static func handleBitmapSize(handleSize: CGSize, padding: CGFloat, scale: CGFloat) -> (pixelWidth: Int, pixelHeight: Int, logicalWidth: CGFloat, logicalHeight: CGFloat) {
        let width = Int(ceil((handleSize.width + 2 * padding) * scale))
        let height = Int(ceil((handleSize.height + 2 * padding) * scale))
        return (width, height, CGFloat(width) / scale, CGFloat(height) / scale)
    }

    public static func shouldRenderMiniPlot(isDataEmpty: Bool, width: CGFloat, height: CGFloat) -> Bool {
        !isDataEmpty && width > 1 && height > 1
    }
}
