import Foundation
import LoomSIMD
import LoomCore
import Loom3DPhysics

struct P3Wheel {
    weak var node: Node3D?
    var mount: F3
    var baseRot: simd_quatf
    var radius: Float
    var drive: Bool
    var steer: Bool
    var compression: Float = 0
    var spin: Float = 0
    var contact = false
}

struct P3Vehicle {
    var wheels: [P3Wheel] = []
    var engine: Float
    var brakeForce: Float
    var steerMax: Float
    var hertz: Float
    var damping: Float
    var travel: Float
    var grip: Float
    var throttle: Float = 0
    var steering: Float = 0
    var brake: Float = 0
    var steerAngle: Float = 0
}

extension ScenePhysics {
    static let vehicleBit: UInt32 = 0x0800_0000
    static let maxVehicles = 8
    static let maxWheels = 8
    static let vehicleForward = F3(0, 0, -1)

    func makeVehicle(_ r: LoomRecord) -> P3Vehicle {
        P3Vehicle(engine: ScenePhysics.float(r, "engine", 12, 0...1000),
                  brakeForce: ScenePhysics.float(r, "brake", 20, 0...1000),
                  steerMax: ScenePhysics.float(r, "steer", 30, 0...80) * .pi / 180,
                  hertz: ScenePhysics.float(r, "hertz", 4, 0.5...30),
                  damping: ScenePhysics.float(r, "damping", 0.5, 0...5),
                  travel: ScenePhysics.float(r, "travel", 0.3, 0.01...limits.maxExtent),
                  grip: ScenePhysics.float(r, "grip", 1.2, 0...10))
    }

    func attachWheels(_ scene: Scene3DModel) {
        guard !vehicles.isEmpty || !wheelNodes.isEmpty else { return }
        wheelNodes.removeAll { $0.seen != generation || $0.bodySpec == .null }
        for key in vehicles.keys {
            vehicles[key]?.wheels.removeAll { w in
                guard let n = w.node, n.seen == generation, let id = n.bodySpec.asRecord?["vehicle"]?.asString else { return true }
                return scene.node(id)?.body != key
            }
        }
        for n in wheelNodes {
            guard let spec = n.bodySpec.asRecord, let id = spec["vehicle"]?.asString,
                  let chassis = scene.node(id), chassis.body >= 0, var v = vehicles[chassis.body] else { continue }
            if let i = v.wheels.firstIndex(where: { $0.node === n }) {
                v.wheels[i].drive = spec["drive"]?.isTruthy ?? true
                v.wheels[i].steer = spec["steer"]?.isTruthy ?? (v.wheels[i].mount.z < 0)
                vehicles[chassis.body] = v
                continue
            }
            guard v.wheels.count < ScenePhysics.maxWheels else { continue }
            let base = docPose(chassis), pose = docPose(n)
            let mount = simd_act(base.q.inverse, pose.p - base.p)
            let radius = max(0.02, min(limits.maxExtent, max(n.size.x, n.size.y, n.size.z) * 0.5))
            v.wheels.append(P3Wheel(node: n, mount: mount, baseRot: base.q.inverse * pose.q, radius: radius,
                                    drive: spec["drive"]?.isTruthy ?? true, steer: spec["steer"]?.isTruthy ?? (mount.z < 0)))
            vehicles[chassis.body] = v
            n.driven = true
            n.bodyPos = pose.p
            n.bodyRot = pose.q
        }
    }

    func driveVehicle(_ body: Int32, throttle: Float, steer: Float, brake: Float) {
        guard var v = vehicles[body] else { return }
        v.throttle = max(-1, min(1, throttle))
        v.steering = max(-1, min(1, steer))
        v.brake = max(0, min(1, brake))
        vehicles[body] = v
        world.wake(body)
        kicked = true
    }

    func stepVehicles(_ h: Float) {
        for body in vehicles.keys.sorted() {
            guard var v = vehicles[body], world.isValid(body), !v.wheels.isEmpty else { continue }
            stepVehicle(body, &v, h)
            vehicles[body] = v
        }
    }

