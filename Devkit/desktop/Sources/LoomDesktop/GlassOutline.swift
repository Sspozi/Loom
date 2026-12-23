import Foundation
import LoomCore

struct GlassPath: Equatable {
    var steps: [MetalGlassPathSDF.Step]
    var box: CGRect

    init?(_ content: VectorContent, _ node: VectorNode, into rect: CGRect, frame: PathFrame? = nil) {
        var raw: [(VectorVerb, [(x: Double, y: Double)])] = []
        content.steps(node) { verb, points in raw.append((verb, points.map { ($0.x, $0.y) })) }
        guard let source = Self.bounds(raw), source.width > 0, source.height > 0, rect.width > 0, rect.height > 0 else { return nil }
        let k = min(Double(rect.width / source.width), Double(rect.height / source.height))
        let dx = Double(rect.minX) + (Double(rect.width) - Double(source.width) * k) / 2 - Double(source.minX) * k
        let dy = Double(rect.minY) + (Double(rect.height) - Double(source.height) * k) / 2 - Double(source.minY) * k
        let visible: CGRect
        if let frame {
            raw.removeAll(keepingCapacity: true)
            frame.content.steps(frame.node) { verb, points in raw.append((verb, points.map { ($0.x, $0.y) })) }
            guard let bounds = Self.bounds(raw) else { return nil }
            visible = bounds
        } else {
            visible = source
        }
        steps = raw.compactMap { verb, points in
            let p = points.map { [$0.x * k + dx, $0.y * k + dy] }
            switch verb {
            case .move: return .move(p[0])
            case .line: return .line(p[0])
            case .quad: return .quad(p[0], p[1])
            case .cubic: return .cubic(p[0], p[1], p[2])
            case .close: return .close
            }
        }
        box = CGRect(x: Double(visible.minX) * k + dx, y: Double(visible.minY) * k + dy, width: Double(visible.width) * k, height: Double(visible.height) * k)
    }

    private static func flatten(_ raw: [(VectorVerb, [(x: Double, y: Double)])], pieces: Int) -> [[(x: Double, y: Double)]] {
        var rings: [[(x: Double, y: Double)]] = [], ring: [(x: Double, y: Double)] = []
        var last = (x: 0.0, y: 0.0), start = last
        func finish() {
            if ring.count > 1 { rings.append(ring) }
            ring = []
        }
        for (verb, p) in raw {
            switch verb {
            case .move:
                finish()
                start = p[0]
                ring = [p[0]]
                last = p[0]
            case .line:
                if ring.isEmpty { ring = [last] }
                ring.append(p[0])
                last = p[0]
            case .quad, .cubic:
                if ring.isEmpty { ring = [last] }
                let from = last
                for i in 1...pieces {
                    let t = Double(i) / Double(pieces), u = 1 - t
                    if verb == .quad {
                        ring.append((u * u * from.x + 2 * u * t * p[0].x + t * t * p[1].x, u * u * from.y + 2 * u * t * p[0].y + t * t * p[1].y))
                    } else {
                        ring.append((u * u * u * from.x + 3 * u * u * t * p[0].x + 3 * u * t * t * p[1].x + t * t * t * p[2].x,
                                     u * u * u * from.y + 3 * u * u * t * p[0].y + 3 * u * t * t * p[1].y + t * t * t * p[2].y))
                    }
                }
                last = p[p.count - 1]
            case .close:
                finish()
                last = start
            }
        }
        finish()
        return rings
    }

    private static func bounds(_ raw: [(VectorVerb, [(x: Double, y: Double)])]) -> CGRect? {
        let points = flatten(raw, pieces: 256).flatMap { $0 }
        guard let first = points.first else { return nil }
        var low = first, high = first
        for p in points {
            low = (min(low.x, p.x), min(low.y, p.y))
            high = (max(high.x, p.x), max(high.y, p.y))
        }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    private var raw: [(VectorVerb, [(x: Double, y: Double)])] {
        func p(_ v: [Double]) -> (x: Double, y: Double) { (v[0], v[1]) }
        return steps.map { step in
            switch step {
            case let .move(a): (.move, [p(a)])
            case let .line(a): (.line, [p(a)])
            case let .quad(a, b): (.quad, [p(a), p(b)])
            case let .cubic(a, b, c): (.cubic, [p(a), p(b), p(c)])
            case .close: (.close, [])
            }
        }
    }

    func outline(rect: CGRect, origin: CGPoint, scale: Double) -> GlassProgramOutline {
        func move(_ v: [Double]) -> [Double] { [v[0] - Double(origin.x), v[1] - Double(origin.y)] }
        let moved: [MetalGlassPathSDF.Step] = steps.map { step in
            switch step {
            case let .move(a): .move(move(a))
            case let .line(a): .line(move(a))
            case let .quad(a, b): .quad(move(a), move(b))
            case let .cubic(a, b, c): .cubic(move(a), move(b), move(c))
            case .close: .close
            }
        }
        let rings = Self.flatten(raw, pieces: 24)
        return GlassProgramOutline(steps: moved, box: box.offsetBy(dx: -origin.x, dy: -origin.y).glassBox,
                                   rect: rect.offsetBy(dx: -origin.x, dy: -origin.y).glassBox) { width, height in
            Self.coverage(rings, rect: rect, scale: scale, width: width, height: height)
        }
    }

    static func coverage(_ rings: [[(x: Double, y: Double)]], rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        let samples = 4
        var out = [UInt8](repeating: 0, count: width * height)
        var row = [Double](repeating: 0, count: width)
        for j in 0..<height {
            for i in row.indices { row[i] = 0 }
            for s in 0..<samples {
                let y = Double(rect.maxY) - (Double(j) + (Double(s) + 0.5) / Double(samples)) / scale
                var crossings: [(x: Double, turn: Int)] = []
                for ring in rings {
                    for i in ring.indices {
                        let a = ring[i], b = ring[(i + 1) % ring.count]
                        guard (a.y <= y) != (b.y <= y) else { continue }
                        crossings.append(((a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) - Double(rect.minX)) * scale, b.y > a.y ? 1 : -1))
                    }
                }
                crossings.sort { $0.x < $1.x }
                var winding = 0
                for k in crossings.indices.dropLast() {
                    winding += crossings[k].turn
                    guard winding != 0 else { continue }
                    let from = max(0, crossings[k].x), to = min(Double(width), crossings[k + 1].x)
                    guard to > from else { continue }
                    for i in Int(from)..<min(width, Int(to.rounded(.up))) {
                        row[i] += max(0, min(Double(i + 1), to) - max(Double(i), from))
                    }
                }
            }
            for i in 0..<width { out[j * width + i] = UInt8(max(0, min(255, (row[i] * 255 / Double(samples)).rounded()))) }
        }
        return out
    }
}
