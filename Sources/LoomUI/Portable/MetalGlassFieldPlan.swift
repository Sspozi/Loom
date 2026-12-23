import Foundation
import LoomCore

struct MetalGlassFieldPlan {
    let width: Int
    let height: Int
    let distances: (zero: Double, one: Double)
    let cacheKey: String

    init?(rect: CGRect, scale: Double, bounds: @autoclosure () -> CGRect,
          distances: (zero: Double, one: Double)?, dark: Bool) {
        guard let (width, height) = MetalGlassPathSDF.pixelSize(width: Double(rect.width), height: Double(rect.height), scale: scale) else { return nil }
        let box = bounds()
        let minimumSide = Double(min(box.width, box.height))
        let levels: (zero: Double, one: Double) = distances ?? (MetalGlassPathSDF.margin(m: minimumSide, dark: dark), -minimumSide / 2)
        self.width = width
        self.height = height
        self.distances = levels
        cacheKey = "\(box.minX)/\(box.minY)/\(box.width)/\(box.height)/\(rect.minX)/\(rect.minY)/\(width)x\(height)/\(scale)/\(levels)"
    }

    func allowsAnalyticPath(segmentCount: Int) -> Bool {
        MetalGlassPathSDF.affordable(width: width, height: height, segments: segmentCount)
    }

    func shouldClearCache(heldFields: Int, heldPixels: Int) -> Bool {
        heldFields >= MetalGlassPathSDF.cachedFields || heldPixels + width * height > MetalGlassPathSDF.cachedFieldPixels
    }
}
