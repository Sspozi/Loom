import Foundation
import LoomGeometry

enum PieChartSectionPlan {
    static let gradientLocations: [CGFloat] = [0.5, 0.65, 0.75, 0.85, 1]
    static let edgeBrightnessFactor: CGFloat = 0.96
    static let fontCacheLimit = 64
    static let labelCacheLimit = 256

    static func replicatorAngle(instances: Int) -> CGFloat {
        guard instances > 0 else { return 0 }
        return 2 * .pi / CGFloat(instances)
    }

    static func particleScale(_ imageScale: CGFloat) -> CGFloat {
        max(1, imageScale)
    }

    static func particleSize(pixelWidth: Int, pixelHeight: Int, imageScale: CGFloat) -> CGSize {
        let factor = particleScale(imageScale)
        return CGSize(width: CGFloat(pixelWidth) / factor, height: CGFloat(pixelHeight) / factor)
    }

    static func totalLimit(for size: CGSize) -> CGFloat {
        min(size.width, size.height) / 2.5
    }

    static func totalFrame(containerSize: CGSize, counterSize: CGSize) -> CGRect {
        CGRect(
            x: ((containerSize.width - counterSize.width) / 2).rounded(),
            y: ((containerSize.height - counterSize.height) / 2).rounded(),
            width: counterSize.width,
            height: counterSize.height
        )
    }
}
