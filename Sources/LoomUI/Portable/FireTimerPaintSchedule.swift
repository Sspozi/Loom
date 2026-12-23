import Foundation
import LoomCore

struct FireTimerMaskKey: Hashable {
    let side: CGFloat
    let radius: CGFloat
    let lineWidth: CGFloat
    let scale: CGFloat
    let share: CGFloat
}

enum FireTimerMaskAction: Equatable {
    case none
    case shared
    case direct(fraction: CGFloat)
}

struct FireTimerPaintSchedule: Equatable {
    let geometry: FireTimerGeometry
    let lineWidth: CGFloat
    let scale: CGFloat
    var remaining: Double
    let timeout: Double
    var wall: Double
    let colorCount: Int
    let perSecondStep: Double

    func left(at elapsed: Double) -> Double {
        max(0, remaining - elapsed)
    }

    func share(at elapsed: Double) -> CGFloat {
        FireTimerTiming.share(left(at: elapsed), timeout: timeout)
    }

    func sameShape(_ other: FireTimerPaintSchedule) -> Bool {
        geometry == other.geometry && lineWidth == other.lineWidth && scale == other.scale
    }

    func delay(at elapsed: Double) -> Double? {
        FireTimerPace.delay(remaining: left(at: elapsed), timeout: timeout, radius: Double(geometry.radius),
            scale: Double(scale), wall: wall + elapsed, colorCount: colorCount, perSecondStep: perSecondStep)
    }

    static func maskAction(shapeChanged: Bool, share: CGFloat, shared: Bool) -> FireTimerMaskAction {
        guard shapeChanged, share > 0 else { return .none }
        return shared ? .shared : .direct(fraction: 1 - share)
    }
}

enum FireTimerRetimePolicy {
    static func canRetime(
        moving: Bool, arcVisible: @autoclosure () -> Bool,
        timeoutSame: @autoclosure () -> Bool, colorsSame: @autoclosure () -> Bool,
        lineWidthSame: @autoclosure () -> Bool, discSame: @autoclosure () -> Bool,
        sizeSame: @autoclosure () -> Bool, scaleSame: @autoclosure () -> Bool, sparksSame: @autoclosure () -> Bool,
        holding: @autoclosure () -> Bool, drawnShare: @autoclosure () -> CGFloat?
    ) -> Bool {
        !moving && arcVisible() && timeoutSame() && colorsSame() && lineWidthSame() && discSame()
            && sizeSame() && scaleSame() && sparksSame() && holding() && drawnShare() == 0.99
    }
}
