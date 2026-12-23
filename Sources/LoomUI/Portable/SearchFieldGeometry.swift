import Foundation
import LoomCore

public enum LoomSearchFieldGeometry {
    public struct GlyphMetrics: Equatable {
        public let factor: CGFloat
        public let pixelSide: Int

        public init(factor: CGFloat, pixelSide: Int) {
            self.factor = factor
            self.pixelSide = pixelSide
        }
    }

    public static func borderWidth(isBare: Bool, width: CGFloat) -> CGFloat {
        isBare ? 0 : width
    }

    public static func glyphMetrics(_ icon: LoomSearchFieldIcon, scale: CGFloat) -> GlyphMetrics {
        let factor = max(1, scale)
        return GlyphMetrics(factor: factor, pixelSide: max(1, Int((icon.side * factor).rounded())))
    }

    static func imageSize(width: Int, height: Int, scale: CGFloat) -> CGSize {
        let scale = max(1, scale)
        return CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
    }
}
