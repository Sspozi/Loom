import Foundation
import LoomCore

enum DemoArtifacts {
    struct PixelDifference: Equatable {
        let count: Int
        let total: Int
        let maximum: Int

        var text: String { "\(count) / \(total) pixels differ · max channel delta \(maximum)/255" }
    }

    static func comparePixels(_ actual: Data, golden expected: Data) throws -> PixelDifference {
        guard actual.count == expected.count, !actual.isEmpty, actual.count.isMultiple(of: 4) else {
            throw LoomToolError("Unable to read snapshot pixels")
        }
        var changed = 0
        var maximum = 0
        let blockBytes = 16_384
        for start in stride(from: 0, to: actual.count, by: blockBytes) {
            let end = min(start + blockBytes, actual.count)
            let currentBlock = actual[(actual.startIndex + start)..<(actual.startIndex + end)]
            let goldenBlock = expected[(expected.startIndex + start)..<(expected.startIndex + end)]
            if currentBlock == goldenBlock { continue }

            let currentPixels = Array(currentBlock)
            let goldenPixels = Array(goldenBlock)
            for pixel in stride(from: 0, to: currentPixels.count, by: 4) {
                let red = abs(Int(currentPixels[pixel]) - Int(goldenPixels[pixel]))
                let green = abs(Int(currentPixels[pixel + 1]) - Int(goldenPixels[pixel + 1]))
                let blue = abs(Int(currentPixels[pixel + 2]) - Int(goldenPixels[pixel + 2]))
                let alpha = abs(Int(currentPixels[pixel + 3]) - Int(goldenPixels[pixel + 3]))
                let delta = max(max(red, green), max(blue, alpha))
                if delta > 0 { changed += 1 }
                maximum = max(maximum, delta)
            }
        }
        return PixelDifference(count: changed, total: actual.count / 4, maximum: maximum)
    }

    static func disassembly(_ document: Document, bytes: Data) -> String {
        let version = bytes.count >= 6
            ? UInt16(bytes[bytes.startIndex + 4]) | (UInt16(bytes[bytes.startIndex + 5]) << 8)
            : 0
        var lines = ["LOOM v\(version) · \(bytes.count) bytes", "\(document.nodes.count) nodes · \(document.exprs.count) expressions · \(document.actions.count) actions", ""]
        for (index, expression) in document.exprs.prefix(150).enumerated() {
            lines.append("expression #\(index)")
            lines += expression.code.prefix(60).map { "  \($0)" }
        }
        for (index, action) in document.actions.prefix(100).enumerated() {
            lines.append("action #\(index)")
            lines += action.ops.prefix(60).map { "  \($0)" }
        }
        if document.exprs.count > 150 || document.actions.count > 100 { lines.append("Showing the first 150 expressions and 100 actions. Export .loomb for the full document.") }
        return lines.joined(separator: "\n")
    }

    static func value(_ json: String) throws -> Value {
        guard let value = LoomJSON.decodeUTF8(Data(json.utf8), maxBytes: 1 << 20, maxNodes: 32_768) else {
            throw LoomToolError("Invalid fixture JSON")
        }
        return value
    }
}
