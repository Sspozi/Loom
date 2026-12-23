import CLoomHost
import Foundation
import LoomCore

final class StoryRingState {
    private let link: ElementLink
    private(set) var look: Look
    private var paint: StoryRingPaint
    private(set) var overlay: StoryRingPaint?
    private var progressOverlay = StoryRingOverlay()
    private var opacity: Track<Double>

    static func of(_ e: Element) -> StoryRingState? {
        guard let state = e.renderObject as? StoryRingState, state.link === e.link else { return nil }
        return state
    }

    init(_ e: Element, _ look: Look, palette: Palette, at time: Double) {
        link = e.link
        self.look = look
        paint = StoryRingPaint(e.style.storyRing, palette: palette)
        opacity = Track(StoryRingFade(shows: paint.model.showsProgress, animated: false).overlayTarget)
    }

    func draw(_ e: Element, _ look: Look, _ c: Canvas, in bounds: CGRect, palette: Palette, at time: Double, reducesMotion: Bool) -> Bool {
        let previous = paint.model
        let wasShowing = previous.showsProgress
        if self.look !== look {
            self.look = look
            paint = StoryRingPaint(e.style.storyRing, palette: palette)
        }
        let shows = paint.model.showsProgress
        let fade = StoryRingFade(shows: shows, animated: !reducesMotion)
        let target = fade.overlayTarget
        if reducesMotion { opacity = Track(target) }
        let alpha = opacity.aim(target, StoryRingFade.curve, at: time)
        if shows {
            let (mask, _, _) = paint.model.progressMask(diameter: bounds.width)
            let restart = !wasShowing || overlay == nil || reducesMotion
            if restart { progressOverlay.reset() }
            let animated = !restart && paint.model.animatesUpload(from: previous, animated: true, reduceMotion: reducesMotion)
            progressOverlay.apply(mask, at: time, animated: animated, failed: false)
            overlay = paint
            if paint.model.upload != nil {
                overlay?.model.upload = Float(progressOverlay.end(at: time, default: mask.end))
            }
        } else if alpha == 0 {
            progressOverlay.reset()
            overlay = nil
        }
        if alpha < 1 {
            var base = paint, canvas = c
            base.model = paint.model.drawing
            canvas.alpha *= 1 - alpha
            base.draw(canvas, in: bounds, at: 0)
        }
        if alpha > 0, let overlay {
            var canvas = c
            canvas.alpha *= alpha
            overlay.draw(canvas, in: bounds, at: progressOverlay.elapsed(at: time))
        }
        return !reducesMotion && (shows || opacity.running)
    }
}

struct StoryRingPaint {
    private static let defaults = LoomStoryRingColors<Ink> { Ink(rgb: $0) }
    var model: LoomStoryRing<Ink>

    init(_ value: Value, palette: Palette) {
        let seen = palette.isDark ? Array(repeating: palette.ink(.token("secondary"), "secondary").opaque(0.5), count: 2) : nil
        model = LoomStoryRing(value, defaults: Self.defaults, seen: seen) { palette.ink($0) }
    }

    var progressColors: [Ink] { model.progressColors(Self.defaults) }

    func draw(_ c: Canvas, in bounds: CGRect, at time: Double) {
        let side = Double(bounds.width), height = Double(bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let width = Double(model.ringWidth)
        guard side > 0, height > 0 else { return }
        if model.showsProgress {
            let radius = (side - Double(model.lineWidth)) / 2
            guard radius > 0 else { return }
            let center = CGPoint(x: bounds.midX, y: bounds.minY + bounds.width / 2)
            var stroke = StoryStroke(center: center, radius: radius, width: Double(model.progressWidth))
            model.progressArcs(elapsed: time) { start, sweep in stroke.arc(c, from: start, sweep: sweep) }
            stroke.paint(c, colors: progressColors, height: side)
        } else if let arcs = model.arcs(diameter: bounds.width) {
            func segments(_ range: Range<Int>, _ colors: [Ink]) {
                guard !range.isEmpty else { return }
                var stroke = StoryStroke(center: center, radius: Double(arcs.radius), width: width)
                for index in range {
                    stroke.arc(c, from: Double(arcs.start(index)), sweep: Double(arcs.angle))
                }
                stroke.paint(c, colors: colors, height: height)
            }
            segments(arcs.seen, model.seen)
            segments(arcs.unseen, model.activeColors)
            if model.unseen > 0, model.spacing < 1 {
                segments(arcs.seen, model.activeColors.map { $0.opaque(1 - Double(model.spacing)) })
            }
        } else {
            let inset = model.ringWidth / 2
            let rect = bounds.insetBy(dx: inset, dy: inset)
            guard rect.width > 0, rect.height > 0 else { return }
            if model.rounded {
                c.outline(rect, Radii(Double(model.corner(width: bounds.width, height: bounds.height))))
            } else {
                var ellipse = c
                ellipse.t = Affine.scale(Double(rect.width) / 2, Double(rect.height) / 2)
                    .then(.translation(Double(center.x), Double(center.y))).then(c.t)
                loom_path_begin()
                ellipse.addArc(.zero, 1, 0, 2 * .pi)
                loom_path_close()
            }
            let colors = model.live || model.active ? model.activeColors : model.seen
            c.storyStroke(colors, width: width, from: 0, to: 1)
        }
    }
}

private struct StoryStroke {
    let center: CGPoint
    let radius, width: Double
    var top = Double.infinity
    var bottom = -Double.infinity

    mutating func arc(_ c: Canvas, from start: Double, sweep: Double) {
        guard sweep > 0 else { return }
        if top.isInfinite { loom_path_begin() }
        let end = start + sweep
        c.addArc(center, radius, start, end)
        let first = sin(start), last = sin(end)
        let turn = 2 * Double.pi
        let crossesTop = ceil((start + .pi / 2) / turn) * turn - .pi / 2 <= end
        let crossesBottom = ceil((start - .pi / 2) / turn) * turn + .pi / 2 <= end
        top = min(top, crossesTop ? -1 : min(first, last))
        bottom = max(bottom, crossesBottom ? 1 : max(first, last))
    }

    func paint(_ c: Canvas, colors: [Ink], height: Double) {
        guard top.isFinite else { return }
        let low = (height - width) / 2 + top * radius
        let span = max(0.001, (bottom - top) * radius + width)
        c.storyStroke(colors, width: width, from: -low / span, to: (height - low) / span)
    }
}

private extension Canvas {
    func storyStroke(_ colors: [Ink], width: Double, from: Double, to: Double) {
        guard let first = colors.first, width > 0 else { return }
        if colors.count > 1, !colors.dropFirst().allSatisfy({ $0 == first }) {
            loom_gradient(Float(atan2(t.d, t.c) * 180 / .pi + 90))
            for (index, color) in colors.enumerated() {
                let fraction = Double(index) / Double(colors.count - 1)
                loom_gradient_stop(Float(from + fraction * (to - from)), color.faded(alpha).packed)
            }
        }
        loom_path_stroke(first.faded(alpha).packed, Float(width * t.magnitude), 1, 1)
    }
}
