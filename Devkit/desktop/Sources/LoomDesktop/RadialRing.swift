import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

final class RadialRing {
    private struct Shape: Equatable {
        let diameter: CGFloat
        let lineWidth: CGFloat
        let twist: Bool
        let clockwise: Bool
        let hasCancelIcon: Bool
    }

    private(set) var model = RadialProgressModel()
    private var requests = RadialRequests<Shape>()
    private var spin: RadialSpin?

    static func of(_ e: Element) -> RadialRing {
        let ring = e.renderObject as? RadialRing ?? RadialRing()
        e.renderObject = ring
        return ring
    }

    func update(_ e: Element, scale: CGFloat, at time: Double, reducesMotion: Bool) {
        let s = e.style
        let shape = Shape(diameter: e.frame.width, lineWidth: s.lineWidth ?? 2, twist: s.twist, clockwise: s.clockwise, hasCancelIcon: !s.cancelIcon.isEmpty)
        let state = RadialState(s.text, icon: s.image, progress: s.progress ?? s.value, force: s.force)
        let change = requests.apply(state, named: [s.text, s.image], updateID: s.progressUpdateID, paint: shape, animated: s.animated)
        model.finishRingFadeOnUpdate = s.finishRingFadeOnUpdate
        model.scale = max(1, scale)
        guard change != .none else { return }
        model.diameter = shape.diameter
        model.lineWidth = shape.lineWidth
        model.twist = shape.twist
        model.clockwise = shape.clockwise
        model.hasCancelIcon = shape.hasCancelIcon
        if case let .show(animated) = change {
            model.set(state, animated: animated, at: time, reduceMotion: animated && reducesMotion)
        } else {
            model.advance(to: time)
        }
        spin = RadialSpin(model.frames(from: time))
    }

    var flowPath: RadialProgressFlowPath {
        RadialProgressFlowCache.path(diameter: model.diameter, center: model.ringCenter, radius: model.ringRadius)
    }

    func moves(at time: Double) -> Bool { time < model.horizon || spin.map { time < $0.begin + $0.duration } == true }

    func angle(at time: Double) -> Double { spin?.angle(at: time) ?? 0 }
}

extension Painter {
    func radial(_ e: Element, _ c: Canvas, _ bounds: CGRect) {
        let s = e.style, d = bounds.width, half = Double(d) / 2, ring = RadialRing.of(e)
        ring.update(e, scale: scale, at: time, reducesMotion: reducesMotion)
        let frame = ring.model.frame(at: time), body = frame.body, arc = frame.ring
        let ink = palette.ink(s.foreground ?? s.tint, "white"), lineWidth = s.lineWidth ?? 2
        let inner = RadialProgressGlyphGeometry.ringInnerRadius(diameter: d, lineWidth: lineWidth, twist: s.twist)
        c.fill(CGRect(x: 0, y: 0, width: d, height: d), Radii(half), palette.ink(s.background))

        func placed(_ alpha: CGFloat, _ scale: CGFloat) -> Canvas {
            var placed = c
            placed.alpha *= Double(alpha)
            if scale != 1 { placed.t = Affine.translation(-half, -half).then(.scale(Double(scale), Double(scale))).then(.translation(half, half)).then(c.t) }
            return placed
        }
        func stroke(_ points: [LoomPoint], _ width: CGFloat, _ c: Canvas) {
            guard let first = points.first else { return }
            loom_path_begin()
            c.move(Double(first.x), Double(first.y))
            for p in points.dropFirst() { c.line(Double(p.x), Double(p.y)) }
            loom_path_stroke(ink.faded(c.alpha).packed, Float(Double(width) * c.t.magnitude), 1, 1)
        }
        func icon(_ name: String, _ c: Canvas) {
            guard let size = images.size(name) else { return }
            image(e, face(e, name), c, RadialProgressGlyphGeometry.iconFrame(diameter: d, size: size, offset: s.iconOffset), Radii())
        }
        func play(_ origin: LoomPoint, _ scale: CGFloat, _ c: Canvas) {
            let size = RadialProgressPlayShape.size, x = Double(size.width) / 2, y = Double(size.height) / 2, start = RadialProgressPlayShape.start
            var inner = c
            inner.t = Affine.translation(-x, -y).then(.scale(Double(scale), Double(scale))).then(.translation(Double(origin.x) + x, Double(origin.y) + y)).then(c.t)
            loom_path_begin()
            inner.move(Double(start.x), Double(start.y))
            for step in RadialProgressPlayShape.steps {
                switch step {
                case let .line(to: p): inner.line(Double(p.x), Double(p.y))
                case let .curve(to: p, control1: a, control2: b): inner.cubic(Double(a.x), Double(a.y), Double(b.x), Double(b.y), Double(p.x), Double(p.y))
                }
            }
            loom_path_close()
            loom_path_fill(ink.faded(c.alpha).packed, false)
        }
        func show(_ content: RadialFrame.Content, _ alpha: CGFloat, _ scale: CGFloat) {
            guard alpha > 0.001 else { return }
            let c = placed(alpha, scale)
            switch content {
            case let .morph(value, stem):
                let g = RadialProgressGlyphGeometry.morph(diameter: d, ringInnerRadius: inner, value: value)
                if stem, g.stem.length > 0.01 { stroke([g.stem.from, g.stem.to], g.lineWidth, c) }
                for line in [g.first, g.second] { stroke([line.from, line.to], g.lineWidth, c) }
            case let .glyph(glyph):
                switch RadialGlyphDrawing(glyph, diameter: d, ringInnerRadius: inner, hasCancelIcon: !s.cancelIcon.isEmpty) {
                case .none: break
                case let .strokes(lines, width): for line in lines { stroke(line, width, c) }
                case let .play(origin, scale): play(origin, scale, c)
                case let .icon(name): icon(name, c)
                case .cancelIcon: icon(s.cancelIcon, c)
                }
            }
        }

        if let old = body.old { show(old, body.oldAlpha, body.oldScale) }
        show(body.content, body.old == nil ? 1 : body.alpha, body.old == nil ? 1 : body.scale)
        if let flow = body.flow {
            let path = ring.flowPath, back = path.travel(flow)
            stroke(path.segment(from: back, to: back + path.stemLength), path.arrowLineWidth + (lineWidth - path.arrowLineWidth) * flow, c)
        }
        if arc.alpha > 0, arc.progress > 0 {
            let radius = Double(ring.model.ringRadius), center = ring.model.ringCenter, turn = ring.angle(at: time) - .pi / 2, end = Double(arc.progress) * 2 * .pi
            c.arc(CGPoint(x: center.x, y: center.y), radius, turn + (s.clockwise ? 0 : end), turn + (s.clockwise ? end : 2 * .pi), width: Double(lineWidth), ink.faded(Double(arc.alpha)))
        }
        if ring.moves(at: time) { again(1.0 / 60) }
    }
}
