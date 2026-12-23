import Foundation
import LoomSIMD
import LoomCore
import Loom3DPhysics
import LoomDeformables
import LoomGame

public struct ScenePhysicsStats {
    public var bodies = 0
    public var awake = 0
    public var joints = 0
    public var steps = 0
    public var lastStepMs: Double = 0
    public var paused = false

    public init() {}
}

final class ScenePhysics {
    struct ContactNote {
        var a: Node3D?
        var b: Node3D?
        var speed: Float
    }

    static let hz: Double = 60
    static let substeps = 4
    static let maxStepsPerFrame = 4
    static let maxEventsPerFrame = 16

    let world: P3World
    let limits: P3Limits
    var owners: ContiguousArray<Node3D?> = []
    var live: [Node3D] = []
    var ground: Int32 = -1
    var clock = LoomFixedClock(hz: Int(ScenePhysics.hz), maxSteps: ScenePhysics.maxStepsPerFrame)
    var tickEvery = Int.max
    var fixedTick: (() -> Void)?
    var layerNames: [String] = []
    var navAgents: [Int32: P3NavAgent] = [:]
    var generation = 0
    var wasAwake = false
    var followers = 0
    var staticTweens = 0
    var wantsContacts = false
    var wantsSensors = false
    var contacts: [ContactNote] = []
    var sensors: [(Node3D?, Node3D?)] = []
    var stats = ScenePhysicsStats()
    var handlers: Set<String>
    var fields: [LoomPhysicsField] = []
    var seed: UInt64 = 1
    var deformables: [P3Deformable] = []
    var deformableTime: Double = 0
    var extended: [Int32: P3ExtendedBody] = [:]
    var hasBreakableBodies = false
    var notes: [(String, [Value])] = []
    var grabbed: P3Grab?
    var couplings: [P3Coupling] = []
    var characters: [Int32: P3Character] = [:]
    var vehicles: [Int32: P3Vehicle] = [:]
    var wheelNodes: [Node3D] = []

    init(trust: LoomTrust, gravity: F3, handlers: Set<String>) {
        self.handlers = handlers
        var def = P3WorldDef(gravity: gravity)
        switch trust {
        case .untrusted:
            limits = .untrusted
            def.workers = 1
        case .user:
            limits = .user
            def.workers = 2
        case .app:
            limits = .app
        }
        def.limits = limits
        world = P3World(def)
        wantsContacts = handlers.contains("collide3d")
        wantsSensors = handlers.contains("sensor3d")
        contacts.reserveCapacity(ScenePhysics.maxEventsPerFrame)
        sensors.reserveCapacity(ScenePhysics.maxEventsPerFrame)
    }

    var kicked = false
    var sleeping: Bool { (!kicked && world.isSleeping && !deformablesAwake && grabbed == nil) || world.watchdog.paused }

    func setGravity(_ g: F3) {
        guard world.def.gravity != g else { return }
        world.def.gravity = g
        wakeAll()
        kicked = true
    }

    func resume() {
        guard world.watchdog.paused else { return }
        world.watchdog.resume()
        kicked = true
    }

    func wakeAll() {
        for n in live where n.body >= 0 { world.wake(n.body) }
        for model in deformables { wakeDeformable(model) }
        kicked = true
    }

    func owner(_ body: Int32) -> Node3D? {
        body >= 0 && Int(body) < owners.count ? owners[Int(body)] : nil
    }

    // MARK: sync

