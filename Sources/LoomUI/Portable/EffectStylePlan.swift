import Foundation
import LoomCore
import LoomGeometry

struct LoomShadowPlan: Equatable {
    let color: ColorRef?
    let radius: CGFloat
    let opacity: Float
    let offset: CGSize
    let usesPath: Bool

    init?(_ shadowStyle: Value, pathDataEmpty: Bool) {
        guard case .record = shadowStyle else { return nil }
        let radius = LoomGradientPlan.number(LoomSurfaceValues.field(shadowStyle, "radius")) ?? 6
        self.radius = radius
        color = ColorRef(LoomSurfaceValues.field(shadowStyle, "color") ?? .null)
        opacity = Float(LoomGradientPlan.number(LoomSurfaceValues.field(shadowStyle, "opacity")) ?? 0.18)
        offset = CGSize(
            width: LoomGradientPlan.number(LoomSurfaceValues.field(shadowStyle, "x")) ?? 0,
            height: LoomGradientPlan.number(LoomSurfaceValues.field(shadowStyle, "y")) ?? radius / 3
        )
        usesPath = pathDataEmpty && LoomSurfaceValues.field(shadowStyle, "path") != .bool(false)
    }
}

struct LoomPathOutlineSpec: Equatable {
    let widths: [CGFloat]
    let cap: LoomStrokeCap
    let join: LoomStrokeJoin

    init?(_ record: LoomRecord) {
        guard let value = record["outline"], value != .null else { return nil }
        var parsed: [CGFloat] = []
        if case let .list(items) = value {
            parsed = items.compactMap { LoomGradientPlan.number($0) }
        } else if let width = LoomGradientPlan.number(value) {
            parsed = [width]
        }
        parsed = parsed.filter { $0.isFinite && $0 > 0 }
        guard !parsed.isEmpty else { return nil }
        widths = Array(parsed.prefix(8))
        cap = LoomStrokeCap(named: record["cap"]?.asString ?? "")
        join = LoomStrokeJoin(named: record["join"]?.asString ?? "")
    }
}

struct LoomShimmerCornerPlan: Equatable {
    let corner: CGFloat
    let drawnRadius: CGFloat
    let layerRadius: CGFloat

    init(uniformRadius: CGFloat, size: CGSize, cutout: Bool, continuous: Bool, allCornersMasked: Bool, leaf: Bool) {
        corner = min(uniformRadius, min(size.width, size.height) / 2)
        let radius = cutout ? 0 : corner
        let drawn = radius > 0 && !continuous && allCornersMasked
        if drawn {
            drawnRadius = radius
        } else if leaf, cutout, radius == 0, corner > 0 {
            drawnRadius = -1
        } else {
            drawnRadius = 0
        }
        layerRadius = drawn ? 0 : radius
    }
}

struct LoomWallpaperPatternStyle: Equatable {
    let explicitSize: CGSize?
    let invert: Bool
    let blend: Bool
    let tiled: Bool
    let opacity: Float
    let fromBottom: Bool

    init(_ record: LoomRecord, colorCount: Int, intensityValue: CGFloat, isDark: Bool) {
        if case let .list(wh)? = record["patternSize"], wh.count == 2 {
            explicitSize = CGSize(width: wh[0].asDouble ?? 0, height: wh[1].asDouble ?? 0)
        } else {
            explicitSize = nil
        }
        let invertValue = record["invert"] ?? .null
        invert = (invertValue == .null ? isDark : invertValue.isTruthy) || colorCount == 1
        blend = colorCount > 0 && !invert
        tiled = colorCount > 1
        let intensity = Float(abs(intensityValue) / 100)
        opacity = blend ? intensity : 1
        fromBottom = colorCount > 0
    }
}

enum LoomMaskStyle: Equatable {
    case none
    case passthrough
    case pending(LoomPendingSweep)
    case shimmer
    case path(data: String, outline: LoomPathOutlineSpec?, strokeWidth: CGFloat, cap: LoomStrokeCap, join: LoomStrokeJoin, evenOdd: Bool)
    case image(name: String)
    case circle
    case capsule

    static func resolve(_ mask: Value, width: CGFloat, hasImage: (String) -> Bool) -> LoomMaskStyle {
        if mask == .null { return .none }
        if mask == .string("content") || mask == LoomRasterSpace.group || mask == LoomRasterSpace.thumb {
            return .passthrough
        }
        let shape: String
        let imageName: String?
        switch mask {
        case let .string(name):
            shape = name
            imageName = nil
        case let .record(r):
            shape = r["value"]?.text ?? ""
            imageName = r["image"]?.text
        default:
            shape = ""
            imageName = nil
        }
        if let sweep = LoomPendingSweep(mask, width: width) {
            return .pending(sweep)
        }
        if shape == "shimmer" {
            return .shimmer
        }
        if case let .record(r) = mask, let data = r["path"]?.asString {
            let outline = LoomPathOutlineSpec(r)
            let strokeWidth = outline == nil ? max(0, LoomGradientPlan.number(r["stroke"]) ?? 0) : 0
            return .path(
                data: data,
                outline: outline,
                strokeWidth: strokeWidth,
                cap: LoomStrokeCap(named: r["cap"]?.asString ?? ""),
                join: LoomStrokeJoin(named: r["join"]?.asString ?? ""),
                evenOdd: r["fillRule"]?.asString == "evenOdd"
            )
        }
        if let imageName, hasImage(imageName) {
            return .image(name: imageName)
        }
        if shape == "circle" { return .circle }
        if shape == "capsule" { return .capsule }
        return .none
    }
}
