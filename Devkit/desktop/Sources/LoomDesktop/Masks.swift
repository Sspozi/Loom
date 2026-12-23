import CLoomHost
import Foundation
import LoomCore

enum ElementMask {
    struct Stroke {
        let width: Double
        let cap: UInt32
        let join: UInt32
    }

    case shape(CGRect, radius: Double)
    case path(VectorContent, VectorNode, box: CGRect, strokes: [Stroke], evenOdd: Bool)
    case image(UInt32, CGSize, mode: String)
    case content(Element)

    var isImage: Bool {
        if case .image = self { return true }
        return false
    }

    func extent(_ bounds: CGRect) -> CGRect {
        switch self {
        case let .shape(rect, _): return rect
        case let .path(_, _, box, strokes, _):
            let reach = strokes.map { $0.width }.max() ?? 0
            return box.insetBy(dx: CGFloat(-reach), dy: CGFloat(-reach))
        case .image: return bounds
        case let .content(mask): return bounds.union(mask.frame)
        }
    }
}

enum GroupMix: UInt32 {
    case mask, over, erase, outside
}

extension Canvas {
    func grouped(_ area: Area, clears: Bool, _ body: () -> Void) -> Bool {
        let whole = pixels(area).insetBy(dx: -1, dy: -1), side = scale
        guard loom_group_begin(Float(Double(whole.minX) / side), Float(Double(whole.minY) / side), Float(Double(whole.width) / side), Float(Double(whole.height) / side), clears) else { return false }
        body()
        return true
    }

    func finish(_ mix: GroupMix, opacity: Double = 1) { loom_group_end(mix.rawValue, Float(opacity)) }
}

extension Painter {
    func mask(_ e: Element, _ bounds: CGRect) -> ElementMask? {
        let value = e.style.mask
        guard value != .null, value.asString != "content" else {
            guard value != .null, let mask = e.children.first(where: { $0.style.maskContent }), !mask.style.hidden else { return nil }
            return .content(mask)
        }
        let fields = value.fields
        if let fields, let data = fields["path"]?.asString {
            guard let vector = images.path(data), let node = vector.content.nodes.first(where: { !$0.group && $0.verbCount > 0 }), let box = vector.content.box(node) else {
                return .shape(CGRect(origin: bounds.origin, size: .zero), radius: 0)
            }
            return .path(vector.content, node, box: box, strokes: Self.strokes(fields), evenOdd: fields["fillRule"]?.asString == "evenOdd")
        }
        if let fields, let name = fields["image"]?.asString, let id = images.picture(name) {
            let scale = max(1, fields["assetScale"]?.asDouble ?? 1)
            return .image(id, CGSize(width: Double(loom_image_width(id)) / scale, height: Double(loom_image_height(id)) / scale), mode: fields["slice"]?.asString ?? "")
        }
        switch value.asString ?? fields?["value"]?.asString {
        case "circle":
            let side = min(bounds.width, bounds.height)
            return .shape(CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side), radius: Double(side) / 2)
        case "capsule": return .shape(bounds, radius: Double(min(bounds.width, bounds.height)) / 2)
        default: return nil
        }
    }

    private static func strokes(_ fields: [String: Value]) -> [ElementMask.Stroke] {
        let caps: [String: UInt32] = ["round": 1, "square": 2], joins: [String: UInt32] = ["round": 1, "bevel": 2]
        let cap = caps[fields["cap"]?.asString ?? ""] ?? 0, join = joins[fields["join"]?.asString ?? ""] ?? 0
        let outline = fields["outline"].map { ($0.asList ?? [$0]).compactMap(\.asDouble).filter { $0.isFinite && $0 > 0 }.prefix(8) } ?? []
        let widths = outline.isEmpty ? [fields["stroke"]?.asDouble ?? 0].filter { $0 > 0 } : Array(outline)
        return widths.map { ElementMask.Stroke(width: $0, cap: cap, join: join) }
    }

    func fills(_ mask: ElementMask, _ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ radii: Radii) -> Bool {
        let s = e.style
        guard e.children.isEmpty, !look.draws, !look.hasParticleOverlay, look.blend == nil, radii.isZero || e.kind == .circle, s.shadow <= 0, s.shadowStyle == .null, s.pathData.isEmpty,
              s.gradient == .null, s.backdrop == .null, s.shader == .null, s.borderWidth <= 0, s.borderSides == .null, c.clips.isEmpty else { return false }
        guard let ink = ink(e) else { return true }
        switch mask {
        case .image: return e.kind != .circle
        case .content: return false
        case let .shape(rect, radius):
            guard e.kind != .circle || radius == radii.tl else { return false }
            c.fill(rect, Radii(radius), ink)
        case let .path(_, _, box, strokes, _):
            guard radii.isZero, strokes.isEmpty, bounds.insetBy(dx: -0.01, dy: -0.01).contains(box) else { return false }
            draw(mask, bounds, ink, c)
        }
        return true
    }

    func masked(_ e: Element, _ mask: ElementMask, _ c: Canvas, _ bounds: CGRect, _ visible: Area, _ body: () -> Void) {
        let area = c.t.area(mask.extent(bounds))
        guard !area.isEmpty, area.touches(visible) else { return }
        let grouped = c.grouped(area, clears: false) {
            body()
            loom_group_next()
            var stencil = c
            (stencil.alpha, stencil.clips, stencil.blend) = (1, [], nil)
            if case let .content(element) = mask {
                draw(element, look(element), stencil, visible)
            } else {
                draw(mask, bounds, Ink(0, 0, 0), stencil)
            }
            c.finish(.mask)
        }
        if !grouped { body() }
    }

    private func draw(_ mask: ElementMask, _ bounds: CGRect, _ ink: Ink, _ c: Canvas) {
        switch mask {
        case .content: break
        case let .shape(rect, radius): c.fill(rect, Radii(radius), ink)
        case let .image(id, size, mode): stencil(id, size, mode, c, bounds, ink)
        case let .path(vector, node, _, strokes, evenOdd):
            guard !strokes.isEmpty else {
                loom_path_begin()
                c.trace(vector, node)
                return loom_path_fill(ink.faded(c.alpha).packed, evenOdd)
            }
            for stroke in strokes {
                loom_path_begin()
                c.trace(vector, node)
                loom_path_stroke(ink.faded(c.alpha).packed, Float(stroke.width * c.t.magnitude), stroke.cap, stroke.join)
            }
        }
    }

    func cut(_ e: Element, _ look: Look, _ canvas: Canvas, _ visible: Area) {
        var solid = canvas
        solid.alpha = 1
        let name = e.style.blend, area = pose(e).then(canvas.t).area(CGRect(origin: .zero, size: e.frame.size))
        let grouped = canvas.grouped(area, clears: true) {
            draw(e, look, name == "destinationOut" ? canvas : solid, visible)
            canvas.finish(name == "sourceOut" ? .outside : .erase)
        }
        if grouped, name == "copy" { draw(e, look, canvas, visible) }
    }
}
