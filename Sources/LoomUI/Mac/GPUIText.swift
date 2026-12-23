#if (DEBUG || LOOM_BENCH) && os(macOS)
import LoomCore

final class GPUIGlyph {
    let resource = GPUIMirrorResources.makeHandle()
    let width: Int
    let height: Int
    let left: Int
    let top: Int
    let pixels: [UInt8]
    let colored: Bool
    let reusable: Bool
    fileprivate var countedBy: UInt64 = 0

    private init?(width wide: Int, height tall: Int, left: Int, top: Int, colored: Bool, reusable: Bool, draw: (CGContext) -> Void) {
        guard wide > 0, tall > 0, max(wide, tall) <= GPUIText.maximumMask,
              let context = CGContext(data: nil, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: wide * 4, space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra) else { return nil }
        draw(context)
        guard let drawn = context.makeImage()?.dataProvider?.data as Data? else { return nil }
        let bytes = [UInt8](drawn)
        guard bytes.count >= wide * tall * 4 else { return nil }
        var minX = wide, maxX = -1, minY = tall, maxY = -1
        for y in 0 ..< tall {
            for x in 0 ..< wide where bytes[(y * wide + x) * 4 + 3] != 0 {
                minX = min(minX, x)
                maxX = max(maxX, x)
                minY = min(minY, y)
                maxY = y
            }
        }
        guard maxX >= 0 else { return nil }
        (minX, minY, maxX, maxY) = (max(0, minX - 1), max(0, minY - 1), min(wide - 1, maxX + 1), min(tall - 1, maxY + 1))
        width = maxX - minX + 1
        height = maxY - minY + 1
        self.left = left + minX
        self.top = top + minY
        self.colored = colored
        self.reusable = reusable && width * height <= GPUIText.spareMask
        var pixels: [UInt8] = []
        pixels.reserveCapacity(colored ? width * height * 4 : (width * height + 3) & ~3)
        for y in minY ... maxY {
            if colored {
                pixels.append(contentsOf: bytes[(y * wide + minX) * 4 ..< (y * wide + maxX + 1) * 4])
            } else {
                for x in minX ... maxX { pixels.append(bytes[(y * wide + x) * 4 + 3]) }
            }
        }
        while pixels.count % 4 != 0 { pixels.append(0) }
        self.pixels = pixels
    }

    convenience init?(_ glyph: CGGlyph, box: CGRect, font: GPUIRasterFont, scale: CGFloat, origin: CGPoint, ink: CGColor, smooth: Bool, colored: Bool) {
        guard !box.isEmpty, !box.isInfinite, max(box.width, box.height) * scale <= CGFloat(GPUIText.maximumGlyph) else { return nil }
        let across = InkPixelSpan(from: box.minX * scale + origin.x, to: box.maxX * scale + origin.x, pad: 3)
        let up = InkPixelSpan(from: box.minY * scale + origin.y, to: box.maxY * scale + origin.y, pad: 3)
        let left = across.start, bottom = up.start, wide = across.length, tall = up.length
        self.init(width: wide, height: tall, left: left, top: -tall - bottom, colored: colored, reusable: true) { context in
            context.translateBy(x: 0, y: CGFloat(tall))
            context.scaleBy(x: scale, y: -scale)
            TextBox.configureGlyphDrawing(in: context, smooth: smooth)
            context.textPosition = CGPoint(x: (CGFloat(-left) + origin.x) / scale, y: (CGFloat(tall + bottom) - origin.y) / scale)
            context.setFillColor(ink)
            font.draw(glyph, in: context)
        }
    }

    convenience init?(run glyphs: [CGGlyph], positions: [CGPoint], font: GPUIRasterFont, at origin: CGPoint, covering spots: ArraySlice<GPUIText.Spot>, scale: CGFloat, ink: CGColor, smooth: Bool) {
        let left = spots.map(\.x).min() ?? 0, top = spots.map(\.y).min() ?? 0
        let right = spots.map { $0.x + $0.glyph.width }.max() ?? 0, bottom = spots.map { $0.y + $0.glyph.height }.max() ?? 0
        guard let first = spots.first else { return nil }
        self.init(width: right - left, height: bottom - top, left: left - first.x, top: top - first.y, colored: false, reusable: true) { context in
            context.translateBy(x: CGFloat(-left), y: CGFloat(bottom))
            context.scaleBy(x: scale, y: -scale)
            TextBox.configureGlyphDrawing(in: context, smooth: smooth)
            context.textPosition = origin
            context.setFillColor(ink)
            font.draw(glyphs, positions: positions, in: context)
        }
    }

