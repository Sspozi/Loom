import Foundation
import LoomCore

enum LoomSoftwarePassPolicy {
    static func accepts(_ value: Value, name: String) -> Bool {
        guard name == "identity", case let .record(fields) = value else { return false }
        guard fields["textures"] == nil || fields["textures"] == .null,
              fields["instances"] == nil || fields["instances"] == .null,
              fields["fill"]?.isTruthy != true, fields["animated"]?.isTruthy != true,
              case let .list(passes)? = fields["passes"], !passes.isEmpty else { return false }
        return passes.allSatisfy { pass in
            guard case let .record(pass) = pass else { return false }
            return pass["blur"] != nil && pass["shader"] == nil
        }
    }

    static func supports(name: String, passes: [LoomShaderPass]) -> Bool {
        name == "identity" && !passes.isEmpty && passes.allSatisfy { $0.name == nil }
    }

    static func acceptsPixels(width: Int, height: Int, maxPixels: Int) -> Bool {
        width > 0 && height > 0 && width <= maxPixels / height
    }

    static func isReadableRGBA32(bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, width: Int,
                                 isPremultipliedLast: Bool, isDefaultByteOrder: Bool) -> Bool {
        bitsPerComponent == 8 && bitsPerPixel == 32 && bytesPerRow >= width * 4 && isPremultipliedLast && isDefaultByteOrder
    }

    static func largestRadius(_ passes: [LoomShaderPass]) -> Float {
        passes.map { max($0.radius, $0.radiusY) }.max() ?? 0
    }

    static func downscaleTarget(width: Int, height: Int, factor: Int) -> (width: Int, height: Int)? {
        factor > 1 ? (width / factor, height / factor) : nil
    }
}

final class LoomSoftwarePassWork {
    private let lock = NSLock()
    private var latest = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        latest += 1
        return latest
    }

    func isLatest(_ generation: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return latest == generation
    }
}
