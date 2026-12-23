import Foundation
import LoomCore
import LoomDeformables
import Loom3DPhysics
import LoomSIMD

final class P3Deformable {
    let node: Node3D
    let drag: Bool
    var body: ParticleBody
    var sensors = ParticleSensorTracker()
    let mesh = MeshEntry(MeshData())

    init(node: Node3D, body: ParticleBody, drag: Bool) {
        self.node = node
        self.body = body
        self.drag = drag
        node.driven = true
        node.deformedMesh = mesh
        draw(alpha: 1)
    }

    func draw(alpha: Float) {
        let positions = body.positions.indices.map { body.sample($0, alpha: alpha) }
        node.bodyPos = positions.reduce(.zero, +) / Float(positions.count)
        var data = MeshData()
        if body.kind == .rope || body.kind == .chain {
            for edge in body.edges where edge.intact && edge.b == edge.a + 1 {
                let a = positions[edge.a], b = positions[edge.b]
                let ab = b - a
                guard simd_length_squared(ab) > 0.00000001 else { continue }
                let unit = simd_normalize(ab)
                let axis = abs(unit.y) < 0.9 ? F3(0, 1, 0) : F3(1, 0, 0)
                let first = simd_normalize(simd_cross(unit, axis))
                let second = simd_cross(unit, first)
                let ring = [first, second, -first, -second]
                for i in ring.indices {
                    let u = ring[i] * body.radius, v = ring[(i + 1) % ring.count] * body.radius
                    data.quad(a + u, a + v, b + v, b + u, simd_normalize(u + v),
                              (Primitives.white, Primitives.white, Primitives.white, Primitives.white))
                }
            }
        } else {
            let faces = body.activeTriangles
            var normals = [F3](repeating: .zero, count: positions.count)
            for face in faces {
                let normal = simd_cross(positions[face.y] - positions[face.x], positions[face.z] - positions[face.x])
                normals[face.x] += normal
                normals[face.y] += normal
                normals[face.z] += normal
                data.indices.append(contentsOf: [UInt32(face.x), UInt32(face.y), UInt32(face.z)])
            }
            data.vertices = positions.indices.map {
                let n = normals[$0]
                return Vertex3D(positions[$0], simd_length_squared(n) > 1e-12 ? simd_normalize(n) : F3(0, 0, 1), Primitives.white)
            }
            if body.kind == .cloth {
                let count = UInt32(data.vertices.count)
                for i in positions.indices {
                    let n = normals[i]
                    data.vertices.append(Vertex3D(positions[i], simd_length_squared(n) > 1e-12 ? -simd_normalize(n) : F3(0, 0, -1), Primitives.white))
                }
                for face in faces { data.indices.append(contentsOf: [UInt32(face.z) + count, UInt32(face.y) + count, UInt32(face.x) + count]) }
            }
        }
        data.computeBounds()
        mesh.update(data)
    }
}

struct P3ExtendedBody {
    var category: UInt32
    var gravityScale: Float
    var breakImpulse: Float
}

enum P3Grab {
    case deformable(P3Deformable, depth: Float, offset: F3)
    case rigid(Int32, depth: Float, local: F3, target: F3)
}

extension ScenePhysics {
    var deformablesAwake: Bool { deformables.contains { !$0.body.sleeping } }

    func createDeformable(_ node: Node3D, kind: ParticleKind, spec: LoomRecord) -> Bool {
        let cap = limits.maxBodies == P3Limits.untrusted.maxBodies ? 96 : 384
        let available = cap - deformables.reduce(0) { $0 + $1.body.positions.count }
        guard available >= 8 else { return false }
        let limit = Float(min(available, ParticleBody.maxParticles))
        let count = Int(Self.float(spec, "particles", min(limit, 24), 4...limit))
        let pose = docPose(node)
        let scale = Self.worldScale(node.world)
        let size = simd_clamp(simd_abs(node.size * scale), F3(repeating: 0.01), F3(repeating: limits.maxExtent))
        var salt = seed
        for byte in node.id.utf8 { salt = (salt ^ UInt64(byte)) &* 1099511628211 }
        var body = ParticleBody(kind: kind, center: pose.p, size: size, count: count, is3D: true,
                                pressure: Self.float(spec, "pressure", 1, 0.1...2), compressibility: Self.float(spec, "compressibility", 0.05, 0...20),
                                minimumMeasure: Self.float(spec, "minVolume", 0.55, 0.1...1), stiffness: Self.float(spec, "stiffness", 0.65, 0.05...1),
                                tearRatio: Self.float(spec, "tear", 0, 0...20), damping: Self.float(spec, "linearDamping", 4, 0...60),
                                pinned: spec["pinned"]?.isTruthy ?? false,
                                velocity: Self.vec(spec, "velocity", limit: world.def.maxLinearSpeed) ?? .zero, seed: salt)
        body.rotate(by: pose.q, around: pose.p)
        body.gravityScale = Self.float(spec, "gravityScale", 1, -10...10)
        body.category = layerBits(spec["layer"]) ?? LoomPhysicsMaterial.bits(spec["category"], default: 1)
        body.mask = spec["collide"]?.isTruthy == false ? 0 : layerBits(spec["collidesWith"]) ?? LoomPhysicsMaterial.bits(spec["mask"], default: .max)
        deformables.append(P3Deformable(node: node, body: body, drag: spec["drag"]?.isTruthy ?? false))
        return true
    }

