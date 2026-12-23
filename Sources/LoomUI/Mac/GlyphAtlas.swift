import Foundation
import CoreText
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

    private struct Cluster {
        let line: Int
        let run: CTRun
        let range: CFRange
        let location: Int
        let style: Int
        let ink: CGPoint
        let pixels: (x: Int, y: Int, w: Int, h: Int)
    }

    private static func style(_ run: CTRun) -> Int {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        var hash = 0
        if let font = attributes[kCTFontAttributeName as String] { hash = Int(bitPattern: UInt(CFHash(font as CFTypeRef))) }
        if let color = LoomCoreTextBackend.ink(attributes) {
            hash = hash &* 31 &+ Int(bitPattern: UInt(CFHash(color as CFTypeRef)))
        }
        return hash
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
        let pad = smooth ? 3 : 2
        guard let probe = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: LoomBitmap.bgra) else { return .failed }
        probe.textMatrix = .identity
        let string = box.string
        var clusters: [Cluster] = []
        for (li, line) in box.lines.enumerated() {
            if let range {
                let lr = CTLineGetStringRange(line)
                if lr.length > 0, lr.location + lr.length <= range.location || lr.location >= NSMaxRange(range) { continue }
            }
            let o = box.origins[li]
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let n = CTRunGetGlyphCount(run)
                guard n > 0 else { continue }
                if let range {
                    let rr = CTRunGetStringRange(run)
                    if rr.length > 0, rr.location + rr.length <= range.location || rr.location >= NSMaxRange(range) { continue }
                }
                let runStyle = style(run)
                var indices = [CFIndex](repeating: 0, count: n)
                CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
                for cluster in LoomGlyphGroups(indices, in: string) {
                    let glyphRange = CFRange(location: cluster.glyphs.lowerBound, length: cluster.glyphs.count)
                    if let range, !NSLocationInRange(cluster.location, range) { continue }
                    probe.textPosition = .zero
                    let r = CTRunGetImageBounds(run, probe, glyphRange)
                    guard !r.isNull, r.width > 0, r.height > 0, r.width.isFinite, r.height.isFinite else { continue }
                    let x0 = Int(((at.x + o.x + r.minX) * scale).rounded(.down)) - pad
                    let x1 = Int(((at.x + o.x + r.maxX) * scale).rounded(.up)) + pad
                    let y0 = Int(((at.y + o.y - r.maxY) * scale).rounded(.down)) - pad
                    let y1 = Int(((at.y + o.y - r.minY) * scale).rounded(.up)) + pad
                    clusters.append(Cluster(line: li, run: run, range: glyphRange, location: cluster.location, style: runStyle, ink: CGPoint(x: at.x + o.x + r.minX, y: at.y + o.y - r.maxY), pixels: (x0, y0, x1 - x0, y1 - y0)))
                    if clusters.count > limit { return .failed }
                }
            }
        }
        guard !clusters.isEmpty else { return .empty }
        let packing = GlyphPacking(count: clusters.count, limit: Self.side) { (clusters[$0].pixels.w, clusters[$0].pixels.h) }
        let cells = packing.cells, width = packing.width, height = packing.height
        guard width > 0, height > 0, width <= LoomGlyphAtlas.side, height <= LoomGlyphAtlas.side, let bitmap = LoomBitmap(width: width, height: height, space: space) else { return .failed }
        let ctx = bitmap.context
        ctx.translateBy(x: 0, y: CGFloat(height))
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
        for (k, c) in clusters.enumerated() {
            let cell = cells[k]
            let o = box.origins[c.line]
            ctx.saveGState()
            ctx.clip(to: CGRect(x: cell.x, y: cell.y, width: c.pixels.w, height: c.pixels.h))
            ctx.translateBy(x: CGFloat(cell.x - c.pixels.x), y: CGFloat(cell.y - c.pixels.y))
            ctx.scaleBy(x: scale, y: scale)
            if hosted {
                ctx.translateBy(x: at.x, y: at.y)
                ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                box.drawHostRun(c.run, at: o, range: c.range, in: ctx)
            } else {
                ctx.translateBy(x: at.x, y: at.y + h)
                ctx.scaleBy(x: 1, y: -1)
                ctx.textMatrix = .identity
                ctx.textPosition = CGPoint(x: o.x, y: h - o.y)
                CTRunDraw(c.run, ctx, c.range)
            }
            ctx.restoreGState()
        }
        guard let image = bitmap.makeImage() else { return .failed }
        let w = CGFloat(width), hh = CGFloat(height)
        var glyphs: [TextMorphGlyph] = []
        glyphs.reserveCapacity(clusters.count)
        for (k, c) in clusters.enumerated() {
            let cell = cells[k]
            glyphs.append(TextMorphGlyph(
                location: c.location,
                line: c.line,
                ink: c.ink,
                frame: CGRect(x: CGFloat(c.pixels.x) / scale, y: CGFloat(c.pixels.y) / scale, width: CGFloat(c.pixels.w) / scale, height: CGFloat(c.pixels.h) / scale),
                cell: CGRect(x: CGFloat(cell.x) / w, y: CGFloat(cell.y) / hh, width: CGFloat(c.pixels.w) / w, height: CGFloat(c.pixels.h) / hh),
                style: c.style
            ))
        }
        return .atlas(LoomGlyphAtlas(image: image, glyphs: glyphs, at: at))
    }
}

typealias LoomGlyphOutlineCell = LoomGlyphOutline<CGPath>
typealias LoomGlyphAtlasLayout = LoomGlyphAtlasPlan<CTLine, CGPath>

extension LoomGlyphOutline where Path == CGPath {
    init?(glyph: String, font: LoomFont, scale: CGFloat) {
        let label = LoomCoreTextBackend.Label(glyph, font: font)
        let advance = label.size.width
        let line = label.line
        let path = CGMutablePath()
        for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
            let count = CTRunGetGlyphCount(run)
            guard count > 0, let runFont = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            let ctFont = runFont as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for i in 0..<count {
                if let outline = CTFontCreatePathForGlyph(ctFont, glyphs[i], nil) {
                    path.addPath(outline, transform: CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: positions[i].x - advance / 2, ty: -positions[i].y))
                }
            }
        }
        guard !path.isEmpty else { return nil }
        self.init(glyph: glyph, path: path, bounds: path.boundingBoxOfPath, scale: scale)
    }
}

extension LoomGlyphAtlasPlan where Line == CTLine, Path == CGPath {
    init?(outlines glyphs: [String], font: LoomFont, scale: CGFloat) {
        self.init(outlines: glyphs, scale: scale) { LoomGlyphOutlineCell(glyph: $0, font: font, scale: $1) }
    }

    init?(glyphs: [String], font: LoomFont, scale: CGFloat) {
        self.init(glyphs: glyphs, scale: scale) { glyph in
            let line = LoomCoreTextBackend.line(glyph, font: font, ink: .white)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let advance = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            return (line, advance, ascent, descent, CTLineGetImageBounds(line, nil))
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
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }
}
