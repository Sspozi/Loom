import CLoomHost
import Foundation
import LoomCore

struct Radii: Equatable {
    var tl = 0.0, tr = 0.0, br = 0.0, bl = 0.0
    var isSmooth = false

    init() {}

    init(_ all: Double) {
        tl = all
        tr = all
        br = all
        bl = all
    }

    init(_ s: ElementStyle, _ size: CGSize) {
        guard let corners = LoomCornerGeometry(s.corners, fallback: s.cornerRadius) else {
            self.init(Double(s.cornerRadius))
            self = clamped(size)
            return
        }
        self.init()
        isSmooth = s.corners.fields?["curve"]?.asString == "continuous"
        let fitted = corners.fitted(to: size)
        tl = Double(fitted.topLeading)
        tr = Double(fitted.topTrailing)
        bl = Double(fitted.bottomLeading)
        br = Double(fitted.bottomTrailing)
    }

    func clamped(_ size: CGSize) -> Radii {
        let limit = Double(max(0, min(size.width, size.height))) / 2
        return map { min(max(0, $0), limit) }
    }

    func map(_ f: (Double) -> Double) -> Radii {
        var r = self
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
    var scale = 1.0
    var clips: [RoundedClip] = []
    var blend: Blend?
    var frame: Affine?
    var fade = 1.0
    var mixing: Element?
    var viewport: Affine?

    func moved(_ x: Double, _ y: Double, opacity: Double) -> Canvas {
        var canvas = self
        canvas.t = Affine.translation(x, y).then(t)
        canvas.alpha *= opacity
        return canvas
    }

    func opaque(_ opacity: Double) -> Canvas {
        var canvas = self
        canvas.alpha = opacity
        return canvas
    }

    func shaped(_ rect: CGRect, _ radii: Radii) -> (Area, Radii) {
        let area = t.area(rect), radii = radii.isZero ? radii : radii.map { $0 * t.magnitude }
        guard !clips.isEmpty else { return (area, radii) }
        let whole = pixels(area), shape = clips.reduce((rect: whole, radii: radii.map { $0 * scale })) { shape, clip in
            let cut = clip.quad(shape.rect, shape.radii)
            return (cut.rect, cut.radii)
        }
        return (shape.rect == whole ? area : points(shape.rect), shape.radii.map { $0 / scale })
    }

    func pixels(_ area: Area) -> CGRect { edges(area).rect }

    func edges(_ area: Area) -> Area {
        func round(_ v: Double) -> Double { (abs(v) - 0.5).rounded(.up) * (v < 0 ? -1 : 1) }
        func edges(_ low: Double, _ high: Double) -> (Double, Double) {
            let low = Double(Float(low) * Float(scale)), high = Double(Float(high) * Float(scale)), from = round(low), to = round(high)
            return from == to && (0.49..<1).contains(high - low) ? (low.rounded(.down), low.rounded(.down) + 1) : (from, max(from, to))
        }
        let (left, right) = edges(area.left, area.right), (top, bottom) = edges(area.top, area.bottom)
        return Area(left: left, top: top, right: right, bottom: bottom)
    }

    func points(_ r: CGRect) -> Area {
        Area(left: Double(r.minX) / scale, top: Double(r.minY) / scale, right: Double(r.maxX) / scale, bottom: Double(r.maxY) / scale)
    }

    private static let arc = 0.5522847498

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
        let k = Self.arc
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

    func fill(_ polygon: [CGPoint], _ ink: Ink) {
        guard let first = polygon.first, alpha > 0, ink.a > 0 else { return }
        loom_path_begin()
        move(Double(first.x), Double(first.y))
        for point in polygon.dropFirst() { line(Double(point.x), Double(point.y)) }
        loom_path_close()
        loom_path_fill(ink.faded(alpha).packed, false)
    }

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
                for length in dash { loom_path_dash(Float(length * t.magnitude)) }
                loom_path_stroke(borderInk.faded(alpha).packed, Float(border * t.magnitude), 0, 0)
            }
            return
        }
        let area = t.area(rect), radii = radii.isZero ? radii : radii.map { $0 * t.magnitude }
        guard area.width > 0, area.height > 0 else { return }
        guard !clips.isEmpty else { return quad(area, radii, ink, g, border * t.magnitude, borderInk.faded(alpha)) }
        let whole = pixels(area), line = border > 0 ? max(1, (border * t.magnitude * scale - 0.5).rounded(.up)) : 0
        cut(whole, radii.map { $0 * scale }.clamped(whole.size), ink, g, line, borderInk.faded(alpha), by: clips[...])
    }

    private func quad(_ r: Area, _ c: Radii, _ ink: Ink, _ g: Gradient? = nil, _ border: Double = 0, _ borderInk: Ink = .clear) {
        if let g { gradient(g) }
        blend?.apply()
        if c.isSmooth { loom_smooth_corners(true) }
        loom_quad(Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), ink.packed, Float(border), borderInk.packed)
    }

    private func quad(_ r: CGRect, _ c: Radii, _ ink: Ink, _ g: Gradient? = nil, _ border: Double = 0, _ borderInk: Ink = .clear) {
        quad(points(r), c.map { $0 / scale }, ink, g, border / scale, borderInk)
    }

    private func masked(_ r: CGRect, _ draw: () -> Void) {
        guard r.width > 0, r.height > 0 else { return }
        let area = points(r)
        loom_clip_push(Float(area.left), Float(area.top), Float(area.width), Float(area.height))
        draw()
        loom_clip_pop()
    }

    private func cut(_ view: CGRect, _ radii: Radii, _ ink: Ink, _ g: Gradient? = nil, _ border: Double = 0, _ borderInk: Ink = .clear, by clips: ArraySlice<RoundedClip>) {
        guard let clip = clips.last else { return quad(view, radii, ink, g, border, borderInk) }
        let shape = clip.quad(view, radii), rest = clips.dropLast()
        guard shape.rect.width > 0, shape.rect.height > 0 else { return }
        if shape.isExact, border == 0 || shape.rect == view {
            return cut(shape.rect, shape.radii, ink, g?.moved(from: view, to: shape.rect), border, borderInk, by: rest)
        }
        let pieces = clip.pieces(view, radii)
        guard pieces.contains(where: { !$0.isOwn }) else { return cut(view, radii, ink, g, border, borderInk, by: rest) }
        let line = CGFloat(border), inner = view.insetBy(dx: line, dy: line)
        let edges = border == 0 ? [] : [CGRect(x: view.minX, y: view.minY, width: view.width, height: line), CGRect(x: view.minX, y: inner.maxY, width: view.width, height: line),
                                        CGRect(x: view.minX, y: inner.minY, width: line, height: inner.height), CGRect(x: inner.maxX, y: inner.minY, width: line, height: inner.height)]
        for (area, isOwn) in pieces {
            guard !isOwn else {
                masked(area) { cut(view, radii, ink, g, border, borderInk, by: rest) }
                continue
            }
            masked(area) { cut(clip.rect, clip.radii, ink, g?.moved(from: view, to: clip.rect), by: rest) }
            for edge in edges { masked(edge.intersection(area)) { cut(clip.rect, clip.radii, borderInk, by: rest) } }
        }
    }

    func backgrounds(of placed: Typesetter.Placed) {
        let canvas = moved(Double(placed.origin.x), Double(placed.origin.y), opacity: 1)
        for (figure, ink) in placed.backgrounds {
            switch figure {
            case let .rounded(rect, radius): canvas.fill(rect, Radii(Double(radius)), ink)
            case let .pill(rect): canvas.fill(rect, Radii(Double(rect.height / 2)), ink)
            case let .block(rects): canvas.fill(block: rects, ink)
            }
        }
    }

    private func fill(block rects: [CGRect], _ ink: Ink) {
        guard rects.count > 1 else { return rects.forEach { fill($0, Radii(Double($0.height / 2)), ink) } }
        guard ink.a * alpha > 0 else { return }
        let corners = LoomBlockCorner.all(rects, outerRadius: LoomBackgroundFigure.blockOuterRadius(rects), innerRadius: LoomBackgroundFigure.blockInnerRadius)
        let bounds = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        var radii = [Radii](repeating: Radii(), count: rects.count)
        loom_path_begin()
        for corner in corners {
            let radius = Double(corner.radius)
            guard corner.isInner else {
                let edge: WritableKeyPath<Radii, Double> = corner.isTop ? corner.isLeft ? \.tl : \.tr : corner.isLeft ? \.bl : \.br
                radii[corner.line][keyPath: edge] = radius
                continue
            }
            guard corner.center.x >= bounds.minX, corner.center.x <= bounds.maxX else { continue }
            let px = Double(corner.point.x), py = Double(corner.point.y), cx = Double(corner.center.x), cy = Double(corner.center.y)
            var bend = [(px, cy), (px, cy + (py - cy) * Self.arc), (cx + (px - cx) * Self.arc, py), (cx, py)]
            if corner.isLeft != corner.isTop { bend.reverse() }
            move(px, py)
            line(bend[0].0, bend[0].1)
            cubic(bend[1].0, bend[1].1, bend[2].0, bend[2].1, bend[3].0, bend[3].1)
            loom_path_close()
        }
        for (rect, radii) in zip(rects, radii) { contour(rect, radii) }
        loom_path_fill(ink.faded(alpha).packed, false)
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

    func rim(_ rect: CGRect, _ radii: Radii, _ g: Gradient, width: Double) {
        guard Double(rect.width) > width, Double(rect.height) > width, alpha > 0 else { return }
        outline(rect.insetBy(dx: CGFloat(width / 2), dy: CGFloat(width / 2)), radii.map { max(0, $0 - width / 2) })
        gradient(g)
        loom_path_stroke(0, Float(width * t.magnitude), 0, 0)
    }

    func shadow(_ rect: CGRect, radius: Double, dx: Double, dy: Double, blur: Double, _ ink: Ink) {
        shadow(rect, Radii(radius), dx: dx, dy: dy, blur: blur, ink)
    }

    func shadow(_ rect: CGRect, _ radii: Radii, dx: Double, dy: Double, blur: Double, _ ink: Ink) {
        guard ink.a * alpha > 0, rect.width > 0, rect.height > 0 else { return }
        let r = t.bounds(rect), k = t.magnitude, c = radii.turned(t).map { $0 * k }
        if radii.isSmooth { loom_smooth_corners(true) }
        loom_shadow(Float(r.minX), Float(r.minY), Float(r.width), Float(r.height), Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl),
                    Float(dx * k), Float(dy * k), Float(blur * k), 0, false, ink.faded(alpha).packed)
    }

    func shaded(dx: Double, dy: Double, radius: Double, _ ink: Ink, _ body: () -> Void) {
        loom_shade_begin()
        body()
        _ = loom_shade_end(Float(dx * t.a + dy * t.c), Float(dx * t.b + dy * t.d), Float(radius * t.magnitude), ink.packed)
    }

    func faded(_ body: (Canvas) -> Bool) -> Bool {
        guard loom_fade_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade) = (1, fade * alpha)
        return loom_fade_end(body(canvas) ? Float(alpha) : 0)
    }

    func mixed(_ e: Element, _ blend: Blend, _ body: (Canvas) -> Bool) -> Bool {
        guard t.isStraight, frame == nil, loom_fade_begin() else { return false }
        var canvas = self
        (canvas.alpha, canvas.fade, canvas.mixing) = (1, fade * alpha, e)
        return loom_mix_end(blend.mode, blend.linear, body(canvas) ? Float(alpha) : 0)
    }

    func text(_ block: TextBlock, x: Double, y: Double, width: Double, align: Align, tint: Ink? = nil) {
        let ink = (tint ?? .clear).packed, rise = (block.ascent - block.descent) / 2
        for line in 0..<block.lines {
            let p = t.line(x + block.lead(line, width: width, align: align), y + block.baselines[line], width: block.widths[line], rise: rise)
            guard p.scale > 0 else { continue }
            loom_text_paint(block.id, UInt32(line), Float(p.x), Float(p.y), Float(p.scale), Float(alpha), tint != nil, ink)
        }
    }

    func textPiece(_ piece: LoomTextPiece, of placed: Typesetter.Placed) {
        let block = placed.block, tint = placed.content.tint
        let ink = (tint ?? .clear).packed
        for index in 0..<piece.count {
            let pass = loom_text_pass(piece.id, index)
            let line = Int(pass.line)
            guard block.baselines.indices.contains(line) else { continue }
            let p = t.apply(Double(placed.origin.x) + block.lead(line, width: placed.width, align: placed.align), Double(placed.origin.y) + block.baselines[line])
            let left = ((p.x + Double(pass.left) * t.magnitude) * scale).rounded(), right = ((p.x + Double(pass.right) * t.magnitude) * scale).rounded()
            let clipped = pass.left < pass.right
            guard !clipped || left < right else { continue }
            if clipped { loom_clip_push(Float((left + 0.25) / scale), Float(p.y) - 100_000, Float((right - left - 0.5) / scale), 200_000) }
            loom_text_paint(piece.id, index, Float(p.x), Float(p.y), Float(t.magnitude), Float(alpha), tint != nil, ink)
            if clipped { loom_clip_pop() }
        }
    }

    func image(_ id: UInt32, _ rect: CGRect, picture: CGRect, _ radii: Radii, time: Double, tint: Ink?) -> Bool {
        let whole = t.area(picture)
        let (r, c) = shaped(rect, radii)
        guard r.width > 0, r.height > 0 else { return true }
        let ink = tint?.packed ?? 0, unseen = tint != nil && ink & 0xff == 0
        if c.isSmooth { loom_smooth_corners(true) }
        let drawn = loom_image_paint(id, time, Float(r.left), Float(r.top), Float(r.width), Float(r.height), Float(whole.left), Float(whole.top), Float(whole.width), Float(whole.height),
                                     Float(c.tl), Float(c.tr), Float(c.br), Float(c.bl), ink, Float(unseen ? 0 : alpha))
        if c.isSmooth { loom_smooth_corners(false) }
        return drawn || unseen
    }

    func pattern(_ id: UInt32, _ blend: Blend, _ rect: CGRect, tile: CGRect, columns: Int, _ radii: Radii, opacity: Double) {
        guard t.isStraight, frame == nil else { return }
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
        if !radii.isZero {
            let round = pixels(area)
            var inner = self
            inner.clips = rounding(rect, radii)
            return masked(round) {
                loom_round_begin()
                body(inner)
                let area = points(round), corners = (inner.clips.last?.radii ?? Radii()).map { $0 / scale }
                loom_round_end(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(corners.tl), Float(corners.tr), Float(corners.br), Float(corners.bl), corners.isSmooth)
            }
        }
        loom_clip_push(Float(area.left), Float(area.top), Float(area.width), Float(area.height))
        body(self)
        loom_clip_pop()
    }

    func rounding(_ rect: CGRect, _ radii: Radii) -> [RoundedClip] {
        guard !radii.isZero else { return clips }
        let round = pixels(t.area(rect))
        return clips.filter { $0.reaches(round) } + [RoundedClip(rect: round, radii: radii.map { $0 * t.magnitude * scale }.clamped(round.size))]
    }
}
