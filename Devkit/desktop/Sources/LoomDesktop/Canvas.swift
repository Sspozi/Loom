import CLoomHost
import Foundation
import LoomCore

struct Radii: Equatable {
    var tl = 0.0, tr = 0.0, br = 0.0, bl = 0.0

    init() {}

    init(_ all: Double) {
        tl = all
        tr = all
        br = all
        bl = all
    }

    init(_ s: ElementStyle, _ size: CGSize) {
        self.init(Double(s.cornerRadius))
        if case let .record(r) = s.corners {
            let all = r["all"]?.asDouble ?? Double(s.cornerRadius)
            tl = max(0, r["topLeading"]?.asDouble ?? all)
            tr = max(0, r["topTrailing"]?.asDouble ?? all)
            bl = max(0, r["bottomLeading"]?.asDouble ?? all)
            br = max(0, r["bottomTrailing"]?.asDouble ?? all)
        }
        self = clamped(size)
    }

    func clamped(_ size: CGSize) -> Radii {
        let limit = Double(max(0, min(size.width, size.height))) / 2
        return map { min(max(0, $0), limit) }
    }

    func map(_ f: (Double) -> Double) -> Radii {
        var r = Radii()
        r.tl = f(tl)
        r.tr = f(tr)
        r.br = f(br)
        r.bl = f(bl)
        return r
    }

    func turned(_ t: Affine) -> Radii {
        var r = self
        if t.a < 0 { (r.tl, r.tr, r.br, r.bl) = (r.tr, r.tl, r.bl, r.br) }
        if t.d < 0 { (r.tl, r.tr, r.br, r.bl) = (r.bl, r.br, r.tr, r.tl) }
        return r
    }

    var isZero: Bool { tl == 0 && tr == 0 && br == 0 && bl == 0 }
}

struct Gradient {
    var stops: [(at: Double, ink: Ink)]
    var angle: Double
    var radial: (center: CGPoint, radius: CGSize)?
    var conic: CGPoint?

    func moved(from a: CGRect, to b: CGRect) -> Gradient {
        guard a != b else { return self }
        let turn = (angle - 90) * .pi / 180, x = cos(turn), y = sin(turn)
        func span(_ r: CGRect) -> Double { max(0.001, abs(x) * Double(r.width) + abs(y) * Double(r.height)) }
        let start = (Double(a.midX - b.midX) * x + Double(a.midY - b.midY) * y - span(a) / 2) / span(b) + 0.5, scale = span(a) / span(b)
        return Gradient(stops: stops.map { (start + $0.at * scale, $0.ink) }, angle: angle)
    }
}

struct Canvas {
    var t = Affine()
    var alpha = 1.0
    var pressFactor = 1.0
    var clip: RoundedClip?
    var blend: Blend?

    func moved(_ x: Double, _ y: Double, opacity: Double) -> Canvas {
        var canvas = self
        canvas.t = Affine.translation(x, y).then(t)
        canvas.alpha *= opacity
        return canvas
    }

    func shaped(_ rect: CGRect, _ radii: Radii) -> (Area, Radii) {
        let area = t.area(rect), radii = radii.isZero ? radii : radii.map { $0 * t.magnitude }
        guard let shape = clip?.quad(area.rect, radii) else { return (area, radii) }
        return (Area(shape.rect), shape.radii)
    }

    func surround(_ rect: CGRect, _ radii: Radii, _ ink: Ink) {
        guard rect.width > 0, rect.height > 0, alpha > 0, ink.a > 0 else { return }
        loom_path_begin()
        contour(rect, Radii())
        contour(rect, radii)
        loom_path_fill(ink.faded(alpha).packed, true)
    }

    func outline(_ r: CGRect, _ radii: Radii) {
        loom_path_begin()
        contour(r, radii)
    }