    func touches(_ other: GPUIGlyph, dx: Int, dy: Int) -> Bool {
        let minX = max(1, dx + 1), maxX = min(width, dx + other.width) - 1, minY = max(1, dy + 1), maxY = min(height, dy + other.height) - 1
        guard minX < maxX, minY < maxY else { return false }
        for y in minY ..< maxY {
            for x in minX ..< maxX where pixels[y * width + x] != 0 && other.pixels[(y - dy) * other.width + x - dx] != 0 { return true }
        }
        return false
    }

    convenience init?(_ figure: GPUIFigureKey) {
        let area = figure.rects.reduce(CGRect.null) { $0.union($1) }
        guard !area.isNull, !area.isEmpty, !area.isInfinite else { return nil }
        let across = InkPixelSpan(from: area.minX * figure.scale, to: area.maxX * figure.scale, pad: 1)
        let down = InkPixelSpan(from: area.minY * figure.scale, to: area.maxY * figure.scale, pad: 1)
        let left = across.start, top = down.start, wide = across.length, tall = down.length
        self.init(width: wide, height: tall, left: left, top: top, colored: false, reusable: true) { context in
            context.translateBy(x: CGFloat(-left), y: CGFloat(tall + top))
            if let visible = figure.visible { context.clip(to: CGRect(x: visible.minX, y: -visible.maxY, width: visible.width, height: visible.height)) }
            context.scaleBy(x: figure.scale, y: -figure.scale)
            let shape: LoomBackgroundFigure = figure.radius.map { .rounded(figure.rects[0], radius: $0) } ?? .block(figure.rects)
            shape.fill(CGColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: 1), fills: LoomTextFills(onEmptyCanvas: true), in: context)
        }
    }
}

struct GPUIFigureKey: Hashable {
    let rects: [CGRect]
    let radius: CGFloat?
    let scale: CGFloat
    let visible: CGRect?
    private static var masks: [GPUIFigureKey: GPUIGlyph?] = [:]

    static func spot(_ figure: LoomBackgroundFigure, at offset: CGPoint, in canvas: CGSize, scale: CGFloat, color: UInt32) -> GPUIText.Spot? {
        let rects: [CGRect]
        var radius: CGFloat?
        switch figure {
        case let .rounded(rect, corner): (rects, radius) = ([rect], corner)
        case let .pill(rect): rects = [rect]
        case let .block(lines): rects = lines
        }
        guard let first = rects.first, first.minX.isFinite, first.minY.isFinite else { return nil }
        func whole(_ value: CGFloat) -> CGFloat { (value * scale).rounded(.down) / scale }
        let x = whole(first.minX + offset.x), y = whole(first.minY + offset.y)
        guard abs(x) < 1e6, abs(y) < 1e6 else { return nil }
        func snapped(_ value: CGFloat) -> CGFloat { (value * 4096).rounded() / 4096 }
        let placed = rects.map { CGRect(x: snapped($0.minX + offset.x - x), y: snapped($0.minY + offset.y - y), width: snapped($0.width), height: snapped($0.height)) }
        let column = (x * scale).rounded(), row = (y * scale).rounded()
        let area = placed.reduce(CGRect.null) { $0.union($1) }.applying(CGAffineTransform(scaleX: scale, y: scale)).integral
        let window = CGRect(x: -column, y: -row, width: canvas.width, height: canvas.height)
        let key = GPUIFigureKey(rects: placed, radius: radius, scale: scale, visible: window.contains(area) ? nil : area.intersection(window))
        if masks[key] == nil {
            if masks.count >= 1024 { masks.removeAll() }
            masks[key] = .some(GPUIGlyph(key))
        }
        guard case let mask?? = masks[key] else { return nil }
        return GPUIText.Spot(glyph: mask, x: Int(column) + mask.left, y: Int(row) + mask.top, color: color)
    }
}

final class GPUIGlyphFace {
    struct Key: Hashable {
        let font: GPUIRasterFont.Identity
        let scale: CGFloat
        let ink: UInt32
    }

    let steps: CGFloat
    private let font: GPUIRasterFont
    private let scale: CGFloat
    let ink: CGColor
    let smooth: Bool
    let colored: Bool
    private var glyphs: [UInt32: GPUIGlyph?] = [:]
    private static var faces: [Key: GPUIGlyphFace] = [:]
    private static var drawn = 0
    static let limit = 8192

