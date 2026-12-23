import Foundation
import LoomGeometry

public enum LoomRowMotionRuntimePlan {
    public static let positionKey = "tableRowResize.position"
    public static let boundsKey = "tableRowResize.bounds"
    public static let enterKey = "historyRowEnter.position"
    public static let clipKey = "historyRowClip"
    public static let innerKey = "tableRowResize.inner"
    public static let fadeKey = "opacity"
    public static let glideKey = "loom.scroll.glide"

    public static func verticalDirection(isFlipped: Bool) -> CGFloat {
        isFlipped ? 1 : -1
    }

    public static func shiftedFrame(_ frame: CGRect, held: CGFloat) -> CGRect {
        held == 0 ? frame : frame.offsetBy(dx: 0, dy: held)
    }

    public static func shouldCaptureDrawnLayer(isLayerless: Bool, isFirst: Bool) -> Bool {
        isLayerless || !isFirst
    }

    public static func shouldHoldInner(reshaped: Bool, entering: Bool, hasInner: Bool) -> Bool {
        reshaped && !entering && hasInner
    }

    public static func shouldRunEnd(hasMotion: Bool, hasFading: Bool, rescaling: Bool) -> Bool {
        (hasMotion || hasFading) && !rescaling
    }
}
