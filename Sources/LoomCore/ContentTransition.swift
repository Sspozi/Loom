import Foundation
import LoomCoreAnimation

public struct LoomContentPose: Hashable {
    public static let rest = LoomContentPose()

    public var offset: Double
    public var scale: Double
    public var opacity: Double

    public init(offset: Double = 0, scale: Double = 1, opacity: Double = 1) {
        self.offset = offset
        self.scale = scale
        self.opacity = opacity
    }

    public func mixed(_ other: LoomContentPose, _ progress: Double) -> LoomContentPose {
        LoomContentPose(offset: offset + (other.offset - offset) * progress,
                        scale: scale + (other.scale - scale) * progress,
                        opacity: opacity + (other.opacity - opacity) * progress)
    }
}

public struct LoomContentTransition: Hashable {
    public enum Picture { case none, plain, hosted }

    public let timing: LoomAnimationTiming
    public let entersFrom: Double

    private init(_ curve: String, _ duration: Double, entersFrom: Double = 0) {
        timing = LoomAnimationTiming(kind: .timing(curve), duration: duration, delay: 0)
        self.entersFrom = entersFrom
    }

    public static func text(_ name: String, from old: String, to new: String, reducesMotion: Bool) -> LoomContentTransition? {
        guard !name.isEmpty, old != new else { return nil }
        switch name {
        case "pushNumeric":
            guard !reducesMotion, let from = number(old), let to = number(new), from != to else { return nil }
            return LoomContentTransition("easeOut", 0.2, entersFrom: to > from ? -1 : 1)
        case "stream" where reducesMotion: return nil
        case "push" where !reducesMotion, "pushDown" where !reducesMotion: return LoomContentTransition("easeOut", 0.22, entersFrom: -1)
        case "pushUp" where !reducesMotion: return LoomContentTransition("easeOut", 0.22, entersFrom: 1)
        default: return LoomContentTransition("easeOut", 0.22)
        }
    }

    public static func image(_ seconds: Double, from old: Picture, to new: Picture, hosted: Bool) -> LoomContentTransition? {
        guard seconds > 0 else { return nil }
        switch (old, new) {
        case (.none, .plain): return LoomContentTransition("easeOut", seconds)
        case (.plain, .plain), (.plain, .none): return LoomContentTransition("linear", seconds)
        case (.hosted, .hosted) where hosted: return LoomContentTransition("linear", seconds)
        default: return nil
        }
    }

    public static func origin(leaving old: CGRect, for new: CGRect) -> CGPoint {
        let near = abs(old.minX - new.minX) <= max(old.width, new.width) && abs(old.minY - new.minY) <= max(old.height, new.height)
        return near ? old.origin : new.origin
    }

    private static func number(_ string: String) -> Double? {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        var value = 0.0, found = false
        for scalar in text.unicodeScalars where scalar.properties.numericType == .decimal {
            value = value * 10 + (scalar.properties.numericValue ?? 0)
            found = true
        }
        guard found else { return nil }
        let sign = text.unicodeScalars.first { $0.properties.generalCategory != .format }
        return sign == "-" || sign == "\u{2212}" ? -value : value
    }
}

public struct LoomContentSwap<Content> {
    private struct Track {
        var from: LoomContentPose
        var to: LoomContentPose
    }

    public static var maxLeaving: Int { 8 }

    private var leaving: [(content: Content, track: Track)] = []
    private var entering = Track(from: .rest, to: .rest)
    private var timing = LoomAnimationTiming(kind: .timing("linear"), duration: 0, delay: 0)
    private var start = 0.0

    public init() {}

    public func isRunning(at time: Double) -> Bool { time < start + timing.duration }

    public func entering(at time: Double) -> LoomContentPose { pose(entering, time) }

    public func leaving(at time: Double) -> [(content: Content, pose: LoomContentPose)] {
        leaving.compactMap { item in
            let pose = pose(item.track, time)
            return pose.opacity > 0 ? (item.content, pose) : nil
        }
    }

    public mutating func replace(_ old: Content?, with transition: LoomContentTransition, at time: Double) {
        var shown = leaving(at: time)
        if let old { shown.append((old, entering(at: time))) }
        while shown.count > Self.maxLeaving, let faintest = shown.indices.min(by: { shown[$0].pose.opacity < shown[$1].pose.opacity }) {
            shown.remove(at: faintest)
        }
        leaving = shown.map { item in
            (item.content, Track(from: item.pose, to: LoomContentPose(offset: item.pose.offset - transition.entersFrom, opacity: 0)))
        }
        entering = Track(from: LoomContentPose(offset: transition.entersFrom, opacity: 0), to: .rest)
        timing = transition.timing
        start = time
    }

    private func pose(_ track: Track, _ time: Double) -> LoomContentPose {
        guard isRunning(at: time) else { return track.to }
        return track.from.mixed(track.to, timing.progress(at: time - start))
    }
}

public extension Document {
    var contentTransitionNodes: [Bool] {
        let keys: Set<PropKey> = [.contentTransition, .counter, .crossfade]
        let found = nodes.map { node in (node.kind == .text || node.kind == .image) && node.props.contains { keys.contains($0.key) } }
        return found.contains(true) ? found : []
    }
}