    private init(_ font: GPUIRasterFont, scale: CGFloat, ink: CGColor?) {
        self.font = font
        self.scale = scale
        self.ink = ink ?? CGColor.loomSRGB(red: 1, green: 1, blue: 1, alpha: 1)
        smooth = ink != nil
        colored = font.hasColorGlyphs
        let size = font.size * scale
        steps = min(5, (100 / 3 / max(1, size)).rounded(.down) + 1)
    }

    static func face(_ font: GPUIRasterFont, scale: CGFloat, color: UInt32, smooth: Bool) -> GPUIGlyphFace {
        let key = Key(font: font.identity, scale: scale, ink: smooth ? color | 0xFF : 0)
        if let face = faces[key] { return face }
        let face = GPUIGlyphFace(font, scale: scale, ink: smooth ? GPUIColor.unpacked(key.ink) : nil)
        if drawn > limit {
            faces.removeAll()
            drawn = 0
        }
        faces[key] = face
        return face
    }

    func spot(_ glyph: CGGlyph, x: CGFloat, y: CGFloat, height: Int, color: UInt32) -> GPUIText.Spot? {
        guard !colored else {
            let up = ((CGFloat(height) - y) * Self.rows).rounded() / Self.rows
            let row = up.rounded(.down)
            let key = UInt32(glyph) | UInt32((up - row) * Self.rows) << 16
            guard let known = glyphs[key] ?? make(glyph, key: key, rise: up - row) else { return nil }
            let box = font.bounds(of: glyph)
            let column = Int((x + box.minX * scale + 0.5).rounded(.down))
            return GPUIText.Spot(glyph: known, x: column + known.left, y: height - Int(row) + known.top, color: color)
        }
        let step = Int(((x + Self.bias) * steps).rounded(.down)), count = Int(steps)
        let phase = ((step % count) + count) % count
        let key = UInt32(glyph) << 3 | UInt32(phase)
        guard let known = glyphs[key] ?? make(glyph, key: key, fraction: (CGFloat(phase) + 0.5) / steps) else { return nil }
        let baseline = height - Int((CGFloat(height) - y + Self.bias).rounded(.down))
        return GPUIText.Spot(glyph: known, x: (step - phase) / count + known.left, y: baseline + known.top, color: color)
    }

    private static let bias: CGFloat = 1 / 1024
    private static let rows: CGFloat = 64
    private static let baselineStep = (GPUIText.coordinateLimit + CGFloat(LoomRuntimeLimits.bitmapSide) + bias).ulp

    func canShiftCanvasHeight(at y: CGFloat) -> Bool {
        let units = colored ? y * Self.rows : y / Self.baselineStep
        return units == units.rounded()
    }

    private func make(_ glyph: CGGlyph, key: UInt32, fraction: CGFloat = 0, rise: CGFloat = 0) -> GPUIGlyph? {
        let box = font.bounds(of: glyph)
        let origin = CGPoint(x: colored ? -box.minX * scale : fraction, y: rise)
        let made = GPUIGlyph(glyph, box: box, font: font, scale: scale, origin: origin, ink: ink, smooth: smooth, colored: colored)
        glyphs[key] = .some(made)
        Self.drawn += 1
        return made
    }
}

protocol GPUIDrawing: AnyObject {
    var picture: CGImage? { get }
    func natural(contentsScale: CGFloat) -> CGSize
}

struct GPUITextNote {
    let key: TextRasterizer.Key
    weak var text: GPUIText?
    let refused: Bool
}

final class GPUIText: GPUIDrawing {
    enum Refusal: String, CaseIterable {
        case piece, spoiler, picture, quote, background, strike, underline, decoration, attribute, matrix, size
    }

    struct Spot {
        let glyph: GPUIGlyph
        let left: Int32
        let top: Int32
        let color: UInt32
        var x: Int { Int(left) }
        var y: Int { Int(top) }

        init(glyph: GPUIGlyph, x: Int, y: Int, color: UInt32) {
            self.glyph = glyph
            left = Int32(clamping: x)
            top = Int32(clamping: y)
            self.color = color
        }
    }

    fileprivate static let coordinateLimit: CGFloat = 1e6
    static let maximumGlyph = 480
    static let maximumMask = 2048
    static let spareMask = 4096
    static var enabled = LoomGPUIHost.enabled && ProcessInfo.processInfo.environment["LOOM_GPUI_TEXT"] != "0"
    private(set) static var made = 0
    #if DEBUG
    private(set) static var reusedLines = 0
    #endif
    private static var serial: UInt64 = 0
    private(set) static var refused: [Refusal: Int] = [:]

