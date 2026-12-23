import LoomGeometry

package enum LoomHostedSurface: Equatable {
    case plain
    case shape
    case gradient(stops: Int?)
}

package struct LoomHostedKeyframePlan {
    package enum Samples: Equatable {
        case numbers([Double])
        case points([CGPoint])
        case sizes([CGSize])
        case transforms([LoomTransform3D])
        case colors([Double])
        case stops([[Double]])
    }

    package struct Channel: Equatable {
        package let track: String
        package let keyPath: String
        package let samples: Samples
        package let additive: Bool
    }

    package struct Stroke: Equatable {
        package let path: String
        package let box: Double?
        package let lineWidth: Double

        package func scale(width: CGFloat) -> CGFloat {
            width / CGFloat(max(1, box ?? Double(width)))
        }
    }

    package enum Fill: Equatable {
        case removed
        case backwards
        case forwards
        case both
    }

    package static let tracks = ["x", "y", "width", "height", "cornerRadius", "opacity", "strokeEnd"]
    private static let geometry: Set<String> = ["x", "y", "width", "height"]

    package let frames: LoomKeyframes
    package let channels: [Channel]
    package let stroke: Stroke?
    package let timeline: LoomTiming?
    package let keeps: Bool
    private let absolute: Bool

    package init?(_ value: Value, on surface: LoomHostedSurface, colored: Bool) {
        guard case let .record(record) = value, let requested = record["duration"]?.asDouble, requested > 0,
              let frames = LoomKeyframes.parse(value) else { return nil }
        let absolute = record["absolute"]?.isTruthy == true
        let channels = Self.placement(frames, absolute: absolute) + Self.values(frames, absolute: absolute)
            + Self.paint(frames, on: surface, colored: colored)
        guard !channels.isEmpty else { return nil }
        self.frames = frames
        self.channels = channels
        self.absolute = absolute
        keeps = record["keep"]?.isTruthy == true
        timeline = LoomTiming.parse(record["timelineCurve"])
        if case let .record(spec)? = record["strokeMask"], let path = spec["path"]?.asString {
            stroke = Stroke(path: path, box: spec["box"]?.asDouble, lineWidth: spec["lineWidth"]?.asDouble ?? 1)
        } else {
            stroke = nil
        }
    }

    private static func placement(_ frames: LoomKeyframes, absolute: Bool) -> [Channel] {
        var channels: [Channel] = []
        if absolute {
            if let x = frames.values["x"], let y = frames.values["y"], x.count == y.count {
                let points = zip(x, y).map { CGPoint(x: $0, y: $1) }
                channels.append(Channel(track: "position", keyPath: "position", samples: .points(points), additive: false))
            }
            if let width = frames.values["width"], let height = frames.values["height"], width.count == height.count {
                let sizes = zip(width, height).map { CGSize(width: max(0, $0), height: max(0, $1)) }
                channels.append(Channel(track: "bounds", keyPath: "bounds", samples: .sizes(sizes), additive: false))
            }
        }
        if let transforms = frames.lists["matrix"]?.compactMap({ LoomTransform3D(loom: $0) })
            ?? frames.values["scale"]?.map({ LoomTransform3D(affine: LoomTransform(a: $0, b: 0, c: 0, d: $0, tx: 0, ty: 0)) }) {
            channels.append(Channel(track: "transform", keyPath: "transform", samples: .transforms(transforms), additive: false))
        }
        return channels
    }

    private static func values(_ frames: LoomKeyframes, absolute: Bool) -> [Channel] {
        tracks.compactMap { track in
            guard !absolute || !geometry.contains(track), let numbers = frames.values[track] else { return nil }
            switch track {
            case "x":
                return Channel(track: track, keyPath: "position", samples: .points(numbers.map { CGPoint(x: $0, y: 0) }), additive: true)
            case "y":
                return Channel(track: track, keyPath: "position", samples: .points(numbers.map { CGPoint(x: 0, y: $0) }), additive: true)
            case "width", "height":
                return Channel(track: track, keyPath: "bounds.size." + track, samples: .numbers(numbers), additive: false)
            case "strokeEnd":
                return Channel(track: track, keyPath: track, samples: .numbers(numbers.map { min(1, max(0, $0)) }), additive: false)
            default:
                return Channel(track: track, keyPath: track, samples: .numbers(numbers), additive: false)
            }
        }
    }

    private static func paint(_ frames: LoomKeyframes, on surface: LoomHostedSurface, colored: Bool) -> [Channel] {
        var channels: [Channel] = []
        if colored, let progress = frames.params["color"] {
            channels.append(Channel(track: "color", keyPath: surface == .shape ? "fillColor" : "backgroundColor", samples: .colors(progress), additive: false))
        }
        guard case let .gradient(count) = surface else { return channels }
        if let x = frames.params["endX"], let y = frames.params["endY"], x.count == y.count {
            channels.append(Channel(track: "endPoint", keyPath: "endPoint", samples: .points(zip(x, y).map { CGPoint(x: $0, y: $1) }), additive: false))
        }
        if let lists = frames.lists["gradientStops"], let count, count > 0 {
            let stops = lists.map { ($0.asList ?? []).compactMap { $0.asDouble }.map { min(1, max(0, $0)) } }
            if stops.allSatisfy({ $0.count == count }) {
                channels.append(Channel(track: "gradientStops", keyPath: "locations", samples: .stops(stops), additive: false))
            }
        }
        return channels
    }

    package func samples(of track: String) -> Samples? {
        channels.first { $0.track == track }?.samples
    }

    package func times(for count: Int) -> [Double]? {
        frames.times.flatMap { $0.count == count ? $0 : nil }
    }

    package func name(of channel: Channel, key: String) -> String {
        !absolute && channels.count == 1 ? key : key + "." + channel.track
    }

    package var startsLater: Bool { frames.delay > 0 || frames.since != nil }

    package var fill: Fill {
        if keeps { return startsLater ? .both : .forwards }
        return startsLater ? .backwards : .removed
    }

    package var strokeMaskLifetime: Double? {
        if keeps, let last = frames.values["strokeEnd"]?.last, last < 1 { return nil }
        return frames.delay + frames.duration + 0.05
    }
}

package struct LoomHostedPictures: Equatable {
    package struct Playback: Equatable {
        package let duration: Double
        package let repeats: Bool
        package let since: Double?
        package let offset: Double?
    }

    package let shown: Int
    package let playback: Playback?

    package init?(_ spec: LoomRecord, count: Int) {
        guard count > 0 else { return nil }
        shown = min(count - 1, max(0, spec["frame"]?.asInt ?? 0))
        guard count > 1, let duration = spec["duration"]?.asDouble, duration.isFinite, duration > 0 else {
            playback = nil
            return
        }
        func moment(_ name: String) -> Double? { spec[name]?.asDouble.flatMap { $0.isFinite ? $0 : nil } }
        playback = Playback(duration: duration, repeats: spec["repeat"]?.isTruthy == true, since: moment("since"), offset: moment("offset"))
    }
}

package struct LoomHostedFade: Equatable {
    package let duration: Double
    package let timing: LoomTiming?

    package init?(_ spec: LoomRecord) {
        guard spec["transition"]?.asString == "fade", let duration = spec["duration"]?.asDouble, duration > 0 else { return nil }
        self.duration = min(duration, 60)
        timing = LoomTiming.parse(spec["curve"])
    }
}
