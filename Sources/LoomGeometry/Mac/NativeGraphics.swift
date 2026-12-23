#if canImport(CoreGraphics)
@_exported import CoreGraphics
import Foundation

public extension LoomTransform {
    @inlinable init(_ value: CGAffineTransform) {
        self.init(a: value.a, b: value.b, c: value.c, d: value.d, tx: value.tx, ty: value.ty)
    }

    @inlinable var cgAffineTransform: CGAffineTransform {
        CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }
}

public extension LoomTransform3D {
    @_disfavoredOverload
    init(affine m: CGAffineTransform) { self.init(affine: LoomTransform(m)) }
}

public extension SpinnerDrawing {
    static func draw(in context: CGContext, size: CGSize, color: (Int) -> CGColor) {
        let geometry = geometry(for: LoomSize(size))
        context.translateBy(x: geometry.center.x, y: geometry.center.y)
        let path = CGMutablePath()
        path.move(to: geometry.finStart.cgPoint)
        path.addLine(to: geometry.finEnd.cgPoint)
        context.setLineWidth(geometry.lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for fin in 0..<finCount {
            context.setStrokeColor(color(fin))
            context.addPath(path)
            context.closePath()
            context.strokePath()
            context.rotate(by: stepAngle)
        }
    }
}

public extension LoomVariableBlurMask {
    static func makeGradient(colorSpace: CGColorSpace, color: (CGFloat) -> CGColor) -> CGGradient? {
        guard !gradientStops.isEmpty else { return nil }
        let colors = gradientStops.map { color($0.alpha) } as CFArray
        return CGGradient(colorsSpace: colorSpace, colors: colors, locations: gradientStops.map(\.location))
    }

    static func draw(in context: CGContext, size: CGSize, height: CGFloat, edgeSize: CGFloat, fade: Fade, gradient: CGGradient?, solidColor: CGColor) {
        context.clear(CGRect(origin: .zero, size: size))
        let layout = layout(size: size, height: height, edgeSize: edgeSize, fade: fade)
        context.setFillColor(solidColor)
        context.fill(layout.solidFrame)
        if let gradient, layout.gradientFrame.height > 0 {
            context.saveGState()
            context.clip(to: layout.gradientFrame)
            context.drawLinearGradient(gradient, start: layout.gradientStart, end: layout.gradientEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.restoreGState()
        }
    }
}
#endif
