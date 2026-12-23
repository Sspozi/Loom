import Foundation

public struct LoomCubeState {
    public var progress: CGFloat
    public var direction: CGFloat
    public var settle: Bool
    public var box: CGRect?

    public init?(_ v: Value) {
        guard case let .record(r) = v else { return nil }
        progress = CGFloat(max(0, min(1, r["progress"]?.asDouble ?? 0)))
        direction = r["direction"]?.text == "left" ? -1 : 1
        settle = r["settle"]?.isTruthy ?? false
        if case let .list(b)? = r["box"], b.count == 4, let x = b[0].asDouble, let y = b[1].asDouble, let w = b[2].asDouble, let h = b[3].asDouble, w > 0, h > 0 {
            box = CGRect(x: x, y: y, width: w, height: h)
        }
    }

    public func faceOpacity(_ index: Int, at progress: CGFloat) -> Float {
        Float(index == 0 ? 1 - progress : progress)
    }

    public func shouldSettle(from previous: CGFloat?) -> Bool {
        settle && previous != nil && previous != progress && (progress == 0 || progress == 1)
    }
}