    func sync(_ scene: Scene3DModel) {
        generation &+= 1
        let gen = generation
        var created = false
        for n in scene.authoredNodes {
            guard n.bodySpec != .null, n.terrain.map({ !$0.chunks.isEmpty && $0.grid.samples != nil }) ?? true else {
                if n.body >= 0 { destroy(n) }
                continue
            }
            n.seen = gen
            if n.bodyDirty {
                if n.physicsBroken { n.driven = false; n.physicsBroken = false }
                n.brokenJoints.removeAll()
                if n.deformedMesh != nil {
                    removeDeformable(n)
                    scene.batchesDirty = true
                    scene.update()
                }
            }
            if n.physicsBroken { continue }
            if n.kind == .mesh, let spec = n.bodySpec.asRecord, let type = spec["type"]?.asString,
               let kind = ParticleKind(rawValue: type), kind != .fluid && kind != .particles {
                if n.body >= 0 { destroy(n) }
                if n.visible, n.deformedMesh == nil, createDeformable(n, kind: kind, spec: spec) {
                    created = true
                    scene.batchesDirty = true
                }
                n.bodyDirty = false
                n.poseDirty = false
                continue
            }
            if let terrain = n.terrain, n.body >= 0 {
                let scale = Self.worldScale(n.world) * n.size
                n.bodyDirty = n.bodyDirty || scale != terrain.colliderScale
                let pose = docPose(n)
                n.poseDirty = n.poseDirty || pose.p != n.bodyPos || pose.q.vector != n.bodyRot.vector
            }
            if n.body >= 0 && n.bodyDirty {
                destroy(n)
            }
            if n.body < 0 {
                if create(n, scene) { created = true }
                n.bodyDirty = false
                n.poseDirty = n.body >= 0 && n.bodyType == .static && n.tweenStart >= 0
                continue
            }
            n.bodyDirty = false
            if n.poseDirty {
                n.poseDirty = n.bodyType == .static && n.tweenStart >= 0
                if n.bodyType == .static {
                    place(n, docPose(n))
                    for model in deformables { wakeDeformable(model) }
                }
                if n.follows { kicked = true }
            }
        }
        var i = 0
        while i < live.count {
            let n = live[i]
            if n.seen != gen || n.bodySpec == .null || n.element == nil {
                destroy(n)
                continue
            }
            i += 1
        }
        for model in deformables where model.node.seen != gen || model.node.element == nil || !model.node.visible {
            removeDeformable(model.node)
            scene.batchesDirty = true
        }
        if created { kicked = true }
        if created || live.contains(where: { $0.jointsPending }) { buildJoints(scene) }
        attachWheels(scene)
        followers = live.reduce(0) { $0 + ($1.follows ? 1 : 0) }
        staticTweens = live.reduce(0) { $0 + ($1.poseDirty ? 1 : 0) }
        stats.bodies = world.bodyCount + deformables.count
        stats.joints = world.jointCount + couplings.count
    }

