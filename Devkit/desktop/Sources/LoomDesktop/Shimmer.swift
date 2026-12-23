import Foundation
import LoomCore

struct Shimmer {
    let base: Ink
    let shine: Ink
    let fill: Ink
    let sweep: LoomShimmerSweep
    let cutout: Bool
    let outside: Ink?

    init?(_ value: Value, _ palette: Palette, _ size: CGSize) {
        guard case let .record(g) = value, g["type"]?.text == "shimmer", case let .list(items)? = g["colors"], items.count >= 2 else { return nil }
        let inks = items.map { palette.ink(ColorRef($0), "clear") }
        base = inks[0]
        shine = inks[1]
        fill = inks.count > 2 ? inks[2] : inks[0]
        sweep = LoomShimmerSweep(g, size: size)
        cutout = g["outside"].map { $0 != .null } ?? false
        outside = cutout ? palette.ink(ColorRef(g["outside"] ?? .null)) : nil
    }

    func nextFrame(at time: Double) -> Double? {
        switch sweep.motion.moment(at: time) {
        case .moving: return 1.0 / 60
        case let .resting(seconds): return seconds
        }
    }

    func band(at time: Double) -> CGRect? {
        guard case let .moving(way) = sweep.motion.moment(at: time) else { return nil }
        return sweep.frame.offsetBy(dx: sweep.vertical ? 0 : way, dy: sweep.vertical ? way : 0)
    }

    func paint(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, at time: Double) {
        let shape = cutout ? Radii() : radii
        c.fill(bounds, shape, base)
        if let band = band(at: time), band.maxX > bounds.minX, band.minX < bounds.maxX, band.maxY > bounds.minY, band.minY < bounds.maxY {
            let lit = sweep.vertical ? CGRect(x: band.minX, y: bounds.minY, width: band.width, height: bounds.height)
                : CGRect(x: bounds.minX, y: band.minY, width: bounds.width, height: band.height)
            if lit.contains(bounds) {
                light(c, bounds, shape, band)
            } else {
                c.clipping(lit.intersection(bounds), Radii()) { light($0, bounds, shape, band) }
            }
        }
        if let outside, !radii.isZero { c.surround(bounds, radii, outside) }
    }

    private func light(_ c: Canvas, _ bounds: CGRect, _ radii: Radii, _ band: CGRect) {
        let to = sweep.vertical ? CGPoint(x: band.minX, y: band.maxY) : CGPoint(x: band.maxX, y: band.minY)
        func draw(_ stops: [(at: Double, ink: Ink)]) {
            c.fill(bounds, radii, nil, gradient: Painter.linear(CGPoint(x: band.minX, y: band.minY), to, stops, bounds.size))
        }
        if fill.a > 0, fill != base || base.a < 1 { draw([(0, fill.opaque(0)), (0, fill), (1, fill), (1, fill.opaque(0))]) }
        draw([(0, shine.opaque(0)), (0.5, shine), (1, shine.opaque(0))])
    }
}
