import Foundation
import LoomCore

protocol LoomSampledTrackLayer: LoomSampledLayer {
    associatedtype Sampled: LoomSampledLayer
    var sampledTrack: LoomSampledKeyframeTrack<Sampled>? { get set }
}

struct LoomSampledTrackList<Layer: LoomSampledLayer> {
    fileprivate var tracks: [ObjectIdentifier: LoomSampledKeyframeTrack<Layer>] = [:]
    fileprivate var timelines: [ObjectIdentifier: (LoomKeyframeTimeline, Double)] = [:]
    fileprivate var stop: (() -> Void)?
}

protocol LoomSampledTrackHost: AnyObject {
    associatedtype Layer: LoomSampledTrackLayer where Layer.Sampled == Layer
    var list: LoomSampledTrackList<Layer> { get set }
    var frameTarget: Double { get }
    func local(_ hostTime: Double) -> Double
    func frames(_ tick: @escaping () -> Void) -> (() -> Void)?
    func restoreStyle(on layer: Layer, opacity: Bool, transform: Bool)
    func restoreText(on layer: Layer)
}

extension LoomSampledTrackHost {
    typealias Track = LoomSampledKeyframeTrack<Layer>

    var count: Int { list.tracks.count }
    var running: Bool { list.stop != nil }

    func add(_ track: Track, to layer: Layer) {
        layer.sampledTrack = track
        list.tracks[ObjectIdentifier(layer)] = track
        show(track, on: layer, at: local(LoomHostClock.now), force: true)
        guard !track.finished, list.stop == nil else { return }
        list.stop = frames { [weak self] in self?.tick() }
    }

    func reapply(_ layer: Layer) {
        guard let track = layer.sampledTrack else { return }
        show(track, on: layer, at: local(LoomHostClock.now), force: true)
    }

    func cancel(_ layer: Layer) {
        guard let track = layer.sampledTrack else { return }
        finish(track, on: layer)
    }

    func retime(_ owner: Element) {
        let time = local(LoomHostClock.now)
        for track in list.tracks.values where track.clock === owner {
            guard let layer = track.layer, layer.sampledTrack === track else { continue }
            show(track, on: layer, at: time, force: true)
        }
    }

    func tick() {
        let target = frameTarget, time = local(target > 0 ? target : LoomHostClock.now)
        for (id, track) in list.tracks {
            guard let layer = track.layer, layer.sampledTrack === track else {
                list.tracks[id] = nil
                continue
            }
            show(track, on: layer, at: time, force: false)
        }
        stopIfIdle()
    }

    private func show(_ track: Track, on layer: Layer, at time: Double, force: Bool) {
        track.apply(at: time, timeline: track.clock == nil ? nil : timeline(of: track), force: force)
        if track.finished { finish(track, on: layer) }
    }

    private func timeline(of track: Track) -> (LoomKeyframeTimeline, Double)? {
        guard let clock = track.clock, let timeline = clock.style.keyframes?.timeline else { return nil }
        let id = ObjectIdentifier(clock)
        if let known = list.timelines[id], known.0 == timeline { return known }
        let placed = (timeline, local(timeline.since))
        list.timelines[id] = placed
        return placed
    }

    private func finish(_ track: Track, on layer: Layer) {
        layer.sampledTrack = nil
        list.tracks[ObjectIdentifier(layer)] = nil
        LoomLayerTransaction.begin(animated: false)
        if track.writesOpacity || track.writesTransform { restoreStyle(on: layer, opacity: track.writesOpacity, transform: track.writesTransform) }
        track.group?.remove()
        track.group = nil
        if track.writesText { restoreText(on: layer) }
        LoomLayerTransaction.commit()
        stopIfIdle()
    }

    private func stopIfIdle() {
        guard list.tracks.isEmpty else { return }
        list.timelines.removeAll()
        guard let stop = list.stop else { return }
        list.stop = nil
        stop()
    }
}
