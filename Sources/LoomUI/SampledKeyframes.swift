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
        var parts = LoomSampledParts<LoomLayer>(k, mirrored: e.mirroredInParent)
        let texts = k.lists["text"], text = l as? TextLayer
        if let texts, let text, (text.box?.string.length ?? 0) == 0, text.glyphs == nil, text.textTrack == nil, !TextLayer.reducesMotion(),
           text.bounds.width > 0, text.bounds.height > 0, let drawn = textFrames(e, text, texts) {
            parts.takeText(drawn)
            text.beginSampledText()
        }
        guard !parts.isEmpty else { return nil }
        var group: LoomSampledTrack.Group?
        if let texts, let text, let copies = parts.copies(draw: { textFrames(e, text, texts, color: ColorRef($0).map { theme.color($0, default: "secondary") } ?? theme.color(nil, default: "secondary")) }) {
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
            let others = copies.offsets.map { _ in makeLayer() }
            LoomLayerTransaction.still {
                text.addSublayer(head)
                others.forEach { text.addSublayer($0) }
                text.opacity = 1
            }
            group = LoomSampledTrack.Group(head: head, copies: others, frames: copies.frames, offsets: copies.offsets, fades: copies.fades)
        }
        let track = parts.track(on: l, of: e, longest: limits.duration, most: limits.repeats) { since in since.map { l.convertTime($0, from: nil) } ?? view.animationLocalTime }
        track.group = group
        sampled.add(track, to: l)
        return parts.rest
    }
}
