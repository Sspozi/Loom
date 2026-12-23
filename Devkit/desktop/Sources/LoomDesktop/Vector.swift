import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

extension Affine {
    init(_ t: CGAffineTransform) {
        self.init(a: Double(t.a), b: Double(t.b), c: Double(t.c), d: Double(t.d), tx: Double(t.tx), ty: Double(t.ty))
    }
}

extension VectorContent {
    func affine(_ index: Int32) -> Affine { Affine(transform(index)) }

    func clipsAll(_ n: VectorNode) -> Bool {
        n.clip >= 0 && clips[Int(n.clip)].start == clips[Int(n.clip)].end
    }

    func box(_ n: VectorNode) -> CGRect? {
        let bounds = pathBounds(n, at: Affine(), moves: true)
        return bounds.isNull ? nil : bounds
    }
}

struct VectorStroke {
    let trim: StrokeTrim
    let capOverride, joinOverride: String

    func cap(_ node: VectorNode) -> UInt32 {
        UInt32(LoomStrokeCap(stored: Int(node.cap), override: capOverride).rawValue)
    }

    func join(_ node: VectorNode) -> UInt32 {
        UInt32(LoomStrokeJoin(stored: Int(node.join), override: joinOverride).rawValue)
    }
}

extension Canvas {
    @discardableResult
    func trace(_ c: VectorContent, _ n: VectorNode, stroke: StrokeTrim? = nil, dash: StrokeDash? = nil) -> Bool {
        var last = (x: 0.0, y: 0.0), start = last
        return c.steps(n, stroke: stroke, dash: dash) { verb, p in
            switch verb {
            case .move:
                move(p[0].x, p[0].y)
                start = p[0]
            case .line: line(p[0].x, p[0].y)
            case .quad:
                cubic(last.x + (p[0].x - last.x) * 2 / 3, last.y + (p[0].y - last.y) * 2 / 3, p[1].x + (p[0].x - p[1].x) * 2 / 3, p[1].y + (p[0].y - p[1].y) * 2 / 3, p[1].x, p[1].y)
            case .cubic: cubic(p[0].x, p[0].y, p[1].x, p[1].y, p[2].x, p[2].y)
            case .close: loom_path_close()
            }
            last = p.last ?? start
        }
    }

    func vector(_ v: LoomVector, _ rect: CGRect, current: Ink, tint: Ink?, stroke: VectorStroke? = nil, clipToFrame: Bool = false) {
        guard rect.width > 0, rect.height > 0 else { return }
        if let tint, tint.packed & 0xff == 0 { return }
        let c = v.content
        var inner = self
        let placement = Affine(c.fit(rect.size)).then(.translation(Double(rect.minX), Double(rect.minY)))
        inner.t = placement.then(t)
        func draw(_ canvas: Canvas) {
            let turned = clipToFrame && !t.isStraight
            let rasterizes = c.needsPicture(at: inner.t, tinted: tint != nil, stroke: stroke)
                || (turned && !c.fitsViewport(rect, at: placement))
            if rasterizes, canvas.picture(v, rect, at: inner.t, current: current, tint: tint, stroke: stroke) {
                return
            }
            if turned && rasterizes {
                canvas.clipped(to: t.area(rect)) { _ in inner.nodes(c, 0, c.nodes.count, current, tint, stroke) }
            } else {
                inner.nodes(c, 0, c.nodes.count, current, tint, stroke)
            }
        }
        if clipToFrame && t.isStraight {
            clipped(to: t.area(rect), draw)
        } else {
            draw(self)
        }
    }

    private func nodes(_ c: VectorContent, _ from: Int, _ to: Int, _ current: Ink, _ tint: Ink?, _ stroke: VectorStroke?) {
        var i = from
        while i < to {
            let n = c.nodes[i]
            if c.clipsAll(n) {
                i = n.group ? Int(n.end) : i + 1
                continue
            }
            var inner = self
            inner.t = c.affine(n.transform).then(t)
            inner.alpha *= Double(n.opacity)
            func draw(_ canvas: Canvas) {
                if n.group { canvas.nodes(c, i + 1, Int(n.end), current, tint, stroke) } else { canvas.shape(c, n, current, tint, stroke) }
            }
            if n.clip < 0 {
                draw(inner)
            } else {
                let clip = c.clips[Int(n.clip)]
                if let (area, placement) = c.placedClip(clip, for: i, at: inner.t) {
                    if let (shape, opacity) = c.cutout(clip, area, i, at: inner.t, tinted: tint != nil) {
                        inner.t = c.affine(shape.transform).then(placement)
                        inner.alpha *= opacity
                        inner.shape(c, shape, current, tint, stroke)
                    } else {
                        loom_clip_push(Float(area.minX), Float(area.minY), Float(area.width), Float(area.height))
                        draw(inner)
                        loom_clip_pop()
                    }
                }
            }
            i = n.group ? Int(n.end) : i + 1
        }
    }

