#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import Foundation
import LoomGeometry

struct GPUIAnimated {
    var position: CGPoint
    var bounds: CGRect
    var opacity: Double
    var cornerRadius: Double
    var scale = SIMD2(1.0, 1)
    var rotation = 0.0
    var translation = SIMD2(0.0, 0)
    var movesTransform = false

    init(position: CGPoint, bounds: CGRect, opacity: Double, cornerRadius: Double, transform: LoomTransform3D? = nil) {
        self.position = position
        self.bounds = bounds
        self.opacity = opacity
        self.cornerRadius = cornerRadius
        guard let transform, let parts = Self.parts(transform) else { return }
        scale = SIMD2(parts.x, parts.y)
        translation = SIMD2(parts.z, parts.w)
    }

    static func parts(_ m: LoomTransform3D) -> SIMD4<Double>? {
        guard m.m11 > 0, m.m22 > 0, m.m12 == 0, m.m13 == 0, m.m14 == 0, m.m21 == 0, m.m23 == 0, m.m24 == 0,
              m.m31 == 0, m.m32 == 0, m.m34 == 0, m.m43 == 0, m.m44 == 1 else { return nil }
        return SIMD4(Double(m.m11), Double(m.m22), Double(m.m41), Double(m.m42))
    }

    var matrix: LoomTransform3D {
        let x = cos(rotation), y = sin(rotation)
        var matrix = LoomTransform3D.identity
        matrix.m11 = CGFloat(scale.x * x)
        matrix.m12 = CGFloat(scale.x * y)
        matrix.m21 = CGFloat(-scale.y * y)
        matrix.m22 = CGFloat(scale.y * x)
        matrix.m41 = CGFloat(translation.x)
        matrix.m42 = CGFloat(translation.y)
        return matrix
    }
}

struct GPUILayerTracks {
    enum Target {
        case position, positionX, positionY, bounds, boundsOrigin, boundsX, boundsY, boundsSize, width, height, opacity, cornerRadius
        case transform, scale, scaleX, scaleY, rotation, translation, translationX, translationY, unseen

        private static let named: [String: Target] = [
            "position": .position, "position.x": .positionX, "position.y": .positionY, "bounds": .bounds, "bounds.origin": .boundsOrigin,
            "bounds.origin.x": .boundsX, "bounds.origin.y": .boundsY, "bounds.size": .boundsSize, "bounds.size.width": .width,
            "bounds.size.height": .height, "opacity": .opacity, "cornerRadius": .cornerRadius, "transform": .transform,
            "transform.scale": .scale, "transform.scale.x": .scaleX, "transform.scale.y": .scaleY, "transform.rotation": .rotation,
            "transform.rotation.z": .rotation, "transform.translation": .translation, "transform.translation.x": .translationX,
            "transform.translation.y": .translationY,
        ]

        init?(_ path: String) {
            guard let known = Self.named[path] ?? (path.hasPrefix("filters.") ? .unseen : nil) else { return nil }
            self = known
        }

        var isTransform: Bool {
            switch self {
            case .transform, .scale, .scaleX, .scaleY, .rotation, .translation, .translationX, .translationY: return true
            default: return false
            }
        }

        enum Box { case point, size, rect, transform }

        var box: Box? {
            switch self {
            case .position, .boundsOrigin: return .point
            case .boundsSize, .translation: return .size
            case .bounds: return .rect
            case .transform: return .transform
            default: return nil
            }
        }

        var readsNumber: Bool { box == nil }

        var scales: Bool {
            switch self {
            case .transform, .scale, .scaleX, .scaleY: return true
            default: return false
            }
        }

        func read(_ shown: GPUIAnimated) -> SIMD4<Double> {
            switch self {
            case .position: return SIMD4(Double(shown.position.x), Double(shown.position.y), 0, 0)
            case .positionX: return SIMD4(repeating: Double(shown.position.x))
            case .positionY: return SIMD4(repeating: Double(shown.position.y))
            case .bounds:
                return SIMD4(Double(shown.bounds.origin.x), Double(shown.bounds.origin.y), Double(shown.bounds.size.width), Double(shown.bounds.size.height))
            case .boundsOrigin: return SIMD4(Double(shown.bounds.origin.x), Double(shown.bounds.origin.y), 0, 0)
            case .boundsX: return SIMD4(repeating: Double(shown.bounds.origin.x))
            case .boundsY: return SIMD4(repeating: Double(shown.bounds.origin.y))
            case .boundsSize: return SIMD4(Double(shown.bounds.size.width), Double(shown.bounds.size.height), 0, 0)
            case .width: return SIMD4(repeating: Double(shown.bounds.size.width))
            case .height: return SIMD4(repeating: Double(shown.bounds.size.height))
            case .opacity: return SIMD4(repeating: shown.opacity)
            case .cornerRadius: return SIMD4(repeating: shown.cornerRadius)
            case .transform: return SIMD4(shown.scale.x, shown.scale.y, shown.translation.x, shown.translation.y)
            case .scale, .scaleX: return SIMD4(repeating: shown.scale.x)
            case .scaleY: return SIMD4(repeating: shown.scale.y)
            case .rotation: return SIMD4(repeating: shown.rotation)
            case .translation: return SIMD4(shown.translation.x, shown.translation.y, 0, 0)
            case .translationX: return SIMD4(repeating: shown.translation.x)
            case .translationY: return SIMD4(repeating: shown.translation.y)
            case .unseen: return .zero
            }
        }