    let width: Int
    let height: Int
    let spots: [Spot]
    let glyphs: [GPUIGlyph]
    let layered: Bool
    private let linePlacement: LinePlacement?
    private let draw: () -> CGImage?
    private(set) lazy var picture: CGImage? = draw()

    private init(width: Int, height: Int, spots: [Spot], layered: Bool, linePlacement: LinePlacement? = nil, draw: @escaping () -> CGImage?) {
        self.width = width
        self.height = height
        self.spots = spots
        self.linePlacement = linePlacement
        Self.serial += 1
        glyphs = spots.compactMap { spot in
            guard spot.glyph.countedBy != Self.serial else { return nil }
            spot.glyph.countedBy = Self.serial
            return spot.glyph
        }
        self.layered = layered
        self.draw = draw
    }

    func natural(contentsScale: CGFloat) -> CGSize {
        let density = max(0.01, contentsScale)
        return CGSize(width: CGFloat(width) / density, height: CGFloat(height) / density)
    }

    static func make(_ box: TextBox, color: CGColor, plan: TextRasterizer.Plan, scale: CGFloat, reusing previous: GPUIText? = nil) -> GPUIText? {
        if let known = box.gpuiText, known.key == plan.key, known.refused || known.text != nil { return known.text }
        var spots: [Spot] = []
        let text: GPUIText?
        if let pixels = pixels(plan, scale: scale) {
            let at = TextLayer.origin(box, bounds: CGRect(origin: .zero, size: plan.size), inset: plan.inset, align: plan.align)
            let left = at.x + (plan.mode == 0 ? TextLayer.outset.width : 0), top = at.y + TextLayer.outset.height
            let placement = box.canReuseWrappedLines && box.lines.count <= 512 && box.lines.count == box.origins.count
                ? LinePlacement(box, context: LineContext(origin: CGPoint(x: left, y: top), width: pixels.width,
                                                         scale: scale, smooth: box.smoothFonts(at: scale), color: color,
                                                         space: plan.key.space, palette: box.paletteIdentity, inks: box.inkColors)) : nil
            if let refusal = refusal(box) ?? place(box, color: color, left: left, top: top, width: pixels.width, height: pixels.height,
                                                   scale: scale, into: &spots, placement: placement, reusing: previous) {
                refused[refusal, default: 0] += 1
                text = nil
            } else {
                made += 1
                text = GPUIText(width: pixels.width, height: pixels.height, spots: spots, layered: !box.backgrounds.isEmpty, linePlacement: placement) {
                    TextRasterizer.raster(plan, box: box, color: color, scale: scale)
                }
            }
        } else {
            refused[.size, default: 0] += 1
            text = nil
        }
        box.gpuiText = GPUITextNote(key: plan.key, text: text, refused: text == nil)
        return text
    }

    static func make(_ box: TextBox, color: CGColor, in rect: CGRect, inset: Insets, align: Align, scale: CGFloat) -> (text: GPUIText, rect: CGRect)? {
        let at = TextLayer.origin(box, bounds: rect, inset: inset, align: align)
        let x = (rect.minX + at.x) * scale, y = (rect.minY + at.y) * scale
        guard x.isFinite, y.isFinite, abs(x) < 1e6, abs(y) < 1e6 else { return nil }
        let left = x.rounded(.down), top = y.rounded(.down)
        let key = PlacedKey(color: GPUIColor.packed(color), x: x - left, y: y - top, scale: scale)
        let placed: (text: GPUIText, area: CGRect)
        if let known = box.gpuiPlaced, known.key == key, let text = known.text {
            placed = (text, known.area)
        } else {
            guard let made = place(box, color: color, key: key) else { return nil }
            box.gpuiPlaced = Placed(key: key, text: made.text, area: made.area)
            placed = made
        }
        return (placed.text, placed.area.offsetBy(dx: left / scale, dy: top / scale))
    }

    struct PlacedKey: Equatable {
        var color: UInt32
        var x: CGFloat
        var y: CGFloat
        var scale: CGFloat
    }

    struct Placed {
        let key: PlacedKey
        weak var text: GPUIText?
        let area: CGRect
    }

