import Foundation
import LoomCore

struct LoomShaderChainPlan {
    struct Size: Equatable {
        var width: Int
        var height: Int
    }

    struct Blur: Equatable {
        var vertical: Bool
        var sigma: Float
        var extendsEdges = false
        var within: SIMD4<Float>?
        var linearLight = false

        var uniform: [Float] {
            let taps = LoomBlurKernel.taps(sigma: sigma)
            var out = [Float](repeating: 0, count: 4 + 128 + 8)
            out[0] = vertical ? 0 : 1
            out[1] = vertical ? 1 : 0
            out[2] = Float(taps.count / 2)
            out[3] = extendsEdges ? 1 : 0
            for (i, v) in taps.prefix(128).enumerated() { out[4 + i] = v }
            if let within {
                out[132] = within.x
                out[133] = within.y
                out[134] = within.z
                out[135] = within.w
            }
            out[136] = linearLight ? 1 : 0
            return out
        }
    }

    enum Kind: Equatable {
        case shader(Int)
        case copy
        case blur(Blur)
    }

    struct Draw: Equatable {
        var kind: Kind
        var size: Size
        var intoTarget = false
        var scale: CGFloat
        var contentScale: CGFloat
    }

    static let maxSigma: Float = 40

    private(set) var draws: [Draw] = []

    init(_ passes: [LoomShaderPass], target: Size, size: CGSize, scale: CGFloat) {
        guard !passes.isEmpty else { return }
        var current = target
        for (index, pass) in passes.enumerated() {
            let last = index == passes.count - 1
            let scaled = Size(width: max(1, Int((CGFloat(target.width) * CGFloat(pass.scale)).rounded())),
                              height: max(1, Int((CGFloat(target.height) * CGFloat(pass.scaleY)).rounded())))
            if pass.name != nil {
                draws.append(Draw(kind: .shader(index), size: scaled, intoTarget: last && scaled == target,
                                  scale: scale * CGFloat(scaled.width) / CGFloat(target.width),
                                  contentScale: scale * CGFloat(current.width) / CGFloat(target.width)))
                current = scaled
                continue
            }
            guard max(pass.radius, pass.radiusY) * Float(scale) > 0.01 else { continue }
            while Self.sigma(pass, at: current, of: target, scale: scale) > Self.maxSigma, current.width > 2, current.height > 2 {
                current = Size(width: max(1, current.width / 2), height: max(1, current.height / 2))
                draws.append(Draw(kind: .copy, size: current, scale: scale, contentScale: scale))
            }
            let output = Size(width: min(current.width, scaled.width), height: min(current.height, scaled.height))
            let horizontal = Blur(vertical: false, sigma: pass.radius * Float(scale) * Float(current.width) / Float(target.width),
                                  extendsEdges: pass.extendsEdges, within: Self.normalizedWithin(pass.within, size: size), linearLight: pass.linearLight)
            let vertical = Blur(vertical: true, sigma: pass.radiusY * Float(scale) * Float(current.height) / Float(target.height),
                                extendsEdges: pass.extendsEdges, linearLight: pass.linearLight)
            draws.append(Draw(kind: .blur(horizontal), size: Size(width: output.width, height: current.height), scale: scale, contentScale: scale))
            draws.append(Draw(kind: .blur(vertical), size: output, intoTarget: last && output == target, scale: scale, contentScale: scale))
            current = output
        }
        if draws.last?.intoTarget != true {
            draws.append(Draw(kind: .copy, size: target, intoTarget: true, scale: scale, contentScale: scale))
        }
    }

    private static func sigma(_ pass: LoomShaderPass, at current: Size, of target: Size, scale: CGFloat) -> Float {
        max(pass.radius * Float(current.width) / Float(target.width), pass.radiusY * Float(current.height) / Float(target.height)) * Float(scale)
    }

    static func normalizedWithin(_ rect: SIMD4<Float>?, size: CGSize) -> SIMD4<Float>? {
        guard let rect, size.width > 0, size.height > 0 else { return nil }
        let w = Float(size.width), h = Float(size.height)
        let minX = max(0, min(1, rect.x / w)), minY = max(0, min(1, rect.y / h))
        let maxX = max(minX, min(1, (rect.x + rect.z) / w)), maxY = max(minY, min(1, (rect.y + rect.w) / h))
        guard maxX > minX, maxY > minY else { return nil }
        return SIMD4(minX, minY, maxX, maxY)
    }
}
