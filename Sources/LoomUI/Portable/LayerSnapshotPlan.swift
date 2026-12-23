import Foundation
import LoomGeometry

enum LoomLayerSnapshotPlan {
    static func pixelMetrics(size: CGSize, scale: CGFloat, usesNativeSpace: Bool) -> (width: Int, height: Int, bytesPerRow: Int)? {
        guard size.width >= 1, size.height >= 1, scale.isFinite, scale > 0 else { return nil }
        let rounding: FloatingPointRoundingRule = usesNativeSpace ? .down : .up
        let scaledW = size.width * scale
        let scaledH = size.height * scale
        let roundedW = scaledW.rounded(rounding)
        let roundedH = scaledH.rounded(rounding)
        guard roundedW.isFinite, roundedH.isFinite, roundedW < CGFloat(Int.max), roundedH < CGFloat(Int.max) else { return nil }
        let width = Int(roundedW)
        let height = Int(roundedH)
        guard width > 0, height > 0 else { return nil }
        if !usesNativeSpace {
            return (width, height, 0)
        }
        let (rawRow, overflow) = width.multipliedReportingOverflow(by: 4)
        guard !overflow, rawRow <= Int.max - 63 else { return nil }
        return (width, height, (rawRow + 63) & ~63)
    }

    static func drawRect(frame: CGRect, in rect: CGRect) -> CGRect {
        CGRect(x: frame.minX - rect.minX, y: rect.maxY - frame.maxY, width: frame.width, height: frame.height)
    }

    static func orderedSiblings<Layer: AnyObject>(
        _ layers: [Layer], parent: (Layer) -> Layer?, children: (Layer) -> [Layer], depth: (Layer) -> CGFloat
    ) -> [Layer] {
        let included = Set(layers.map(ObjectIdentifier.init))
        var visited = Set<ObjectIdentifier>()
        var last: ObjectIdentifier?
        var result: [Layer] = []
        for layer in layers {
            guard let owner = parent(layer) else { continue }
            let id = ObjectIdentifier(owner)
            guard id != last else { continue }
            last = id
            guard visited.insert(id).inserted else { continue }
            let siblings = children(owner).filter { included.contains(ObjectIdentifier($0)) }
            let group = ordered(siblings, depth: depth)
            if result.isEmpty { result = group } else { result.append(contentsOf: group) }
        }
        return result
    }

    static func ordered<Layer>(_ layers: [Layer], depth: (Layer) -> CGFloat) -> [Layer] {
        guard layers.count > 1 else { return layers }
        let positions = layers.map { Double(depth($0)) }
        for index in 1..<positions.count where !(positions[index - 1] <= positions[index]) {
            return orderedIndices(zPositions: positions).map { layers[$0] }
        }
        return layers
    }

    static func orderedIndices(zPositions: [Double]) -> [Int] {
        guard zPositions.contains(where: { $0 != 0 }) else { return Array(zPositions.indices) }
        return zPositions.indices.sorted { zPositions[$0] < zPositions[$1] }
    }

    static func extractAlphaChannel(from source: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> [UInt8]? {
        guard width > 0, height > 0 else { return nil }
        let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: 4)
        guard !rowOverflow, bytesPerRow >= rowBytes else { return nil }
        let (sourceSize, sourceOverflow) = bytesPerRow.multipliedReportingOverflow(by: height)
        guard !sourceOverflow, source.count >= sourceSize else { return nil }
        let (pixelCount, countOverflow) = width.multipliedReportingOverflow(by: height)
        guard !countOverflow else { return nil }
        var alpha = [UInt8](repeating: 0, count: pixelCount)
        for y in 0 ..< height {
            let row = y * bytesPerRow
            let outRow = y * width
            for x in 0 ..< width {
                alpha[outRow + x] = source[row + x * 4 + 3]
            }
        }
        return alpha
    }
}