    func removeDeformable(_ node: Node3D) {
        if case let .deformable(model, _, _) = grabbed, model.node === node { grabbed = nil }
        deformables.removeAll { $0.node === node }
        node.deformedMesh = nil
        node.driven = false
    }

    func advanceDeformables(_ dt: Double) {
        guard !deformables.isEmpty, deformablesAwake else { return }
        let h = 1.0 / 240
        deformableTime += min(max(dt, 0), 0.1)
        let steps = min(8, Int(deformableTime / h))
        guard steps > 0 else { return }
        deformableTime = (deformableTime - Double(steps) * h).truncatingRemainder(dividingBy: h)
        let tracksSensors = handlers.contains("physicsSensorEnter3d") || handlers.contains("physicsSensorExit3d")
        var colliders: [ParticleCollider] = []
        var sensors: [ParticleSensor] = []
        for shape in world.particleColliders(limit: 64, includeSensors: tracksSensors) {
            let collider = ParticleCollider(center: shape.pose.p, half: shape.half, rotation: shape.pose.q,
                                            rounded: shape.radius, category: shape.category, mask: shape.mask, is3D: true)
            if shape.sensor {
                sensors.append(ParticleSensor(key: shape.body, name: owner(shape.body)?.id ?? "", shape: collider))
            } else {
                colliders.append(collider)
            }
        }
        let gravity = world.def.gravity
        let surfaces: [(P3Deformable, ParticleSurface)] = deformables.count > 1 ? deformables.compactMap {
            guard let surface = ParticleSurface($0.body) else { return nil }
            return ($0, surface)
        } : []
        for model in deformables where !model.body.sleeping {
            let category = model.body.category, mask = model.body.mask, scale = model.body.gravityScale
            let bounds = model.body.bounds
            let neighbors = surfaces.filter { other, surface in
                other !== model && surface.category & mask != 0 && surface.mask & category != 0 &&
                    surface.overlaps(lower: bounds.lower, upper: bounds.upper, radius: model.body.radius + 0.3)
            }.map { $0.1 }
            let visible = colliders.filter { $0.category & mask != 0 && $0.mask & category != 0 }
            for _ in 0..<steps {
                model.body.step(gravity: gravity, acceleration: { p, v in
                    self.fieldAcceleration(p, velocity: v, gravity: gravity * scale, category: category)
                }, project: { p, previous, radius in
                    let separated = neighbors.reduce(p) { $1.project($0, radius: radius) }
                    return visible.reduce(separated) { $1.project($0, previous: previous, radius: radius) }
                })
                if tracksSensors {
                    model.sensors.track(model.body, sensors: sensors) { sensor, entered in
                        self.note(entered ? "physicsSensorEnter3d" : "physicsSensorExit3d", [.string(sensor), .string(model.node.id)])
                    }
                }
                if model.body.torn > 0 { note("physicsBreak3d", [.string(model.node.id), .string("edge"), .int(model.body.torn)]) }
                if model.body.sleeping {
                    note("physicsSleep3d", [.string(model.node.id)])
                    break
                }
            }
            model.draw(alpha: model.body.sleeping ? 1 : Float(deformableTime / h))
        }
    }

    func fieldAcceleration(_ point: F3, velocity: F3, gravity: F3, category: UInt32) -> F3 {
        fields.reduce(.zero) { $0 + $1.acceleration(at: point, velocity: velocity, gravity: gravity, category: category) }
    }

    func applyFields() {
        for n in live where n.bodyType == .dynamic && world.isAwake(n.body) {
            let spec = n.bodySpec.asRecord
            let category = extended[n.body]?.category ?? LoomPhysicsMaterial.bits(spec?["category"], default: 1)
            let scale = extended[n.body]?.gravityScale ?? LoomPhysicsMaterial.number(spec?["gravityScale"], 1, -100...100)
            let a = fieldAcceleration(world.position(n.body), velocity: world.linearVelocity(n.body),
                                      gravity: world.def.gravity * scale, category: category)
            if simd_length_squared(a) > 0.000001 { world.applyForce(n.body, a * world.mass(n.body)) }
        }
    }

    func note(_ name: String, _ args: @autoclosure () -> [Value]) {
        if notes.count < Self.maxEventsPerFrame && handlers.contains(name) { notes.append((name, args())) }
    }

