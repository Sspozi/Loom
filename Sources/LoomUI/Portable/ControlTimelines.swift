import LoomCore

public protocol LoomKeyframedControl: AnyObject {
    func apply(_ values: [String: Double])
    func handle(event name: String, arguments: [Value])
}

public extension LoomKeyframedControl {
    func handle(event name: String, arguments: [Value]) {}
}

extension LoomKeyframes {
    var drivesControl: Bool { !params.isEmpty || !events.isEmpty }

    func controlParameters(after elapsed: Double) -> [String: Double]? {
        var timeline = LoomControlKeyframeTimeline(self, start: 0)
        return timeline.step(at: elapsed, reduced: false).values
    }
}

final class LoomControlTimeline {
    fileprivate var core: LoomControlKeyframeTimeline
    fileprivate weak var control: LoomKeyframedControl?

    fileprivate init(_ keyframes: LoomKeyframes, start: Double, control: LoomKeyframedControl) {
        core = LoomControlKeyframeTimeline(keyframes, start: start)
        self.control = control
    }
}

protocol LoomControlTimelineHost: LoomFrameDriver {
    var controlTimelines: [ObjectIdentifier: LoomControlTimeline] { get set }
    var controlTimelineStop: (() -> Void)? { get set }
    var animationLocalTime: Double { get }
    var reducesControlMotion: Bool { get }
    func animationLocalTime(at hostTime: Double) -> Double
}

extension LoomControlTimelineHost {
    private var hasRunningTimelines: Bool { controlTimelines.values.contains { !$0.core.finished } }

    func syncControlTimeline(_ control: LoomKeyframedControl, _ e: Element, id: ObjectIdentifier) {
        let keyframes = e.style.keyframes.flatMap { $0.drivesControl ? $0 : nil }
        if let current = controlTimelines[id], current.core.keyframes == keyframes {
            guard current.control !== control else { return }
            current.control = control
            current.core.redeliver()
            tickControlTimelines(force: true)
            return
        }
        guard let keyframes else {
            if controlTimelines.removeValue(forKey: id) != nil { stopControlTimelinesIfIdle() }
            return
        }
        let anchor = keyframes.since.map { animationLocalTime(at: $0) } ?? animationLocalTime
        controlTimelines[id] = LoomControlTimeline(keyframes, start: anchor + keyframes.delay, control: control)
        tickControlTimelines()
        if controlTimelineStop == nil, hasRunningTimelines {
            controlTimelineStop = loomFrames(maxFps: 0) { [weak self] _ in self?.tickControlTimelines() }
        }
    }

    func tickControlTimelines(force: Bool = false) {
        let now = animationLocalTime
        let reduced = reducesControlMotion
        for (id, timeline) in controlTimelines where !timeline.core.finished || force {
            guard let control = timeline.control else {
                controlTimelines[id] = nil
                continue
            }
            let step = timeline.core.step(at: now, reduced: reduced)
            if let values = step.values { control.apply(values) }
            for event in step.events { control.handle(event: event.name, arguments: event.arguments) }
        }
        stopControlTimelinesIfIdle()
    }

    private func stopControlTimelinesIfIdle() {
        guard controlTimelineStop != nil, !hasRunningTimelines else { return }
        controlTimelineStop?()
        controlTimelineStop = nil
    }
}