    private static func place(_ box: TextBox, color: CGColor, key: PlacedKey) -> (text: GPUIText, area: CGRect)? {
        var spots: [Spot] = []
        let refusal = box.backgrounds.isEmpty ? refusal(box) : .background
        if let refusal = refusal ?? place(box, color: color, left: key.x / key.scale, top: key.y / key.scale, width: 0, height: 0, scale: key.scale, into: &spots) {
            refused[refusal, default: 0] += 1
            return nil
        }
        made += 1
        guard !spots.isEmpty else { return (GPUIText(width: 0, height: 0, spots: [], layered: false) { nil }, .zero) }
        let left = spots.reduce(Int.max) { min($0, $1.x) }, top = spots.reduce(Int.max) { min($0, $1.y) }
        let right = spots.reduce(Int.min) { max($0, $1.x + $1.glyph.width) }, bottom = spots.reduce(Int.min) { max($0, $1.y + $1.glyph.height) }
        let text = GPUIText(width: right - left, height: bottom - top, spots: spots.map { Spot(glyph: $0.glyph, x: $0.x - left, y: $0.y - top, color: $0.color) }, layered: false) { nil }
        return (text, CGRect(x: CGFloat(left) / key.scale, y: CGFloat(top) / key.scale, width: CGFloat(right - left) / key.scale, height: CGFloat(bottom - top) / key.scale))
    }

    private static func pixels(_ plan: TextRasterizer.Plan, scale: CGFloat) -> (width: Int, height: Int)? {
        if plan.mode == 0 { return TextRasterizer.bitmapSize(plan.size, scale: scale).map { (width: $0.0, height: $0.1) } }
        guard plan.size.width > 0, plan.size.height > 0, let size = LoomRuntimeLimits.bitmap(width: plan.size.width, height: plan.size.height, scale: scale) else { return nil }
        let height = size.height + Int(TextLayer.outset.height * 2 * scale)
        return size.width <= LoomRuntimeLimits.bitmapSide && height <= LoomRuntimeLimits.bitmapSide ? (size.width, height) : nil
    }

    private static func refusal(_ box: TextBox) -> Refusal? {
        if box.piece != nil { return .piece }
        if !box.spoilers.isEmpty { return .spoiler }
        if !box.images.isEmpty { return .picture }
        if !box.quotes.isEmpty { return .quote }
        if !box.backgroundFills.isEmpty { return .background }
        if !box.legacyStrikes.isEmpty || !box.fills.isEmpty || box.hostLineFills.contains(where: { !$0.isEmpty }) { return .strike }
        if box.key.host == nil, box.underlined { return .underline }
        return box.hostDecoration != nil || box.hostContentFilter != nil ? .decoration : nil
    }

    private struct Cluster: Hashable {
        struct Part: Hashable {
            let glyph: UInt64
            let x: Int
            let y: Int
        }

        let parts: [Part]
    }

    private struct LineContext: Equatable {
        let origin: CGPoint
        let width: Int
        let scale: CGFloat
        let smooth: Bool
        let color: CGColor
        let space: CGColorSpace
        let palette: Int
        let inks: [CGColor]?
    }

    private final class LinePlacement {
        let context: LineContext
        let box: TextBox
        var ends: [Int] = []
        var needsSameHeight = false

        init(_ box: TextBox, context: LineContext) {
            self.context = context
            self.box = box
            ends.reserveCapacity(box.lines.count + 1)
        }

        func reuse(_ previous: GPUIText?, height: Int, into spots: inout [Spot]) -> Int {
            let start = spots.count
            ends.append(start)
            guard let previous, let prior = previous.linePlacement, prior.context == context,
                  !prior.needsSameHeight || previous.height == height else { return 0 }
            var count = 0
            let limit = min(box.lines.count, prior.box.lines.count)
            while count < limit, box.lines[count] === prior.box.lines[count], box.origins[count] == prior.box.origins[count] {
                count += 1
                ends.append(start + prior.ends[count] - prior.ends[0])
            }
            guard count > 0 else { return 0 }
            needsSameHeight = prior.needsSameHeight
            spots.reserveCapacity(max(spots.count, previous.spots.count))
            spots.append(contentsOf: previous.spots[prior.ends[0]..<prior.ends[count]])
            #if DEBUG
            GPUIText.reusedLines += count
            #endif
            return count
        }
    }

    private static let reach = 4
    private static var clusters: [Cluster: GPUIGlyph] = [:]

    private static func overlap(_ a: Spot, _ b: Spot) -> Bool { a.glyph.touches(b.glyph, dx: b.x - a.x, dy: b.y - a.y) }