    private func contour(_ r: CGRect, _ radii: Radii) {
        let x0 = Double(r.minX), y0 = Double(r.minY), x1 = Double(r.maxX), y1 = Double(r.maxY)
        let k = 0.5522847498
        move(x0 + radii.tl, y0)
        line(x1 - radii.tr, y0)
        if radii.tr > 0 { cubic(x1 - radii.tr * (1 - k), y0, x1, y0 + radii.tr * (1 - k), x1, y0 + radii.tr) }
        line(x1, y1 - radii.br)
        if radii.br > 0 { cubic(x1, y1 - radii.br * (1 - k), x1 - radii.br * (1 - k), y1, x1 - radii.br, y1) }
        line(x0 + radii.bl, y1)
        if radii.bl > 0 { cubic(x0 + radii.bl * (1 - k), y1, x0, y1 - radii.bl * (1 - k), x0, y1 - radii.bl) }
        line(x0, y0 + radii.tl)
        if radii.tl > 0 { cubic(x0, y0 + radii.tl * (1 - k), x0 + radii.tl * (1 - k), y0, x0 + radii.tl, y0) }
        loom_path_close()
    }

    func move(_ x: Double, _ y: Double) {
        let p = t.apply(x, y)
        loom_path_move(Float(p.x), Float(p.y))
    }

    func line(_ x: Double, _ y: Double) {
        let p = t.apply(x, y)
        loom_path_line(Float(p.x), Float(p.y))
    }

    func cubic(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double, _ x: Double, _ y: Double) {
        let a = t.apply(ax, ay), b = t.apply(bx, by), p = t.apply(x, y)
        loom_path_cubic(Float(a.x), Float(a.y), Float(b.x), Float(b.y), Float(p.x), Float(p.y))
    }

    private func gradient(_ g: Gradient) {
        loom_gradient(Float(g.angle))
        for stop in g.stops { loom_gradient_stop(Float(stop.at), stop.ink.faded(alpha).packed) }
    }

    func fill(_ rect: CGRect, _ ink: Ink?) { fill(rect, Radii(), ink) }

    func fill(_ rect: CGRect, _ radii: Radii, _ ink: Ink?, gradient g: Gradient? = nil, border: Double = 0, borderInk: Ink = .clear, dash: [Double] = []) {
        guard rect.width > 0, rect.height > 0, alpha > 0, ink != nil || g != nil || border > 0 else { return }
        guard blend == nil || border == 0 else {
            var plain = self
            plain.blend = nil
            return plain.fill(rect, radii, ink, gradient: g, border: border, borderInk: borderInk, dash: dash)
        }
        #if !os(Android)
        if let g, let center = g.conic {
            guard let inverse = t.inverse else { return }
            let (area, corners) = shaped(rect, t.isStraight ? radii : Radii())
            guard area.width > 0, area.height > 0 else { return }
            let r = t.isStraight ? Radii() : radii
            let w = Double(rect.width), h = Double(rect.height)
            let local = Affine.scale(area.width, area.height).then(.translation(area.left, area.top)).then(inverse)
                .then(.translation(-Double(rect.minX), -Double(rect.minY))).then(.scale(1 / w, 1 / h))
            let shape = LoomConic(cx: Float(center.x), cy: Float(center.y),
                                  a: Float(local.a), b: Float(local.b), c: Float(local.c), d: Float(local.d), tx: Float(local.tx), ty: Float(local.ty),
                                  width: Float(w), height: Float(h), tl: Float(r.tl), tr: Float(r.tr), br: Float(r.br), bl: Float(r.bl),
                                  clip_tl: Float(corners.tl), clip_tr: Float(corners.tr), clip_br: Float(corners.br), clip_bl: Float(corners.bl),
                                  transformed: !t.isStraight)
            gradient(g)
            let drawn = loom_conic(Float(area.left), Float(area.top), Float(area.width), Float(area.height), shape)
            if !drawn || border > 0 { fill(rect, radii, drawn ? nil : g.stops.last?.ink, border: border, borderInk: borderInk, dash: dash) }
            return
        }
        #endif
        if let g, let radial = g.radial {
            rings(rect, radii, g, radial)
            if border > 0 { fill(rect, radii, nil, border: border, borderInk: borderInk, dash: dash) }
            return
        }
        let ink = (ink ?? .clear).faded(alpha)
        let dashed = border > 0 && dash.contains { $0 > 0 }
        guard t.isStraight && !dashed else {
            outline(rect, radii)
            if ink.a > 0 || g != nil {
                if let g { gradient(g) }
                loom_path_fill(ink.packed, false)
            }
            if border > 0 {
                outline(rect.insetBy(dx: CGFloat(border / 2), dy: CGFloat(border / 2)), radii.map { max(0, $0 - border / 2) })
                for length in dash where length > 0 { loom_path_dash(Float(length * t.magnitude)) }
                loom_path_stroke(borderInk.faded(alpha).packed, Float(border * t.magnitude), 0, 0)
            }
            return
        }
        let area = t.area(rect), radii = radii.isZero ? radii : radii.map { $0 * t.magnitude }
        guard area.width > 0, area.height > 0 else { return }
        guard let clip else { return quad(area, radii, ink, g, border * t.magnitude, borderInk.faded(alpha)) }
        cut(area.rect, radii, ink, g, border * t.magnitude, borderInk.faded(alpha), by: clip)
    }

