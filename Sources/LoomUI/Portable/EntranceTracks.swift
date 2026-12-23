import Foundation
import LoomCore

struct LoomEntranceTrack: Equatable {
    enum Property: String {
        case opacity
        case scale = "transform.scale"
        case x = "transform.translation.x"
        case y = "transform.translation.y"
    }

    enum Easing {
        case plain, out, side
    }

    enum Motion: Equatable {
        case spring(Spring, seconds: Double?)
        case timed(Double, Easing)
        case curve(LoomCurve)
    }

    struct Spring: Equatable {
        let mass: CGFloat
        let stiffness: CGFloat
        let damping: CGFloat
        var length: Double?

        static let soft = Spring(mass: 3, stiffness: 1000, damping: 500, length: 0.5)
        static let stiff = Spring(mass: 5, stiffness: 900, damping: 88)
        static let loose = Spring(mass: 1, stiffness: 100, damping: 14)
    }

    let property: Property
    let from: CGFloat
    var to: CGFloat?
    let motion: Motion
    var holds = false

    static func tracks(_ side: LoomTransition.Side, duration: Double, curve: LoomCurve?, animation: Double, scale: @autoclosure () -> CGFloat = 1,
                       outside: @autoclosure () -> CGFloat) -> [LoomEntranceTrack] {
        func fade(_ motion: Motion, to: CGFloat? = nil) -> LoomEntranceTrack {
            LoomEntranceTrack(property: .opacity, from: 0, to: to, motion: motion)
        }
        func grow(from: CGFloat, _ motion: Motion, holds: Bool = false) -> LoomEntranceTrack {
            let own = scale()
            return LoomEntranceTrack(property: .scale, from: from * own, to: own, motion: motion, holds: holds)
        }
        switch side.name {
        case "softGrow", "softGrowHold", "nativeSoftGrow":
            return [grow(from: side.scale ?? 0.1, .spring(.soft, seconds: duration), holds: side.name == "softGrowHold"), fade(.timed(0.2, .out), to: 1)]
        case "grow":
            return [grow(from: side.scale ?? 0.2, .timed(duration, .side)), fade(.timed(duration, .side))]
        case "springGrow":
            return [grow(from: side.scale ?? 0.2, .spring(.stiff, seconds: duration)), fade(.timed(duration, .side))]
        case "fade", "opacity":
            if side.curve == .spring { return [fade(.spring(.soft, seconds: max(0.001, duration)))] }
            if side.curve != nil || side.duration != nil { return [fade(.timed(duration, .side))] }
            return [fade(curve.map(Motion.curve) ?? .timed(max(0.2, animation), .plain))]
        case "scale", "pop":
            return [grow(from: 0.6, .spring(.loose, seconds: nil)), fade(.timed(0.2, .plain))]
        case "bounce":
            return [grow(from: side.scale ?? 0.1, .spring(.stiff, seconds: 0.3)), fade(.timed(0.2, .out))]
        case "slideLeading":
            return [LoomEntranceTrack(property: .x, from: outside(), motion: .timed(0.2, .out)), fade(.timed(0.2, .out))]
        case "slide":
            return [LoomEntranceTrack(property: .y, from: 12, motion: .timed(0.25, .out)), fade(.timed(0.25, .plain))]
        default:
            return animation > 0 ? [fade(.timed(animation, .out))] : []
        }
    }

    static func outside(_ frame: CGRect, containerWidth: CGFloat?, mirrored: Bool) -> CGFloat {
        mirrored ? (containerWidth ?? frame.maxX) - frame.minX : -frame.maxX
    }
}
