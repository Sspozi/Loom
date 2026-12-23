import Foundation
import LoomSIMD
import LoomCore
import LoomGame

struct P3NavAgent {
    var path: [F3]
    var index: Int
    var speed: Float
    var id: String
}

final class Scene3DGame {
    var rig = LoomCameraRig()
    var rigged = false
    var lastTarget: F3?
    var nav: LoomNavMesh?
    var navSignature = 0
    var navPolygons: [[F3]] = []
    var path: [F3] = []
    var fixedTicking = false
    var budget = LoomTickBudget()
    var navGrids: [String: NavGrid3D] = [:]
    var navBudget = NavBudget3D()
}

extension Scene3DModel {
    static func rounded(_ v: Float) -> Value { .double((Double(v) * 1000).rounded() / 1000) }

    static func vecOrNil(_ v: Value?) -> F3? {
        guard let l = v?.asList, l.count == 3 else { return nil }
        let f = F3(float(l[0], .nan), float(l[1], .nan), float(l[2], .nan))
        return f.x.isFinite && f.y.isFinite && f.z.isFinite ? f : nil
    }
}

extension ScenePhysics {
    static let maxNavAgents = 32

    func stepNavAgents(_ h: Float) {
        for body in navAgents.keys.sorted() {
            guard var a = navAgents[body], world.isValid(body), characters[body] != nil else {
                navAgents[body] = nil
                continue
            }
            let p = world.transform(body).p
            var walk = F3.zero
            while a.index < a.path.count {
                let d = a.path[a.index] - p
                let flat = F3(d.x, 0, d.z)
                let dist = simd_length(flat)
                if dist <= max(0.05, a.speed * h) {
                    a.index += 1
                    continue
                }
                walk = flat / dist * min(a.speed, dist / h)
                break
            }
            if a.index >= a.path.count {
                navAgents[body] = nil
                walkCharacter(body, .zero)
                note("arrive3d", [.string(a.id)])
            } else {
                navAgents[body] = a
                walkCharacter(body, walk)
            }
        }
    }
}
