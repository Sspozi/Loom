import Foundation
import LoomCore

struct LoomGlassWaveShapes {
    private(set) var model: LoomGlassWaveModel?
    private(set) var disc: LoomGlassDiscModel?
    private var heard: Double?

    mutating func configure(_ next: LoomGlassWaveSpec, after previous: LoomGlassWaveSpec) -> Bool {
        let restarts = model == nil || next.seed != previous.seed || next.crests != previous.crests
        if restarts {
            model = LoomGlassWaveModel(crests: next.crests, seed: next.seed)
            heard = nil
        }
        if next.disc == nil {
            disc = nil
        } else if disc == nil || restarts {
            disc = LoomGlassDiscModel(seed: next.seed)
        }
        disc?.setActive(next.animated)
        return restarts
    }

    mutating func hears(_ level: Double) -> Bool {
        guard level != heard else { return false }
        heard = level
        return true
    }

    mutating func setLevel(_ level: Double, of spec: LoomGlassWaveSpec) {
        let share = CGFloat(level) / spec.maxLevel
        model?.setLevel(share)
        disc?.setLevel(share)
    }

    mutating func advance(by seconds: Double) {
        if disc != nil { disc?.advance(by: CGFloat(seconds)) } else { model?.advance(by: CGFloat(seconds)) }
    }

    func parameters(width: CGFloat, spec: LoomGlassWaveSpec) -> [Float]? {
        if let disc, let side = spec.disc { return disc.parameters(disc: side, flat: spec.flat) }
        return model?.parameters(width: width, spec: spec)
    }
}
