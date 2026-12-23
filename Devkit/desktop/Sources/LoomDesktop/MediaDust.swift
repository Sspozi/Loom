import Foundation
import LoomCore
import LoomGeometry

final class MediaDust {
    struct Hole {
        let rect: CGRect
        let radii: Radii

        func contains(_ point: CGPoint) -> Bool {
            guard rect.contains(point) else { return false }
            let left = point.x < rect.midX, top = point.y < rect.midY
            let radius = top ? (left ? radii.tl : radii.tr) : (left ? radii.bl : radii.br)
            let x = max(0, radius - Double(left ? point.x - rect.minX : rect.maxX - point.x))
            let y = max(0, radius - Double(top ? point.y - rect.minY : rect.maxY - point.y))
            return x * x + y * y <= radius * radius
        }
    }

    private var target: Double?
    private var start = 0.0
    private var from = 0.0
    private(set) var fading = false

    func update(revealed: Bool, at time: Double) -> Double {
        let next = revealed ? 0.0 : 1.0
        guard let target else { self.target = next; return next }
        let t = min(1, max(0, (time - start) / (target == 0 ? 0.3 : 0.4)))
        let opacity = fading && t < 1 ? from + (target - from) * t : target
        if next != target {
            start = time
            from = opacity
            self.target = next
        }
        fading = opacity != next
        return opacity
    }

    static func area(_ bounds: CGRect, stationary: Bool) -> CGRect { stationary ? bounds : bounds.insetBy(dx: -20, dy: -20) }

    func draw(_ bounds: CGRect, stationary: Bool, time: Double, limit: Int?, holes: [Hole], paint: (_ x: Double, _ y: Double, _ side: Double, _ alpha: Double) -> Void) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let area = Self.area(bounds, stationary: stationary)
        let width = Double(area.width), height = Double(area.height)
        let births = min(100000, width * height * (stationary ? 0.016 : 0.02), Double(limit ?? 800000) / 8)
        guard births > 0, time.isFinite else { return }
        let clock = time.truncatingRemainder(dividingBy: 86400)
        let last = Int(floor(clock * births)), first = Int(floor((clock - 8) * births)) + 1
        guard first <= last else { return }
        let attractors = stationary ? [] : [0.0, 2.4].map { phase in
            CGPoint(x: Double(area.midX) + width * 0.4 * cos(clock * 0.73 + phase),
                    y: Double(area.midY) + height * 0.4 * sin(clock * 0.51 + phase))
        }
        for number in first...last {
            var random = Dust.Random(3, number)
            let age = clock - Double(number) / births
            let alpha = min(1, random.next() * 2 - 1 + Dust.glow(age.truncatingRemainder(dividingBy: 1)))
            guard alpha > 0 else { continue }
            var x = Double(area.minX) + random.next() * width
            var y = Double(area.minY) + random.next() * height
            for point in attractors {
                let dx = Double(point.x) - x, dy = Double(point.y) - y
                let pull = max(0, 1 - (dx * dx + dy * dy) / (35 * 35)) * 0.5
                x += dx * pull
                y += dy * pull
            }
            let center = CGPoint(x: x, y: y)
            guard !holes.contains(where: { $0.contains(center) }) else { continue }
            let side = min(1, age / 0.4) * 10 / 9
            paint(x - side / 2, y - side / 2, side, alpha)
        }
    }
}