        func write(_ value: SIMD4<Double>, to shown: inout GPUIAnimated) {
            switch self {
            case .position: shown.position = CGPoint(x: value.x, y: value.y)
            case .positionX: shown.position.x = CGFloat(value.x)
            case .positionY: shown.position.y = CGFloat(value.x)
            case .bounds: shown.bounds = CGRect(x: value.x, y: value.y, width: value.z, height: value.w)
            case .boundsOrigin: shown.bounds.origin = CGPoint(x: value.x, y: value.y)
            case .boundsX: shown.bounds.origin.x = CGFloat(value.x)
            case .boundsY: shown.bounds.origin.y = CGFloat(value.x)
            case .boundsSize: shown.bounds.size = CGSize(width: value.x, height: value.y)
            case .width: shown.bounds.size.width = CGFloat(value.x)
            case .height: shown.bounds.size.height = CGFloat(value.x)
            case .opacity: shown.opacity = value.x
            case .cornerRadius: shown.cornerRadius = value.x
            case .transform:
                shown.scale = SIMD2(value.x, value.y)
                shown.translation = SIMD2(value.z, value.w)
            case .scale: shown.scale = SIMD2(value.x, value.x)
            case .scaleX: shown.scale.x = value.x
            case .scaleY: shown.scale.y = value.x
            case .rotation: shown.rotation = value.x
            case .translation: shown.translation = SIMD2(value.x, value.y)
            case .translationX: shown.translation.x = value.x
            case .translationY: shown.translation.y = value.x
            case .unseen: break
            }
            if isTransform { shown.movesTransform = true }
        }
    }

    struct Ease {
        let x1, y1, x2, y2: Double
        let isLinear: Bool

        init(x1: Double = 0, y1: Double = 0, x2: Double = 1, y2: Double = 1) {
            self.x1 = x1
            self.y1 = y1
            self.x2 = x2
            self.y2 = y2
            isLinear = x1 == y1 && x2 == y2
        }

        func callAsFunction(_ x: Double) -> Double {
            if isLinear { return x }
            guard x > 0 else { return 0 }
            guard x < 1 else { return 1 }
            var low = 0.0, high = 1.0, s = x
            for _ in 0 ..< 24 {
                let u = 1 - s
                let error = 3 * u * u * s * x1 + 3 * u * s * s * x2 + s * s * s - x
                if abs(error) < 1e-7 { break }
                if error < 0 { low = s } else { high = s }
                let slope = 3 * u * u * x1 + 6 * u * s * (x2 - x1) + 3 * s * s * (1 - x2)
                let next = slope > 1e-6 ? s - error / slope : low
                s = next > low && next < high ? next : (low + high) / 2
            }
            let u = 1 - s
            return 3 * u * u * s * y1 + 3 * u * s * s * y2 + s * s * s
        }
    }

    struct Spring {
        let frequency: Double
        let damping: Double
        let velocity: Double

        init?(mass: Double, stiffness: Double, damping: Double, velocity: Double) {
            guard mass > 0, stiffness > 0 else { return nil }
            frequency = (stiffness / mass).squareRoot()
            self.damping = damping / (2 * (stiffness * mass).squareRoot())
            self.velocity = velocity
            guard self.damping <= 1 else { return nil }
        }

        func callAsFunction(_ time: Double) -> Double {
            guard damping < 1 else { return 1 - exp(-frequency * time) * (1 + (frequency - velocity) * time) }
            let turn = frequency * (1 - damping * damping).squareRoot()
            return 1 - exp(-damping * frequency * time) * (cos(turn * time) + (damping * frequency - velocity) / turn * sin(turn * time))
        }
    }

    struct Timing {
        let begin: Double
        let speed: Double
        let offset: Double
        let duration: Double
        let total: Double
        let reverses: Bool
        let fillsBefore: Bool
        let fillsAfter: Bool
        let ends: Bool

        init?(begin: Double, speed: Double = 1, offset: Double = 0, duration own: Double, inherited: Double = 0.25,
              repeatCount: Double = 0, repeatDuration: Double = 0, reverses: Bool = false,
              fillsBefore: Bool = false, fillsAfter: Bool = false, ends: Bool = true) {
            self.begin = begin
            self.speed = speed
            self.offset = offset
            duration = own > 0 ? own : inherited
            self.reverses = reverses
            guard speed > 0, duration > 0, repeatDuration == 0 else { return nil }
            total = duration * (reverses ? 2 : 1) * (repeatCount > 0 ? repeatCount : 1)
            self.fillsBefore = fillsBefore
            self.fillsAfter = fillsAfter
            self.ends = ends
        }

