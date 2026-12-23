import LoomCore
import LoomGeometry

protocol LoomInkCanvas {
    associatedtype Shape
    associatedtype Item
    associatedtype Shadow

    func save()
    func restore()
    func concatenate(_ transform: CGAffineTransform)
    func clip(to shape: Shape)
    func clip(to rect: CGRect)
    func clip(_ content: Item, to mask: Item) -> Bool
    func beginLayer()
    func beginMask()
    func endLayer()
    func draw(_ item: Item)
    func cast(_ shadow: Shadow, of content: [LoomInkPlan<Self>])
}

indirect enum LoomInkPlan<Canvas: LoomInkCanvas> {
    case item(Canvas.Item, CGRect)
    case clip(Canvas.Shape, CGRect, [LoomInkPlan])
    case masked(CGRect, [LoomInkPlan], [LoomInkPlan])
    case transformed(CGAffineTransform, CGRect, [LoomInkPlan])
    case shadow(Canvas.Shadow, CGRect, [LoomInkPlan])

    static func masking(_ content: [LoomInkPlan], with mask: [LoomInkPlan], in frame: CGRect) -> [LoomInkPlan] {
        content.isEmpty || mask.isEmpty ? [] : [.masked(frame, content, mask)]
    }

    static func turning(_ content: [LoomInkPlan], by turn: LoomInkTurn) -> [LoomInkPlan] {
        guard case let .turned(transform) = turn else { return turn == .none ? content : [] }
        guard let first = content.first else { return [] }
        return [.transformed(transform, content.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }.applying(transform), content)]
    }

    static func shadowing(_ content: [LoomInkPlan], with shadow: Canvas.Shadow, reaching extent: CGRect) -> [LoomInkPlan] {
        [.shadow(shadow, content.reduce(extent) { $0.union($1.bounds) }, content)]
    }

    static func box(of content: [LoomInkPlan]) -> CGRect { content.reduce(.null) { $0.union($1.bounds) } }

    var bounds: CGRect {
        switch self {
        case let .item(_, bounds), let .clip(_, bounds, _), let .masked(bounds, _, _), let .transformed(_, bounds, _), let .shadow(_, bounds, _): return bounds
        }
    }

    static func replay(_ plans: [LoomInkPlan], on canvas: Canvas, dirtyRect: CGRect) {
        for plan in plans where plan.bounds.intersects(dirtyRect) { plan.replay(on: canvas, dirtyRect: dirtyRect) }
    }

    private func replay(on canvas: Canvas, dirtyRect: CGRect) {
        switch self {
        case let .item(item, _):
            canvas.draw(item)
        case let .clip(shape, _, children):
            canvas.save()
            canvas.clip(to: shape)
            Self.replay(children, on: canvas, dirtyRect: dirtyRect)
            canvas.restore()
        case let .masked(bounds, content, mask):
            canvas.save()
            canvas.clip(to: bounds)
            if content.count == 1, mask.count == 1, case let .item(item, _) = content[0], case let .item(outline, _) = mask[0], canvas.clip(item, to: outline) {
                canvas.draw(item)
                canvas.restore()
                return
            }
            canvas.beginLayer()
            Self.replay(content, on: canvas, dirtyRect: dirtyRect)
            canvas.beginMask()
            Self.replay(mask, on: canvas, dirtyRect: bounds)
            canvas.endLayer()
            canvas.endLayer()
            canvas.restore()
        case let .transformed(transform, _, content):
            canvas.save()
            canvas.concatenate(transform)
            Self.replay(content, on: canvas, dirtyRect: dirtyRect.applying(transform.inverted()))
            canvas.restore()
        case let .shadow(shadow, _, content):
            canvas.cast(shadow, of: content)
            Self.replay(content, on: canvas, dirtyRect: dirtyRect)
        }
    }
}

enum LoomInkTurn: Equatable {
    case none
    case vanished
    case turned(CGAffineTransform)

