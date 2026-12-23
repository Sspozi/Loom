import CoreText
import Foundation

package enum LoomLineRaster {
    package static func image(_ line: CTLine, scale: CGFloat, bytesPerRow: (Int) -> Int) -> (image: CGImage?, size: CGSize) {
        let scale = max(1, scale)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let pw = max(1, Int(ceil(width * scale))), ph = max(1, Int(ceil((ascent + descent) * scale)))
        let size = CGSize(width: CGFloat(pw) / scale, height: CGFloat(ph) / scale)
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: bytesPerRow(pw), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return (nil, size) }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(false)
        ctx.setShouldSmoothFonts(false)
        ctx.scaleBy(x: scale, y: scale)
        ctx.textPosition = CGPoint(x: 0, y: descent)
        CTLineDraw(line, ctx)
        return (ctx.makeImage(), size)
    }
}

package struct LoomDrawnLine {
    private let line: CTLine

    package init(_ line: CTLine) { self.line = line }

    package var width: CGFloat { CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) }

    package var ascent: CGFloat {
        var ascent: CGFloat = 0
        CTLineGetTypographicBounds(line, &ascent, nil, nil)
        return ascent
    }

    package static func capHeight(of font: CTFont) -> CGFloat { CTFontGetCapHeight(font) }
    package static func height(of font: CTFont) -> CGFloat { CTFontGetAscent(font) + CTFontGetDescent(font) }

    package func draw(in context: CGContext) { CTLineDraw(line, context) }
}
