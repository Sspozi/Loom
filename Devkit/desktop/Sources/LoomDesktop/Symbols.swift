import Foundation
import LoomCore

extension Images {
    func drawsSymbol(_ name: String) -> Bool { Self.isSymbol(name) && holds(name) }

    func symbolSize(_ name: String, _ symbol: Value) -> CGSize? {
        guard let style = LoomSymbolStyle.style(from: symbol, isSymbol: Self.isSymbol(name)), style.size > 0, let art = size(name) else { return nil }
        return style.natural(art)
    }
}

extension Painter {
    func symbolPlace(_ e: Element, _ name: String, _ c: Canvas, _ rect: CGRect, _ radii: Radii) -> (Canvas, CGRect, Radii) {
        guard let natural = images.symbolSize(name, e.style.symbol), rect.width > 0, rect.height > 0 else { return (c, rect, radii) }
        switch e.style.contentMode {
        case "":
            return (c, LoomSymbolStyle.drawRect(natural: natural, in: rect.size, shrinkOnly: true).offsetBy(dx: rect.minX, dy: rect.minY), radii)
        case "center", "original":
            guard let art = images.size(name), let raster = LoomSymbolStyle.rasterSize(natural: natural, mode: e.style.contentMode, hasSliceOrNine: false, scale: CGFloat(GlassHost.scale)) else { return (c, rect, radii) }
            let k = Double(raster.width / art.width), x = Double(rect.midX), y = Double(rect.midY)
            var scaled = c
            scaled.t = Affine.translation(-x, -y).then(.scale(k, k)).then(.translation(x, y)).then(c.t)
            return (scaled, rect.insetBy(dx: (rect.width - rect.width / CGFloat(k)) / 2, dy: (rect.height - rect.height / CGFloat(k)) / 2), radii.map { $0 / k })
        default:
            return (c, rect, radii)
        }
    }
}
