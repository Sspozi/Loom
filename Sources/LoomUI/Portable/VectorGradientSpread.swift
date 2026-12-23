import Foundation
import LoomCore
import LoomGeometry

struct VectorGradientSpread {
    static let farthestPeriod: CGFloat = 256

    let offsets: [Float]
    let colors: [UInt32]
    let start: CGPoint
    let end: CGPoint
    let radius: CGFloat

    init?(_ gradient: VectorGradient, covering area: CGRect) {
        let k = gradient.coords.map { CGFloat($0) }
        guard let reach = Self.reach(k, radial: gradient.radial, covering: area) else { return nil }
        let first = Int(floor(min(CGFloat(Int32.max), max(-Self.farthestPeriod, reach.from))))
        let last = max(first + 1, Int(ceil(min(Self.farthestPeriod, max(-Self.farthestPeriod, reach.to)))))
        (offsets, colors) = Self.stops(gradient, periods: first..<last)
        if gradient.radial {
            start = CGPoint(x: k[0], y: k[1])
            end = CGPoint(x: k[0], y: k[1])
            radius = k[2] * CGFloat(last)
        } else {
            let dx = k[2] - k[0], dy = k[3] - k[1]
            start = CGPoint(x: k[0] + dx * CGFloat(first), y: k[1] + dy * CGFloat(first))
            end = CGPoint(x: k[0] + dx * CGFloat(last), y: k[1] + dy * CGFloat(last))
            radius = 0
        }
    }

    private static func reach(_ k: [CGFloat], radial: Bool, covering area: CGRect) -> (from: CGFloat, to: CGFloat)? {
        let corners = [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY), CGPoint(x: area.minX, y: area.maxY), CGPoint(x: area.maxX, y: area.maxY)]
        if radial {
            guard k[2] > 0 else { return nil }
            let farthest: CGFloat = corners.map { hypot($0.x - k[0], $0.y - k[1]) / k[2] }.max() ?? 1
            return (0, farthest)
        }
        let dx = k[2] - k[0], dy = k[3] - k[1], len2 = dx * dx + dy * dy
        guard len2 > 0 else { return nil }
        let places: [CGFloat] = corners.map { (($0.x - k[0]) * dx + ($0.y - k[1]) * dy) / len2 }
        return (places.min() ?? 0, places.max() ?? 1)
    }

    private static func stops(_ gradient: VectorGradient, periods: Range<Int>) -> (offsets: [Float], colors: [UInt32]) {
        var stops = Array(zip(gradient.offsets, gradient.colors))
        if let first = stops.first, first.0 > 0 { stops.insert((0, first.1), at: 0) }
        if let last = stops.last, last.0 < 1 { stops.append((1, last.1)) }
        var offsets: [Float] = [], colors: [UInt32] = []
        for period in periods {
            let reflected = gradient.spread == 1 && period & 1 != 0
            for stop in reflected ? stops.reversed() : stops {
                let offset = reflected ? 1 - stop.0 : stop.0
                offsets.append(Float(CGFloat(period - periods.lowerBound) + CGFloat(offset)) / Float(periods.count))
                colors.append(stop.1)
            }
        }
        return (offsets, colors)
    }
}