    init?(_ style: ElementStyle, frame: CGRect) {
        let x = style.scale * style.scaleX
        let y = style.scale * style.scaleY
        guard style.rotation != 0 || x != 1 || y != 1 else { self = .none; return }
        guard x.isFinite, y.isFinite, x != 0, y != 0 else { self = .vanished; return }
        guard !style.flipsForRightToLeft else { return nil }
        let unit = style.transformAnchor
        let anchor = CGPoint(x: frame.minX + frame.width * unit.x, y: frame.minY + frame.height * unit.y)
        self = .turned(CGAffineTransform(translationX: anchor.x, y: anchor.y).rotated(by: style.rotation * .pi / 180).scaledBy(x: x, y: y).translatedBy(x: -anchor.x, y: -anchor.y))
    }
}

struct LoomInkShadow: Equatable {
    private(set) var usesTheme = false
    private(set) var color: ColorRef?
    let radius: CGFloat
    let opacity: CGFloat
    let offset: CGSize
    private(set) var followsContent = false

    static func isNeeded(by style: ElementStyle) -> Bool { style.shadow > 0 || style.shadowStyle != .null }

    init?(_ style: ElementStyle) {
        guard !style.clip else { return nil }
        if case let .record(fields) = style.shadowStyle {
            func number(_ name: String) -> CGFloat? { fields[name]?.asDouble.map { CGFloat($0) } }
            radius = number("radius") ?? 6
            usesTheme = true
            color = ColorRef(fields["color"] ?? .null)
            opacity = min(max(number("opacity") ?? 0.18, 0), 1)
            offset = CGSize(width: number("x") ?? 0, height: number("y") ?? radius / 3)
            followsContent = !style.pathData.isEmpty || fields["path"] == .bool(false)
        } else {
            radius = style.shadow
            opacity = 0.18
            offset = CGSize(width: 0, height: radius / 3)
        }
        guard radius.isFinite, radius >= 0, offset.width.isFinite, offset.height.isFinite else { return nil }
    }

    func extent(of box: CGRect) -> CGRect {
        box.offsetBy(dx: offset.width, dy: offset.height).insetBy(dx: -3 * radius, dy: -3 * radius)
    }

    struct Raster: Equatable {
        let pixels: CGRect
        let area: CGRect
        let away: CGFloat
        let offset: CGSize
        let blur: CGFloat
    }

    func raster(of box: CGRect, scale: CGFloat) -> Raster? {
        guard scale > 0 else { return nil }
        let pixels = extent(of: box).applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let area = pixels.applying(CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
        guard LoomRuntimeLimits.isSane(area), LoomRuntimeLimits.bitmap(width: area.width, height: area.height, scale: scale) != nil else { return nil }
        let away = 2 * (area.width + abs(offset.width))
        return Raster(pixels: pixels, area: area, away: away, offset: CGSize(width: (away + offset.width) * scale, height: -offset.height * scale), blur: 2 * radius * scale)
    }
}

enum LoomInkPicture {
    static func deviceScale(_ device: CGAffineTransform) -> CGFloat { max(hypot(device.a, device.b), hypot(device.c, device.d)) }

    static func rasterScale(_ device: CGAffineTransform) -> CGFloat { max(1, (deviceScale(device) * 4).rounded(.up) / 4) }

    static func rect(pixels: CGSize, in bounds: CGRect, mode: String, imageScale: CGFloat) -> CGRect {
        switch mode {
        case "center": return LoomImageTransform.drawRect(CGSize(width: pixels.width / imageScale, height: pixels.height / imageScale), in: bounds, mode: mode)
        case "stretch", "resize", "fill", "aspectFill": return LoomImageTransform.drawRect(pixels, in: bounds, mode: mode)
        default: return LoomImageTransform.drawRect(pixels, in: bounds, mode: "fit")
        }
    }
}
