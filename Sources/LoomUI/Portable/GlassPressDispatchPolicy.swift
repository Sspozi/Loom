extension LoomGlassPlacementScanPolicy {
    static func geometry<Animation, Basic>(_ animation: Animation, children: [Animation]?, basic: (Animation) -> Basic?, path: (Basic) -> String?) -> Basic? {
        let child: Animation
        if let children {
            guard children.count == 1 else { return nil }
            child = children[0]
        } else {
            child = animation
        }
        guard let value = basic(child), let key = path(value), LoomGlassPlacementCurve.isGeometryPath(key) else { return nil }
        return value
    }

    static func remainingTiming<T>(_ timing: T, progress: Double, adjusted: @autoclosure () -> T) -> T {
        progress > 0 ? adjusted() : timing
    }
}

enum GlassPressDispatchPolicy {
    static let spring = LoomGlassPressSpringParameters(mass: 5, stiffness: 900, damping: 88)
    static let duration = 0.3

    static func playback(settlingDuration: Double, pressed: Bool) -> (speed: Float, remove: Bool) {
        (Float(settlingDuration / duration), !pressed)
    }

    static func endpoints<T>(pressed: Bool, identity: T, target: T) -> (from: T, to: T) {
        pressed ? (identity, target) : (target, identity)
    }

    static func dispatch<T, Tier>(_ transform: T, identity: Bool, tier: Tier?,
                                  members: (Tier, T) -> Void, apply: (T?) -> Void, follow: (T?) -> Void) {
        let press = identity ? nil : transform
        if let tier {
            members(tier, transform)
        } else {
            apply(press)
        }
        follow(press)
    }

    static func dispatchMotion<T>(_ transform: T?, hasPress: @autoclosure () -> Bool, apply: (T?) -> Void) {
        if transform != nil || hasPress() { apply(transform) }
    }
}
