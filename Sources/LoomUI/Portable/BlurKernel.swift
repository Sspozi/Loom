import Foundation
import LoomCore

enum LoomBlurKernel {
    static func taps(sigma: Float) -> [Float] {
        guard sigma > 0.01 else { return [0, 1] }
        let reach = min(126, Int((sigma * 3).rounded(.up)))
        var weights = [Float](repeating: 0, count: reach + 1)
        var total: Float = 0
        for k in 0...reach {
            let w = Float(exp(-Double(k * k) / Double(2 * sigma * sigma)))
            weights[k] = w
            total += k == 0 ? w : 2 * w
        }
        var taps: [Float] = [0, weights[0] / total]
        var k = 1
        while k <= reach {
            let w1 = weights[k]
            let w2 = k + 1 <= reach ? weights[k + 1] : 0
            let w = w1 + w2
            if w == 0 { break }
            taps.append((Float(k) * w1 + Float(k + 1) * w2) / w)
            taps.append(w / total)
            k += 2
        }
        return taps
    }
}

extension LoomShaderPass {
    static func blurTaps(sigma: Float) -> [Float] {
        LoomBlurKernel.taps(sigma: sigma)
    }
}
