import Foundation
import LoomSIMD
import LoomCore
import Loom3DPhysics

extension LoomScenePlugin {
    static let bodyShape = LoomShape.builder(["position", "center", "rotation", "velocity", "spin", "forward", "up", "right", "mass", "awake"])
    static let contactShape = LoomShape.builder(["id", "normal", "point", "impulse"])

    static func value(_ v: F3) -> Value { .list([.double(Double(v.x)), .double(Double(v.y)), .double(Double(v.z))]) }

    static func vector(_ v: Value?) -> F3? {
        guard let l = v?.asList, l.count >= 3, let x = l[0].asDouble, let y = l[1].asDouble, let z = l[2].asDouble,
              x.isFinite, y.isFinite, z.isFinite else { return nil }
        return F3(Float(max(-1e7, min(1e7, x))), Float(max(-1e7, min(1e7, y))), Float(max(-1e7, min(1e7, z))))
    }

    static func quaternion(_ v: Value?) -> simd_quatf? {
        guard let l = v?.asList, l.count >= 4 else { return nil }
        let c = l.prefix(4).compactMap(\.asFiniteFloat)
        guard c.count == 4 else { return nil }
        let q = simd_quatf(ix: c[0], iy: c[1], iz: c[2], r: c[3])
        let len = simd_length(q.vector)
        return len > 1e-6 ? simd_quatf(vector: q.vector / len) : nil
    }

    func customBody(_ args: [Value]) -> (ScenePhysics, Node3D)? {
        guard let ph = physics, let id = args.first?.asString, let n = scene.node(id), n.body >= 0, ph.world.isValid(n.body) else { return nil }
        return (ph, n)
    }

    func queryCustom(_ name: String, _ args: [Value]) -> Value? {
        switch name {
        case "g3d.body":
            guard let (ph, n) = customBody(args) else { return .null }
            let w = ph.world, b = n.body
            let q = w.rotation(b)
            return Self.bodyShape.make([
                Self.value(w.position(b)),
                Self.value(w.center(b)),
                .list([.double(Double(q.imag.x)), .double(Double(q.imag.y)), .double(Double(q.imag.z)), .double(Double(q.real))]),
                Self.value(w.linearVelocity(b)),
                Self.value(w.angularVelocity(b)),
                Self.value(simd_act(q, F3(0, 0, -1))),
                Self.value(simd_act(q, F3(0, 1, 0))),
                Self.value(simd_act(q, F3(1, 0, 0))),
                .double(Double(w.mass(b))),
                .bool(w.isAwake(b)),
            ])
        case "g3d.contacts":
            guard let (ph, n) = customBody(args) else { return .list([]) }
            var out: [Value] = []
            ph.world.visitTouching(n.body) { other, normal, point, impulse in
                guard out.count < 16 else { return }
                out.append(Self.contactShape.make([.string(ph.owner(other).map { scene.idOf($0) } ?? ""), Self.value(normal), Self.value(point), .double(Double(impulse))]))
            }
            return .list(out)
        case "g3d.overlap":
            guard let ph = physics, let c = Self.vector(args.first), let r = args.count > 1 ? args[1].asDouble : nil, r.isFinite else { return .list([]) }
            var shapes: [Int32] = []
            ph.world.overlap(.sphere(radius: Float(max(0.001, min(r, 1000)))), at: P3Transform(p: c), mask: layerMask(ph, args, 2), &shapes)
            var ids = Set<String>()
            for shape in shapes.prefix(256) {
                if let o = ph.owner(ph.world.bodyOwningShape(shape)) {
                    let id = scene.idOf(o)
                    if !id.isEmpty { ids.insert(id) }
                }
            }
            return .list(ids.sorted().prefix(64).map(Value.string))
        case "g3d.tickBudget":
            let b = game.budget
            return .record(["budgetMs": .double(b.budgetMs), "lastMs": .double(b.lastMs), "maxMs": .double(b.maxMs),
                            "frozen": .bool(b.frozen), "diagnostic": .string(b.diagnostic)])
        default:
            return nil
        }
    }

    func performCustom(_ name: String, _ args: [Value]) -> Bool {
        switch name {
        case "g3d.setCamera":
            if let eye = Self.vector(args.first), let target = Self.vector(args.count > 1 ? args[1] : nil) {
                var up = Self.vector(args.count > 2 ? args[2] : nil) ?? F3(0, 1, 0)
                up = simd_length(up) > 1e-6 ? simd_normalize(up) : F3(0, 1, 0)
                let fov = args.clampedFloat(at: 3, in: 1...170)
                cameraOverride = (eye, target, up, fov)
            } else {
                cameraOverride = nil
            }
            needsDraw = true
            schedule()
            return true
        case "g3d.force", "g3d.torque", "g3d.applyImpulse", "g3d.setSpin", "g3d.orient", "g3d.angularImpulse":
            break
        default:
            return false
        }
        guard let (ph, n) = customBody(args) else { return true }
        let w = ph.world, b = n.body
        switch name {
        case "g3d.force":
            guard let f = Self.vector(args.count > 1 ? args[1] : nil) else { return true }
            w.applyForce(b, f, at: Self.vector(args.count > 2 ? args[2] : nil))
        case "g3d.torque":
            guard let t = Self.vector(args.count > 1 ? args[1] : nil) else { return true }
            w.applyTorque(b, t)
        case "g3d.applyImpulse":
            guard let i = Self.vector(args.count > 1 ? args[1] : nil) else { return true }
            w.applyLinearImpulse(b, i, at: Self.vector(args.count > 2 ? args[2] : nil))
        case "g3d.angularImpulse":
            guard let i = Self.vector(args.count > 1 ? args[1] : nil) else { return true }
            w.applyAngularImpulse(b, i)
        case "g3d.setSpin":
            guard let s = Self.vector(args.count > 1 ? args[1] : nil) else { return true }
            w.setAngularVelocity(b, s)
        case "g3d.orient":
            guard let q = Self.quaternion(args.count > 1 ? args[1] : nil) else { return true }
            w.setTransform(b, position: w.position(b), rotation: q)
            n.bodyRot = q
        default:
            break
        }
        w.wake(b)
        ph.kicked = true
        physicsAwake = true
        schedule()
        return true
    }
}
