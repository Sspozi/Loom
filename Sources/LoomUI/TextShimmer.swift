import Foundation
import LoomCore

public extension LoomView {
    func setTextShimmering(_ enabled: Bool) {
        guard let layer else { return }
        if enabled {
            let mask = (layer.mask as? LoomShimmerMask) ?? LoomShimmerMask()
            let bounds = layer.bounds.insetBy(dx: -TextLayer.outset.width, dy: -TextLayer.outset.height)
            if mask.frame != bounds { mask.frame = bounds }
            if layer.mask !== mask { layer.mask = mask }
            mask.startIfNeeded()
        } else if layer.mask is LoomShimmerMask {
            layer.mask = nil
        }
    }
}