    private static func join(_ spots: inout [Spot], from first: Int, indices: [Int], draw: (ArraySlice<Int>, ArraySlice<Spot>) -> GPUIGlyph?) -> Bool {
        var start = first, write = first
        while start < spots.count {
            var end = start + 1, current = start
            while current < end {
                let limit = min(current + reach + 1, spots.count)
                if let next = (end ..< limit).last(where: { overlap(spots[current], spots[$0]) }) { end = next + 1 }
                current += 1
            }
            if end == start + 1 {
                if write != start { spots[write] = spots[start] }
            } else {
                let anchor = spots[start]
                let cluster = Cluster(parts: spots[start ..< end].map { .init(glyph: $0.glyph.resource.handle, x: $0.x - anchor.x, y: $0.y - anchor.y) })
                let known = clusters[cluster]
                guard let mask = known ?? draw(indices[(start - first) ..< (end - first)], spots[start ..< end]) else { return false }
                if known == nil {
                    if clusters.count >= 2048 { clusters.removeAll() }
                    clusters[cluster] = mask
                }
                spots[write] = Spot(glyph: mask, x: anchor.x + mask.left, y: anchor.y + mask.top, color: anchor.color)
            }
            start = end
            write += 1
        }
        if write < spots.count { spots.removeSubrange(write...) }
        return true
    }

    private static func place(_ box: TextBox, color: CGColor, left: CGFloat, top: CGFloat, width: Int, height: Int, scale: CGFloat,
                              into spots: inout [Spot], placement: LinePlacement? = nil, reusing previous: GPUIText? = nil) -> Refusal? {
        let smooth = box.smoothFonts(at: scale)
        let base = GPUIColor.packed(color)
        for (figure, tint) in box.backgroundFigures() {
            guard let spot = GPUIFigureKey.spot(figure, at: CGPoint(x: left, y: top), in: CGSize(width: width, height: height), scale: scale, color: GPUIColor.packed(tint)) else { return .background }
            spots.append(spot)
        }
        let reused = placement?.reuse(previous, height: height, into: &spots) ?? 0
        var glyphs: [CGGlyph] = []
        var positions: [CGPoint] = []
        let colors = box.colorRanges
        var indices: [Int] = []
        for index in reused ..< min(box.lines.count, box.origins.count) {
            let line = box.lines[index], origin = box.origins[index]
            for run in GPUIGlyphRun.runs(in: line, painted: colors) {
                let count = run.count
                if run.hasDelegate { continue }
                if run.hasUnsupportedAttributes { return .attribute }
                guard let font = run.font else { return .attribute }
                guard run.hasIdentityMatrix else { return .matrix }
                let ink: UInt32
                if box.inkColors == nil, run.usesContextColor {
                    ink = base
                } else if let own = run.paint ?? box.runInk(run.attributes) {
                    ink = GPUIColor.packed(own)
                } else {
                    ink = box.inkColors == nil ? 0xFF : base
                }
                if ink & 0xFF == 0 { continue }
                if glyphs.count < count {
                    glyphs = [CGGlyph](repeating: 0, count: count)
                    positions = [CGPoint](repeating: .zero, count: count)
                }
                run.copy(glyphs: &glyphs, positions: &positions)
                let face = GPUIGlyphFace.face(font, scale: scale, color: ink, smooth: smooth)
                if font.size * scale > CGFloat(maximumGlyph) / 2 { return .size }
                let first = spots.count
                indices.removeAll(keepingCapacity: true)
                if spots.isEmpty { spots.reserveCapacity(count) }
                if !face.colored { indices.reserveCapacity(count) }
                for index in 0 ..< count {
                    let x = (left + origin.x + positions[index].x) * scale, y = (top + origin.y - positions[index].y) * scale
                    guard x.isFinite, y.isFinite, abs(x) < coordinateLimit, abs(y) < coordinateLimit else { return .size }
                    if let placement, !face.canShiftCanvasHeight(at: y) { placement.needsSameHeight = true }
                    if let spot = face.spot(glyphs[index], x: x, y: y, height: height, color: ink) {
                        spots.append(spot)
                        if !face.colored { indices.append(index) }
                    }
                }
                guard indices.count > 1 else { continue }
                let joined = join(&spots, from: first, indices: indices) { part, covered in
                    GPUIGlyph(run: part.map { glyphs[$0] }, positions: part.map { positions[$0] }, font: font, at: CGPoint(x: left + origin.x, y: top + origin.y),
                              covering: covered, scale: scale, ink: face.ink, smooth: smooth)
                }
                if !joined { return .size }
            }
            placement?.ends.append(spots.count)
        }
        return nil
    }
}
#endif