    func stepVehicle(_ body: Int32, _ v: inout P3Vehicle, _ h: Float) {
        let xf = world.transform(body)
        let q = xf.q
        let up = simd_act(q, F3(0, 1, 0))
        let mass = world.mass(body)
        guard mass > 0 else { return }
        let quarter = mass / Float(v.wheels.count)
        let omega = 2 * Float.pi * v.hertz
        let k = quarter * omega * omega
        let c = 2 * v.damping * quarter * omega
        let target = v.steering * v.steerMax
        let rate = 3 * h
        v.steerAngle += max(-rate, min(rate, target - v.steerAngle))
        let driven = max(1, v.wheels.reduce(0) { $0 + ($1.drive ? 1 : 0) })
        let com = world.center(body)
        let lin = world.linearVelocity(body), ang = world.angularVelocity(body)
        var active = v.throttle != 0 || v.brake > 0
        for i in v.wheels.indices {
            var w = v.wheels[i]
            let mountW = xf.p + simd_act(q, w.mount)
            let reach = v.travel + w.radius
            let steerRot = w.steer ? simd_quatf(angle: v.steerAngle, axis: up) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            var forward = simd_act(steerRot, simd_act(q, ScenePhysics.vehicleForward))
            guard let hit = world.rayCastClosest(from: mountW, to: mountW - up * reach, mask: ~ScenePhysics.vehicleBit) else {
                w.contact = false
                w.compression = max(0, w.compression - h * 2)
                if w.drive { w.spin += v.throttle * 8 * h }
                v.wheels[i] = w
                continue
            }
            w.contact = true
            let x = reach * (1 - hit.fraction)
            w.compression = x
            let point = hit.point
            let vp = lin + simd_cross(ang, point - com)
            let load = max(0, k * x - c * simd_dot(vp, up))
            let n = hit.normal
            forward -= n * simd_dot(forward, n)
            let fl = simd_length(forward)
            guard fl > 1e-5 else { v.wheels[i] = w; continue }
            forward /= fl
            let side = simd_normalize(simd_cross(n, forward))
            let vf = simd_dot(vp, forward), vs = simd_dot(vp, side)
            let maxImpulse = v.grip * load * h
            let lateral = max(-maxImpulse, min(maxImpulse, -vs * quarter * 0.5))
            var long: Float = w.drive ? v.throttle * v.engine * mass / Float(driven) * h : 0
            if v.brake > 0 {
                let stop = v.brake * v.brakeForce * quarter * h
                long += max(-stop, min(stop, -vf * quarter))
            }
            long = max(-maxImpulse, min(maxImpulse, long))
            world.applyLinearImpulse(body, up * (load * h), at: point)
            let tire = point + up * (simd_dot(com - point, up) * 0.7)
            world.applyLinearImpulse(body, side * lateral + forward * long, at: tire)
            w.spin += vf / w.radius * h
            if abs(vs) > 0.01 || abs(vf) > 0.01 { active = true }
            v.wheels[i] = w
        }
        if active { world.wake(body) }
    }

    func drawWheels() {
        for (body, v) in vehicles {
            guard let chassis = owner(body) else { continue }
            let p = chassis.bodyPos, q = chassis.bodyRot
            for w in v.wheels {
                guard let n = w.node else { continue }
                let drop = v.travel - w.compression
                let local = w.mount - F3(0, drop, 0)
                let steer = w.steer ? simd_quatf(angle: v.steerAngle, axis: F3(0, 1, 0)) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                let spin = simd_quatf(angle: -w.spin.truncatingRemainder(dividingBy: 2 * .pi), axis: F3(1, 0, 0))
                n.bodyPos = p + simd_act(q, local)
                n.bodyRot = simd_normalize(q * steer * spin * w.baseRot)
                n.driven = true
            }
        }
    }
}