        enum Moment { case inactive, over, at(Double) }

        func moment(_ parent: Double) -> Moment {
            var time = (parent - begin) * speed + offset
            if time < 0 {
                guard fillsBefore else { return .inactive }
                time = 0
            }
            guard time < total else { return .over }
            let cycle = reverses ? duration * 2 : duration
            let within = time < cycle ? time : time.truncatingRemainder(dividingBy: cycle)
            return .at(within > duration ? cycle - within : within)
        }

        var last: Double {
            guard reverses || total != duration else { return duration }
            let cycle = reverses ? duration * 2 : duration
            let within = total.truncatingRemainder(dividingBy: cycle)
            guard within > 1e-9, cycle - within > 1e-9 else { return reverses ? 0 : duration }
            return within > duration ? cycle - within : within
        }
    }

    enum Curve {
        case ease(Ease, from: SIMD4<Double>?, to: SIMD4<Double>?)
        case spring(Spring, from: SIMD4<Double>?, to: SIMD4<Double>?)
        case keys(Ease, times: [Double], values: [SIMD4<Double>], eases: [Ease], isDiscrete: Bool)
    }

    struct Track {
        var target: Target
        var timing: Timing
        var group: Timing?
        var groupEase = Ease()
        var curve: Curve
        var isAdditive: Bool

        func apply(_ now: Double, to shown: inout GPUIAnimated) -> Bool {
            var parent = now
            if let group {
                switch group.moment(now) {
                case .inactive: return true
                case .over:
                    if group.ends { return false }
                    guard group.fillsAfter else { return true }
                    parent = groupEase(group.last / group.duration) * group.duration
                case let .at(time): parent = groupEase(time / group.duration) * group.duration
                }
            }
            let time: Double
            switch timing.moment(parent) {
            case .inactive: return true
            case .over:
                if group == nil, timing.ends { return false }
                guard timing.fillsAfter else { return true }
                time = timing.last
            case let .at(moment): time = moment
            }
            let current = target.read(shown)
            let value: SIMD4<Double>
            switch curve {
            case let .ease(ease, from, to): value = Self.mix(from ?? current, to ?? current, ease(time / timing.duration))
            case let .spring(spring, from, to): value = Self.mix(from ?? current, to ?? current, spring(time))
            case let .keys(ease, times, values, eases, isDiscrete):
                let progress = ease(time / timing.duration)
                value = Self.key(progress, times, values, eases, isDiscrete)
            }
            target.write(isAdditive ? current + value : value, to: &shown)
            return true
        }

        private static func mix(_ from: SIMD4<Double>, _ to: SIMD4<Double>, _ part: Double) -> SIMD4<Double> { from + (to - from) * part }

        private static func key(_ progress: Double, _ times: [Double], _ values: [SIMD4<Double>], _ eases: [Ease], _ isDiscrete: Bool) -> SIMD4<Double> {
            var low = 0, high = times.count
            while low + 1 < high {
                let middle = (low + high) / 2
                if times[middle] <= progress { low = middle } else { high = middle }
            }
            guard !isDiscrete else { return values[min(low, values.count - 1)] }
            guard progress > times[0], low + 1 < values.count else { return values[progress > times[0] ? values.count - 1 : 0] }
            let span = times[low + 1] - times[low]
            var part = span > 0 ? (progress - times[low]) / span : 1
            if low < eases.count { part = eases[low](part) }
            return mix(values[low], values[low + 1], part)
        }
    }

    private let tracks: [Track]

    init?(_ tracks: [Track], transform: LoomTransform3D? = nil) {
        self.tracks = tracks
        let turns = tracks.contains { $0.target == .rotation }
        guard !turns || !tracks.contains(where: { $0.target.scales && $0.target != .scale }) else { return nil }
        guard let transform, tracks.contains(where: { $0.target.isTransform }), !transform.isIdentity else { return }
        guard GPUIAnimated.parts(transform) != nil, !tracks.contains(where: { $0.target.isTransform && $0.target != .transform }) else { return nil }
    }

    static func keyTimes(_ supplied: [Double]?, count: Int, discrete: Bool) -> [Double]? {
        guard count > 1 else { return nil }
        let slots = discrete ? count + 1 : count
        let times = supplied ?? (0 ..< slots).map { Double($0) / Double(slots - 1) }
        guard times.count == slots || discrete && times.count == count, times[0] == 0, zip(times, times.dropFirst()).allSatisfy({ $0 <= $1 }) else { return nil }
        return times
    }

    func apply(at now: Double, to shown: inout GPUIAnimated) -> Bool {
        for index in tracks.indices where !tracks[index].apply(now, to: &shown) { return false }
        return true
    }
}
#endif