    func collectNotes() {
        if handlers.contains("physicsContactEnd3d") {
            for event in world.endContactEvents {
                note("physicsContactEnd3d", [.string(owner(event.bodyA)?.id ?? ""), .string(owner(event.bodyB)?.id ?? "")])
            }
        }
        if handlers.contains("physicsSensorEnter3d") || handlers.contains("physicsSensorExit3d") {
            for (name, list) in [("physicsSensorEnter3d", world.sensorBeginEventsList), ("physicsSensorExit3d", world.sensorEndEventsList)] {
                for event in list {
                    let first = world.isSensor(event.shapeA)
                    note(name, [.string(owner(first ? event.bodyA : event.bodyB)?.id ?? ""), .string(owner(first ? event.bodyB : event.bodyA)?.id ?? "")])
                }
            }
        }
        if handlers.contains("physicsContactBegin3d") {
            for event in world.beginContactEvents {
                note("physicsContactBegin3d", [.string(owner(event.bodyA)?.id ?? ""), .string(owner(event.bodyB)?.id ?? ""), .double(Double(world.contactImpulse(event)))])
            }
        }
        if handlers.contains("physicsContactImpulse3d") || hasBreakableBodies {
            var broken: [Int32: Float] = [:]
            world.visitContactImpulses { a, b, impulse in
                note("physicsContactImpulse3d", [.string(owner(a)?.id ?? ""), .string(owner(b)?.id ?? ""), .double(Double(impulse))])
                for id in [a, b] {
                    if let threshold = extended[id]?.breakImpulse, threshold > 0, impulse >= threshold {
                        broken[id] = max(broken[id] ?? 0, impulse)
                    }
                }
            }
            for (id, impulse) in broken.sorted(by: { $0.key < $1.key }) {
                guard let n = owner(id) else { continue }
                note("physicsBreak3d", [.string(n.id), .string("body"), .double(Double(impulse))])
                destroy(n)
                n.physicsBroken = true
                n.driven = true
                n.hasBounds = false
            }
        }
        if jointBodies.values.contains(where: { $0.breakImpulse > 0 }) {
            for id in jointBodies.keys.sorted() {
                guard let info = jointBodies[id], info.breakImpulse > 0 else { continue }
                let impulse = world.jointImpulse(id)
                if impulse >= info.breakImpulse {
                    note("physicsBreak3d", [.string(info.owner?.id ?? ""), .string("joint"), .double(Double(impulse))])
                    world.destroyJoint(id)
                    info.owner?.brokenJoints.insert(info.slot)
                    info.owner?.joints.removeAll { $0 == id }
                    jointBodies[id] = nil
                }
            }
        }
        stats.bodies = world.bodyCount + deformables.count
        stats.joints = world.jointCount + couplings.count
    }

    func wakeDeformable(_ model: P3Deformable) {
        if model.body.sleeping { note("physicsWake3d", [.string(model.node.id)]) }
        model.body.wake()
        kicked = true
    }

    func beginGrab(origin: F3, direction: F3) -> Bool {
        let end = origin + 10_000 * direction
        let rigid = world.rayCastClosest(from: origin, to: end)
        var best = rigid?.fraction ?? 1
        var picked: P3Deformable?
        for model in deformables where model.drag {
            if let hit = model.body.raycast(from: origin, to: end), hit.fraction < best {
                picked = model
                best = hit.fraction
            }
        }
        if let picked {
            wakeDeformable(picked)
            let depth = best * 10_000
            guard let offset = picked.body.beginGrab(at: origin + depth * direction) else { return false }
            grabbed = .deformable(picked, depth: depth, offset: offset)
            return true
        }
        guard let rigid, let n = owner(rigid.body), n.bodyType == .dynamic,
              n.bodySpec.asRecord?["drag"]?.isTruthy == true else { return false }
        let pose = world.transform(rigid.body)
        grabbed = .rigid(rigid.body, depth: rigid.fraction * 10_000, local: pose.q.conjugate.act(rigid.point - pose.p), target: rigid.point)
        world.wake(rigid.body)
        kicked = true
        return true
    }

    func moveGrab(origin: F3, direction: F3) {
        switch grabbed {
        case let .deformable(model, depth, offset): model.body.updateGrab(origin + depth * direction + offset)
        case let .rigid(id, depth, local, _):
            grabbed = .rigid(id, depth: depth, local: local, target: origin + depth * direction)
            world.wake(id)
        case nil: break
        }
        kicked = true
    }

    func endGrab() {
        if case let .deformable(model, _, _) = grabbed { model.body.updateGrab(nil) }
        grabbed = nil
    }

    func applyGrab() {
        guard case let .rigid(id, _, anchor, target) = grabbed else { return }
        let pose = world.transform(id)
        let point = pose.p + pose.q.act(anchor)
        let error = target - point
        let acceleration = 320 * error - 28 * world.linearVelocity(id)
        let magnitude = simd_length(acceleration)
        if magnitude > 0.001 {
            let scale: Float = min(1, 700 / magnitude) * world.mass(id)
            world.applyForce(id, acceleration * scale, at: point)
        }
    }
}
