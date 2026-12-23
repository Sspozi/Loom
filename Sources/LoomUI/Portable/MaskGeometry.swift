import Foundation
import LoomCore

struct LoomSlicedMaskGeometry: Equatable {
    let scale: CGFloat
    let center: CGRect

    init?(_ mask: LoomRecord, width: Int, height: Int) {
        guard let mode = mask["slice"]?.asString, let scale = Self.scale(mask["assetScale"]), let caps = Self.caps(mode) else { return nil }
        let size = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        guard Self.stretches(size.width, between: caps.left + caps.right), Self.stretches(size.height, between: caps.top + caps.bottom) else { return nil }
        let center = LoomImageTransform.contentsCenter(caps, imageSize: size)
        guard center.width > 0, center.height > 0 else { return nil }
        self.scale = scale
        self.center = center
    }

    private static func scale(_ value: Value?) -> CGFloat? {
        let scale: CGFloat
        switch value {
        case let .int(value)?: scale = CGFloat(value)
        case let .double(value)?: scale = CGFloat(value)
        default: return nil
        }
        return scale.isFinite && scale > 0 ? scale : nil
    }

    private static func caps(_ mode: String) -> NSEdgeInsets? {
        let parts = mode.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0] == "slice" else { return nil }
        let fields = parts[1].split { $0.isWhitespace || $0 == "," }
        let values = fields.compactMap { Double($0) }.map { CGFloat($0) }
        guard fields.count == 4, values.count == 4, values.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return nil }
        return NSEdgeInsets(top: values[0], left: values[1], bottom: values[2], right: values[3])
    }

    private static func stretches(_ length: CGFloat, between caps: CGFloat) -> Bool {
        length.isFinite && length > 0 && (caps == 0 || caps + 1 <= length)
    }
}

struct LoomShapeMaskGeometry: Equatable {
    let frame: CGRect
    let radius: CGFloat

    init(circle: Bool, in size: CGSize) {
        let bounds = CGRect(origin: .zero, size: size)
        frame = circle ? bounds.insetBy(dx: max(0, (bounds.width - bounds.height) / 2), dy: max(0, (bounds.height - bounds.width) / 2)) : bounds
        radius = min(frame.width, frame.height) / 2
    }
}
