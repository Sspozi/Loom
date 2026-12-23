import Foundation

public struct LoomScrollNavigationPlan: Equatable, Sendable {
    public static let settle: Double = 9.23
    public static let settleTolerance: CGFloat = 0.5
    public static let trailPadding: Double = 0.05

    public let origin: CGFloat
    public let far: Bool
    public let settleMayNear: Bool
    public let resetsResiduals: Bool
    public let farFrom: CGFloat
    public let nearFromPosition: CGFloat
    public let trailFrom: CGFloat
    public let trailUntil: Double
    public let isBottomTarget: Bool

    public static func spring(duration: Double) -> LoomCurve {
        let w = settle / max(0.05, duration)
        return LoomCurve(kind: .spring(mass: 1, stiffness: w * w, damping: 2 * w), duration: duration, delay: 0)
    }

    public static func maxOffset(contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        max(0, contentHeight - viewportHeight)
    }

    public static func clampedTarget(_ y: CGFloat, maxOffset: CGFloat) -> CGFloat {
        min(max(0, y), maxOffset)
    }

    public static func shouldIgnoreUnanimatedOverscroll(
        animated: Bool,
        overscrollY: CGFloat,
        currentOffset: CGFloat,
        target: CGFloat,
        maxOffset: CGFloat
    ) -> Bool {
        !animated && overscrollY != 0 && abs(target - min(max(0, currentOffset), maxOffset)) <= settleTolerance
    }

    public static func isSettled(_ currentOffset: CGFloat, target: CGFloat) -> Bool {
        abs(currentOffset - target) <= settleTolerance
    }

    public static func plan(
        oldOffset: CGFloat,
        presentedOffset: CGFloat,
        target: CGFloat,
        viewportHeight: CGFloat,
        maxOffset: CGFloat,
        replacing: Bool,
        contentPositionY: CGFloat,
        duration: Double,
        now: Double
    ) -> LoomScrollNavigationPlan {
        let distance = abs(presentedOffset - target)
        let origin = replacing ? presentedOffset : oldOffset
        let far = distance > viewportHeight
        let isBottomTarget = target >= maxOffset - settleTolerance
        let settleMayNear = far && isBottomTarget && distance <= 2 * viewportHeight
        let resetsResiduals = replacing || (far && !settleMayNear)
        let farFrom = min(max(0, presentedOffset < target ? target - viewportHeight : target + viewportHeight), maxOffset)
        let trailFrom = far && !settleMayNear ? farFrom : origin
        let nearFromPosition = replacing ? -presentedOffset : contentPositionY
        return LoomScrollNavigationPlan(
            origin: origin,
            far: far,
            settleMayNear: settleMayNear,
            resetsResiduals: resetsResiduals,
            farFrom: farFrom,
            nearFromPosition: nearFromPosition,
            trailFrom: trailFrom,
            trailUntil: now + duration + trailPadding,
            isBottomTarget: isBottomTarget
        )
    }

    public func resolvedAfterSettle(presentedOffset: CGFloat, settledOffset: CGFloat, viewportHeight: CGFloat) -> Bool {
        guard settleMayNear else { return far }
        return abs(presentedOffset - settledOffset) > viewportHeight
    }

    public func startPosition(far resolvedFar: Bool) -> CGFloat {
        resolvedFar ? -farFrom : nearFromPosition
    }

    public static func displacement(from: CGFloat, to: CGFloat, contentsScale: CGFloat) -> CGFloat {
        let scale = max(1, contentsScale)
        return ((from * scale).rounded() - (to * scale).rounded()) / scale
    }

    public static func remainingDuration(deadline: Double?, now: Double, fallbackDuration: Double) -> Double {
        deadline.map { $0 - now } ?? fallbackDuration
    }

    public static func flightRemaining(end: Double, now: Double) -> Double {
        max(0, end - now)
    }
}