    private func shape(_ c: VectorContent, _ n: VectorNode, _ current: Ink, _ tint: Ink?, _ stroke: VectorStroke?) {
        func paint(_ paint: VectorPaint, _ opacity: Float) -> (ink: Ink, gradient: Bool)? {
            let k = Double(opacity) * alpha
            switch paint {
            case .none: return nil
            case let .color(v): return ((tint.map { $0.faded(Double(v & 0xff) / 255) } ?? Ink(rgba: v)).faded(k), false)
            case .current: return ((tint ?? current).faded(k), false)
            case let .gradient(index):
                let g = c.gradients[Int(index)]
                guard let last = g.colors.last, let place = c.placement(g, on: n)?.then(t) else { return nil }
                if let tint { return (tint.faded(k), false) }
                guard !g.radial, g.coords.count >= 4, let box = c.box(n) else {
                    return (Ink(rgba: g.colors[g.colors.count / 2]).faded(k), false)
                }
                let from = place.apply(Double(g.coords[0]), Double(g.coords[1])), to = place.apply(Double(g.coords[2]), Double(g.coords[3]))
                let area = t.bounds(box)
                let dx = to.x - from.x, dy = to.y - from.y, length = hypot(dx, dy)
                guard length > 0 else { return (Ink(rgba: last).faded(k), false) }
                let ux = dx / length, uy = dy / length
                let span = abs(ux) * Double(area.width) + abs(uy) * Double(area.height)
                let start = Double(area.midX) * ux + Double(area.midY) * uy - span / 2
                let offset = from.x * ux + from.y * uy - start
                loom_gradient(Float(atan2(dy, dx) * 180 / .pi + 90))
                for (at, color) in zip(g.offsets, g.colors) { loom_gradient_stop(Float((offset + Double(at) * length) / max(span, 0.001)), Ink(rgba: color).faded(k).packed) }
                return (Ink(rgba: last).faded(k), true)
            }
        }
        if !n.fill.isNone {
            loom_path_begin()
            trace(c, n)
            if let fill = paint(n.fill, n.fillOpacity) { loom_path_fill(fill.ink.packed, n.evenOdd) }
        }
        if n.isStroked {
            loom_path_begin()
            trace(c, n, stroke: stroke?.trim)
            if n.dashCount > 0 {
                for i in Int(n.dashStart)..<Int(n.dashStart + n.dashCount) { loom_path_dash(Float(Double(c.dashes[i]) * t.magnitude)) }
            }
            if let paint = paint(n.stroke, n.strokeOpacity) {
                loom_path_stroke(paint.ink.packed, Float(Double(n.strokeWidth) * t.magnitude), stroke?.cap(n) ?? UInt32(n.cap), stroke?.join(n) ?? UInt32(n.join))
            }
        }
    }

    func arc(_ center: CGPoint, _ radius: Double, _ from: Double, _ to: Double, width: Double, _ ink: Ink, round: Bool = true) {
        guard abs(to - from) > 0.001, radius > 0 else { return }
        loom_path_begin()
        addArc(center, radius, from, to)
        loom_path_stroke(ink.faded(alpha).packed, Float(width * t.magnitude), round ? 1 : 0, 1)
    }

    func addArc(_ center: CGPoint, _ radius: Double, _ from: Double, _ to: Double) {
        let count = max(1, Int((abs(to - from) / (.pi / 4)).rounded(.up)))
        let step = (to - from) / Double(count), k = 4.0 / 3 * tan(step / 4) * radius
        let cx = Double(center.x), cy = Double(center.y)
        move(cx + cos(from) * radius, cy + sin(from) * radius)
        for i in 0..<count {
            let a = from + Double(i) * step, b = a + step
            cubic(cx + cos(a) * radius - sin(a) * k, cy + sin(a) * radius + cos(a) * k, cx + cos(b) * radius + sin(b) * k, cy + sin(b) * radius - cos(b) * k, cx + cos(b) * radius, cy + sin(b) * radius)
        }
    }
}