    private func quad(_ r: Area, _ c: Radii, _ ink: Ink, _ g: Gradient? = nil, _ border: Double = 0, _ borderInk: Ink = .clear) {
        if let g { gradient(g) }
        blend?.apply()
        loom_quad(Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), ink.packed, Float(border), borderInk.packed)
    }

    private func masked(_ area: CGRect, _ draw: () -> Void) {
        guard area.width > 0, area.height > 0 else { return }
        loom_clip_push(Float(area.minX), Float(area.minY), Float(area.width), Float(area.height))
        draw()
        loom_clip_pop()
    }

    private func cut(_ view: CGRect, _ radii: Radii, _ ink: Ink, _ g: Gradient?, _ border: Double, _ borderInk: Ink, by clip: RoundedClip) {
        let shape = clip.quad(view, radii), round = Area(clip.rect)
        guard shape.rect.width > 0, shape.rect.height > 0 else { return }
        if shape.isExact, border == 0 || shape.rect == view {
            return quad(Area(shape.rect), shape.radii, ink, g?.moved(from: view, to: shape.rect), border, borderInk)
        }
        let pieces = clip.pieces(view, radii), whole = Area(view)
        guard pieces.contains(where: { !$0.isOwn }) else { return quad(whole, radii, ink, g, border, borderInk) }
        let line = CGFloat(border), inner = view.insetBy(dx: line, dy: line)
        let edges = border == 0 ? [] : [CGRect(x: view.minX, y: view.minY, width: view.width, height: line), CGRect(x: view.minX, y: inner.maxY, width: view.width, height: line),
                                        CGRect(x: view.minX, y: inner.minY, width: line, height: inner.height), CGRect(x: inner.maxX, y: inner.minY, width: line, height: inner.height)]
        for (area, isOwn) in pieces {
            guard !isOwn else {
                masked(area) { quad(whole, radii, ink, g, border, borderInk) }
                continue
            }
            masked(area) { quad(round, clip.radii, ink, g?.moved(from: view, to: clip.rect)) }
            for edge in edges { masked(edge.intersection(area)) { quad(round, clip.radii, borderInk) } }
        }
    }

    enum Rings {
        case inward([Ink]), outward([Ink]), apart([Ink])

        var inks: [Ink] {
            switch self {
            case let .inward(inks), let .outward(inks), let .apart(inks): return inks
            }
        }
    }

    static func ringCount(_ radius: Double, _ inks: [Ink]) -> Int {
        let smooth = max(16, min(96, radius / 3)).rounded(.up)
        guard inks.contains(where: { $0.a < 1 }) else { return Int(smooth) }
        func change(_ part: (Ink) -> Double) -> Double { zip(inks, inks.dropFirst()).reduce(0) { $0 + abs(part($1.0) - part($1.1)) } }
        let most = max(change { $0.a }, change { $0.r * $0.a }, change { $0.g * $0.a }, change { $0.b * $0.a })
        return Int(min(smooth, max(8, (most * 255 / 4).rounded(.up))))
    }

    static func rings(_ stops: [(at: Double, ink: Ink)], _ radius: Double) -> Rings? {
        guard let first = stops.first, let last = stops.last else { return nil }
        func ink(_ at: Double) -> Ink {
            var low = first
            for stop in stops {
                if stop.at >= at { return stop.at > low.at ? low.ink.mixed(stop.ink, max(0, min(1, (at - low.at) / (stop.at - low.at)))) : stop.ink }
                low = stop
            }
            return last.ink
        }
        func inks(_ count: Int) -> [Ink] { (0..<count).map { ink((Double($0) + 0.5) / Double(count)) } + [last.ink] }
        let count = ringCount(radius, stops.map(\.ink)), layered = inks(count)
        if let layers = overlays(layered.reversed()) { return .inward(layers) }
        if let layers = overlays(layered) { return .outward(layers) }
        return .apart(count < 24 ? inks(24) : layered)
    }

    static func overlays(_ inks: [Ink]) -> [Ink]? {
        func whole(_ v: Double) -> Double { (max(0, min(1, v)) * 255).rounded() / 255 }
        var below = Ink.clear, layers: [Ink] = []
        for ink in inks {
            let goal = Ink(ink.r * ink.a, ink.g * ink.a, ink.b * ink.a, ink.a)
            let a = below.a >= 1 || ink.a >= 1 ? whole(ink.a) : whole((ink.a - below.a) / (1 - below.a)), rest = 1 - a
            func part(_ goal: Double, _ old: Double) -> Double { a > 0 ? whole((goal - old * rest) / a) : 0 }
            let layer = Ink(part(goal.r, below.r), part(goal.g, below.g), part(goal.b, below.b), a)
            below = Ink(layer.r * a + below.r * rest, layer.g * a + below.g * rest, layer.b * a + below.b * rest, a + below.a * rest)
            guard max(abs(below.r - goal.r), abs(below.g - goal.g), abs(below.b - goal.b), abs(below.a - goal.a)) < 0.012 else { return nil }
            layers.append(layer)
        }
        return layers
    }

    private func rings(_ rect: CGRect, _ radii: Radii, _ g: Gradient, _ radial: (center: CGPoint, radius: CGSize)) {
        guard radial.radius.width > 0, radial.radius.height > 0,
              let rings = Self.rings(g.stops.map { ($0.at, $0.ink.faded(alpha)) }, Double(max(radial.radius.width, radial.radius.height)) * t.magnitude) else { return }
        let count = rings.inks.count - 1
        let area = t.bounds(rect)
        loom_clip_push(Float(area.minX), Float(area.minY), Float(area.width), Float(area.height))
        func ellipse(_ step: Int) {
            guard step > 0 else { return }
            let k = Double(step) / Double(count)
            let w = Double(radial.radius.width) * k, h = Double(radial.radius.height) * k, cx = Double(radial.center.x), cy = Double(radial.center.y), c = 0.5522847498
            move(cx + w, cy)
            cubic(cx + w, cy + h * c, cx + w * c, cy + h, cx, cy + h)
            cubic(cx - w * c, cy + h, cx - w, cy + h * c, cx - w, cy)
            cubic(cx - w, cy - h * c, cx - w * c, cy - h, cx, cy - h)
            cubic(cx + w * c, cy - h, cx + w, cy - h * c, cx + w, cy)
            loom_path_close()
        }
        func paint(_ ink: Ink, _ trace: () -> Void) {
            guard ink.a > 0 else { return }
            loom_path_begin()
            trace()
            loom_path_fill(ink.packed, true)
        }
        switch rings {
        case let .inward(layers):
            paint(layers[0]) { outline(rect, radii) }
            for step in 1...count { paint(layers[step]) { ellipse(count + 1 - step) } }
        case let .outward(layers):
            for step in 0...count {
                paint(layers[step]) {
                    outline(rect, radii)
                    ellipse(step)
                }
            }
        case let .apart(inks):
            for step in 0..<count {
                paint(inks[step]) {
                    ellipse(step + 1)
                    ellipse(step)
                }
            }
            paint(inks[count]) {
                outline(rect, radii)
                ellipse(count)
            }
        }
        loom_clip_pop()
    }

    func shadow(_ rect: CGRect, radius: Double, dx: Double, dy: Double, blur: Double, _ ink: Ink) {
        shadow(rect, Radii(radius), dx: dx, dy: dy, blur: blur, ink)
    }

    func shadow(_ rect: CGRect, _ radii: Radii, dx: Double, dy: Double, blur: Double, _ ink: Ink) {
        guard ink.a * alpha > 0, rect.width > 0, rect.height > 0 else { return }
        let r = t.bounds(rect), k = t.magnitude, c = radii.turned(t).map { $0 * k }
        loom_shadow(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl),
                    Float(dx * k), Float(dy * k), Float(blur * k), 0, false, ink.faded(alpha).packed)
    }

    func text(_ block: TextBlock, x: Double, y: Double, width: Double, align: Align, tint: Ink? = nil) {
        let scale = Float(t.magnitude), ink = (tint ?? .clear).packed
        for line in 0..<block.lines {
            let p = t.apply(x + block.lead(line, width: width, align: align), y + block.baselines[line])
            loom_text_paint(block.id, UInt32(line), Float(p.x), Float(p.y), scale, Float(alpha), tint != nil, ink)
        }
    }

    func image(_ id: UInt32, _ rect: CGRect, picture: CGRect, _ radii: Radii, time: Double, tint: Ink?) -> Bool {
        let whole = t.area(picture)
        let (r, c) = shaped(rect, radii)
        guard r.width > 0, r.height > 0 else { return true }
        let ink = tint?.packed ?? 0, unseen = tint != nil && ink & 0xff == 0
        return loom_image_paint(id, time, Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height),
                                Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), ink, Float(unseen ? 0 : alpha)) || unseen
    }

    func pattern(_ id: UInt32, _ blend: Blend, _ rect: CGRect, tile: CGRect, columns: Int, _ radii: Radii, opacity: Double) {
        guard t.isStraight else { return }
        let first = t.area(tile), (r, c) = shaped(rect, radii)
        guard r.width > 0, r.height > 0 else { return }
        _ = loom_pattern_paint(id, blend.mode, blend.linear, Float(r.left), Float(r.top), Float(r.width), Float(r.height),
                               Float(first.left), Float(first.top), Float(first.width), Float(first.height), UInt32(columns),
                               Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), Float(opacity * alpha))
    }

    func pixels(_ bgra: [UInt8], width: Int, _ rect: CGRect, picture: CGRect, _ radii: Radii) {
        let whole = t.area(picture)
        let (r, c) = shaped(rect, radii)
        guard r.width > 0, r.height > 0, alpha > 0 else { return }
        _ = loom_pixels_draw(bgra, bgra.count, UInt32(width), Float(r.left), Float(r.top), Float(r.width), Float(r.height),
                             Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height),
                             Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), Float(alpha))
    }

    func blurred(_ id: UInt32, _ rect: CGRect, picture: CGRect, radius: Double, time: Double, tint: Ink?) -> Bool {
        if let tint, tint.packed & 0xff == 0 { return false }
        let whole = t.area(picture), r = t.area(rect), reach = CGFloat(-3 * radius)
        let (seen, c) = shaped(rect.insetBy(dx: reach, dy: reach), Radii())
        guard seen.width > 0, seen.height > 0 else { return true }
        return loom_image_blur(id, time, Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height),
                               Float(seen.left), Float(seen.top), Float(seen.width), Float(seen.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl),
                               Float(radius * t.magnitude), tint?.packed ?? 0, Float(alpha))
    }

    func clipped(to area: Area, _ body: (Canvas) -> Void) {
        loom_clip_push(Float(area.left), Float(area.top), Float(area.width), Float(area.height))
        body(self)
        loom_clip_pop()
    }

    func clipping(_ rect: CGRect, _ radii: Radii, _ body: (Canvas) -> Void) {
        let area = t.area(rect)
        loom_clip_push(Float(area.left), Float(area.top), Float(area.width), Float(area.height))
        var inner = self
        if !radii.isZero {
            inner.clip = RoundedClip(rect: area.rect, radii: radii.map { $0 * t.magnitude })
        } else if let clip, Area(clip.rect).touches(area) {
            inner.clip = clip
        }
        body(inner)
        loom_clip_pop()
    }
}
