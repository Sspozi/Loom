import CLoomHost
import Foundation

struct Specks {
    private let canvas: Canvas
    private let ink: Ink
    private let color: UInt32
    private let bounds: Area
    private let isUpright: Bool
    private let cores: [Area]
    private(set) var batch: [LoomSpeck] = []

    init(_ canvas: Canvas, _ ink: Ink, within bounds: Area) {
        self.canvas = canvas
        self.ink = ink
        self.bounds = bounds
        color = ink.packed & 0xffff_ff00
        let t = canvas.t
        isUpright = t.b == 0 && t.c == 0 && t.a > 0 && t.d > 0 && canvas.blend == nil
        cores = canvas.clips.map(\.core)
    }

    mutating func add(x: Double, y: Double, side: Double, _ alpha: Double) {
        guard side > 0, x >= bounds.left, y >= bounds.top, x + side <= bounds.right, y + side <= bounds.bottom else { return }
        guard isUpright else { return fill(x, y, side, alpha) }
        let t = canvas.t, opacity = max(0, min(1, ink.a * alpha * canvas.alpha))
        var area = Area(left: t.a * x + t.tx, top: t.d * y + t.ty, right: t.a * (x + side) + t.tx, bottom: t.d * (y + side) + t.ty)
        guard opacity > 0, !area.isEmpty else { return }
        if !cores.isEmpty {
            let edges = canvas.edges(area), scale = canvas.scale
            let isCut = cores.contains { (edges.left < $0.left || edges.right > $0.right) && (edges.top < $0.top || edges.bottom > $0.bottom) }
            guard !isCut else { return fill(x, y, side, alpha) }
            area = Area(left: edges.left / scale, top: edges.top / scale, right: edges.right / scale, bottom: edges.bottom / scale)
        }
        batch.append(LoomSpeck(x: Float(area.left), y: Float(area.top), w: Float(area.width), h: Float(area.height), color: color | UInt32((opacity * 255).rounded())))
    }

    private mutating func fill(_ x: Double, _ y: Double, _ side: Double, _ alpha: Double) {
        paint()
        canvas.fill(CGRect(x: x, y: y, width: side, height: side), ink.faded(alpha))
    }

    mutating func paint() {
        guard !batch.isEmpty else { return }
        loom_specks_paint(batch, batch.count)
        batch.removeAll(keepingCapacity: true)
    }
}
