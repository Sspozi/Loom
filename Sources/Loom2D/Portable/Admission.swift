import LoomSIMD

let p2MaxMagnitude: Float = 1e12
let p2MaxShapes = 1 << 22
let p2MaxContacts = 1 << 22
let p2MaxJoints = 1 << 20
let p2MaxGeometryRows = 1 << 24
let p2MaxWorkers = 64

@inline(__always) func p2Valid(_ x: Float) -> Bool { abs(x) <= p2MaxMagnitude }
@inline(__always) func p2Valid(_ v: V2) -> Bool { all(simd_abs(v) .<= V2(repeating: p2MaxMagnitude)) }

extension P2WorldDef {
    var validated: P2WorldDef {
        let base = P2WorldDef()
        var d = self
        func number(_ value: Float, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
            p2Valid(value) ? min(max(value, range.lowerBound), range.upperBound) : fallback
        }
        if !p2Valid(d.gravity) { d.gravity = base.gravity }
        d.contactHertz = number(d.contactHertz, base.contactHertz, 0...1000)
        d.contactDampingRatio = number(d.contactDampingRatio, base.contactDampingRatio, 0...1000)
        d.jointHertz = number(d.jointHertz, base.jointHertz, 0...1000)
        d.jointDampingRatio = number(d.jointDampingRatio, base.jointDampingRatio, 0...1000)
        d.contactPushMaxVelocity = number(d.contactPushMaxVelocity, base.contactPushMaxVelocity, 0...1e6)
        d.restitutionThreshold = number(d.restitutionThreshold, base.restitutionThreshold, 0...1e6)
        d.maxLinearSpeed = number(d.maxLinearSpeed, base.maxLinearSpeed, 0...1e6)
        d.sleepThreshold = number(d.sleepThreshold, base.sleepThreshold, 0...1e6)
        d.timeToSleep = number(d.timeToSleep, base.timeToSleep, 0...1e6)
        d.maxBodies = min(max(d.maxBodies, 0), base.maxBodies)
        d.workers = min(max(d.workers, 1), p2MaxWorkers)
        return d
    }
}
