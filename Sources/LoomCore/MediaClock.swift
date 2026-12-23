import Foundation

public struct LoomMediaTimeline: Equatable {
    public let starts: [Double]
    public let duration: Double

    public init(starts: [Double], duration: Double) {
        self.starts = starts
        self.duration = duration
    }

    public var isAnimated: Bool { starts.count > 1 && duration > 0 && duration.isFinite }

    public func end(of frame: Int) -> Double { frame + 1 < starts.count ? starts[frame + 1] : duration }

    public func frame(at time: Double) -> Int {
        var low = 0, high = starts.count
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= time { low = middle } else { high = middle }
        }
        return low
    }

    public func time(showing frame: Int) -> Double {
        guard starts.indices.contains(frame) else { return 0 }
        let end = end(of: frame)
        return max(0, end - min(0.0001, (end - starts[frame]) / 2))
    }
}

public extension LoomMediaSource {
    var controlsPlayback: Bool {
        isData || loop || once || still || !playing || !autoplay || from != nil || to != nil || replay != nil || !frameTriggers.isEmpty
    }

    var repeats: Bool { loop || !(isData || once || !autoplay || from != nil || to != nil || replay != nil) }

    var waits: Bool { still || (!autoplay && replay == nil) }
}

public struct LoomMediaClock {
    public struct Shown: Equatable {
        public let frame: Int
        public let moves: Bool
        public let events: [Value]
    }

    private struct Run: Equatable {
        let identity: String
        let range: ClosedRange<Int>
        let replay: String?
        let repeats: Bool
    }

    private var run: Run?
    private var start = 0.0
    private var held: Double?
    private var step = -1
    private var loaded: String?

    public init() {}

    public mutating func show(_ source: LoomMediaSource, _ timeline: LoomMediaTimeline, at now: Double, inActiveWindow: Bool = true) -> Shown {
        guard let range = source.frameRange(count: timeline.starts.count) else { return Shown(frame: 0, moves: false, events: []) }
        var events: [Value] = []
        if loaded != source.identity {
            loaded = source.identity
            events.append(LoomMediaPlaybackEvent.loaded(frames: timeline.starts.count))
        }
        let from = timeline.starts[range.lowerBound], length = timeline.end(of: range.upperBound) - from
        guard timeline.isAnimated, length > 0, !source.waits else {
            run = nil
            return Shown(frame: range.lowerBound, moves: false, events: events)
        }
        let next = Run(identity: source.identity, range: range, replay: source.replay, repeats: source.repeats)
        if run != next {
            run = next
            (start, held, step) = (now, nil, -1)
        }
        let plays = source.playing && inActiveWindow
        if plays {
            if let held { start = now - held }
            held = nil
        } else if held == nil {
            held = max(0, now - start)
        }
        let elapsed = held ?? max(0, now - start), pass = next.repeats ? (elapsed / length).rounded(.down) : 0
        let ended = !next.repeats && elapsed >= length
        let frame = ended ? range.upperBound : min(range.upperBound, max(range.lowerBound, timeline.frame(at: from + elapsed - pass * length)))
        let reached = Int(min(pass, 1e9)) * range.count + frame - range.lowerBound
        passed(source, timeline, range, to: ended ? range.count : reached, &events)
        return Shown(frame: frame, moves: plays && !ended, events: events)
    }

    private mutating func passed(_ source: LoomMediaSource, _ timeline: LoomMediaTimeline, _ range: ClosedRange<Int>, to reached: Int, _ events: inout [Value]) {
        guard reached > step else { return }
        let triggers = source.frameTriggers(count: timeline.starts.count).filter(range.contains)
        for next in max(step + 1, reached - range.count + 1)...reached {
            let frame = range.lowerBound + next % range.count
            if next > 0, frame == range.lowerBound {
                events.append(source.repeats ? LoomMediaPlaybackEvent.looped(frame: range.upperBound) : LoomMediaPlaybackEvent.ended(frame: range.upperBound))
                if !source.repeats { break }
            }
            if triggers.contains(frame) { events.append(LoomMediaPlaybackEvent.reached(frame: frame)) }
        }
        step = reached
    }
}
