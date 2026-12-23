import Foundation
import LoomCore

struct LoomGlyphAtlas {
    let image: CGImage
    let glyphs: [TextMorphGlyph]
    let at: CGPoint

    static let side = 4096

    static func supports(_ box: TextBox) -> Bool {
        let hosted = box.key.host != nil
        return box.spoilers.isEmpty && box.images.isEmpty && box.backgrounds.isEmpty && box.quotes.isEmpty && box.emojis.isEmpty && box.hostDecoration == nil
            && box.hostLineFills.isEmpty && (hosted || (!box.underlined && !box.key.strike)) && box.legacyStrikes.isEmpty && !box.lines.isEmpty
    }

    enum BuildResult {
        case atlas(LoomGlyphAtlas)
        case empty
        case failed
    }

    static func make(box: TextBox, color: CGColor, bounds: CGRect, scale rawScale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, limit: Int, range: NSRange? = nil) -> LoomGlyphAtlas? {
        if case .atlas(let atlas) = makeResult(box: box, color: color, bounds: bounds, scale: rawScale, inset: inset, align: align, space: space, limit: limit, range: range) {
            return atlas
        }
        return nil
    }

    static func makeResult(box: TextBox, color: CGColor, bounds: CGRect, scale rawScale: CGFloat, inset: Insets, align: Align, space: CGColorSpace, limit: Int, range: NSRange? = nil) -> BuildResult {
        guard supports(box) else { return .failed }
        let hosted = box.key.host != nil
        let scale = max(1, rawScale)
        let at = TextLayer.origin(box, bounds: bounds, inset: inset, align: align)
        let smooth = box.smoothFonts(at: scale)
        guard let probe = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: LoomBitmap.bgra) else { return .failed }
        probe.textMatrix = .identity
        guard let plan = LoomTextAtlasPlan(lines: box.lines.map(\.characterRange), origins: box.origins, text: box.string, range: range, at: at, scale: scale,
                                           smooth: smooth, limit: limit, side: Self.side,
                                           runs: { box.lines[$0].glyphRuns },
                                           style: { style(font: $0.font, ink: LoomCoreTextBackend.ink($0.attributes)) },
                                           bounds: { run, glyphs in
                                               probe.textPosition = .zero
                                               return run.imageBounds(of: glyphs, in: probe)
                                           }) else { return .failed }
        guard !plan.clusters.isEmpty else { return .empty }
        guard let bitmap = LoomBitmap(width: plan.width, height: plan.height, space: space) else { return .failed }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(plan.height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsFontSmoothing(smooth)
        ctx.setShouldSmoothFonts(smooth)
        ctx.setFillColor(color)
        ctx.setStrokeColor(color)
        let h = box.size.height
        for c in plan.clusters {
            let o = box.origins[c.line]
            ctx.saveGState()
            ctx.clip(to: c.clip)
            ctx.translateBy(x: c.shift.x, y: c.shift.y)
            ctx.scaleBy(x: scale, y: scale)
            if hosted {
                ctx.translateBy(x: at.x, y: at.y)
                ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                box.drawHostRun(c.run, at: o, range: CFRange(location: c.glyphs.lowerBound, length: c.glyphs.count), in: ctx)
            } else {
                ctx.translateBy(x: at.x, y: at.y + h)
                ctx.scaleBy(x: 1, y: -1)
                ctx.textMatrix = .identity
                c.run.draw(in: ctx, at: CGPoint(x: o.x, y: h - o.y), glyphs: c.glyphs)
            }
            ctx.restoreGState()
        }
        guard let image = bitmap.makeImage() else { return .failed }
        return .atlas(LoomGlyphAtlas(image: image, glyphs: plan.glyphs, at: at))
    }

    private static func style(font: LoomFont?, ink: Any?) -> Int {
        var hash = 0
        if let font { hash = Int(bitPattern: UInt(CFHash(font))) }
        if let ink {
            hash = hash &* 31 &+ Int(bitPattern: UInt(CFHash(ink as CFTypeRef)))
            hash = hash &* 31 &+ (LoomCoreTextBackend.color(ink)?.components ?? []).hashValue
        }
        return hash
    }
}

typealias LoomGlyphOutlineCell = LoomGlyphOutline<CGPath>
typealias LoomGlyphAtlasLayout = LoomGlyphAtlasPlan<LoomShapedLine, CGPath>

extension LoomGlyphOutline where Path == CGPath {
    init?(glyph: String, font: LoomFont, scale: CGFloat) {
        let label = LoomCoreTextBackend.Label(glyph, font: font)
        let advance = label.size.width
        let path = CGMutablePath()
        for run in label.line.glyphRuns {
            let count = run.glyphCount
            guard count > 0, let runFont = run.font else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            run.read(&glyphs, &positions)
            for i in 0..<count {
                if let outline = runFont.outline(of: glyphs[i]) {
                    path.addPath(outline, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: positions[i].x - advance / 2, ty: -positions[i].y))
                }
            }
        }
        guard !path.isEmpty else { return nil }
        self.init(glyph: glyph, path: path, bounds: path.boundingBoxOfPath, scale: scale)
    }
}

extension LoomGlyphAtlasPlan where Line == LoomShapedLine, Path == CGPath {
    init?(outlines glyphs: [String], font: LoomFont, scale: CGFloat) {
        self.init(outlines: glyphs, scale: scale) { LoomGlyphOutlineCell(glyph: $0, font: font, scale: $1) }
    }

    init?(glyphs: [String], font: LoomFont, scale: CGFloat) {
        self.init(glyphs: glyphs, scale: scale) { glyph in
            let line = LoomCoreTextBackend.line(glyph, font: font, ink: .white)
            let metrics = line.metrics
            return (line, metrics.width, metrics.ascent, metrics.descent, line.imageBounds)
        }
    }

    func render() -> CGImage? {
        guard let ctx = LoomRasterSpace.context(width: pixelWidth, height: pixelHeight) else { return nil }
        if !outlines.isEmpty {
            ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            for (i, outline) in outlines.enumerated() {
                let x = (i % columns) * cellPixels.width + originPixels.x, y = (i / columns) * cellPixels.height + originPixels.y
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(x), y: CGFloat(y))
                ctx.scaleBy(x: scale, y: scale)
                ctx.translateBy(x: -outline.rect.minX, y: -outline.rect.minY)
                ctx.addPath(outline.path)
                ctx.fillPath()
                ctx.restoreGState()
            }
            return ctx.makeImage()
        }
        ctx.setShouldSmoothFonts(false)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.textMatrix = .identity
        ctx.scaleBy(x: scale, y: scale)
        for (i, line) in lines.enumerated() {
            let c = i % columns, r = i / columns
            let x = CGFloat(c * cellPixels.width + originPixels.x) / scale
            let y = CGFloat(pixelHeight - r * cellPixels.height - originPixels.y) / scale
            ctx.textPosition = CGPoint(x: x, y: y)
            line.draw(in: ctx)
        }
        return ctx.makeImage()
    }
}
