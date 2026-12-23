import Foundation

enum LoomGlassPlacementScanPolicy {
    static let installationKey = "loomGlassMotionInstallation"
    static let springTimingControlPoints: (Float, Float, Float, Float) = (0.5, 1.133, 1, 1)

    static func matchesAnimation(isAdditive: Bool, outerSpeed: Float, geometrySpeed: Float) -> Bool {
        !isAdditive && outerSpeed == 1 && geometrySpeed == 1
    }

    static func isEligibleBasicAnimation(isAdditive: Bool, outerSpeed: Float, geometrySpeed: Float,
                                         outerAutoreverses: Bool, geometryAutoreverses: Bool,
                                         outerRepeatCount: Float, geometryRepeatCount: Float,
                                         outerRepeatDuration: Double, geometryRepeatDuration: Double) -> Bool {
        matchesAnimation(isAdditive: isAdditive, outerSpeed: outerSpeed, geometrySpeed: geometrySpeed)
            && !outerAutoreverses && !geometryAutoreverses && outerRepeatCount == 0 && geometryRepeatCount == 0
            && outerRepeatDuration == 0 && geometryRepeatDuration == 0
    }

    enum Candidate: Equatable {
        case abort, skip, evaluate(justInstalled: Bool)
    }

    static func scanCandidate(isAdditive: Bool, installed: Double?, mayMove: @autoclosure () -> Bool,
                              passStart: Double?, joining: Bool, outerSpeed: Float, geometrySpeed: Float) -> Candidate {
        if isAdditive || (installed == nil && mayMove()) { return .abort }
        let fresh = installed.map { $0 >= (passStart ?? .infinity) } ?? false
        guard joining || fresh else { return .skip }
        guard outerSpeed == 1, geometrySpeed == 1 else { return .abort }
        return .evaluate(justInstalled: fresh)
    }

    static func shouldSampleFromRest(justInstalled: Bool, now: Double, motionStart: Double) -> Bool {
        justInstalled || now <= motionStart
    }
}

public enum LoomGlassPressMotion: Equatable {
    case immediate, liftOn, liftOff
}

enum LoomGlassTouchAction: Equatable {
    case external(LoomGlassStretch?, LoomGlassPressMotion)
    case missingLayer(release: Bool)
    case metal
    case apply(LoomGlassStretch?, LoomGlassPressMotion)
}

enum LoomGlassTouchPolicy {
    static let animationKey = "loom.glassPress"

    static func motion(animated: Bool, tracking: Bool) -> LoomGlassPressMotion {
        animated ? (tracking ? .liftOn : .liftOff) : .immediate
    }

    static func decide(start: CGPoint, point: CGPoint, tracking: Bool, animated: Bool, hasExternal: Bool,
                       hasLayer: Bool, metalUsable: @autoclosure () -> Bool, hasMetalGlass: @autoclosure () -> Bool,
                       isInteractive: @autoclosure () -> Bool, elementSize: @autoclosure () -> CGSize,
                       layerSize: @autoclosure () -> CGSize) -> LoomGlassTouchAction {
        func stretch(_ size: CGSize) -> LoomGlassStretch {
            let delta = LoomGlassTouchPlan.delta(from: start, to: point, tracking: tracking)
            return LoomGlassTouchPlan.stretch(size: size, tracking: tracking, delta: delta)
        }
        let motion = Self.motion(animated: animated, tracking: tracking)
        if hasExternal { return .external(tracking ? stretch(elementSize()) : nil, motion) }
        guard hasLayer else { return .missingLayer(release: !tracking) }
        let metal = metalUsable()
        let interactive = (metal || tracking) && isInteractive()
        if metal && interactive && hasMetalGlass() { return .metal }
        return .apply(tracking && interactive ? stretch(layerSize()) : nil, motion)
    }

    static func shouldSkipFollowPress(hasSpring: Bool, transformsEqual: @autoclosure () -> Bool) -> Bool {
        !hasSpring && transformsEqual()
    }

    static func shouldAnimatePress(hasSpring: Bool, transformsEqual: @autoclosure () -> Bool) -> Bool {
        hasSpring && !transformsEqual()
    }
}

struct LoomGlassPressSpringParameters {
    let mass: CGFloat
    let stiffness: CGFloat
    let damping: CGFloat

    static let liftOn = Self(mass: 1.36, stiffness: 568, damping: 39.7)
    static let liftOff = Self(mass: 2, stiffness: 460, damping: 21.8)
}
