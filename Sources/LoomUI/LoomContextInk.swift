import Foundation
import LoomCore
import LoomCoreAnimationCA

private extension LoomCornerRadii {
    var equal: Bool { topLeading == topTrailing && topLeading == bottomLeading && topLeading == bottomTrailing }
}

public final class LoomContextInk {
    private enum Mask {
        case none
        case alpha([Paint])
    }

    private struct Gradient {
        enum Axis {
            case linear(CGPoint, CGPoint)
            case radial(CGPoint, CGSize)
        }

        let shape: Shape
        let gradient: CGGradient
        let axis: Axis

        func draw(in context: CGContext) {
            context.saveGState()
            shape.addClip(in: context)
            switch axis {
            case let .linear(start, end):
                context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            case let .radial(center, radii):
                if radii.width > 0, radii.height > 0 {
                    context.translateBy(x: center.x, y: center.y)
                    context.scaleBy(x: radii.width, y: radii.height)
                    context.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [.drawsAfterEndLocation])
                }
            }
            context.restoreGState()
        }
    }

    private struct Picture {
        let bounds: CGRect
        let mode: String
        let imageScale: CGFloat
        let clip: Shape?
        let image: (CGFloat) -> CGImage?

        func draw(in context: CGContext) {
            guard let image = image(LoomInkPicture.rasterScale(context.userSpaceToDeviceSpaceTransform)), image.width > 0, image.height > 0 else { return }
            let rect = LoomInkPicture.rect(pixels: CGSize(width: image.width, height: image.height), in: bounds, mode: mode, imageScale: imageScale)
            context.saveGState()
            if let clip {
                clip.addClip(in: context)
            }
            context.interpolationQuality = .high
            context.translateBy(x: rect.minX, y: rect.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
            context.restoreGState()
        }
    }

    private struct Shadow {
        let plan: LoomInkShadow
        let color: CGColor
        let caster: CGPath?

        func box(of content: [Paint]) -> CGRect { caster?.boundingBoxOfPath ?? Paint.box(of: content) }

        func draw(in context: CGContext, casting content: [Paint]) {
            let scale = LoomInkPicture.deviceScale(context.userSpaceToDeviceSpaceTransform)
            guard let raster = plan.raster(of: box(of: content), scale: scale),
                  let layer = LoomRasterSpace.context(width: Int(raster.pixels.width), height: Int(raster.pixels.height), space: LoomRasterSpace.sRGB) else { return }
            layer.translateBy(x: -raster.pixels.minX, y: raster.pixels.maxY)
            layer.scaleBy(x: scale, y: -scale)
            layer.setShadow(offset: raster.offset, blur: raster.blur, color: color)
            layer.translateBy(x: -raster.away, y: 0)
            if let caster {
                layer.addPath(caster)
                layer.fillPath()
            } else {
                layer.beginTransparencyLayer(auxiliaryInfo: nil)
                _ = LoomContextInk.drawing(in: layer, flipped: true) {
                    Paint.replay(content, on: Canvas(context: layer), dirtyRect: .infinite)
                }
                layer.endTransparencyLayer()
            }
            guard let image = layer.makeImage() else { return }
            context.saveGState()
            context.translateBy(x: raster.area.minX, y: raster.area.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: CGRect(origin: .zero, size: raster.area.size))
            context.restoreGState()
        }
    }

    private typealias Paint = LoomInkPlan<Canvas>

    private struct Canvas: LoomInkCanvas {
        typealias Shape = LoomContextInk.Shape
        typealias Item = LoomContextInk.Item
        typealias Shadow = LoomContextInk.Shadow

        let context: CGContext

        func save() { context.saveGState() }
        func restore() { context.restoreGState() }
        func concatenate(_ transform: CGAffineTransform) { context.concatenate(transform) }
        func clip(to shape: Shape) { shape.addClip(in: context) }
        func clip(to rect: CGRect) { context.clip(to: rect) }
        func clip(_ content: Item, to mask: Item) -> Bool {
            guard case .picture = content, case let .vector(outline) = mask else { return false }
            return outline.clip(in: context)
        }
        func beginLayer() { context.beginTransparencyLayer(auxiliaryInfo: nil) }
        func beginMask() {
            context.setBlendMode(.destinationIn)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        func endLayer() { context.endTransparencyLayer() }
        func draw(_ item: Item) { item.draw(in: context) }
        func cast(_ shadow: Shadow, of content: [Paint]) { shadow.draw(in: context, casting: content) }
    }

    private enum Item {
        case fill(Shape, CGColor)
        case stroke(CGPath, CGColor, CGFloat, Bool)
        case cutout(Shape, Bool, CGFloat)
        case vector(Vector)
        case text(LoomCoreTextBackend.Label, CGPoint)
        case line(LoomInkTextLine, Bool)
        case gradient(Gradient)
        case picture(Picture)

        func draw(in context: CGContext) {
            switch self {
            case let .cutout(shape, ellipse, opacity):
                context.saveGState()
                context.setBlendMode(opacity == 1 ? .copy : .destinationOut)
                context.setFillColor(gray: 0, alpha: opacity == 1 ? 0 : opacity)
                if ellipse { context.fillEllipse(in: shape.bounds) } else { shape.fill(in: context) }
                context.restoreGState()
            case let .fill(shape, color):
                context.setFillColor(color)
                shape.fill(in: context)
            case let .stroke(path, color, width, drawn):
                context.saveGState()
                if !drawn { context.setFlatness(LoomHostInk.defaultFlatness) }
                context.setLineWidth(width)
                context.setLineJoin(.miter)
                context.setLineCap(.butt)
                context.setMiterLimit(10)
                context.setLineDash(phase: 0, lengths: [])
                context.setStrokeColor(color)
                context.beginPath()
                context.addPath(path)
                context.strokePath()
                context.restoreGState()
            case let .vector(vector):
                vector.draw(in: context)
            case let .text(text, origin):
                text.draw(at: origin)
            case let .line(line, smooth):
                context.saveGState()
                let matrix = context.textMatrix
                let position = context.textPosition
                let smoothing = smooth || abs(context.userSpaceToDeviceSpaceTransform.d) == 1
                context.setAllowsFontSubpixelPositioning(true)
                context.setShouldSubpixelPositionFonts(true)
                context.setAllowsAntialiasing(true)
                context.setShouldAntialias(true)
                context.setAllowsFontSmoothing(smoothing)
                context.setShouldSmoothFonts(smoothing)
                context.translateBy(x: line.origin.x, y: line.origin.y)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                context.textPosition = .zero
                line.draw(in: context)
                context.textMatrix = matrix
                context.textPosition = position
                context.restoreGState()
            case let .gradient(gradient):
                gradient.draw(in: context)
            case let .picture(picture):
                picture.draw(in: context)
            }
        }
    }

    private struct Vector {
        let path: CGPath
        let fill: CGColor?
        let stroke: CGColor?
        let width: CGFloat
        let lineCap: CGLineCap
        let lineJoin: CGLineJoin
        let fillRule: CGPathFillRule
        var blend = CGBlendMode.normal

        func clip(in context: CGContext) -> Bool {
            guard blend == .normal, (fill == nil) != (stroke == nil), (fill ?? stroke)?.alpha == 1 else { return false }
            context.beginPath()
            context.addPath(path)
            guard stroke != nil else {
                context.clip(using: fillRule)
                return true
            }
            context.setLineWidth(width)
            context.setLineCap(lineCap)
            context.setLineJoin(lineJoin)
            context.setMiterLimit(10)
            context.setLineDash(phase: 0, lengths: [])
            context.replacePathWithStrokedPath()
            context.clip()
            return true
        }

        func draw(in context: CGContext) {
            context.saveGState()
            context.setBlendMode(blend)
            context.beginPath()
            context.addPath(path)
            if let fill { context.setFillColor(fill) }
            if let stroke {
                context.setStrokeColor(stroke)
                context.setLineWidth(width)
                context.setLineCap(lineCap)
                context.setLineJoin(lineJoin)
                context.setMiterLimit(10)
                context.setLineDash(phase: 0, lengths: [])
            }
            let evenOdd = fillRule == .evenOdd
            switch (fill, stroke) {
            case (.some, .some): context.drawPath(using: evenOdd ? .eoFillStroke : .fillStroke)
            case (.some, .none): context.fillPath(using: fillRule)
            case (.none, .some): context.strokePath()
            case (.none, .none): break
            }
            context.restoreGState()
        }
    }

    private struct Shape {
        let bounds: CGRect
        let path: LoomHostInk.BezierShape?
        let outline: CGPath?
        let drawn: Bool
        let circular: Bool

        init(_ frame: CGRect, radius: CGFloat, ellipse: Bool, corners: Value = .null) {
            bounds = frame
            let corners = LoomCornerRadii(corners, fallback: radius)
            drawn = corners?.drawn == true
            circular = !ellipse && corners?.masked == true && corners?.equal == true
            if circular, let corners {
                path = nil
                let r = corners.topLeading
                outline = CGPath(roundedRect: frame, cornerWidth: r, cornerHeight: r, transform: nil)
            } else if ellipse {
                path = .oval(in: frame)
                outline = nil
            } else if let radii = corners, drawn || (!radii.continuous && !radii.masked && !radii.equal) {
                path = nil
                outline = radii.path(frame)
            } else {
                path = radius > 0 ? .roundedRect(frame, radius: radius) : nil
                outline = nil
            }
        }

        func fill(in context: CGContext) {
            if let outline {
                context.saveGState()
                if !drawn && !circular { context.setFlatness(LoomHostInk.defaultFlatness) }
                context.beginPath()
                context.addPath(outline)
                if drawn {
                    context.beginTransparencyLayer(in: bounds, auxiliaryInfo: nil)
                    context.clip()
                    context.fill(bounds)
                    context.endTransparencyLayer()
                } else {
                    context.fillPath()
                }
                context.restoreGState()
            } else if let path {
                path.fill()
            } else {
                context.fill(bounds)
            }
        }

        func addClip(in context: CGContext) {
            if let outline {
                if !drawn && !circular { context.setFlatness(LoomHostInk.defaultFlatness) }
                context.beginPath()
                context.addPath(outline)
                context.clip()
            } else if let path {
                path.addClip()
            } else {
                context.clip(to: bounds)
            }
        }
    }

    private struct TextSources {
        let font: (FontSpec) -> LoomFont?
        let labels: [String: LoomCoreTextBackend.Label]
    }

    final class DisplayList {
        private var operations: [Paint]?

        func prepare(root: Element, theme: LoomTheme, fonts: [String: LoomFont] = [:]) {
            prepare(root: root, theme: theme, font: { spec in spec.style.flatMap { fonts[$0] } })
        }

        func prepare(root: Element, theme: LoomTheme, labels: [String: LoomCoreTextBackend.Label] = [:], font: @escaping (FontSpec) -> LoomFont?) {
            operations = LoomContextInk.paint(root, origin: .zero, theme: theme, fonts: TextSources(font: font, labels: labels))
        }

        func snapshot() -> DisplayList? {
            guard let operations else { return nil }
            let result = DisplayList()
            result.operations = operations
            return result
        }

        func image(in bounds: CGRect, scale: CGFloat, space: CGColorSpace, over previous: CGImage? = nil) -> CGImage? {
            guard scale > 0, LoomRuntimeLimits.isSane(bounds), space.model == .rgb,
                  let pixels = LoomRuntimeLimits.bitmap(width: bounds.width, height: bounds.height, scale: scale) else { return nil }
            if let previous, previous.width != pixels.width || previous.height != pixels.height { return nil }
            guard let context = LoomRasterSpace.context(width: pixels.width, height: pixels.height, space: space) else { return nil }
            if let previous {
                context.setBlendMode(.copy)
                context.draw(previous, in: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))
                context.setBlendMode(.normal)
            }
            context.translateBy(x: 0, y: CGFloat(pixels.height))
            context.scaleBy(x: scale, y: -scale)
            context.translateBy(x: -bounds.minX, y: -bounds.minY)
            guard draw(in: context, dirtyRect: bounds, flipped: true) else { return nil }
            return context.makeImage()
        }

        @discardableResult
        func draw(in context: CGContext, dirtyRect: CGRect, flipped: Bool? = nil) -> Bool {
            guard let operations else { return false }
            return LoomContextInk.drawing(in: context, flipped: flipped) {
                Paint.replay(operations, on: Canvas(context: context), dirtyRect: dirtyRect)
            }
        }
    }

    static func drawing(in context: CGContext, flipped: Bool?, _ body: () -> Void) -> Bool {
        LoomHostInk.drawing(in: context, flipped: flipped, body)
    }

    private static func label(_ style: ElementStyle, font: LoomFont, color: CGColor? = nil) -> LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(style.text, font: font, color: color, kern: style.kerning != 0 ? style.kerning : nil)
    }

    private static func readsMarkdown(_ style: ElementStyle) -> Bool {
        if style.markdown.isEmpty { return false }
        if style.markdown == LoomRichMarkdown.mode { return LoomRichMarkdown.parse(style.text).string != style.text }
        return LoomMarkdown.parse(style.text, bold: style.markdown != LoomMarkdown.linksOnly).string != style.text
    }

    private final class InkMeasurer: TextMeasurer {
        let system: TextSystem

        init(_ system: TextSystem) {
            self.system = system
        }

        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            guard element.style.lineLimit == 1 else { return system.measureText(element, maxWidth: maxWidth) }
            let text = LoomContextInk.label(element.style, font: system.cachedFont(element.effectiveFont))
            return text.singleLine(maxWidth: min(maxWidth, .greatestFiniteMagnitude))?.size ?? .zero
        }

        func imageSize(_ element: Element) -> CGSize { system.imageSize(element) }
        func firstBaseline(_ element: Element) -> CGFloat? { system.firstBaseline(element) }
        func textBrokeLines(_ element: Element) -> Bool? { system.textBrokeLines(element) }
    }

    private let runtime: LoomRuntime
    private let textSystem = TextSystem(theme: .light)
    private lazy var layout = LayoutEngine(measurer: InkMeasurer(textSystem))
    private let displayList = DisplayList()

    public convenience init(document: Document) {
        self.init(document: document, trust: .app)
    }

    public init(document: Document, trust: LoomTrust) {
        LoomAccessibilityDisplay.installMotionSource()
        runtime = LoomRuntime(document: document, libraries: .standard, trust: trust)
        layout.fractionalFrames = true
    }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme) {
        prepare(state: state, size: size, theme: theme, fonts: [:])
    }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme, images: [String: CGImage], labels: [String: LoomCoreTextBackend.Label] = [:]) {
        guard !images.isEmpty else { return prepare(state: state, size: size, theme: theme, fonts: [:], labels: labels) }
        var resolved = theme
        resolved.contextImages = images
        resolved.images = { images[$0] ?? theme.images?($0) }
        prepare(state: state, size: size, theme: resolved, fonts: [:], labels: labels)
    }

    public func prepare(state: [String: Value], size: CGSize, theme: LoomTheme, fonts: [String: LoomFont], labels: [String: LoomCoreTextBackend.Label] = [:]) {
        for (name, value) in state { runtime.set(name, value) }
        _ = runtime.flush()
        var resolved = theme
        if !fonts.isEmpty { resolved.nativeFonts.merge(fonts) { _, override in override } }
        let refonts = !textSystem.theme.sameFonts(resolved)
        for element in textSystem.themedImagesResized(under: resolved) { element.invalidateLayout() }
        textSystem.theme = resolved
        if refonts {
            textSystem.reset()
            runtime.invalidateAllLayout()
        }
        layout.layout(runtime.root, in: size)
        let textSystem = textSystem
        displayList.prepare(root: runtime.root, theme: resolved, labels: labels, font: { textSystem.cachedFont($0) })
    }

    public var size: CGSize { runtime.root.frame.size }

    public func attachmentImage() -> LoomImage? {
        guard let operations = displayList.snapshot(), size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite else { return nil }
        return LoomHostInk.flippedImage(size: size) { context, rect in
            operations.draw(in: context, dirtyRect: rect)
        }
    }

    public struct Geometry {
        public let frame: CGRect
        public let topLeading: CGFloat
        public let topTrailing: CGFloat
        public let bottomLeading: CGFloat
        public let bottomTrailing: CGFloat
    }

    public func geometry(of id: String) -> Geometry? {
        func find(_ element: Element, origin: CGPoint) -> Geometry? {
            let style = element.style
            guard !style.hidden else { return nil }
            let frame = element.frame.offsetBy(dx: origin.x + style.offsetX, dy: origin.y + style.offsetY)
            if style.id == id {
                let radius = style.cornerRadius
                let corners = LoomCornerRadii(style.corners, fallback: radius)
                let limit = max(0, min(frame.width, frame.height) / 2)
                return Geometry(frame: frame, topLeading: min(limit, corners?.topLeading ?? radius), topTrailing: min(limit, corners?.topTrailing ?? radius),
                                bottomLeading: min(limit, corners?.bottomLeading ?? radius), bottomTrailing: min(limit, corners?.bottomTrailing ?? radius))
            }
            for child in element.children {
                if let result = find(child, origin: element.kind.isTransparent ? origin : frame.origin) { return result }
            }
            return nil
        }
        return find(runtime.root, origin: .zero)
    }

    public func renderedImage(scale: CGFloat, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        displayList.image(in: CGRect(origin: .zero, size: size), scale: scale, space: colorSpace)
    }

    public func renderedImage(scale: CGFloat, colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB(), over previous: CGImage?) -> CGImage? {
        displayList.image(in: CGRect(origin: .zero, size: size), scale: scale, space: colorSpace, over: previous)
    }

    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect) -> Bool {
        displayList.draw(in: context, dirtyRect: dirtyRect)
    }

    @discardableResult
    public func draw(in context: CGContext, dirtyRect: CGRect, flipped: Bool) -> Bool {
        displayList.draw(in: context, dirtyRect: dirtyRect, flipped: flipped)
    }

    private static func paint(_ element: Element, origin: CGPoint, theme: LoomTheme, fonts: TextSources) -> [Paint]? {
        let style = element.style
        if style.hidden { return [] }
        let frame = element.frame.offsetBy(dx: origin.x + style.offsetX, dy: origin.y + style.offsetY)
        guard let turn = LoomInkTurn(style, frame: frame) else { return nil }
        guard turn != .vanished else { return [] }
        return unrotated(element, origin: origin, theme: theme, fonts: fonts).map { Paint.turning($0, by: turn) }
    }

    private static func unrotated(_ element: Element, origin: CGPoint, theme: LoomTheme, fonts: TextSources) -> [Paint]? {
        let style = element.style
        guard style.opacity == 1,
              style.rotation3D == .null,
              style.shader == .null else { return nil }
        let shadowed = LoomInkShadow.isNeeded(by: style)
        if element.kind.isTransparent {
            guard style.gradient == .null, style.mask == .null, !shadowed else { return nil }
            return children(element, origin: origin, theme: theme, fonts: fonts)
        }
        let frame = element.frame.offsetBy(dx: origin.x + style.offsetX, dy: origin.y + style.offsetY)
        guard style.mask != .null else {
            guard let content = unmasked(element, frame: frame, theme: theme, fonts: fonts) else { return nil }
            return shadowed ? shadow(element, frame: frame, theme: theme, content: content) : content
        }
        guard !shadowed, !style.preventsCapture, let content = unmasked(element, frame: frame, theme: theme, fonts: fonts),
              let mask = mask(element, frame: frame, theme: theme, fonts: fonts) else { return nil }
        switch mask {
        case .none: return content
        case let .alpha(paints): return Paint.masking(content, with: paints, in: frame)
        }
    }

    private static func shadow(_ element: Element, frame: CGRect, theme: LoomTheme, content: [Paint]) -> [Paint]? {
        let style = element.style
        guard let plan = LoomInkShadow(style) else { return nil }
        let color = plan.usesTheme ? theme.color(plan.color, default: "black") : LoomTheme.rgb(0)
        guard let tinted = color.copy(alpha: color.alpha * plan.opacity) else { return nil }
        var caster: CGPath?
        if !plan.followsContent {
            let radii = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
            if let radii, radii.masked || !radii.equal { return nil }
            let corner = element.kind == .circle ? min(frame.width, frame.height) / 2 : radii?.topLeading ?? style.cornerRadius
            let width = max(0, min(corner, frame.width / 2)), height = max(0, min(corner, frame.height / 2))
            caster = CGPath(roundedRect: frame, cornerWidth: width, cornerHeight: height, transform: nil)
        }
        let shadow = Shadow(plan: plan, color: tinted, caster: caster)
        return Paint.shadowing(content, with: shadow, reaching: plan.extent(of: shadow.box(of: content)))
    }

    private static func mask(_ element: Element, frame bounds: CGRect, theme: LoomTheme, fonts: TextSources) -> Mask? {
        let mask = element.style.mask
        let black = CGColor.black
        let shape: String
        switch mask {
        case .string("content"):
            var operations: [Paint] = []
            for child in element.children where child.style.maskContent {
                guard let childPaint = paint(child, origin: bounds.origin, theme: theme, fonts: fonts) else { return nil }
                operations.append(contentsOf: childPaint)
            }
            return .alpha(operations)
        case LoomRasterSpace.group, LoomRasterSpace.thumb, .string("shimmer"), .string("pending"), .string("thinking"):
            return nil
        case let .string(name): shape = name
        case let .record(r):
            if let data = r["path"]?.asString {
                guard let source = LoomPathData.path(data) else { return Mask.none }
                var transform = CGAffineTransform(translationX: bounds.minX, y: bounds.minY)
                let outline = LoomEffects.outline(r)
                guard let path = (outline?.path(around: source) ?? source).copy(using: &transform) else { return nil }
                let width = outline == nil ? max(0, LoomEffects.number(r["stroke"]) ?? 0) : 0
                let cap = LoomSurfaceValues.lineCap(r["cap"]?.asString ?? "")
                let join = LoomSurfaceValues.lineJoin(r["join"]?.asString ?? "")
                let lineCap: CGLineCap = cap == .round ? .round : cap == .square ? .square : .butt
                let lineJoin: CGLineJoin = join == .round ? .round : join == .bevel ? .bevel : .miter
                return .alpha([.item(.vector(Vector(path: path, fill: width > 0 ? nil : black, stroke: width > 0 ? black : nil,
                                       width: width, lineCap: lineCap, lineJoin: lineJoin,
                                       fillRule: r["fillRule"]?.asString == "evenOdd" ? .evenOdd : .winding)), bounds)])
            }
            if let name = r["image"]?.text {
                guard r["slice"] == nil else { return nil }
                guard let image = theme.images?(name) else { return Mask.none }
                return .alpha([.item(.picture(Picture(bounds: bounds, mode: "", imageScale: 1, clip: nil, image: { _ in image })), bounds)])
            }
            shape = r["value"]?.text ?? ""
        default: return Mask.none
        }
        switch shape {
        case "circle":
            let side = min(bounds.width, bounds.height)
            return .alpha([fill(Shape(CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side), radius: 0, ellipse: true), black)])
        case "capsule":
            return .alpha([fill(Shape(bounds, radius: min(bounds.width, bounds.height) / 2, ellipse: false), black)])
        default:
            return Mask.none
        }
    }

    private static func unmasked(_ element: Element, frame: CGRect, theme: LoomTheme, fonts: TextSources) -> [Paint]? {
        let style = element.style
        if element.kind == .image {
            return image(element, frame: frame, theme: theme)
        }
        if !style.pathData.isEmpty {
            guard element.children.isEmpty, !style.clip, style.gradient == .null else { return nil }
            return vector(frame, style: style, theme: theme)
        }
        if element.kind == .text {
            guard style.gradient == .null, element.children.isEmpty, !style.clip, style.background == nil, style.borderWidth == 0,
                  let font = fonts.font(element.effectiveFont) else { return nil }
            let color = theme.color(element.effectiveForeground, default: "text")
            if !style.id.isEmpty, let source = fonts.labels[style.id] {
                let label = source.replacingForeground(color)
                return [.item(.text(label, frame.origin), CGRect(origin: frame.origin, size: label.size))]
            }
            guard style.spans.isNull, !style.strikethrough, !style.underline, !readsMarkdown(style) else { return nil }
            let text = label(style, font: font, color: color)
            if style.lineLimit == 1 {
                let flush: CGFloat = style.textAlign == .end ? 1 : style.textAlign == .center ? 0.5 : 0
                guard let inkLine = LoomInkTextLine(label: text, frame: frame, flush: flush) else { return [] }
                return [.item(.line(inkLine, style.smoothFonts), frame)]
            }
            let size = text.size
            guard size.width <= frame.width + 1 || frame.height < size.height * 1.5 else { return nil }
            return [.item(.text(text, frame.origin), CGRect(origin: frame.origin, size: size))]
        }
        switch element.kind {
        case .rect, .circle, .zstack, .vstack, .hstack, .spacer: break
        default: return nil
        }
        let ellipse = element.kind == .circle
        let shape = Shape(frame, radius: style.cornerRadius, ellipse: ellipse, corners: style.corners)
        guard let content = children(element, origin: frame.origin, theme: theme, fonts: fonts) else { return nil }
        if style.blend == "destinationOut" {
            guard element.kind == .rect || ellipse, content.isEmpty, style.gradient == .null, style.borderWidth == 0,
                  let color = theme.colorOrNil(style.background ?? style.foreground) else { return nil }
            return [.item(.cutout(shape, ellipse, color.alpha), shape.bounds)]
        }
        var operations: [Paint] = []
        if style.gradient != .null {
            guard let gradient = gradient(style.gradient, shape: shape, theme: theme) else { return nil }
            operations.append(.item(.gradient(gradient), shape.bounds))
        } else if let color = theme.colorOrNil(style.background ?? (element.kind == .rect || ellipse ? style.foreground : nil)) {
            operations.append(fill(shape, color))
        }
        if !content.isEmpty {
            if style.clip {
                operations.append(.clip(shape, shape.bounds, content))
            } else {
                operations.append(contentsOf: content)
            }
        }
        if style.borderWidth > 0 {
            guard element.kind == .rect, style.borderSides == .null, style.dash == .null,
                  let stroke = border(frame, style: style, theme: theme) else { return nil }
            operations.append(stroke)
        }
        return operations
    }

    private static func fill(_ shape: Shape, _ color: CGColor) -> Paint { .item(.fill(shape, color), shape.bounds) }

    private static func gradient(_ value: Value, shape: Shape, theme: LoomTheme) -> Gradient? {
        guard case let .record(g) = value, case let .list(items)? = g["colors"], !items.isEmpty,
              (g["space"]?.asString ?? "").isEmpty else { return nil }
        let type = g["type"]?.text ?? "linear"
        guard type == "linear" || type == "radial" else { return nil }
        let resolved = items.map { theme.color(ColorRef($0), default: "clear") }
        let colors = resolved.count == 1 ? [resolved[0], resolved[0]] : resolved
        var locations: [CGFloat]?
        if case let .list(stops)? = g["stops"] ?? g["locations"], stops.count == items.count, items.count > 1 {
            locations = stops.map { CGFloat($0.asDouble ?? 0) }
        }
        guard let made = CGGradient(colorsSpace: LoomRasterSpace.sRGB, colors: colors as CFArray, locations: locations) else { return nil }
        let box = shape.bounds
        func point(_ unit: CGPoint) -> CGPoint { CGPoint(x: box.minX + unit.x * box.width, y: box.minY + unit.y * box.height) }
        if type == "radial" {
            let (center, edge) = LoomEffects.radialPoints(g)
            let radii = CGSize(width: abs(edge.x - center.x) * box.width, height: abs(edge.y - center.y) * box.height)
            return Gradient(shape: shape, gradient: made, axis: .radial(point(center), radii))
        }
        let start: CGPoint, end: CGPoint
        if let a = LoomEffects.unitPoint(g["start"]), let b = LoomEffects.unitPoint(g["end"]) {
            (start, end) = (a, b)
        } else {
            (start, end) = LoomEffects.gradientPoints(angle: LoomEffects.number(g["angle"]) ?? 90)
        }
        return Gradient(shape: shape, gradient: made, axis: .linear(point(start), point(end)))
    }

    private static func image(_ element: Element, frame: CGRect, theme: LoomTheme) -> [Paint]? {
        let style = element.style
        let mode = style.contentMode
        guard element.children.isEmpty, style.gradient == .null, style.borderWidth == 0, style.checkmark.isEmpty,
              !mode.hasPrefix("slice"), !mode.hasPrefix("nine"), !mode.hasPrefix("viewport") else { return nil }
        let shape = Shape(frame, radius: style.cornerRadius, ellipse: false, corners: style.corners)
        var operations: [Paint] = []
        if let color = theme.colorOrNil(style.background) { operations.append(fill(shape, color)) }
        guard !style.image.isEmpty, frame.width > 0, frame.height > 0 else { return operations }
        let clips = style.cornerRadius > 0 || style.clip || ImageLayer.clips(mode)
        let size = frame.size
        let input = theme.contextImages?[style.image]
        let picture = Picture(bounds: frame, mode: mode, imageScale: theme.resolvedImageScale(fallback: 2), clip: clips ? shape : nil) { scale in
            guard let input else { return ImageLayer.image(for: element, size: size, theme: theme, scale: scale) }
            let source = style.linearGray ? LoomLinearGray.image(input) : input
            guard let tint = ImageLayer.ownTint(element, theme: theme) else { return source }
            return ImageLayer.tinted(source, tint, grey: style.greyTint)
        }
        operations.append(.item(.picture(picture), frame))
        return operations
    }

    private static func vector(_ frame: CGRect, style: ElementStyle, theme: LoomTheme) -> [Paint]? {
        guard style.stroke == .null, style.dash == .null,
              let source = LoomPathData.path(style.pathData) else { return nil }
        var transform = LoomEffects.pathTransform(source, in: CGRect(origin: .zero, size: frame.size), style: style)
        transform.tx += frame.minX
        transform.ty += frame.minY
        guard let path = source.copy(using: &transform) else { return nil }
        let fill = theme.colorOrNil(style.background ?? style.foreground)
        let width = style.borderWidth
        let stroke = width > 0 ? theme.color(style.borderColor, default: "separator") : nil
        guard fill != nil || stroke != nil else { return [] }
        let lineCap: CGLineCap = style.lineCap == "round" ? .round : style.lineCap == "square" ? .square : .butt
        let lineJoin: CGLineJoin = style.lineJoin == "round" ? .round : style.lineJoin == "bevel" ? .bevel : .miter
        let bounds = stroke == nil ? path.boundingBoxOfPath
            : path.copy(strokingWithWidth: width, lineCap: lineCap, lineJoin: lineJoin, miterLimit: 10).boundingBoxOfPath
        return [.item(.vector(Vector(path: path, fill: fill, stroke: stroke, width: width, lineCap: lineCap,
                                     lineJoin: lineJoin, fillRule: style.fillRule == "evenOdd" ? .evenOdd : .winding,
                                     blend: style.blend == "destinationOut" ? .destinationOut : style.blend == "copy" ? .copy : .normal)), bounds)]
    }

    private static func border(_ frame: CGRect, style: ElementStyle, theme: LoomTheme) -> Paint? {
        let width = style.borderWidth
        let inset = width / 2
        let strokeFrame = frame.insetBy(dx: inset, dy: inset)
        let color = theme.color(style.borderColor, default: "separator")
        let path: CGPath
        let radii = LoomCornerRadii(style.corners, fallback: style.cornerRadius)
        if let corners = radii, !corners.drawn || !corners.equal {
            guard !corners.continuous, !corners.masked else { return nil }
            path = corners.path(frame, inset: inset)
        } else {
            let radius = max(0, min((radii?.topLeading ?? style.cornerRadius) - inset, min(strokeFrame.width, strokeFrame.height) / 2))
            path = radius > 0
                ? CGPath(roundedRect: strokeFrame, cornerWidth: radius, cornerHeight: radius, transform: nil)
                : CGPath(rect: strokeFrame, transform: nil)
        }
        return .item(.stroke(path, color, width, radii?.drawn == true), frame)
    }

    private static func children(_ element: Element, origin: CGPoint, theme: LoomTheme, fonts: TextSources) -> [Paint]? {
        var operations: [Paint] = []
        for child in element.children where !child.style.maskContent {
            guard let childPaint = paint(child, origin: origin, theme: theme, fonts: fonts) else { return nil }
            operations.append(contentsOf: childPaint)
        }
        return operations
    }
}

extension LoomView {
    public func artworkImage(source: String, scale: CGFloat) -> CGImage? {
        guard scale > 0, let artwork = element(id: source) else { return nil }
        let bounds = artwork.frame.offsetBy(dx: artwork.style.offsetX, dy: artwork.style.offsetY)
        let display = LoomContextInk.DisplayList()
        display.prepare(root: artwork, theme: theme, font: { [theme] in theme.font($0) })
        return display.image(in: bounds, scale: scale, space: LoomRasterSpace.sRGB)
    }

    public func artworkMask(source: String, placement: String) -> CALayer? {
        guard let guide = element(id: placement) else { return nil }
        let frame = guide.frame.offsetBy(dx: guide.style.offsetX, dy: guide.style.offsetY)
        guard frame.width > 0, frame.height > 0, frame.width.isFinite, frame.height.isFinite,
              frame.midX.isFinite, frame.midY.isFinite, let image = artworkImage(source: source, scale: 1) else { return nil }
        let mask = CALayer()
        mask.contents = image
        mask.frame = frame
        return mask
    }
}
