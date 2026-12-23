import Foundation
import LoomCore

typealias LoomSampledTrack = LoomSampledKeyframeTrack<LoomLayer>

extension LoomLayer: LoomSampledTrackLayer {
    typealias Sampled = LoomLayer
}

final class LoomSampledKeyframes: LoomSampledTrackHost {
    typealias Layer = LoomLayer

    static var enabled = true
    var list = LoomSampledTrackList<LoomLayer>()
    private weak var renderer: Renderer?
    private var view: LoomView? { renderer?.hostView as? LoomView }

    init(renderer: Renderer) {
        self.renderer = renderer
    }

    var frameTarget: Double { view?.frameClock?.frameTarget ?? 0 }

    func local(_ hostTime: Double) -> Double {
        guard let layer = view?.layer else { return hostTime }
        return layer.speed == 0 ? layer.timeOffset : layer.convertTime(hostTime, from: nil)
    }

    func frames(_ tick: @escaping () -> Void) -> (() -> Void)? {
        view?.loomFrames(maxFps: 0) { _ in tick() }
    }

    func restoreStyle(on layer: LoomLayer, opacity: Bool, transform: Bool) {
        guard let e = layer.owner else { return }
        if opacity {
            let opacity = Float(e.style.opacity)
            if layer.modelOpacity != opacity { layer.opacity = opacity }
        }
        if transform { renderer?.applyTransform(e, layer, e.style) }
    }

    func restoreText(on layer: LoomLayer) {
        (layer as? TextLayer)?.endSampledText()
    }
}

extension Renderer {
    func sampleKeyframes(_ e: Element, _ l: LoomLayer, _ k: LoomKeyframes) -> LoomKeyframes? {
        guard LoomSampledKeyframes.enabled, k.canBeSampled(scrubbed: e.style.scrub != nil),
              let view = hostView as? LoomView, view.trust != .untrusted else { return nil }
        let split = LoomSampledTrack.splitChannels(k, mirrored: e.mirroredInParent)
        let channels = split.channels
        var rest = split.rest
        var frameKeys: [Double] = []
        var frames: [Any] = []
        if let texts = k.lists["text"], let text = l as? TextLayer, (text.box?.string.length ?? 0) == 0, text.glyphs == nil, text.textTrack == nil, !TextLayer.reducesMotion(),
           text.bounds.width > 0, text.bounds.height > 0, let drawn = textFrames(e, text, texts) {
            frames = drawn
            frameKeys = k.stepKeys(drawn.count)
            rest.lists["text"] = nil
            text.beginSampledText()
        }
        guard !channels.isEmpty || !frames.isEmpty else { return nil }
        var group: LoomSampledTrack.Group?
        if let copies = k.copies, !frames.isEmpty, let text = l as? TextLayer, let y = channels.first(where: { $0.name == "y" })?.track, y.values.count == copies.spacing.count,
           let texts = k.lists["text"], let copyFrames = textFrames(e, text, texts, color: ColorRef(copies.color).map { theme.color($0, default: "secondary") } ?? theme.color(nil, default: "secondary")),
           let copyChannels = LoomSampledTrack.copyChannels(copies, alongside: y) {
            let makeLayer = {
                let c = LoomPlaneLayer.make()
                c.anchorPoint = .zero
                c.frame = text.bounds
                c.contentsGravity = .center
                c.contentsScale = text.contentsScale
                c.opacity = 0
                return c
            }
            let head = makeLayer()
            let others = copyChannels.offsets.map { _ in makeLayer() }
            LoomLayerTransaction.still {
                text.addSublayer(head)
                others.forEach { text.addSublayer($0) }
                text.opacity = 1
            }
            group = LoomSampledTrack.Group(head: head, copies: others, frames: copyFrames, offsets: copyChannels.offsets, fades: copyChannels.fades)
        }
        let timed = k.limited(duration: limits.duration, repeats: limits.repeats)
        let anchor = k.since.map { l.convertTime($0, from: nil) } ?? view.animationLocalTime
        let track = LoomSampledTrack(layer: l, start: anchor + timed.delay, keyframes: timed, channels: channels, frameKeys: frameKeys, frames: frames)
        track.group = group
        if timed.followsTimeline { track.clock = e.timelineAncestor }
        sampled.add(track, to: l)
        return rest
    }
}
