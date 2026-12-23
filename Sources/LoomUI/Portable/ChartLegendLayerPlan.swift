import Foundation
import LoomGeometry

public enum LoomChartLegendLayerPlan {
    public static func shouldRenderOnLayout(boundsWidth: CGFloat) -> Bool {
        boundsWidth > 0
    }

    public static func resolvedScale(contentsScale: CGFloat) -> CGFloat {
        max(1, contentsScale)
    }

    public static func canShakeChip(index: Int, count: Int) -> Bool {
        index >= 0 && index < count
    }
}
