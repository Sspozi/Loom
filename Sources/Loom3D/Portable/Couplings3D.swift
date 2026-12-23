import Foundation
import LoomCore
import Loom3DPhysics
import LoomSIMD

struct P3Coupling {
    enum Kind {
        case gear(axis: F3, oldA: simd_quatf, oldB: simd_quatf)
        case pulley(F3, F3)
    }

    let owner: Int32
    let target: Int32
    let ratio: Float
    let breakImpulse: Float
    let slot: Int
    var reference: Float
    var kind: Kind
}

extension ScenePhysics {
    func makeCoupling(_ n: Node3D, _ target: Node3D, _ r: LoomRecord, kind: String, slot: Int) -> Bool {
        guard world.jointCount + couplings.count < limits.maxJoints,
              n.bodyType == .dynamic || target.bodyType == .dynamic else { return false }
        let ratio = Self.float(r, "ratio", 1, 0.05...20)
        let threshold = Self.float(r, "breakImpulse", 0, 0...1e6)
        let a = target.body, b = n.body
        let reference: Float
        let definition: P3Coupling.Kind
        if kind == "gear" {
            let axis = Self.vec(r, "axis", limit: 1) ?? F3(0, 1, 0)
            let unit = simd_length_squared(axis) > 0.0001 ? simd_normalize(axis) : F3(0, 1, 0)
            definition = .gear(axis: unit, oldA: world.rotation(a), oldB: world.rotation(b))
            reference = 0
        } else {
            let pa = world.position(a), pb = world.position(b)
            let anchorA = Self.vec(r, "anchor", limit: limits.maxExtent) ?? (pa + F3(0, 2, 0))
            let anchorB = Self.vec(r, "pulleyAnchor", limit: limits.maxExtent) ?? (pb + F3(0, 2, 0))
            definition = .pulley(anchorA, anchorB)
            reference = simd_distance(pa, anchorA) + ratio * simd_distance(pb, anchorB)
        }
        couplings.append(P3Coupling(owner: b, target: a, ratio: ratio, breakImpulse: threshold, slot: slot, reference: reference, kind: definition))
        return true
    }

    func applyCouplings(_ h: Float) {
        var broken: [Int] = []
        for index in couplings.indices {
            var coupling = couplings[index]
            let a = coupling.target, b = coupling.owner, ratio = coupling.ratio
            guard world.isAwake(a) || world.isAwake(b) else { continue }
            let impulse: Float
            switch coupling.kind {
            case let .gear(axis, oldA, oldB):
                let qa = world.rotation(a), qb = world.rotation(b)
                let da = qa * oldA.conjugate, db = qb * oldB.conjugate
                let changeA = (2 * atan2(simd_dot(da.imag, axis), da.real)).remainder(dividingBy: 2 * .pi)
                let changeB = (2 * atan2(simd_dot(db.imag, axis), db.real)).remainder(dividingBy: 2 * .pi)
                coupling.reference += changeA + ratio * changeB
                coupling.kind = .gear(axis: axis, oldA: qa, oldB: qb)
                let weight = world.inverseAngularMass(a, along: axis) + ratio * ratio * world.inverseAngularMass(b, along: axis)
                guard weight > 0 else { continue }
                let speed = simd_dot(world.angularVelocity(a) + ratio * world.angularVelocity(b), axis)
                let correction = min(max(coupling.reference * 0.16 / h, -20), 20)
                impulse = -(speed + correction) / weight
                world.applyAngularImpulse(a, axis * impulse)
                world.applyAngularImpulse(b, axis * (ratio * impulse))
            case let .pulley(anchorA, anchorB):
                let pa = world.position(a) - anchorA, pb = world.position(b) - anchorB
                let la = simd_length(pa), lb = simd_length(pb)
                guard la > 0.00001, lb > 0.00001 else { continue }
                let u = pa / la, v = pb / lb
                let ma = world.mass(a), mb = world.mass(b)
                let weight = (ma > 0 ? 1 / ma : 0) + (mb > 0 ? ratio * ratio / mb : 0)
                guard weight > 0 else { continue }
                let speed = simd_dot(world.linearVelocity(a), u) + ratio * simd_dot(world.linearVelocity(b), v)
                let correction = min(max((la + ratio * lb - coupling.reference) * 0.16 / h, -20), 20)
                impulse = -(speed + correction) / weight
                world.applyLinearImpulse(a, u * impulse)
                world.applyLinearImpulse(b, v * (ratio * impulse))
            }
            if coupling.breakImpulse > 0 && abs(impulse) >= coupling.breakImpulse {
                note("physicsBreak3d", [.string(owner(b)?.id ?? ""), .string("joint"), .double(Double(abs(impulse)))])
                owner(b)?.brokenJoints.insert(coupling.slot)
                broken.append(index)
            } else {
                couplings[index] = coupling
            }
        }
        for index in broken.reversed() { couplings.remove(at: index) }
    }
}
