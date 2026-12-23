#if DEBUG || LOOM_BENCH || LOOM_PORTABLE
import LoomGeometry

struct GPUIAnimationSource {
    struct Clock {
        var begin = 0.0
        var speed = 1.0
        var offset = 0.0
        var duration = 0.0
        var repeatCount = 0.0
        var repeatDuration = 0.0
        var reverses = false
        var fillsBefore = false
        var fillsAfter = false
        var ends = true
    }

    struct Property {
        var path: String?
        var isAdditive = false
        var isCumulative = false
        var hasValueFunction = false
    }

    struct Basic {
        var from: Any?
        var to: Any?
        var hasBy = false
        var spring: (mass: Double, stiffness: Double, damping: Double, velocity: Double)?
    }

    struct Keys {
        enum Mode { case linear, discrete, smooth }

        var values: [Any]?
        var times: [Double]?
        var eases: [GPUILayerTracks.Ease] = []
        var mode = Mode.linear
        var followsPath = false
        var rotates = false
    }

    enum Kind {
        case group([GPUIAnimationSource?])
        case basic(Property, Basic)
        case keys(Property, Keys)
        case other
    }

    var clock: Clock
    var ease: GPUILayerTracks.Ease?
    var kind: Kind
}

extension GPUILayerTracks.Timing {
    init?(_ clock: GPUIAnimationSource.Clock, inherited: Double = 0.25) {
        self.init(begin: clock.begin, speed: clock.speed, offset: clock.offset, duration: clock.duration, inherited: inherited,
                  repeatCount: clock.repeatCount, repeatDuration: clock.repeatDuration, reverses: clock.reverses,
                  fillsBefore: clock.fillsBefore, fillsAfter: clock.fillsAfter, ends: clock.ends)
    }
}

extension GPUILayerTracks {
    typealias Reading = (Target, Any) -> SIMD4<Double>?

    init?(_ sources: [GPUIAnimationSource?], transform: LoomTransform3D?, value: Reading) {
        var tracks: [Track] = []
        for source in sources {
            guard let source, source.clock.begin != 0 else { return nil }
            if case let .group(children) = source.kind {
                guard let timing = Timing(source.clock) else { return nil }
                for child in children {
                    guard let child, var track = Self.track(child, inherited: timing.duration, value: value) else { return nil }
                    track.group = timing
                    track.groupEase = source.ease ?? Ease()
                    tracks.append(track)
                }
            } else {
                guard let track = Self.track(source, inherited: 0.25, value: value) else { return nil }
                tracks.append(track)
            }
        }
        self.init(tracks, transform: transform)
    }

    private static func track(_ source: GPUIAnimationSource, inherited: Double, value: Reading) -> Track? {
        let property: GPUIAnimationSource.Property
        switch source.kind {
        case let .basic(own, _), let .keys(own, _): property = own
        case .group, .other: return nil
        }
        guard let path = property.path, let target = Target(path), !property.hasValueFunction, !property.isCumulative,
              let timing = Timing(source.clock, inherited: inherited), !property.isAdditive || !target.scales else { return nil }
        let curve: Curve
        switch source.kind {
        case let .basic(_, basic):
            guard let made = self.curve(basic, ease: source.ease, isAdditive: property.isAdditive, target: target, value: value) else { return nil }
            curve = made
        case let .keys(_, keys):
            guard let made = self.curve(keys, ease: source.ease, target: target, value: value) else { return nil }
            curve = made
        case .group, .other: return nil
        }
        return Track(target: target, timing: timing, curve: curve, isAdditive: property.isAdditive)
    }

    private static func curve(_ basic: GPUIAnimationSource.Basic, ease: Ease?, isAdditive: Bool,
                              target: Target, value: Reading) -> Curve? {
        let first = basic.from, last = basic.to
        guard !basic.hasBy, first != nil || last != nil else { return nil }
        let from = first.flatMap { value(target, $0) }, to = last.flatMap { value(target, $0) }
        guard from != nil || first == nil && !isAdditive, to != nil || last == nil && !isAdditive else { return nil }
        guard let parameters = basic.spring else { return .ease(ease ?? Ease(), from: from, to: to) }
        guard ease == nil, let spring = Spring(mass: parameters.mass, stiffness: parameters.stiffness,
                                               damping: parameters.damping, velocity: parameters.velocity) else { return nil }
        return .spring(spring, from: from, to: to)
    }

    private static func curve(_ keys: GPUIAnimationSource.Keys, ease: Ease?, target: Target, value: Reading) -> Curve? {
        let isDiscrete = keys.mode == .discrete
        guard !keys.followsPath, keys.mode != .smooth, !keys.rotates, let raw = keys.values, raw.count > 1 else { return nil }
        let values = raw.compactMap { value(target, $0) }
        guard values.count == raw.count, let times = keyTimes(keys.times, count: values.count, discrete: isDiscrete) else { return nil }
        return .keys(ease ?? Ease(), times: times, values: values, eases: keys.eases, isDiscrete: isDiscrete)
    }
}
#endif
