import CLoomHost
import Foundation
import LoomCore

extension Canvas {
    var place: Affine { frame.map { t.then($0) } ?? t }

    var unturned: Canvas {
        var canvas = self
        (canvas.t, canvas.frame) = (place, nil)
        (canvas.alpha, canvas.fade) = (alpha * fade, 1)
        return canvas
    }

    func pictured(_ visible: Area, fading: Bool, _ body: (Canvas, Area) -> Bool) -> Bool {
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.clips) = (1, fade * alpha, [])
        guard !t.isStraight else {
            guard fading, loom_turn_begin() else { return false }
            return placed(Affine(), body(canvas, visible))
        }
        guard let back = t.inverse else { return false }
        let size = max(1 / 4096, (t.magnitude * 4096).rounded() / 4096)
        guard let shown = back.then(.scale(size, size)).finite, let turn = Affine.scale(1 / size, 1 / size).then(t).finite else { return false }
        guard loom_turn_begin() else { return false }
        (canvas.t, canvas.frame) = (.scale(size, size), frame.map { turn.then($0) } ?? turn)
        return placed(turn, body(canvas, shown.area(visible.rect)))
    }

    func mixed(_ e: Element, _ blend: Blend, _ body: (Canvas) -> Bool) -> Bool {
        guard t.isStraight, frame == nil, loom_turn_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.clips, canvas.mixing) = (1, fade * alpha, [], e)
        let holds = body(canvas)
        for clip in clips { send(clip, loom_turn_clip) }
        return loom_mix_end(blend.mode, blend.linear, holds ? Float(alpha) : 0)
    }

    func gathered(_ rect: CGRect, _ body: (Canvas) -> Void) -> Bool {
        let area = pixels(t.area(rect))
        guard clips.contains(where: { $0.reaches(area) }), loom_turn_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.clips) = (1, fade * alpha, [])
        body(canvas)
        return placed(Affine(), true)
    }

    func send(_ clip: RoundedClip, _ take: (Float, Float, Float, Float, Float, Float, Float, Float) -> Void) {
        let area = points(clip.rect), radii = clip.radii.map { $0 / scale }
        take(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(radii.tl), Float(radii.tr), Float(radii.br), Float(radii.bl))
    }

    private func placed(_ turn: Affine, _ holds: Bool) -> Bool {
        for clip in clips { send(clip, loom_turn_clip) }
        return loom_turn_end(Float(turn.a), Float(turn.b), Float(turn.c), Float(turn.d), Float(turn.tx), Float(turn.ty), holds ? Float(alpha) : 0)
    }
}

extension Affine {
    fileprivate var finite: Affine? { [a, b, c, d, tx, ty].allSatisfy { Float($0).isFinite } ? self : nil }
}
