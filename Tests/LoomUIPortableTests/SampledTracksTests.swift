@testable import LoomCore
@testable import LoomUI
import XCTest

private final class RunningLayer: LoomSampledTrackLayer {
    typealias Sampled = RunningLayer

    var frame = CGRect.zero
    var bounds = CGRect.zero
    var isHidden = false
    var opacity: Float = 1
    var contents: Any?
    var sampledTrack: LoomSampledKeyframeTrack<RunningLayer>?
    var writes = 0
    var removed: (() -> Void)?

    func removeFromSuperlayer() { removed?() }
    func setTranslation(_ value: Double, vertical: Bool) { writes += 1 }
}

private final class RunningHost: LoomSampledTrackHost {
    var list = LoomSampledTrackList<RunningLayer>()
    var frameTarget = 0.0
    var now = 100.0
    var placed: [Double] = []
    var tickFrame: (() -> Void)?
    var requests = 0
    var log: [String] = []

    func local(_ hostTime: Double) -> Double {
        guard hostTime < 1 else { return now }
        placed.append(hostTime)
        return hostTime + 100
    }

    func frames(_ tick: @escaping () -> Void) -> (() -> Void)? {
        requests += 1
        tickFrame = tick
        return { self.tickFrame = nil }
    }

    func restoreStyle(on layer: RunningLayer, opacity: Bool, transform: Bool) { log.append("style \(opacity) \(transform)") }
    func restoreText(on layer: RunningLayer) { log.append("text") }
}

final class SampledTracksTests: XCTestCase {
    private typealias Track = LoomSampledKeyframeTrack<RunningLayer>

    private func keyframes(_ change: (inout LoomKeyframes) -> Void = { _ in }) -> LoomKeyframes {
        var k = LoomKeyframes(values: [:], duration: 1, repeatCount: 1, autoreverse: false, delay: 0, timing: .named("linear"))
        change(&k)
        return k
    }

    private func track(_ layer: RunningLayer, start: Double = 100, _ names: [String] = ["y"], frames: [Any] = []) -> Track {
        let k = keyframes()
        return Track(layer: layer, start: start, keyframes: k, channels: names.map { .init(name: $0, track: LoomKeyframeTrack([0, 1], in: k)) }, frameKeys: k.stepKeys(frames.count), frames: frames)
    }

    func testAllTracksShareOneRequestForFramesUntilTheLastOneEnds() {
        let host = RunningHost(), first = RunningLayer(), second = RunningLayer()
        host.add(track(first), to: first)
        host.add(track(second, start: 100.5), to: second)
        XCTAssertEqual([host.count, host.requests], [2, 1])
        host.now = 101
        host.tickFrame?()
        XCTAssertNil(first.sampledTrack)
        XCTAssertEqual(host.count, 1)
        XCTAssertTrue(host.running)
        host.now = 101.5
        host.tickFrame?()
        XCTAssertNil(second.sampledTrack)
        XCTAssertFalse(host.running)
        XCTAssertNil(host.tickFrame)
        host.add(track(first, start: 101), to: first)
        XCTAssertEqual(host.requests, 2)
    }

    func testATrackThatIsOverAlreadyNeedsNoFrames() {
        let host = RunningHost(), layer = RunningLayer()
        host.add(track(layer, start: 90), to: layer)
        XCTAssertNil(layer.sampledTrack)
        XCTAssertEqual([host.count, host.requests], [0, 0])
        XCTAssertEqual(host.log, ["style false true"])
    }

    func testAFrameShowsTheTimeItIsDrawnFor() {
        let host = RunningHost(), layer = RunningLayer()
        host.add(track(layer, ["opacity"]), to: layer)
        host.now = 100.75
        host.frameTarget = 0.25
        host.tickFrame?()
        XCTAssertEqual(layer.opacity, 0.25)
        host.frameTarget = 0
        host.tickFrame?()
        XCTAssertEqual(layer.opacity, 0.75)
    }

    func testAFrameWritesOnlyWhatChangedAndAReapplyWritesAll() {
        let host = RunningHost(), layer = RunningLayer()
        host.reapply(layer)
        host.add(track(layer), to: layer)
        host.tickFrame?()
        XCTAssertEqual(layer.writes, 1)
        host.reapply(layer)
        XCTAssertEqual(layer.writes, 2)
        host.now = 102
        host.reapply(layer)
        XCTAssertNil(layer.sampledTrack)
        XCTAssertFalse(host.running)
    }

    func testALayerThatIsGoneOrHasAnotherTrackIsForgotten() {
        let host = RunningHost(), kept = RunningLayer()
        var gone: RunningLayer? = RunningLayer()
        host.add(track(kept), to: kept)
        host.add(track(gone!), to: gone!)
        gone = nil
        host.tickFrame?()
        XCTAssertEqual(host.count, 1)
        kept.sampledTrack = track(kept)
        host.tickFrame?()
        XCTAssertEqual(host.count, 0)
        XCTAssertFalse(host.running)
        XCTAssertEqual(host.log, [])
    }

    func testCancelGivesTheLayerItsOwnLookBackOnce() {
        let host = RunningHost(), layer = RunningLayer(), copy = RunningLayer()
        let running = track(layer, ["opacity"], frames: ["a", "b"])
        copy.removed = { host.log.append("copy") }
        running.group = .init(head: RunningLayer(), copies: [copy], frames: ["a", "b"], offsets: [.init(name: "copy", track: LoomKeyframeTrack([0, 1], in: keyframes()))],
                              fades: [.init(name: "copy", track: LoomKeyframeTrack([0, 1], in: keyframes()))])
        host.add(running, to: layer)
        host.cancel(layer)
        XCTAssertEqual(host.log, ["style true false", "copy", "text"])
        XCTAssertNil(running.group)
        XCTAssertFalse(host.running)
        host.cancel(layer)
        XCTAssertEqual(host.log.count, 3)
    }

    func testANewTimelineMovesOnlyTheTracksThatFollowIt() {
        let host = RunningHost(), own = RunningLayer(), other = RunningLayer(), clock = Element(node: 0, kind: .zstack, scope: .empty)
        func run(since: Double) { clock.storedStyle.keyframes = keyframes { $0.timeline = LoomKeyframeTimeline(since: since, from: 0, to: 1, duration: 1, curve: .named("linear")) } }
        run(since: 0)
        let followed = track(own, ["opacity"])
        followed.clock = clock
        host.add(followed, to: own)
        host.add(track(other), to: other)
        host.now = 100.5
        host.tickFrame?()
        XCTAssertEqual(own.opacity, 0.5)
        XCTAssertEqual(host.placed, [0], "the start of a timeline is placed once")
        let writes = other.writes
        run(since: 0.25)
        host.retime(clock)
        XCTAssertEqual(own.opacity, 0.25)
        XCTAssertEqual(host.placed, [0, 0.25])
        XCTAssertEqual(other.writes, writes)
    }
}
