import Foundation
import LoomGeometry

public enum LoomImageSampling: String {
    case nearest
    case linear
    case trilinear

    public enum Step: Hashable {
        case enlarge(Int)
        case halve(Int)
    }

    private static let largestFactor = 64
    private static let pixelLimit = 1 << 24

    public init(_ name: String) { self = Self(rawValue: name) ?? .linear }

    public func step(width: Int, height: Int, shown: CGSize) -> Step? {
        guard width > 0, height > 0, shown.width > 0, shown.height > 0, shown.width.isFinite, shown.height.isFinite else { return nil }
        let across = Double(shown.width) / Double(width), down = Double(shown.height) / Double(height)
        switch self {
        case .linear: return nil
        case .nearest:
            var factor = 1
            while Double(factor) < max(across, down) - 0.001, factor < Self.largestFactor, width * height <= Self.pixelLimit / (factor * factor * 4) { factor *= 2 }
            return factor > 1 ? .enlarge(factor) : nil
        case .trilinear:
            var times = 0
            while max(across, down) * Double(2 << times) <= 1.001, min(width, height) >> (times + 1) > 0 { times += 1 }
            return times > 0 ? .halve(times) : nil
        }
    }

    public static func apply(_ step: Step, to pixels: [UInt8], width: Int, height: Int) -> (pixels: [UInt8], width: Int)? {
        guard width > 0, height > 0, pixels.count == width * height * 4 else { return nil }
        switch step {
        case let .enlarge(factor):
            return factor > 0 ? (enlarged(pixels, width, height, factor), width * factor) : nil
        case let .halve(times):
            var made = (pixels: pixels, width: width, height: height)
            for _ in 0..<times where made.width > 1 && made.height > 1 { made = halved(made.pixels, made.width, made.height) }
            return (made.pixels, made.width)
        }
    }

    private static func enlarged(_ pixels: [UInt8], _ width: Int, _ height: Int, _ factor: Int) -> [UInt8] {
        var made: [UInt8] = []
        made.reserveCapacity(pixels.count * factor * factor)
        for y in 0..<height {
            let start = made.count
            for x in 0..<width {
                let i = (y * width + x) * 4
                for _ in 0..<factor { made.append(contentsOf: pixels[i..<i + 4]) }
            }
            let row = Array(made[start...])
            for _ in 1..<factor { made.append(contentsOf: row) }
        }
        return made
    }

    private static func halved(_ pixels: [UInt8], _ width: Int, _ height: Int) -> (pixels: [UInt8], width: Int, height: Int) {
        let across = width / 2, down = height / 2
        var made = [UInt8](repeating: 0, count: across * down * 4)
        for y in 0..<down {
            let rows = y * 2..<(y == down - 1 ? height : y * 2 + 2)
            for x in 0..<across {
                let columns = x * 2..<(x == across - 1 ? width : x * 2 + 2)
                var sum = (0, 0, 0, 0)
                for row in rows {
                    for column in columns {
                        let i = (row * width + column) * 4
                        sum = (sum.0 + Int(pixels[i]), sum.1 + Int(pixels[i + 1]), sum.2 + Int(pixels[i + 2]), sum.3 + Int(pixels[i + 3]))
                    }
                }
                let count = rows.count * columns.count, i = (y * across + x) * 4
                made[i] = UInt8((sum.0 + count / 2) / count)
                made[i + 1] = UInt8((sum.1 + count / 2) / count)
                made[i + 2] = UInt8((sum.2 + count / 2) / count)
                made[i + 3] = UInt8((sum.3 + count / 2) / count)
            }
        }
        return (made, across, down)
    }
}