    func docPose(_ n: Node3D) -> P3Transform {
        let m = n.world
        let c0 = F3(m.columns.0.x, m.columns.0.y, m.columns.0.z), c1 = F3(m.columns.1.x, m.columns.1.y, m.columns.1.z), c2 = F3(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let l0 = simd_length(c0), l1 = simd_length(c1), l2 = simd_length(c2)
        let p = F3(m.columns.3.x, m.columns.3.y, m.columns.3.z)
        guard l0 > 1e-6, l1 > 1e-6, l2 > 1e-6 else { return P3Transform(p: p) }
        let r = simd_float3x3(c0 / l0, c1 / l1, c2 / l2)
        var q = simd_quatf(r)
        if !(q.vector.x.isFinite && q.vector.y.isFinite && q.vector.z.isFinite && q.vector.w.isFinite) || simd_length(q.vector) < 1e-6 { q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
        return P3Transform(p: p, q: simd_normalize(q))
    }

    static func worldScale(_ m: M4) -> F3 {
        F3(simd_length(F3(m.columns.0.x, m.columns.0.y, m.columns.0.z)), simd_length(F3(m.columns.1.x, m.columns.1.y, m.columns.1.z)), simd_length(F3(m.columns.2.x, m.columns.2.y, m.columns.2.z)))
    }

    static func float(_ r: LoomRecord, _ key: String, _ fallback: Float, _ range: ClosedRange<Float>) -> Float {
        guard let d = r[key]?.asDouble, d.isFinite else { return fallback }
        return max(range.lowerBound, min(range.upperBound, Float(d)))
    }

    static func vec(_ r: LoomRecord, _ key: String, limit: Float) -> F3? {
        guard let l = r[key]?.asList, l.count == 3 else { return nil }
        var out = F3(0, 0, 0)
        for i in 0..<3 {
            guard let d = l[i].asDouble, d.isFinite else { return nil }
            out[i] = max(-limit, min(limit, Float(d)))
        }
        return out
    }

    struct Part {
        var center: F3
        var half: F3
        var rotation: simd_quatf
        var shape: String
        var mesh: MeshEntry?
    }

    func parts(_ n: Node3D, _ scene: Scene3DModel, pose: P3Transform, shape: String?) -> [Part] {
        let inv = M3D.tqs(pose.p, pose.q, F3(1, 1, 1)).inverse
        var out: [Part] = []
        func add(_ d: Node3D) {
            guard let m = d.mesh else { return }
            var instance = d.world
            instance.columns.0 *= d.size.x
            instance.columns.1 *= d.size.y
            instance.columns.2 *= d.size.z
            let rel = inv * instance
            let c0 = F3(rel.columns.0.x, rel.columns.0.y, rel.columns.0.z), c1 = F3(rel.columns.1.x, rel.columns.1.y, rel.columns.1.z), c2 = F3(rel.columns.2.x, rel.columns.2.y, rel.columns.2.z)
            let s = F3(simd_length(c0), simd_length(c1), simd_length(c2))
            guard s.x > 1e-6, s.y > 1e-6, s.z > 1e-6 else { return }
            let rot = simd_normalize(simd_quatf(simd_float3x3(c0 / s.x, c1 / s.y, c2 / s.z)))
            let mid = (m.lo + m.hi) * 0.5
            let local = rel * F4(mid, 1)
            var half = (m.hi - m.lo) * 0.5 * s
            var center = F3(local.x, local.y, local.z)
            let kind: String
            switch d.kind == .mesh ? (d.spec.asRecord?["shape"]?.asString ?? "box") : "voxels" {
            case "sphere": kind = "sphere"
            case "cylinder": kind = "cylinder"
            default: kind = "box"
            }
            let thin: Float = 0.05
            for a in 0..<3 where half[a] < thin {
                let axis = simd_act(rot, a == 0 ? F3(1, 0, 0) : (a == 1 ? F3(0, 1, 0) : F3(0, 0, 1)))
                center -= axis * (thin - half[a])
                half[a] = thin
            }
            out.append(Part(center: center, half: half, rotation: rot, shape: kind, mesh: m))
        }
        if n.kind == .group {
            guard let start = scene.nodes.firstIndex(where: { $0 === n }) else { return [] }
            var inside = Set<Int>([start])
            var i = start + 1
            while i < scene.nodes.count, inside.contains(scene.nodes[i].parent) {
                inside.insert(i)
                let d = scene.nodes[i]
                if d.bodySpec == .null && scene.nodes[d.parent].kind != .terrain { add(d) }
                i += 1
            }
        } else {
            add(n)
        }
        guard let shape, !out.isEmpty else { return out }
        var lo = F3(repeating: .greatestFiniteMagnitude), hi = F3(repeating: -.greatestFiniteMagnitude)
        for p in out {
            let r = simd_float3x3(p.rotation)
            let e = simd_abs(r.columns.0) * p.half.x + simd_abs(r.columns.1) * p.half.y + simd_abs(r.columns.2) * p.half.z
            lo = simd_min(lo, p.center - e)
            hi = simd_max(hi, p.center + e)
        }
        let single = out.count == 1 ? out[0] : nil
        let rotation = single?.rotation ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let half = single?.half ?? (hi - lo) * 0.5
        let center = single?.center ?? (lo + hi) * 0.5
        return [Part(center: center, half: half, rotation: rotation, shape: shape, mesh: single?.mesh)]
    }

    func geometry(_ p: Part) -> P3Geometry {
        let h = simd_min(p.half, F3(repeating: limits.maxExtent))
        switch p.shape {
        case "sphere":
            return .sphere(radius: max(0.005, (h.x + h.y + h.z) / 3))
        case "capsule":
            let r = max(0.005, max(h.x, h.z))
            return .capsule(halfHeight: max(0, h.y - r), radius: r)
        case "cylinder", "hull":
            let segments = min(16, max(6, limits.maxHullPoints / 2))
            if p.shape == "cylinder" || p.mesh == nil {
                var pts: [V3] = []
                pts.reserveCapacity(segments * 2)
                for i in 0..<segments {
                    let a = Float(i) / Float(segments) * 2 * .pi
                    pts.append(V3(cos(a) * h.x, -h.y, sin(a) * h.z))
                    pts.append(V3(cos(a) * h.x, h.y, sin(a) * h.z))
                }
                return .hull(points: pts)
            }
            return .hull(points: ScenePhysics.extremePoints(p, limit: limits.maxHullPoints))
        default:
            return .box(halfExtents: simd_max(h, F3(repeating: 0.005)))
        }
    }

    static let directions: [F3] = {
        var out: [F3] = []
        for x in -1...1 { for y in -1...1 { for z in -1...1 where x != 0 || y != 0 || z != 0 { out.append(simd_normalize(F3(Float(x), Float(y), Float(z)))) } } }
        return out
    }()

    static func extremePoints(_ p: Part, limit: Int) -> [V3] {
        guard let m = p.mesh, let data = m.data, !data.vertices.isEmpty else { return [] }
        let mid = (m.lo + m.hi) * 0.5
        let ext = m.hi - m.lo
        let scale = F3(ext.x > 1e-6 ? p.half.x * 2 / ext.x : 1, ext.y > 1e-6 ? p.half.y * 2 / ext.y : 1, ext.z > 1e-6 ? p.half.z * 2 / ext.z : 1)
        var best = [Float](repeating: -.greatestFiniteMagnitude, count: directions.count)
        var pick = [F3](repeating: .zero, count: directions.count)
        for v in data.vertices {
            let q = (v.position - mid) * scale
            for (i, d) in directions.enumerated() {
                let s = simd_dot(q, d)
                if s > best[i] { best[i] = s; pick[i] = q }
            }
        }
        var out: [V3] = []
        for q in pick where !out.contains(where: { simd_distance_squared($0, q) < 1e-8 }) {
            out.append(q)
            if out.count >= limit { break }
        }
        return out
    }

    @discardableResult
    func create(_ n: Node3D, _ scene: Scene3DModel) -> Bool {
        guard case let .record(r) = n.bodySpec else { return false }
        let bodyKind = n.terrain == nil ? r["type"]?.asString : "static"
        if bodyKind == "wheel" {
            if !wheelNodes.contains(where: { $0 === n }) && wheelNodes.count < ScenePhysics.maxVehicles * ScenePhysics.maxWheels { wheelNodes.append(n) }
            return false
        }
        let vehicle = bodyKind == "vehicle" && vehicles.count < ScenePhysics.maxVehicles
        let type: P3BodyType
        let character = bodyKind == "character" && characters.count < ScenePhysics.maxCharacters
        switch bodyKind {
        case "static", "sensor": type = .static
        case "kinematic", "character": type = .kinematic
        case "custom": type = .dynamic
        default: type = .dynamic
        }
        let pose = docPose(n)
        var def = P3BodyDef(type: type, position: pose.p, rotation: pose.q)
        let speedCap = Float(world.def.maxLinearSpeed)
        if let v = ScenePhysics.vec(r, "velocity", limit: speedCap) { def.linearVelocity = v }
        if let w = ScenePhysics.vec(r, "spin", limit: 36_000) { def.angularVelocity = w * (.pi / 180) }
        def.linearDamping = ScenePhysics.float(r, "linearDamping", 0, 0...100)
        def.angularDamping = ScenePhysics.float(r, "angularDamping", 0.05, 0...100)
        def.gravityScale = ScenePhysics.float(r, "gravityScale", 1, -100...100)
        def.bullet = r["bullet"]?.isTruthy ?? false
        def.fixedRotation = character || (r["fixedRotation"]?.isTruthy ?? false)
        let body = world.createBody(def)
        guard body >= 0 else { return false }
        var sd = P3ShapeDef()
        let material = LoomPhysicsMaterial(r["material"]?.asString)
        sd.density = ScenePhysics.float(r, "density", material.density, 0.001...1000)
        sd.friction = ScenePhysics.float(r, "friction", material.friction, 0...10)
        sd.restitution = ScenePhysics.float(r, "restitution", material.restitution, 0...limits.maxRestitution)
        sd.isSensor = r["type"]?.asString == "sensor" || r["sensor"]?.isTruthy == true
        let threshold = ScenePhysics.float(r, "breakImpulse", r["type"]?.asString == "breakable" ? 1 : 0, 0...1e6)
        sd.enableEvents = r["events"]?.isTruthy ?? (wantsContacts || handlers.contains("physicsContactBegin3d") || handlers.contains("physicsContactEnd3d") || threshold > 0)
        let layer = layerBits(r["layer"])
        sd.category = layer ?? LoomPhysicsMaterial.bits(r["category"], default: 1)
        sd.mask = layerBits(r["collidesWith"]) ?? LoomPhysicsMaterial.bits(r["mask"], default: .max)
        if r["collide"].map({ !$0.isTruthy }) ?? false {
            sd.category = 0
            sd.mask = 0
        }
        if character && sd.category != 0 { sd.category = ScenePhysics.characterBit | (layer ?? 0) }
        if vehicle && sd.category != 0 { sd.category = ScenePhysics.vehicleBit | (layer ?? 0) }
        let explicit = character ? "capsule" : r["shape"]?.asString
        var added = 0
        let parts: [Part]
        if let terrain = n.terrain {
            terrain.colliderScale = Self.worldScale(n.world) * n.size
            let grid = terrain.grid
            let scale = terrain.colliderScale
            sd.position = F3(grid.originX, 0, grid.originZ) * scale
            let ranges = terrain.edited.isEmpty ? terrain.asset.initialRanges : nil
            guard let samples = grid.samples else {
                world.destroyBody(body)
                return false
            }
            terrain.colliderShapes = world.addHeightfield(body, samples: samples, cell: F3(grid.cell, 1, grid.cell) * scale,
                                                         definition: sd, initialRanges: ranges)
            guard !terrain.colliderShapes.isEmpty else {
                world.destroyBody(body)
                return false
            }
            parts = []
        } else {
            parts = self.parts(n, scene, pose: pose, shape: explicit)
        }
        if character, let part = parts.first { characters[body] = makeCharacter(half: part.half, offset: part.center, mask: sd.mask, r) }
        if vehicle { vehicles[body] = makeVehicle(r) }
        for p in parts {
            sd.position = p.center
            sd.rotation = p.rotation
            if world.addShape(body, geometry(p), sd) >= 0 { added += 1 }
        }
        if added == 0 && n.terrain == nil {
            sd.position = .zero
            sd.rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            world.addShape(body, .box(halfExtents: F3(repeating: 0.05)), sd)
        }
        if r["mass"] != nil || r["inertia"] != nil {
            let mass = r["mass"]?.asDouble.map { Float(max(0.001, min($0, 1e6))) }
            world.setMass(body, mass: mass, inertia: ScenePhysics.vec(r, "inertia", limit: 1e6))
        }
        hasBreakableBodies = hasBreakableBodies || threshold > 0
        if threshold > 0 || !fields.isEmpty || r["drag"]?.isTruthy == true || !deformables.isEmpty {
            extended[body] = P3ExtendedBody(category: sd.category, gravityScale: def.gravityScale, breakImpulse: threshold)
        }
        n.body = body
        n.bodyType = type
        let constant = def.linearVelocity != .zero || def.angularVelocity != .zero
        n.driven = type == .dynamic || (type == .kinematic && constant) || characters[body] != nil
        n.follows = type == .kinematic && !constant && characters[body] == nil
        n.bodyPos = pose.p
        n.bodyRot = pose.q
        n.bodyAwake = type != .static
        n.jointsPending = true
        n.jointsDirty = true
        if Int(body) >= owners.count { owners.append(contentsOf: repeatElement(nil, count: Int(body) + 1 - owners.count)) }
        owners[Int(body)] = n
        n.liveIndex = live.count
        live.append(n)
        return true
    }

    func destroy(_ n: Node3D) {
        if n.body >= 0 {
            characters[n.body] = nil
            vehicles[n.body] = nil
            if !couplings.isEmpty {
                let body = n.body
                for c in couplings where c.target == body { owner(c.owner)?.jointsPending = true }
                couplings.removeAll { $0.owner == body || $0.target == body }
            }
            if !jointBodies.isEmpty {
                var dropped: [(Int32, JointInfo)] = []
                for (j, info) in jointBodies where info.owner !== n && (info.a == n.body || info.b == n.body) {
                    dropped.append((j, info))
                }
                for (j, info) in dropped {
                    world.destroyJoint(j)
                    jointBodies[j] = nil
                    if let other = info.owner {
                        other.joints.removeAll { $0 == j }
                        other.jointsPending = true
                    }
                }
            }
            for j in n.joints { jointBodies[j] = nil }
            if case let .rigid(body, _, _, _) = grabbed, body == n.body { grabbed = nil }
            extended[n.body] = nil
            world.destroyBody(n.body)
            if Int(n.body) < owners.count { owners[Int(n.body)] = nil }
        }
        n.body = -1
        n.joints.removeAll()
        n.driven = false
        n.follows = false
        n.bodyAwake = false
        let i = n.liveIndex
        if i >= 0 && i < live.count && live[i] === n {
            let last = live.removeLast()
            if last !== n {
                live[i] = last
                last.liveIndex = i
            }
        }
        n.liveIndex = -1
    }

    struct JointInfo {
        weak var owner: Node3D?
        var a: Int32
        var b: Int32
        var angular: Bool
        var sign: Float = 1
        var breakImpulse: Float = 0
        var slot: Int = 0
    }

    static func ownerSign(_ kind: String?) -> Float {
        ["hinge", "slider", "prismatic", "revolute", "motor", "wheel"].contains(kind ?? "") ? -1 : 1
    }

    var jointBodies: [Int32: JointInfo] = [:]

    func setMotor(_ n: Node3D, _ speed: Float) {
        for j in n.joints {
            guard let info = jointBodies[j] else { continue }
            world.setMotorSpeed(j, info.sign * (info.angular ? speed * .pi / 180 : speed))
        }
        kicked = true
    }

    func removeAll() {
        characters.removeAll()
        navAgents.removeAll()
        vehicles.removeAll()
        wheelNodes.removeAll()
        for n in live where n.body >= 0 {
            world.destroyBody(n.body)
            n.body = -1
            n.liveIndex = -1
            n.joints.removeAll()
            n.driven = false
            n.follows = false
        }
        for model in deformables { model.node.deformedMesh = nil; model.node.driven = false }
        deformables.removeAll()
        extended.removeAll()
        hasBreakableBodies = false
        grabbed = nil
        live.removeAll()
        owners.removeAll()
        jointBodies.removeAll()
        couplings.removeAll()
        if ground >= 0 { world.destroyBody(ground); ground = -1 }
    }

    // MARK: joints

    func groundBody() -> Int32 {
        if ground < 0 { ground = world.createBody(P3BodyDef(type: .static)) }
        return ground
    }

    func buildJoints(_ scene: Scene3DModel) {
        for n in live where n.jointsPending && n.body >= 0 {
            if n.jointsDirty {
                if !couplings.isEmpty { couplings.removeAll { $0.owner == n.body } }
                for j in n.joints { world.destroyJoint(j); jointBodies[j] = nil }
                n.joints.removeAll()
                n.jointsDirty = false
            }
            var existing = Set<Int>()
            for j in n.joints {
                if let slot = jointBodies[j]?.slot { existing.insert(slot) }
            }
            for c in couplings where c.owner == n.body { existing.insert(c.slot) }
            n.jointsPending = false
            guard let list = n.jointSpec.asList else { continue }
            for (slot, spec) in list.prefix(16).enumerated() where !n.brokenJoints.contains(slot) && !existing.contains(slot) {
                guard case let .record(r) = spec else { continue }
                var target: Node3D?
                if let id = r["to"]?.asString, !id.isEmpty {
                    guard let t = scene.node(id), t.body >= 0, t !== n else {
                        n.jointsPending = true
                        continue
                    }
                    target = t
                }
                if let kind = r["kind"]?.asString, kind == "gear" || kind == "pulley" {
                    if let target { _ = makeCoupling(n, target, r, kind: kind, slot: slot) }
                    continue
                }
                guard world.jointCount + couplings.count < limits.maxJoints else { break }
                let j = makeJoint(n, target, r)
                if j >= 0 {
                    n.joints.append(j)
                    jointBodies[j] = JointInfo(owner: n, a: n.body, b: target?.body ?? ground, angular: ["hinge", "revolute", "wheel", "motor"].contains(r["kind"]?.asString ?? ""),
                                               sign: ScenePhysics.ownerSign(r["kind"]?.asString),
                                               breakImpulse: ScenePhysics.float(r, "breakImpulse", 0, 0...1e6), slot: slot)
                }
            }
        }
        stats.joints = world.jointCount + couplings.count
    }

    func makeJoint(_ n: Node3D, _ target: Node3D?, _ r: LoomRecord) -> Int32 {
        let a = n.body
        let b = target?.body ?? groundBody()
        guard b >= 0 else { return -1 }
        let xfA = world.transform(a)
        let ext = limits.maxExtent
        let at = ScenePhysics.vec(r, "at", limit: ext) ?? .zero
        let worldA = xfA.p + simd_act(xfA.q, at)
        let worldB: F3
        if let anchor = ScenePhysics.vec(r, "anchor", limit: ext) {
            if target != nil {
                let xfB = world.transform(b)
                worldB = xfB.p + simd_act(xfB.q, anchor)
            } else {
                worldB = anchor
            }
        } else {
            worldB = worldA
        }
        let kind = r["kind"]?.asString ?? "ball"
        let type: P3JointType
        switch kind {
        case "hinge", "revolute", "motor": type = .hinge
        case "wheel": type = .wheel
        case "fixed", "weld": type = .fixed
        case "slider", "prismatic": type = .slider
        case "distance", "spring", "rope", "mouse": type = .distance
        default: type = .ball
        }
        var d = P3JointDef(type: type, bodyA: a, bodyB: b)
        d.worldAnchor = worldA
        d.worldAnchorB = worldB
        let axis = ScenePhysics.vec(r, "axis", limit: 1e6) ?? (type == .slider ? F3(1, 0, 0) : F3(0, 1, 0))
        if simd_length_squared(axis) > 1e-12 { d.worldAxis = simd_act(xfA.q, simd_normalize(axis)) }
        d.collideConnected = r["collide"]?.isTruthy ?? false
        let angular = type == .hinge
        let unit: Float = angular ? .pi / 180 : 1
        let sign = ScenePhysics.ownerSign(kind)
        if r["lower"] != nil || r["upper"] != nil {
            d.enableLimit = true
            let lower = ScenePhysics.float(r, "lower", angular ? -180 : -ext, -ext...ext) * unit
            let upper = ScenePhysics.float(r, "upper", angular ? 180 : ext, -ext...ext) * unit
            d.lower = sign < 0 ? -upper : lower
            d.upper = sign < 0 ? -lower : upper
        }
        if let motor = r["motor"]?.asDouble, motor.isFinite {
            d.enableMotor = true
            d.motorSpeed = sign * max(-1000, min(1000, Float(motor) * (type == .wheel ? .pi / 180 : unit)))
            d.maxMotorForce = ScenePhysics.float(r, "force", 1000, 0...1e7)
        }
        if type == .distance {
            if kind == "mouse" { d.length = 0 }
            if let l = r["length"]?.asDouble, l.isFinite { d.length = max(0, min(ext, Float(l))) }
            if r["min"] != nil || r["max"] != nil || kind == "rope" {
                d.enableLimit = true
                d.lower = ScenePhysics.float(r, "min", 0, 0...ext)
                d.upper = ScenePhysics.float(r, "max", kind == "rope" ? simd_distance(worldA, worldB) : ext, 0...ext)
            }
        }
        if kind == "spring" || kind == "mouse" || kind == "wheel" || r["hertz"] != nil {
            d.enableSpring = true
            d.hertz = ScenePhysics.float(r, "hertz", 4, 0...240)
            d.dampingRatio = ScenePhysics.float(r, "damping", 0.5, 0...100)
        }
        return world.createJoint(d)
    }

    // MARK: step

    func place(_ n: Node3D, _ pose: P3Transform) {
        guard n.body >= 0 else { return }
        let cur = world.transform(n.body)
        guard simd_distance_squared(cur.p, pose.p) > 1e-12 || abs(simd_dot(cur.q.vector, pose.q.vector)) < 1 - 1e-7 else { return }
        world.setTransform(n.body, position: pose.p, rotation: pose.q)
        n.bodyPos = pose.p
        n.bodyRot = pose.q
    }

    func placeStaticTweens() {
        staticTweens = 0
        for n in live where n.poseDirty {
            place(n, docPose(n))
            n.poseDirty = n.tweenStart >= 0
            if n.poseDirty { staticTweens += 1 }
        }
        for model in deformables { wakeDeformable(model) }
    }

    func follow(_ h: Float) {
        for n in live where n.follows && n.body >= 0 {
            let target = docPose(n)
            let cur = world.transform(n.body)
            let v = (target.p - cur.p) / h
            var dq = target.q * cur.q.conjugate
            if dq.real < 0 { dq = simd_quatf(vector: -dq.vector) }
            let angle = dq.angle
            let w = angle > 1e-6 ? dq.axis * (angle / h) : F3(0, 0, 0)
            if v != world.linearVelocity(n.body) { world.setLinearVelocity(n.body, v) }
            if w != world.angularVelocity(n.body) { world.setAngularVelocity(n.body, w) }
        }
    }

    func layerBits(_ v: Value?) -> UInt32? {
        LoomGameValues.layerBits(v, names: &layerNames, limit: 27)
    }

    func setTiming(timeScale: Double, tickHz: Double?, ticking: Bool, cap: Double) {
        clock.setTimeScale(timeScale)
        clock.maxSteps = min(16, ScenePhysics.maxStepsPerFrame * max(1, Int(clock.timeScale.rounded(.up))))
        tickEvery = ticking ? LoomFixedClock.ticksEvery(hz: clock.hz, tickHz: min(tickHz ?? 60, cap > 0 ? cap : 1000)) : Int.max
    }

    func advance(_ dt: Double) -> Bool {
        let h = clock.dt
        let due = clock.advance(min(max(dt, 0), 0.1))
        var steps = 0
        contacts.removeAll(keepingCapacity: true)
        sensors.removeAll(keepingCapacity: true)
        let t0 = DispatchTime.now().uptimeNanoseconds
        while steps < due {
            if let tick = fixedTick, (clock.steps - Int64(due - steps)) % Int64(tickEvery) == 0 { tick() }
            if followers > 0 { follow(Float(h)) }
            if !fields.isEmpty { applyFields() }
            if grabbed != nil { applyGrab() }
            if !couplings.isEmpty { applyCouplings(Float(h)) }
            if !navAgents.isEmpty { stepNavAgents(Float(h)) }
            if !characters.isEmpty { stepCharacters(Float(h)) }
            if !vehicles.isEmpty { stepVehicles(Float(h)) }
            world.step(Float(h), substeps: ScenePhysics.substeps)
            collectNotes()
            kicked = false
            steps += 1
            if wantsContacts {
                for e in world.beginContactEvents where contacts.count < ScenePhysics.maxEventsPerFrame {
                    contacts.append(ContactNote(a: owner(e.bodyA), b: owner(e.bodyB), speed: e.speed))
                }
            }
            if wantsSensors {
                for e in world.sensorBeginEventsList where sensors.count < ScenePhysics.maxEventsPerFrame {
                    let first = world.isSensor(e.shapeA)
                    sensors.append((owner(first ? e.bodyA : e.bodyB), owner(first ? e.bodyB : e.bodyA)))
                }
            }
        }
        advanceDeformables(min(max(dt, 0), 0.1) * (clock.paused ? 0 : clock.timeScale))
        stats.steps += steps
        if steps > 0 { stats.lastStepMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / Double(steps) }
        stats.paused = world.watchdog.paused
        let alpha = clock.alpha
        var awake = 0
        for n in live where n.driven && n.body >= 0 {
            let isAwake = world.isAwake(n.body)
            guard isAwake || n.bodyAwake else { continue }
            let xf = world.interpolatedTransform(n.body, alpha: isAwake ? alpha : 1)
            n.bodyPos = xf.p
            n.bodyRot = xf.q
            if isAwake != n.bodyAwake { note(isAwake ? "physicsWake3d" : "physicsSleep3d", [.string(n.id)]) }
            n.bodyAwake = isAwake
            if isAwake { awake += 1 }
        }
        if !vehicles.isEmpty { drawWheels() }
        stats.awake = awake + deformables.filter { !$0.body.sleeping }.count
        return steps > 0
    }

    func reset(_ scene: Scene3DModel) {
        navAgents.removeAll()
        for n in scene.nodes where n.physicsBroken || n.deformedMesh != nil {
            n.bodyDirty = true
            n.driven = false
        }
        for n in live { n.bodyDirty = true }
        for n in live where n.driven { n.driven = false }
        scene.update()
        sync(scene)
    }
}

extension Value {
    var asRecord: LoomRecord? {
        if case let .record(r) = self { return r }
        return nil
    }
}
