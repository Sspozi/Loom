import Foundation
import LoomCoreAnimation

enum LoomStageChange {
    case run(LoomBasicAnimation)
    case stop
    case keep

    init(from model: Double, to target: Double, running: Bool, shown: @autoclosure () -> Double?, duration: TimeInterval, animated: Bool) {
        let from = running ? shown() ?? model : model
        if let animation = LoomBasicAnimation(from: from, to: target, duration: duration, animated: animated) {
            self = .run(animation)
        } else if running, !animated || !duration.isFinite || duration <= 0 || target != model {
            self = .stop
        } else {
            self = .keep
        }
    }
}

struct LoomHeaderRows {
    private var reserved: CGFloat = 0
    private var bottom: CGFloat = 0
    var overflow: CGFloat { max(0, bottom - reserved) }

    mutating func add(height: CGFloat, realHeight: CGFloat) -> CGFloat {
        let top = max(reserved, bottom)
        bottom = top + realHeight
        reserved += height
        return top
    }

    static func dismissal(top: CGFloat, height: CGFloat) -> CGFloat? {
        let travel = height + top
        return travel == 0 ? nil : travel
    }
}
