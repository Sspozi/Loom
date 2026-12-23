import Foundation
import LoomGeometry

public enum LoomImagePlacement: Equatable {
    case fit, fill, stretch, center
    case slice(Insets), nine(Insets)
    case viewport(CGRect)

    public init?(_ mode: String) {
        switch mode {
        case "fit", "aspect": self = .fit
        case "fill", "aspectFill": self = .fill
        case "stretch", "resize": self = .stretch
        case "center": self = .center
        default:
            if mode.hasPrefix("slice") {
                self = .slice(Self.insets(mode.dropFirst(5)))
            } else if mode.hasPrefix("nine") {
                self = .nine(Self.insets(mode.dropFirst(4)))
            } else if mode.hasPrefix("viewport"), let rect = Self.viewport(mode.dropFirst(8)) {
                self = .viewport(rect)
            } else {
                return nil
            }
        }
    }

    private static func insets(_ args: Substring) -> Insets {
        let v = args.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }.map { CGFloat(max(0, $0)) }
        switch v.count {
        case 1: return Insets(top: v[0], leading: v[0], bottom: v[0], trailing: v[0])
        case 2: return Insets(top: v[0], leading: v[1], bottom: v[0], trailing: v[1])
        case 4: return Insets(top: v[0], leading: v[1], bottom: v[2], trailing: v[3])
        default: return Insets()
        }
    }

    private static func viewport(_ args: Substring) -> CGRect? {
        let fields = args.split(whereSeparator: { $0.isWhitespace || $0 == "," })
        let v = fields.compactMap { Double($0) }.map { CGFloat($0) }
        guard fields.count == 4, v.count == 4, v.allSatisfy({ $0.isFinite }), v[2] > 0, v[3] > 0 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    public var insets: Insets? {
        switch self {
        case let .slice(insets), let .nine(insets): return insets
        default: return nil
        }
    }

    public var clips: Bool { self == .fill || self == .center }

    public func rect(of size: CGSize, in frame: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0, self != .stretch else { return frame }
        return LoomContentsOverflow.placed(size, gravity: self == .fit ? .aspect : self == .center ? .center : .fill, in: frame)
    }

    public func parts(of size: CGSize, in frame: CGRect) -> [(target: CGRect, picture: CGRect)] {
        guard size.width > 0, size.height > 0, let insets else { return [(frame, rect(of: size, in: frame))] }
        let left = min(insets.leading, size.width), right = min(insets.trailing, size.width - left)
        let top = min(insets.top, size.height), bottom = min(insets.bottom, size.height - top)
        let sx = [0, left, size.width - right, size.width], sy = [0, top, size.height - bottom, size.height]
        let dx = [frame.minX, frame.minX + left, frame.maxX - right, frame.maxX], dy = [frame.minY, frame.minY + top, frame.maxY - bottom, frame.maxY]
        var parts: [(target: CGRect, picture: CGRect)] = []
        for row in 0..<3 {
            for column in 0..<3 {
                let sw = sx[column + 1] - sx[column], sh = sy[row + 1] - sy[row]
                let dw = dx[column + 1] - dx[column], dh = dy[row + 1] - dy[row]
                guard sw > 0, sh > 0, dw > 0, dh > 0 else { continue }
                let kx = dw / sw, ky = dh / sh
                parts.append((CGRect(x: dx[column], y: dy[row], width: dw, height: dh),
                              CGRect(x: dx[column] - sx[column] * kx, y: dy[row] - sy[row] * ky, width: size.width * kx, height: size.height * ky)))
            }
        }
        return parts
    }
}
